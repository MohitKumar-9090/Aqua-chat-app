# AquaChat Call Flow Audit

Date: 2026-06-01

## Result

The first broken transition was proven before editing code:

1. Flutter called `CallService.makeCall()`.
2. The old implementation wrote `/calls/{callerUid}` with:

```dart
{
  'callerId': callerId,
  'receiverId': targetUid,
  'callerName': callerName,
  'type': isVideo ? 'video' : 'audio',
  'status': 'ringing',
  'offer': offer,
  'createdAt': ServerValue.timestamp,
}
```

3. The deployed RTDB rule for creating `/calls/$callId` is:

```text
!data.exists() && newData.child('from').val() === auth.uid
```

4. The old payload did not contain `from`.
5. Therefore the first `/calls/{callerUid}` write was denied. Because it was awaited, execution never reached the `/userIncoming` write. This explains why the receiver listener did not fire and no incoming screen opened.

Two additional issues were proven from deployed data and source:

- Live `/userIncoming/{uid}` nodes contain multiple stale nested `call_...` entries. The old cleanup selected only `keys.first` and subscribed before cleanup completed.
- The outgoing `/calls/{callId}` `onValue` listener also fires when ICE children are added. The old code could apply the same answer SDP repeatedly after acceptance.

## Deployed RTDB Evidence

Authenticated read-only Firebase CLI queries returned:

```json
{ "calls": true, "presence": true, "typing": true, "userIncoming": true }
```

There is no RTDB `/status` node and no RTDB `/statuses` node:

```json
null
```

One deployed incoming trigger has this shape:

```json
{
  "callType": true,
  "createdAt": true,
  "from": true,
  "offer": true
}
```

One deployed call record has these top-level fields:

```json
{
  "answers": true,
  "callType": true,
  "candidates": true,
  "createdAt": true,
  "from": true,
  "offers": true,
  "participants": true,
  "status": true,
  "to": true
}
```

Its candidate buckets are keyed by participant UID:

```json
{
  "<callerUid>": true,
  "<receiverUid>": true
}
```

## Phase 1: Call Flow

| Step | Current function and line | Data written or read | Status |
| --- | --- | --- | --- |
| User taps voice/video call | `ChatDetailScreen` lines 410-427, `UserInfoScreen` lines 403-419 | Opens `CallScreen` | Wired |
| Generate call ID | `CallService.generateCallId()` at `lib/services/call_service.dart:15` | `call_{callerUid}_{receiverUid}_{timestamp}` | Fixed |
| Create WebRTC offer | `_makeOutgoingCall()` at `lib/screens/call/call_screen.dart:403` | Reads local media tracks, creates SDP offer | Wired |
| Create RTDB call record | `CallService.makeCall()` at `lib/services/call_service.dart:108` | Writes `/calls/{callId}` with `from`, `to`, `participants`, `callType`, `status`, `offer`, `offers`, and compatibility fields | Fixed |
| Write incoming trigger | `CallService.makeCall()` at `lib/services/call_service.dart:126` | Writes `/userIncoming/{receiverUid}/{callId}` with `from`, `callType`, `offer`, `createdAt`, and compatibility fields | Fixed |
| Set caller local description | `_makeOutgoingCall()` at `lib/screens/call/call_screen.dart:424` | Sets SDP locally after call record exists, preventing early ICE overwrite | Fixed |
| Receiver listener fires | `_listenForCalls()` at `lib/screens/main_navigation.dart:160` | Reads `/userIncoming/{receiverUid}` | Registered |
| Receiver loads call record | `_listenForCalls()` at `lib/screens/main_navigation.dart:214` | Reads `/calls/{callId}` | Fixed |
| Incoming screen opens | `_listenForCalls()` at `lib/screens/main_navigation.dart:269` | Passes caller profile, offer, and generated `callId` to `CallScreen` | Fixed |
| Incoming ringtone starts | `_handleIncomingCall()` at `lib/screens/call/call_screen.dart:531` | Plays incoming ringtone | Wired |
| Receiver sets remote offer | `_acceptIncomingCall()` at `lib/screens/call/call_screen.dart:618` | Reads trigger offer and calls `setRemoteDescription()` | Wired |
| Receiver creates answer | `_acceptIncomingCall()` at `lib/screens/call/call_screen.dart:629` | Calls `createAnswer()` and `setLocalDescription()` | Wired |
| Store answer | `CallService.acceptCall()` at `lib/services/call_service.dart:161` | Writes `/calls/{callId}/answer` and `/calls/{callId}/answers/{receiverUid}` | Fixed |
| Caller receives answer | Outgoing listener at `lib/screens/call/call_screen.dart:449` | Reads `answer` or `answers/{receiverUid}` | Fixed |
| Caller sets remote answer | Outgoing listener at `lib/screens/call/call_screen.dart:497` | Calls `setRemoteDescription()` once | Fixed |
| ICE write | `onIceCandidate` at `lib/screens/call/call_screen.dart:303` | Writes `/calls/{callId}/candidates/{currentUid}/{candidateId}` | Fixed |
| ICE read | `_listenForIceCandidates()` at `lib/screens/call/call_screen.dart:700` | Reads `/calls/{callId}/candidates/{remoteUid}` | Fixed |
| Connected state | `onConnectionState` at `lib/screens/call/call_screen.dart:316` | Changes UI to `Connected` only after WebRTC reports connected | Fixed logging |

## Phase 2: Database Paths

