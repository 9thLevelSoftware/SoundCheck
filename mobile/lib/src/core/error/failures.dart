import '../services/log_service.dart';

/// Something the app could not do, with a [message] fit to show the user.
///
/// Providers throw these as they are, so a screen can tell a lost connection
/// from a missing page.
abstract class Failure implements Exception {
  final String message;
  const Failure(this.message);

  @override
  String toString() => message;
}

class ServerFailure extends Failure {
  const ServerFailure(super.message);
}

class NetworkFailure extends Failure {
  const NetworkFailure([
    super.message = 'Please check your internet connection',
  ]);
}

class AuthFailure extends Failure {
  const AuthFailure([super.message = 'Authentication failed']);
}

class ForbiddenFailure extends Failure {
  const ForbiddenFailure(super.message);
}

class NotFoundFailure extends Failure {
  const NotFoundFailure(super.message);
}

class RateLimitFailure extends Failure {
  const RateLimitFailure(super.message);
}

class ConflictFailure extends Failure {
  const ConflictFailure(super.message);
}

class ValidationFailure extends Failure {
  const ValidationFailure(super.message);
}

/// The device would not say where it is: location is off, not allowed, or no
/// position could be found.
class LocationFailure extends Failure {
  const LocationFailure([super.message = 'Your location is not available']);
}

class CacheFailure extends Failure {
  const CacheFailure([super.message = 'Cache failure']);
}

class UnknownFailure extends Failure {
  const UnknownFailure([super.message = 'An unexpected error occurred']);
}

/// For an error nobody planned for, such as a response the app cannot read:
/// the details go to the log, not to the user.
Failure unexpectedFailure(Object error, [StackTrace? stackTrace]) {
  LogService.e('Unexpected error', error, stackTrace);
  return const ServerFailure('Something went wrong. Please try again.');
}
