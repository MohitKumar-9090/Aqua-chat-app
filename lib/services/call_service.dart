import 'package:firebase_database/firebase_database.dart';
import '../utils/logger.dart';

/// CallService — Uses Firebase Realtime Database for WebRTC signaling
/// to match production PWA behavior.
///
/// RTDB paths:
///   /calls/{callId}                           → signaling data
///   /calls/{callId}/candidates/{uid}/{id}     → ICE from a participant
///   /userIncoming/{targetUid}/{callId}        → incoming call trigger
class CallService {
  final FirebaseDatabase _rtdb = FirebaseDatabase.instance;

  static String generateCallId(String callerId, String targetUid) {
    return 'call_${callerId}_${targetUid}_${DateTime.now().millisecondsSinceEpoch}';
  }

  // ---------------------------------------------------------------------------
  // Listen for incoming calls via /userIncoming/{uid}
  // ---------------------------------------------------------------------------
  Stream<DatabaseEvent> listenForIncomingCalls(String uid) {
    AppLogger.debug(
      "[CallService] listenForIncomingCalls() initialized for UID: $uid at RTDB /userIncoming/$uid",
    );
    return _rtdb.ref('userIncoming/$uid').onValue.map((event) {
      AppLogger.debug(
        "[CallService] userIncoming/$uid stream callback fired — exists: ${event.snapshot.exists}, value: ${event.snapshot.value}",
      );
      return event;
    });
  }

