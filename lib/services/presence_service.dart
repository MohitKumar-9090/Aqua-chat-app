import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:firebase_database/firebase_database.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../utils/logger.dart';

/// PresenceService — Uses Firebase Realtime Database for presence
/// to match production PWA behavior.
///
/// RTDB paths:
///   /presence/{uid} → { isOnline: bool, lastSeen: serverTimestamp }
///
/// Also syncs to Firestore /users/{uid} for backward compatibility.
class PresenceService {
  final FirebaseDatabase _rtdb = FirebaseDatabase.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  /// Set up presence for the current user.
  /// Writes `isOnline: true` to RTDB and sets up `onDisconnect()`
  /// so the user goes offline automatically on crash/close.
  Future<void> configurePresence(String uid) async {
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    AppLogger.debug("[STARTUP_TRACE_6] [$platform] configurePresence() started | uid=$uid");
    AppLogger.debug(
      "[PresenceService] configurePresence() started for UID: $uid",
    );

    final presenceRef = _rtdb.ref('presence/$uid');

    try {
      AppLogger.debug("[STARTUP_TRACE_16] [$platform] Registering onDisconnect callback | uid=$uid | path=presence/$uid");
      AppLogger.debug(
        "[PresenceService] Registering onDisconnect callback for UID: $uid at RTDB path: /presence/$uid",
      );

      final disconnectData = {
        'isOnline': false,
        'online': false,
        'presenceStatus': 'offline',
        'activity': 'offline',
        'lastSeen': ServerValue.timestamp,
        'lastActive': ServerValue.timestamp,
        'presence': {
          'isOnline': false,
          'online': false,
          'status': 'offline',
          'lastSeen': ServerValue.timestamp,
          'lastActive': ServerValue.timestamp,
        },
      };

      try {
        await presenceRef.onDisconnect().set(disconnectData);
        AppLogger.debug("[STARTUP_TRACE_16] [$platform] Registering onDisconnect callback SUCCEEDED | uid=$uid");
      } catch (de) {
        AppLogger.debug("[STARTUP_TRACE_16] [$platform] Registering onDisconnect callback FAILED | uid=$uid | error=$de");
      }

      final onlineData = {
        'isOnline': true,
        'online': true,
        'presenceStatus': 'online',
        'activity': 'online',
        'lastSeen': ServerValue.timestamp,
        'lastActive': ServerValue.timestamp,
        'presence': {
          'isOnline': true,
          'online': true,
          'status': 'online',
          'lastSeen': ServerValue.timestamp,
          'lastActive': ServerValue.timestamp,
        },
      };

      AppLogger.debug("[STARTUP_TRACE_6] [$platform] Writing presence to RTDB and Firestore in parallel | uid=$uid");
      AppLogger.debug(
        "[PresenceService] Writing presence to RTDB and Firestore in parallel for UID: $uid",
      );
      await Future.wait([
        presenceRef.set(onlineData).then((_) {
          AppLogger.debug("[STARTUP_TRACE_6] [$platform] RTDB presence write SUCCEEDED | uid=$uid");
        }).catchError((err) {
          AppLogger.debug("[STARTUP_TRACE_6] [$platform] RTDB presence write FAILED | uid=$uid | error=$err");
          throw err;
        }),
        _firestore.collection('users').doc(uid).update({
          'isOnline': true,
          'online': true,
          'presenceStatus': 'online',
          'activity': 'online',
          'lastSeen': FieldValue.serverTimestamp(),
          'lastActive': FieldValue.serverTimestamp(),
          'presence': {
            'isOnline': true,
            'online': true,
            'status': 'online',
            'lastSeen': FieldValue.serverTimestamp(),
            'lastActive': FieldValue.serverTimestamp(),
          },
        }).then((_) {
          AppLogger.debug("[STARTUP_TRACE_6] [$platform] Firestore presence write SUCCEEDED | uid=$uid");
        }).catchError((err) {
          AppLogger.debug("[STARTUP_TRACE_6] [$platform] Firestore presence write FAILED | uid=$uid | error=$err");
          throw err;
        }),
      ]);

      AppLogger.debug("[STARTUP_TRACE_6] [$platform] configurePresence() SUCCEEDED | uid=$uid");
      AppLogger.debug(
        "[PresenceService] configurePresence() SUCCESS for UID: $uid",
      );
    } catch (e) {
      AppLogger.debug("[STARTUP_TRACE_6] [$platform] configurePresence() FAILED | uid=$uid | error=$e");
      AppLogger.error("[PresenceService] configurePresence() ERROR: $e");
    }
  }

  /// Set user offline manually (e.g., on logout or app pause).
  Future<void> setOffline(String uid) async {
    AppLogger.debug("[PresenceService] setOffline() called for UID: $uid");

    final presenceRef = _rtdb.ref('presence/$uid');

    try {
      final offlineData = {
        'isOnline': false,
        'online': false,
        'presenceStatus': 'offline',
        'activity': 'offline',
        'lastSeen': ServerValue.timestamp,
        'lastActive': ServerValue.timestamp,
        'presence': {
          'isOnline': false,
          'online': false,
          'status': 'offline',
          'lastSeen': ServerValue.timestamp,
          'lastActive': ServerValue.timestamp,
        },
      };

      AppLogger.debug(
        "[PresenceService] Path being written (RTDB): presence/$uid with value: $offlineData",
      );
      await presenceRef.set(offlineData);

      AppLogger.debug(
        "[PresenceService] Path being written (Firestore): /users/$uid with offline status fields",
      );
      await _firestore.collection('users').doc(uid).update({
        'isOnline': false,
        'online': false,
        'presenceStatus': 'offline',
        'activity': 'offline',
        'lastSeen': FieldValue.serverTimestamp(),
        'lastActive': FieldValue.serverTimestamp(),
        'presence': {
          'isOnline': false,
          'online': false,
          'status': 'offline',
          'lastSeen': FieldValue.serverTimestamp(),
          'lastActive': FieldValue.serverTimestamp(),
        },
      });

      AppLogger.debug("[PresenceService] setOffline() SUCCESS for UID: $uid");
    } catch (e) {
      AppLogger.error("[PresenceService] setOffline() ERROR: $e");
    }
  }