| Path | Writer | Reader | Payload |
| --- | --- | --- | --- |
| `/calls/{callId}` | `CallService.makeCall()`, `acceptCall()`, `endCall()`, `rejectCall()` | `getCallData()`, `listenForCallUpdates()` | Signaling metadata, offers, answers, candidates, status |
| `/userIncoming/{uid}/{callId}` | `CallService.makeCall()`, `acceptCall()`, `endCall()`, `rejectCall()` | `MainNavigation`, via `listenForIncomingCalls()` and stale cleanup | Incoming trigger |
| `/presence/{uid}` | `PresenceService.configurePresence()`, `setOnline()`, `setOffline()` | `PresenceService.getPresenceStream()`, `FirestoreService` | `isOnline`, `online`, `lastSeen`, `lastActive`, nested `presence` |
| `/typing/{chatId}/{uid}` | `TypingService.setTyping()`, `clearTyping()` | `TypingService.getTypingStream()` | `isTyping`, `timestamp` |
| `/status` | None | None | Not used |
| Firestore `/statuses` | `StatusService` | `StatusService` | Status posts are Firestore documents, not RTDB records |

## Phase 3: Payload Mismatches

### Call Record

Old Flutter actual:

```json
{
  "callerId": "...",
  "receiverId": "...",
  "callerName": "...",
  "type": "audio|video",
  "status": "ringing",
  "offer": { "sdp": "...", "type": "offer" },
  "createdAt": "server timestamp"
}
```

Required by deployed rules and observed production schema:

```json
{
  "from": "...",
  "to": ["..."],
  "participants": { "<callerUid>": true, "<receiverUid>": true },
  "callType": "voice|video",
  "status": "ringing",
  "offer": { "sdp": "...", "type": "offer" },
  "offers": { "<receiverUid>": { "sdp": "...", "type": "offer" } },
  "createdAt": "server timestamp"
}
```

### Incoming Trigger

Old Flutter actual path and payload:

```text
/userIncoming/{receiverUid}/{callerUid}
{ callerName, type, offer, timestamp }
```

Observed production path and payload:

```text
/userIncoming/{receiverUid}/{callId}
{ from, callType, offer, createdAt }
```

### ICE

Old Flutter:

```text
/calls/{callerUid}/callerCandidates/{candidateId}
/calls/{callerUid}/receiverCandidates/{candidateId}
```

Observed production:

```text
/calls/{callId}/candidates/{participantUid}/{candidateId}
```

## Phase 4: Listener Audit

| Owner | Registration | Unsubscribe | Callback evidence |
| --- | --- | --- | --- |
| `MainNavigation` incoming trigger | `lib/screens/main_navigation.dart:160` | `lib/screens/main_navigation.dart:338` | Source logs callback payload at lines 164-170. Live execution needs an attached receiver device. |
| `CallService.listenForIncomingCalls()` | `lib/services/call_service.dart:22` | Returned stream is owned by `MainNavigation` | Source wraps RTDB `onValue`. |
| Incoming call updates | `lib/screens/call/call_screen.dart:541` | `lib/screens/call/call_screen.dart:173` | Source listens to `/calls/{callId}` status changes. |
| Outgoing answer updates | `lib/screens/call/call_screen.dart:449` | `lib/screens/call/call_screen.dart:173` | Source reads answer and applies remote SDP once. |
| ICE candidates | `lib/screens/call/call_screen.dart:700` | `lib/screens/call/call_screen.dart:174` | Source wraps RTDB `onChildAdded`. |

There is no `IncomingCallScreen` class and no `WebRTCService` class in this repository. Incoming UI and WebRTC orchestration are both implemented in `CallScreen`.

## Phase 5: WebRTC Audit

| Operation | Line | Runtime proof available here? |
| --- | --- | --- |
| `createOffer()` | `lib/screens/call/call_screen.dart:403` | Source and APK build only |
| Receiver `setRemoteDescription(offer)` | `lib/screens/call/call_screen.dart:618` | Source and APK build only |
| `createAnswer()` | `lib/screens/call/call_screen.dart:629` | Source and APK build only |
| Caller `setRemoteDescription(answer)` | `lib/screens/call/call_screen.dart:497` | Source and APK build only |
| ICE generated and written | `lib/screens/call/call_screen.dart:303` | Source and APK build only |
| ICE received | `lib/screens/call/call_screen.dart:700` | Source and APK build only |
| Peer connected | `lib/screens/call/call_screen.dart:316` | Requires two running clients |

## Before and After

Before, the create payload could not satisfy deployed rules:

```dart
await _rtdb.ref('calls/$callerId').set({
  'callerId': callerId,
  'receiverId': targetUid,
  // no from
});
```

After:

```dart
await _rtdb.ref('calls/$callId').set({
  'from': callerId,
  'to': [targetUid],
  'participants': {callerId: true, targetUid: true},
  // signaling fields
});
```

Before, stale cleanup examined one nested key and subscribed concurrently. After, it iterates every nested trigger and awaits cleanup before subscribing.

## Verification

Completed:

```text
Authenticated Firebase CLI:
  RTDB instance ACTIVE
  deployed rules fetched
  live root paths fetched
  representative call, trigger, candidate, presence, and typing shapes fetched

dart format:
  Formatted 3 files (3 changed)

flutter build apk --debug --no-pub:
  Running Gradle task 'assembleDebug'... 155.9s
  Built build\app\outputs\flutter-apk\app-debug.apk

APK:
  size: 225116660 bytes
  SHA-256: E96A2CDB57DEB35E5537BD68616B2330BD68374FDF3DB6F406267BC92AC3E73F
```

Not available in this workspace:

```text
adb devices -l:
  List of devices attached
  <none>

Flutter devices:
  Windows, Chrome, Edge
  No Android device or emulator
```

Because there are no two running authenticated clients, this environment cannot truthfully provide final runtime logs proving ringtone playback, receiver callback execution, answer delivery, ICE receipt, or WebRTC connected state. The code-level failure is proven and fixed; live two-client verification remains device-only.
