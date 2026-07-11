import 'dart:async';
import 'package:firebase_database/firebase_database.dart';
import '../utils/logger.dart';

/// TypingService — Uses Firebase Realtime Database for typing indicators
/// to match production PWA behavior.
///
/// RTDB path: /typing/{chatId}/{uid} → { isTyping: bool, timestamp: serverTimestamp }
class TypingService {
  final FirebaseDatabase _rtdb = FirebaseDatabase.instance;
  Timer? _typingTimer;

  /// Set typing status for current user in a chat.
  /// Auto-clears after 3 seconds of inactivity.
  void setTyping(String chatId, String uid) {
    AppLogger.debug(
      "[TypingService] setTyping() for UID: $uid in chat: $chatId",
    );

    // Cancel previous timer
    _typingTimer?.cancel();

    // Set typing = true
    _rtdb.ref('typing/$chatId/$uid').set({
      'isTyping': true,
      'timestamp': ServerValue.timestamp,
    });

    // Auto-clear after 3 seconds
    _typingTimer = Timer(const Duration(seconds: 3), () {
      clearTyping(chatId, uid);
    });
  }

  /// Clear typing status.
  void clearTyping(String chatId, String uid) {
    AppLogger.debug(
      "[TypingService] clearTyping() for UID: $uid in chat: $chatId",
    );
    _typingTimer?.cancel();
    _rtdb.ref('typing/$chatId/$uid').set({
      'isTyping': false,
      'timestamp': ServerValue.timestamp,
    });
  }

  /// Stream typing status for all users in a chat.
  Stream<DatabaseEvent> getTypingStream(String chatId) {
    AppLogger.debug(
      "[TypingService] getTypingStream() for chat: $chatId at RTDB /typing/$chatId",
    );
    return _rtdb.ref('typing/$chatId').onValue;
  }

  /// Clean up when service is disposed.
  void dispose() {
    _typingTimer?.cancel();
  }
}
