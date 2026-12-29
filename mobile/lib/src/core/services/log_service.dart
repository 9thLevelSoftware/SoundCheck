import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../error/failures.dart';
import 'crash_reporting_service.dart';

/// Service for handling application logging
/// Replaces direct print/debugPrint calls
class LogService {
  static const String _tag = '[SoundCheck]';

  static void i(String message) {
    if (kDebugMode) {
      debugPrint('$_tag ℹ️ $message');
    }
  }

  static void d(String message) {
    if (kDebugMode) {
      debugPrint('$_tag 🐛 $message');
    }
  }

  static void w(String message) {
    if (kDebugMode) {
      debugPrint('$_tag ⚠️ $message');
    }
  }

  static void e(String message, [dynamic error, StackTrace? stackTrace]) {
    if (kDebugMode) {
      debugPrint('$_tag ❌ $message');
      if (error != null) debugPrint('Error: $error');
      if (stackTrace != null) debugPrint('Stack: $stackTrace');
    }
    // Failed requests and expected failures are not crashes, and a request can
    // carry personal data, so only unexpected errors are reported.
    if (error != null && error is! DioException && error is! Failure) {
      CrashReportingService.captureException(error, stackTrace);
    }
  }
}
