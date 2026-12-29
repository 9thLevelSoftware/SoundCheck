import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';

import '../../../core/api/dio_client.dart';
import '../../../core/api/api_config.dart';
import '../../../core/error/failures.dart';

/// How the signed-in person can get into their account.
class AccountSettings {
  const AccountSettings({
    this.isAdmin = false,
    this.linkedProviders = const {},
    this.availableProviders = const {},
  });

  factory AccountSettings.fromJson(Map<String, dynamic> json) =>
      AccountSettings(
        isAdmin: json['isAdmin'] == true,
        linkedProviders: {...?(json['linkedProviders'] as List?)?.cast()},
        availableProviders: {...?(json['availableProviders'] as List?)?.cast()},
      );

  final bool isAdmin;
  final Set<String> linkedProviders;
  final Set<String> availableProviders;
}

/// Repository for account management: sign-in details and deletion.
class AccountRepository {
  final DioClient _dioClient;

  AccountRepository(this._dioClient);

  /// Helper method to map errors to Failures
  Failure _mapErrorToFailure(Object e) {
    if (e is Failure) return e;
    if (e is DioException) return DioClient.handleDioError(e);
    return ServerFailure('Unexpected error: $e');
  }

  Future<Either<Failure, T>> _guard<T>(Future<T> Function() action) async {
    try {
      return Right(await action());
    } catch (e) {
      return Left(_mapErrorToFailure(e));
    }
  }

  Future<Either<Failure, AccountSettings>> getSettings() => _guard(() async {
    final response = await _dioClient.get('/account');
    return AccountSettings.fromJson(
      response.data['data'] as Map<String, dynamic>,
    );
  });

  /// Changing the password signs out every device. The server returns new
  /// tokens for this one, which have to replace the stored ones.
  Future<Either<Failure, void>> changePassword({
    required String currentPassword,
    required String newPassword,
  }) => _guard(() async {
    final response = await _dioClient.post(
      '/account/password',
      data: {'currentPassword': currentPassword, 'newPassword': newPassword},
    );
    final data = response.data['data'] as Map<String, dynamic>;
    final store = _dioClient.authSessionStore;
    final session = await store.readSession();
    if (session == null) return;
    await store.updateTokens(
      accessToken: data['token'] as String,
      refreshToken: data['refreshToken'] as String,
      expectedRevision: session.revision,
    );
  });

  /// Send a 6-digit code to [newEmail].
  Future<Either<Failure, void>> requestEmailChange({
    required String newEmail,
    required String password,
  }) => _guard(
    () => _dioClient.post(
      '/account/email',
      data: {'newEmail': newEmail, 'password': password},
    ),
  );

  Future<Either<Failure, void>> confirmEmailChange(String code) => _guard(
    () => _dioClient.post('/account/email/confirm', data: {'code': code}),
  );

  Future<Either<Failure, void>> unlinkProvider(
    String provider,
    String password,
  ) => _guard(
    () => _dioClient.delete(
      '/account/social/$provider',
      data: {'password': password},
    ),
  );

  /// Request account deletion with 30-day grace period.
  ///
  /// Returns the deletion request details including scheduled deletion date.
  /// Throws on failure (user not found, existing pending request).
  Future<Either<Failure, Map<String, dynamic>>> requestAccountDeletion() async {
    try {
      final response = await _dioClient.post(
        '${ApiConfig.auth}/me/delete-account',
      );
      return Right(response.data['data'] as Map<String, dynamic>);
    } catch (e) {
      return Left(_mapErrorToFailure(e));
    }
  }

  /// Cancel a pending account deletion request.
  ///
  /// Reactivates the user account.
  /// Throws if no pending deletion request exists.
  Future<Either<Failure, void>> cancelDeletion() async {
    try {
      await _dioClient.post('${ApiConfig.auth}/me/cancel-deletion');
      return const Right(null);
    } catch (e) {
      return Left(_mapErrorToFailure(e));
    }
  }

  /// Get the current deletion request status.
  ///
  /// Returns null if no deletion request exists.
  Future<Either<Failure, Map<String, dynamic>?>> getDeletionStatus() async {
    try {
      final response = await _dioClient.get(
        '${ApiConfig.auth}/me/deletion-status',
      );
      return Right(response.data['data'] as Map<String, dynamic>?);
    } catch (e) {
      return Left(_mapErrorToFailure(e));
    }
  }
}
