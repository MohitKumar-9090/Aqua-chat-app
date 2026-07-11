import '../utils/logger.dart';

class CallDebugService {
  static void log(String event, {Map<String, dynamic>? data}) {
    AppLogger.callTrace(
      event,
      input: data,
    );
  }
}
