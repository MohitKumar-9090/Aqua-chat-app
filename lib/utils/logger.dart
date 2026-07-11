import 'package:flutter/foundation.dart';

class AppLogger {
  static void debug(String message) {
    if (kDebugMode) {
      print("DEBUG: $message");
    }
  }

  static void warn(String message) {
    if (kDebugMode) {
      print("WARNING: $message");
    }
  }

  static void error(String message, [dynamic error]) {
    if (kDebugMode) {
      print("ERROR: $message");
      if (error != null) {
        print("DETAILS: $error");
      }
    }
  }

  static void callTrace(
    String event, {
    Object? input,
    Object? output,
    Object? error,
  }) {
    if (kDebugMode) {
      final frame = _callerFrame(StackTrace.current);
      final parts = [
        "CALL_TRACE",
        "EVENT=$event",
        "FILE=${frame.file}",
        "FUNCTION=${frame.function}",
        "LINE=${frame.line}",
        "INPUT=${_formatTraceValue(input)}",
        "OUTPUT=${_formatTraceValue(output)}",
      ];

      if (error != null) {
        parts.add("ERROR=${_formatTraceValue(error)}");
      }

      print(parts.join(" "));
    }
  }

  static _TraceFrame _callerFrame(StackTrace stackTrace) {
    final lines = stackTrace.toString().split('\n');
    final line = lines.length > 1 ? lines[1].trim() : '';
    final match = RegExp(
      r'#\d+\s+(.+?)\s+\((.+):(\d+):(\d+)\)',
    ).firstMatch(line);

    if (match == null) {
      return const _TraceFrame(
        file: 'unknown',
        function: 'unknown',
        line: 'unknown',
      );
    }

    var file = match.group(2) ?? 'unknown';
    file = file.replaceFirst('package:aquachat_flutter/', 'lib/');

    return _TraceFrame(
      file: file,
      function: match.group(1) ?? 'unknown',
      line: match.group(3) ?? 'unknown',
    );
  }

  static String _formatTraceValue(Object? value) {
    if (value == null) return 'null';
    final text = value
        .toString()
        .replaceAll('\r', r'\r')
        .replaceAll('\n', r'\n');
    const maxLength = 6000;
    if (text.length <= maxLength) return text;
    return '${text.substring(0, maxLength)}...<truncated ${text.length} chars>';
  }
}

class _TraceFrame {
  final String file;
  final String function;
  final String line;

  const _TraceFrame({
    required this.file,
    required this.function,
    required this.line,
  });
}
