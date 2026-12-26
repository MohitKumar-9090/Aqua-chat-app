import 'package:flutter/foundation.dart';

/// Diagnostics deliberately exclude message contents, identifiers and errors.
/// Only a static component name at the start of a diagnostic is emitted.
class AppLogger {
  static final _tag = RegExp(r'^\[([A-Za-z_]{2,35})\]');
  static void _log(String level, String text) {
    if (!kDebugMode) return;
    final tag = _tag.firstMatch(text)?.group(1) ?? 'AquaChat';
    debugPrint('[$tag] $level');
  }

  static void debug(String message) => _log('debug', message);
  static void warn(String message) => _log('warning', message);
  static void error(String message, [dynamic error]) => _log('error', message);
  static void callTrace(String event, {Object? input, Object? output, Object? error}) {
    _log(error == null ? 'event' : 'error', '[Call]');
  }
}