  // ---------------------------------------------------------------------------
  // Get call data from /calls/{callId} (one-time read)
  // ---------------------------------------------------------------------------
  Future<DataSnapshot> getCallData(String callId) async {
    AppLogger.debug(
      "[CallService] getCallData() requested for callId: $callId at RTDB /calls/$callId",
    );
    try {
      final snapshot = await _rtdb.ref('calls/$callId').get();
      AppLogger.debug(
        "[CallService] getCallData() SUCCESS for callId: $callId — exists: ${snapshot.exists}, value: ${snapshot.value}",
      );
      return snapshot;
    } catch (e) {
      AppLogger.error(
        "[CallService] getCallData() ERROR for callId: $callId: $e",
      );
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // Stream for call data changes (for answer/status updates)
  // ---------------------------------------------------------------------------
  Stream<DatabaseEvent> listenForCallUpdates(String callId) {
    AppLogger.debug(
      "[CallService] listenForCallUpdates() initialized for callId: $callId at RTDB /calls/$callId",
    );
    return _rtdb.ref('calls/$callId').onValue.map((event) {
      AppLogger.debug(
        "[CallService] calls/$callId stream callback fired — exists: ${event.snapshot.exists}, value: ${event.snapshot.value}",
      );
      return event;
    });
  }

  // ---------------------------------------------------------------------------
  // Start a call — write to /calls/{callId} AND /userIncoming/{targetUid}/{callId}
  // ---------------------------------------------------------------------------
  Future<void> makeCall(
    String callId,
    String targetUid,
    String callerId,
    String callerName,
    bool isVideo,
    Map<String, dynamic> offer,
  ) async {
    AppLogger.debug(
      "[CallService] makeCall() requested — [callId: $callId, targetUid: $targetUid] caller: $callerName ($callerId) (type: ${isVideo ? 'video' : 'audio'})",
    );

    try {
      // Connection and block checks removed — the chat_detail_screen
      // already validates canCall (isBlocked) before showing the call buttons.
      // This eliminates 3-5 redundant Firestore reads per call.

      final callType = isVideo ? 'video' : 'voice';
      final callPayload = {
        'from': callerId,
        'to': [targetUid],
        'participants': {callerId: true, targetUid: true},
        'callerId': callerId,
        'receiverId': targetUid,
        'callerName': callerName,
        'type': isVideo ? 'video' : 'audio',
        'callType': callType,
        'status': 'ringing',
        'offer': offer,
        'offers': {targetUid: offer},
        'createdAt': ServerValue.timestamp,
      };

      AppLogger.debug(
        "[CallService] Writing call signaling data to RTDB path: /calls/$callId",
      );
      AppLogger.callTrace(
        'WRITE_OFFER_START',
        input: {
          'path': '/calls/$callId',
          'offer': _describeSessionPayload(offer),
        },
      );
      await _rtdb.ref('calls/$callId').set(callPayload);
      AppLogger.callTrace(
        'WRITE_OFFER_SUCCESS',
        input: {'path': '/calls/$callId'},
        output: {
          'status': 'ringing',
          'offerPath': '/calls/$callId/offer',
          'targetOfferPath': '/calls/$callId/offers/$targetUid',
        },
      );

      AppLogger.debug(
        "[CallService] Writing call trigger to RTDB path: /userIncoming/$targetUid/$callId",
      );
      await _rtdb.ref('userIncoming/$targetUid/$callId').set({
        'from': callerId,
        'callerName': callerName,
        'type': isVideo ? 'video' : 'audio',
        'callType': callType,
        'offer': offer,
        'createdAt': ServerValue.timestamp,
      });

      AppLogger.debug(
        "[CallService] makeCall() SUCCESS — [callId: $callId] written to RTDB paths: /calls/$callId and /userIncoming/$targetUid/$callId (Status: Success)",
      );
    } catch (e) {
      AppLogger.error(
        "[CallService] makeCall() ERROR for [callId: $callId]: $e (Status: Failure)",
      );
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // Accept a call — write answer to /calls/{callId}
  // ---------------------------------------------------------------------------
  Future<void> acceptCall(
    String callId,
    String receiverUid,
    Map<String, dynamic> answer,
  ) async {
    AppLogger.debug("[DEBUG_LOG] acceptCall() called | callId: $callId | receiverUid: $receiverUid");
    AppLogger.debug(
      "[CallService] acceptCall() called — callId: $callId, receiverUid: $receiverUid",
    );
    try {
      AppLogger.debug(
        "[CallService] Updating status to 'accepted' and writing answer SDP at RTDB path: /calls/$callId",
      );
      AppLogger.callTrace(
        'WRITE_ANSWER_START',
        input: {
          'path': '/calls/$callId',
          'receiverUid': receiverUid,
          'answer': _describeSessionPayload(answer),
        },
      );
      await _rtdb.ref('calls/$callId').update({
        'status': 'accepted',
        'answer': answer,
        'answers/$receiverUid': answer,
      });
      AppLogger.callTrace(
        'WRITE_ANSWER_SUCCESS',
        input: {'path': '/calls/$callId'},
        output: {
          'status': 'accepted',
          'answerPath': '/calls/$callId/answer',
          'targetAnswerPath': '/calls/$callId/answers/$receiverUid',
        },
      );

      AppLogger.debug(
        "[CallService] Clearing incoming trigger at RTDB path: /userIncoming/$receiverUid/$callId",
      );
      // Clear the incoming trigger for the receiver
      await _rtdb.ref('userIncoming/$receiverUid/$callId').remove();

      AppLogger.debug(
        "[CallService] acceptCall() SUCCESS — [callId: $callId] updated answer SDP to RTDB path: /calls/$callId and cleared /userIncoming/$receiverUid/$callId (Status: Success)",
      );
    } catch (e) {
      AppLogger.error(
        "[CallService] acceptCall() ERROR for [callId: $callId]: $e (Status: Failure)",
      );
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // Add ICE candidate
  // ---------------------------------------------------------------------------
  Future<void> addIceCandidate(
    String callId,
    String uid,
    Map<String, dynamic> candidate,
  ) async {
    try {
      final path = 'candidates/$uid';
      AppLogger.debug(
        "[CallService] addIceCandidate() requested for [callId: $callId], uid: $uid. Path: /calls/$callId/$path",
      );
      AppLogger.callTrace(
        'ICE_WRITE_START',
        input: {'path': '/calls/$callId/$path', 'candidate': candidate},
      );
      await _rtdb.ref('calls/$callId/$path').push().set(candidate);
      AppLogger.debug(
        "[CallService] addIceCandidate() SUCCESS — [callId: $callId] stored candidate inside RTDB path: /calls/$callId/$path (Status: Success)",
      );
      AppLogger.callTrace(
        'ICE_WRITTEN',
        input: {'path': '/calls/$callId/$path'},
        output: candidate,
      );
    } catch (e) {
      AppLogger.error(
        "[CallService] addIceCandidate() ERROR for [callId: $callId]: $e (Status: Failure)",
      );
      AppLogger.callTrace(
        'ICE_FAILED',
        input: {
          'path': '/calls/$callId/candidates/$uid',
          'candidate': candidate,
        },
        error: e,
      );
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // Stream for ICE candidates (onChildAdded)
  // ---------------------------------------------------------------------------
  Stream<DatabaseEvent> getIceCandidates(String callId, String remoteUid) {
    final path = 'candidates/$remoteUid';
    AppLogger.debug(
      "[CallService] getIceCandidates() initialized for [callId: $callId], remoteUid: $remoteUid at RTDB path: /calls/$callId/$path",
    );
    return _rtdb.ref('calls/$callId/$path').onChildAdded.map((event) {
      AppLogger.debug(
        "[CallService] getIceCandidates() childAdded callback fired — [callId: $callId], path: /calls/$callId/$path, exists: ${event.snapshot.exists}, value: ${event.snapshot.value}",
      );
      return event;
    });
  }

  // ---------------------------------------------------------------------------
  // Update call status
  // ---------------------------------------------------------------------------
  Future<void> updateCallStatus(String callId, String status) async {
    AppLogger.debug(
      "[CallService] updateCallStatus() requested for [callId: $callId], status: $status at RTDB path: /calls/$callId",
    );
    try {
      await _rtdb.ref('calls/$callId').update({'status': status});
      AppLogger.debug(
        "[CallService] updateCallStatus() SUCCESS set '$status' at RTDB path: /calls/$callId",
      );
    } catch (e) {
      AppLogger.error(
        "[CallService] updateCallStatus() ERROR for [callId: $callId]: $e",
      );
    }
  }

  // ---------------------------------------------------------------------------
  // End call — clean up both /calls and /userIncoming
  // ---------------------------------------------------------------------------
  Future<void> endCall(String callId, String receiverId) async {
    AppLogger.debug(
      "[CallService] endCall() requested — [callId: $callId, receiverId: $receiverId] removing RTDB paths: /calls/$callId and /userIncoming/$receiverId/$callId",
    );
    try {
      await _rtdb.ref('calls/$callId').remove();
      await _rtdb.ref('userIncoming/$receiverId/$callId').remove();
      AppLogger.debug(
        "[CallService] endCall() SUCCESS — [callId: $callId, receiverId: $receiverId] removed RTDB paths: /calls/$callId and /userIncoming/$receiverId/$callId (Status: Success)",
      );
    } catch (e) {
      AppLogger.error(
        "[CallService] endCall() ERROR for [callId: $callId, receiverId: $receiverId]: $e (Status: Failure)",
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Reject call
  // ---------------------------------------------------------------------------
  Future<void> rejectCall(String callId, String receiverId) async {
    AppLogger.debug(
      "[CallService] rejectCall() requested — [callId: $callId, receiverId: $receiverId] setting status 'rejected' at RTDB path: /calls/$callId and removing /userIncoming/$receiverId/$callId",
    );
    try {
      await _rtdb.ref('calls/$callId').update({'status': 'rejected'});
      await _rtdb.ref('userIncoming/$receiverId/$callId').remove();
      AppLogger.debug(
        "[CallService] rejectCall() SUCCESS — [callId: $callId, receiverId: $receiverId] updated RTDB path: /calls/$callId to 'rejected' and removed /userIncoming/$receiverId/$callId (Status: Success)",
      );
    } catch (e) {
      AppLogger.error(
        "[CallService] rejectCall() ERROR for [callId: $callId, receiverId: $receiverId]: $e (Status: Failure)",
      );
    }
  }

  static Map<String, dynamic> _describeSessionPayload(
    Map<String, dynamic> payload,
  ) {
    final sdp = payload['sdp']?.toString() ?? '';
    return {
      'type': payload['type'],
      'sdpLength': sdp.length,
      'mids': RegExp(
        r'a=mid:([^\r\n]+)',
      ).allMatches(sdp).map((match) => match.group(1)).toList(),
      'setup': RegExp(r'a=setup:([^\r\n]+)').firstMatch(sdp)?.group(1),
    };
  }
}