  /// Set user online manually (e.g., on app resume).
  Future<void> setOnline(String uid) async {
    AppLogger.debug("[PresenceService] setOnline() called for UID: $uid");

    final presenceRef = _rtdb.ref('presence/$uid');

    try {
      final onlineData = {
        'isOnline': true,
        'online': true,
        'presenceStatus': 'online',
        'activity': 'online',
        'lastSeen': ServerValue.timestamp,
        'lastActive': ServerValue.timestamp,
        'presence': {
          'isOnline': true,
          'online': true,
          'status': 'online',
          'lastSeen': ServerValue.timestamp,
          'lastActive': ServerValue.timestamp,
        },
      };

      AppLogger.debug(
        "[PresenceService] Path being written (RTDB): presence/$uid with value: $onlineData",
      );
      await presenceRef.set(onlineData);

      AppLogger.debug(
        "[PresenceService] Path being written (Firestore): /users/$uid with online status fields",
      );
      await _firestore.collection('users').doc(uid).update({
        'isOnline': true,
        'online': true,
        'presenceStatus': 'online',
        'activity': 'online',
        'lastSeen': FieldValue.serverTimestamp(),
        'lastActive': FieldValue.serverTimestamp(),
        'presence': {
          'isOnline': true,
          'online': true,
          'status': 'online',
          'lastSeen': FieldValue.serverTimestamp(),
          'lastActive': FieldValue.serverTimestamp(),
        },
      });

      AppLogger.debug("[PresenceService] setOnline() SUCCESS for UID: $uid");
    } catch (e) {
      AppLogger.error("[PresenceService] setOnline() ERROR: $e");
    }
  }

  Future<void> setOnCall(String uid, {required bool isVideo}) async {
    AppLogger.debug(
      "[PresenceService] setOnCall() called for UID: $uid, isVideo: $isVideo",
    );
    await _setActiveStatus(
      uid,
      status: 'onCall',
      label: isVideo ? 'On video call' : 'On call',
    );
  }

  Future<void> setRecordingAudio(String uid, bool isRecording) async {
    AppLogger.debug(
      "[PresenceService] setRecordingAudio() called for UID: $uid, isRecording: $isRecording",
    );
    if (isRecording) {
      await _setActiveStatus(
        uid,
        status: 'recordingAudio',
        label: 'Recording audio...',
      );
    } else {
      await setOnline(uid);
    }
  }

  Future<void> _setActiveStatus(
    String uid, {
    required String status,
    required String label,
  }) async {
    final rtdbData = {
      'isOnline': true,
      'online': true,
      'presenceStatus': status,
      'activity': status,
      'statusText': label,
      'lastSeen': ServerValue.timestamp,
      'lastActive': ServerValue.timestamp,
      'presence': {
        'isOnline': true,
        'online': true,
        'status': status,
        'statusText': label,
        'lastSeen': ServerValue.timestamp,
        'lastActive': ServerValue.timestamp,
      },
    };

    await _rtdb.ref('presence/$uid').update(rtdbData);
    await _firestore.collection('users').doc(uid).update({
      'isOnline': true,
      'online': true,
      'presenceStatus': status,
      'activity': status,
      'statusText': label,
      'lastSeen': FieldValue.serverTimestamp(),
      'lastActive': FieldValue.serverTimestamp(),
      'presence': {
        'isOnline': true,
        'online': true,
        'status': status,
        'statusText': label,
        'lastSeen': FieldValue.serverTimestamp(),
        'lastActive': FieldValue.serverTimestamp(),
      },
    });
  }

  /// Stream presence status for a specific user from RTDB.
  Stream<DatabaseEvent> getPresenceStream(String uid) {
    AppLogger.debug(
      "[PresenceService] getPresenceStream() initialized for UID: $uid at RTDB /presence/$uid",
    );
    return _rtdb.ref('presence/$uid').onValue.map((event) {
      AppLogger.debug(
        "[PresenceService] getPresenceStream() callback fired — UID: $uid, exists: ${event.snapshot.exists}, value: ${event.snapshot.value}",
      );
      return event;
    });
  }

  /// Cancel onDisconnect handler (e.g., on explicit logout so we
  /// don't accidentally set "online" after sign-out).
  Future<void> cancelOnDisconnect(String uid) async {
    AppLogger.debug(
      "[PresenceService] cancelOnDisconnect() called for UID: $uid",
    );
    try {
      await _rtdb.ref('presence/$uid').onDisconnect().cancel();
      AppLogger.debug(
        "[PresenceService] cancelOnDisconnect() SUCCESS for UID: $uid",
      );
    } catch (e) {
      AppLogger.error("[PresenceService] cancelOnDisconnect() ERROR: $e");
    }
  }
}
