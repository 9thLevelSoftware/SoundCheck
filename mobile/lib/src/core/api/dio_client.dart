import 'dart:ui' show VoidCallback;

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../error/failures.dart';
import '../services/log_service.dart';
import 'api_config.dart';
import 'auth_session_store.dart';

enum _TokenRefreshStatus { refreshed, stale, failed, unavailable }

class _TokenRefreshResult {
  const _TokenRefreshResult._(
    this.status, {
    required this.initiatingRevision,
    this.refreshedSession,
  });

  const _TokenRefreshResult.refreshed(
    String initiatingRevision,
    StoredAuthSession refreshedSession,
  ) : this._(
        _TokenRefreshStatus.refreshed,
        initiatingRevision: initiatingRevision,
        refreshedSession: refreshedSession,
      );

  const _TokenRefreshResult.stale(String? initiatingRevision)
    : this._(_TokenRefreshStatus.stale, initiatingRevision: initiatingRevision);

  /// The refresh could not be completed (offline, throttled, server error).
  /// The session may still be good, so it must be kept.
  const _TokenRefreshResult.unavailable(String initiatingRevision)
    : this._(
        _TokenRefreshStatus.unavailable,
        initiatingRevision: initiatingRevision,
      );

  const _TokenRefreshResult.failed(String initiatingRevision)
    : this._(
        _TokenRefreshStatus.failed,
        initiatingRevision: initiatingRevision,
      );

  final _TokenRefreshStatus status;
  final String? initiatingRevision;
  final StoredAuthSession? refreshedSession;
}

const _authSessionRevisionExtra = '_authSessionRevision';
const _preserveAuthorizationExtra = '_preserveAuthorization';
const _authRefreshReplayExtra = '_authRefreshReplay';

/// DioClient provides a configured Dio instance with interceptors
class DioClient {
  final Dio _dio;
  final Dio? _refreshDio;
  final AuthSessionStore _authSessionStore;
  final VoidCallback? _onAuthFailure;
  Future<_TokenRefreshResult>? _refreshInFlight;
  String? _refreshInFlightRevision;

  DioClient({
    required FlutterSecureStorage secureStorage,
    VoidCallback? onAuthFailure,
    Dio? dio,
    Dio? refreshDio,
    AuthSessionStore? authSessionStore,
  }) : _refreshDio = refreshDio,
       _authSessionStore = authSessionStore ?? AuthSessionStore(secureStorage),
       _onAuthFailure = onAuthFailure,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: ApiConfig.baseUrl,
               connectTimeout: ApiConfig.connectTimeout,
               receiveTimeout: ApiConfig.receiveTimeout,
               sendTimeout: ApiConfig.sendTimeout,
               headers: {
                 'Content-Type': 'application/json',
                 'Accept': 'application/json',
               },
             ),
           ) {
    _initializeInterceptors();
  }

  AuthSessionStore get authSessionStore => _authSessionStore;

  /// Pins an account-scoped request to the exact session that initiated it.
  ///
  /// The request must not silently inherit a newer account if authentication
  /// changes before Dio's asynchronous request interceptor runs.
  Options optionsForAuthSession(StoredAuthSession session) {
    return Options(
      headers: {'Authorization': 'Bearer ${session.accessToken}'},
      extra: {
        _authSessionRevisionExtra: session.revision,
        _preserveAuthorizationExtra: true,
      },
    );
  }

  void _initializeInterceptors() {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.extra[_preserveAuthorizationExtra] == true) {
            return handler.next(options);
          }
          // Add JWT token to headers for authenticated requests
          final session = await _authSessionStore.readSession();
          if (session != null) {
            options.headers['Authorization'] = 'Bearer ${session.accessToken}';
            options.extra[_authSessionRevisionExtra] = session.revision;
          }
          return handler.next(options);
        },
        onError: (error, handler) async {
          if (error.response?.statusCode == 401) {
            final initiatingRevision =
                error.requestOptions.extra[_authSessionRevisionExtra]
                    as String?;
            if (error.requestOptions.extra[_authRefreshReplayExtra] == true) {
              await _invalidateAfterTerminalUnauthorized(
                initiatingRevision,
                error,
                handler,
              );
              return;
            }

            // Attempt token refresh before wiping credentials
            final refreshResult = await _coordinateTokenRefresh(
              initiatingRevision,
            );
            var revisionToInvalidate = refreshResult.initiatingRevision;
            if (refreshResult.status == _TokenRefreshStatus.refreshed) {
              // Retry the original request with the new token
              final refreshedSession = refreshResult.refreshedSession!;
              revisionToInvalidate = refreshedSession.revision;
              try {
                final stillCurrent = await _authSessionStore.isActiveRevision(
                  refreshedSession.revision,
                );
                if (!stillCurrent) {
                  return handler.next(error);
                }
                error.requestOptions.headers['Authorization'] =
                    'Bearer ${refreshedSession.accessToken}';
                error.requestOptions.extra[_authSessionRevisionExtra] =
                    refreshedSession.revision;
                error.requestOptions.extra[_preserveAuthorizationExtra] = true;
                error.requestOptions.extra[_authRefreshReplayExtra] = true;
                final retryResponse = await _dio.fetch(error.requestOptions);
                return handler.resolve(retryResponse);
              } on DioException catch (retryError) {
                // A non-auth replay failure does not invalidate a session
                // whose refresh already succeeded. A replayed 401 is handled
                // by the marked nested request above.
                return handler.next(retryError);
              } catch (_) {
                return handler.next(error);
              }
            }
            if (refreshResult.status == _TokenRefreshStatus.unavailable) {
              return handler.next(error);
            }
            if (refreshResult.status == _TokenRefreshStatus.stale) {
              // A logout or a newer login changed the exact active revision
              // while this request was refreshing A. Do not mutate or
              // invalidate the newer authoritative state.
              return handler.next(error);
            }

            // Refresh failed or no refresh token: publish an authoritative
            // tombstone before attempting recoverable raw-key cleanup.
            if (revisionToInvalidate == null) {
              return handler.next(error);
            }
            try {
              final invalidation = await _authSessionStore
                  .invalidateIfActiveRevision(revisionToInvalidate);
              if (invalidation == null) {
                return handler.next(error);
              }
              if (invalidation.hasResidualCredentials) {
                LogService.e(
                  'Authentication invalidated with secure-storage residue: '
                  '${invalidation.failedKeys.join(', ')}',
                );
              }
              _onAuthFailure?.call();
            } catch (invalidationError, stackTrace) {
              // The prior active marker is still authoritative. Do not tell
              // AuthState that logout succeeded when durable invalidation did
              // not happen.
              LogService.e(
                'Failed to durably invalidate authentication after 401',
                invalidationError,
                stackTrace,
              );
            }
          }
          return handler.next(error);
        },
      ),
    );

    // Add retry interceptor for idempotent GET requests (MOB-010)
    _dio.interceptors.add(
      InterceptorsWrapper(
        onError: (error, handler) async {
          final isRetryable =
              error.requestOptions.method == 'GET' &&
              (error.type == DioExceptionType.connectionTimeout ||
                  error.type == DioExceptionType.receiveTimeout ||
                  error.type == DioExceptionType.connectionError ||
                  (error.type == DioExceptionType.unknown &&
                      (error.message?.contains('SocketException') ?? false)));

          final retryCount =
              error.requestOptions.extra['_retryCount'] as int? ?? 0;
          const maxRetries = 2;

          if (isRetryable && retryCount < maxRetries) {
            final initiatingRevision =
                error.requestOptions.extra[_authSessionRevisionExtra]
                    as String?;
            if (initiatingRevision != null &&
                !await _authSessionStore.isActiveRevision(initiatingRevision)) {
              return handler.next(error);
            }
            final nextRetry = retryCount + 1;
            final delay = Duration(milliseconds: 500 * (1 << retryCount));
            LogService.d(
              'Retrying GET ${error.requestOptions.path} '
              '(attempt $nextRetry/$maxRetries, backoff ${delay.inMilliseconds}ms)',
            );
            await Future<void>.delayed(delay);
            if (initiatingRevision != null &&
                !await _authSessionStore.isActiveRevision(initiatingRevision)) {
              return handler.next(error);
            }
            error.requestOptions.extra['_retryCount'] = nextRetry;
            error.requestOptions.extra[_preserveAuthorizationExtra] = true;
            try {
              final response = await _dio.fetch(error.requestOptions);
              return handler.resolve(response);
            } on DioException catch (retryError) {
              return handler.next(retryError);
            }
          }
          return handler.next(error);
        },
      ),
    );

    // Add logging interceptor in dev mode only.
    // SEC-058: requestHeader: false prevents logging Authorization headers (JWTs).
    // SEC-064: body logging is disabled so passwords, reset tokens, and refresh
    // tokens are not written to local IDE, emulator, or CI logs.
    if (ApiConfig.isDev) {
      _dio.interceptors.add(
        LogInterceptor(
          requestHeader: false,
          requestBody: false,
          responseBody: false,
          error: true,
          logPrint: (object) => LogService.d(object.toString()),
        ),
      );
    }
  }

  Future<void> _invalidateAfterTerminalUnauthorized(
    String? revision,
    DioException error,
    ErrorInterceptorHandler handler,
  ) async {
    if (revision == null) {
      handler.next(error);
      return;
    }
    try {
      final invalidation = await _authSessionStore.invalidateIfActiveRevision(
        revision,
      );
      if (invalidation == null) {
        handler.next(error);
        return;
      }
      if (invalidation.hasResidualCredentials) {
        LogService.e(
          'Authentication invalidated with secure-storage residue: '
          '${invalidation.failedKeys.join(', ')}',
        );
      }
      _onAuthFailure?.call();
    } catch (invalidationError, stackTrace) {
      LogService.e(
        'Failed to durably invalidate authentication after replayed 401',
        invalidationError,
        stackTrace,
      );
    }
    handler.next(error);
  }

  Future<_TokenRefreshResult> _coordinateTokenRefresh(
    String? initiatingRevision,
  ) {
    if (initiatingRevision == null) {
      return Future.value(const _TokenRefreshResult.stale(null));
    }

    final inFlight = _refreshInFlight;
    if (inFlight != null && _refreshInFlightRevision == initiatingRevision) {
      return inFlight;
    }

    late final Future<_TokenRefreshResult> refresh;
    refresh = _attemptTokenRefresh(initiatingRevision).whenComplete(() {
      if (identical(_refreshInFlight, refresh)) {
        _refreshInFlight = null;
        _refreshInFlightRevision = null;
      }
    });
    _refreshInFlightRevision = initiatingRevision;
    _refreshInFlight = refresh;
    return refresh;
  }

  /// Attempt to refresh the access token using the stored refresh token.
  /// Returns whether the refresh committed, became stale, or failed.
  Future<_TokenRefreshResult> _attemptTokenRefresh(
    String? initiatingRevision,
  ) async {
    if (initiatingRevision == null) {
      return const _TokenRefreshResult.stale(null);
    }
    var rejected = false;
    try {
      final session = await _authSessionStore.resolveActiveRefreshSuccessor(
        initiatingRevision,
      );
      if (session == null) {
        return _TokenRefreshResult.stale(initiatingRevision);
      }
      if (session.revision != initiatingRevision) {
        return _TokenRefreshResult.refreshed(initiatingRevision, session);
      }
      final refreshToken = session.refreshToken;
      if (refreshToken == null) {
        return _TokenRefreshResult.failed(session.revision);
      }

      // Use a fresh Dio instance to avoid interceptor recursion
      final refreshDio =
          _refreshDio ?? Dio(BaseOptions(baseUrl: ApiConfig.baseUrl));
      final response = await refreshDio.post(
        '/tokens/refresh',
        data: {'refreshToken': refreshToken},
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        final data = response.data['data'] as Map<String, dynamic>;
        final newAccessToken = data['accessToken'] as String;
        final newRefreshToken = data['refreshToken'] as String;

        final updated = await _authSessionStore.updateTokens(
          accessToken: newAccessToken,
          refreshToken: newRefreshToken,
          expectedRevision: session.revision,
        );
        return updated == null
            ? _TokenRefreshResult.stale(initiatingRevision)
            : _TokenRefreshResult.refreshed(initiatingRevision, updated);
      }
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      rejected = status == 400 || status == 401 || status == 403;
      LogService.d('Token refresh failed: ${status ?? e.type}');
    } catch (e) {
      LogService.d('Token refresh failed: ${e.runtimeType}');
    }
    final stillCurrent = await _authSessionStore.isActiveRevision(
      initiatingRevision,
    );
    if (!stillCurrent) return _TokenRefreshResult.stale(initiatingRevision);
    return rejected
        ? _TokenRefreshResult.failed(initiatingRevision)
        : _TokenRefreshResult.unavailable(initiatingRevision);
  }

  /// GET request with error classification
  Future<Response> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      return await _dio.get(
        path,
        queryParameters: queryParameters,
        options: options,
      );
    } on DioException catch (e) {
      throw handleDioError(e);
    }
  }

  /// POST request with error classification
  Future<Response> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      return await _dio.post(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
      );
    } on DioException catch (e) {
      throw handleDioError(e);
    }
  }

  /// PUT request with error classification
  Future<Response> put(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      return await _dio.put(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
      );
    } on DioException catch (e) {
      throw handleDioError(e);
    }
  }

  /// DELETE request with error classification
  Future<Response> delete(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      return await _dio.delete(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
      );
    } on DioException catch (e) {
      throw handleDioError(e);
    }
  }

  /// PATCH request with error classification
  Future<Response> patch(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    try {
      return await _dio.patch(
        path,
        data: data,
        queryParameters: queryParameters,
        options: options,
      );
    } on DioException catch (e) {
      throw handleDioError(e);
    }
  }

  /// Handle DioException and convert to Domain Failures
  static Failure handleDioError(DioException error) {
    LogService.e('API Error: ${error.message}', error, error.stackTrace);

    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return const NetworkFailure(
          'Connection timeout. Please check your internet connection.',
        );

      case DioExceptionType.badResponse:
        final statusCode = error.response?.statusCode;
        final data = error.response?.data;
        final message = _extractErrorMessage(data);

        // Log the full response for debugging
        LogService.d('API Error Response: $data');

        if (statusCode == 400) {
          return ValidationFailure(message);
        } else if (statusCode == 401) {
          return const AuthFailure(
            'Authentication required. Please log in again.',
          );
        } else if (statusCode == 403) {
          return ForbiddenFailure('Access denied: $message');
        } else if (statusCode == 404) {
          return NotFoundFailure('Resource not found: $message');
        } else if (statusCode == 409) {
          return ConflictFailure(message);
        } else if (statusCode == 422) {
          return ValidationFailure(message);
        } else if (statusCode == 429) {
          return RateLimitFailure('Too many requests: $message');
        } else if (statusCode != null && statusCode >= 500) {
          return const ServerFailure('Server error. Please try again later.');
        }
        return ServerFailure(message);

      case DioExceptionType.cancel:
        return const UnknownFailure('Request was cancelled');

      case DioExceptionType.connectionError:
        return const NetworkFailure(
          'No internet connection. Please check your network settings.',
        );

      case DioExceptionType.badCertificate:
        return const NetworkFailure('Security certificate error.');

      case DioExceptionType.unknown:
        if (error.message?.contains('SocketException') ?? false) {
          return const NetworkFailure('No internet connection.');
        }
        return const UnknownFailure('An unexpected error occurred.');
    }
  }

  static String _extractErrorMessage(dynamic data) {
    if (data is Map) {
      final error = data['error'];
      if (error is String && error.trim().isNotEmpty) {
        return error;
      }
      if (error is Map) {
        final message = _stringValue(error['message']);
        if (message != null) return message;

        final detailsMessage = _extractErrorsMessage(error['details']);
        if (detailsMessage != null) return detailsMessage;

        final code = _stringValue(error['code']);
        if (code != null) return code;
      }

      final message = _stringValue(data['message']);
      if (message != null) return message;

      final errorsMessage = _extractErrorsMessage(data['errors']);
      if (errorsMessage != null) return errorsMessage;
    }

    return 'Request failed';
  }

  static String? _extractErrorsMessage(dynamic errors) {
    if (errors is List && errors.isNotEmpty) {
      final messages = errors
          .map((error) {
            if (error is Map) {
              return _stringValue(error['message']) ??
                  _stringValue(error['msg']) ??
                  _stringValue(error['error']);
            }
            return _stringValue(error);
          })
          .whereType<String>()
          .toList();

      if (messages.isNotEmpty) {
        return messages.join(', ');
      }
    }

    if (errors is Map) {
      return _stringValue(errors['message']) ?? _stringValue(errors['error']);
    }

    return _stringValue(errors);
  }

  static String? _stringValue(dynamic value) {
    if (value is String && value.trim().isNotEmpty) {
      return value;
    }
    return null;
  }
}
