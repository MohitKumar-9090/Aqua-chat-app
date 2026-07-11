# Connection Permission Audit

This document audits all current locations where AquaChat checks connection state or displays the `Connect first to continue.` warning.

## Files With Connection Checks

### `lib/screens/home/chat_detail_screen.dart`

- `_canSendToPeer()` checks block state, then calls `ConnectionService.isConnected()` for direct chats. It shows `Connect first to continue.` only when an outbound chat action asks to send. Correct location.
- `_sendMessage()` calls `_canSendToPeer()` before creating or sending an optimistic message. Correct location for text sends.
- `_retryMessage()` calls `_canSendToPeer()` before retrying a failed outbound message. Correct location.
- `_pickImage()`, `_pickVideo()`, and `_pickFile()` call `_canSendToPeer()` before opening image/video/file pickers. Correct location for media/file actions.
- `_uploadAndSend()` calls `_canSendToPeer()` before uploading and sending media. Correct service-side UI guard for camera, selected media, files, and recorded voice notes.
- `_toggleRecording()` calls `_canSendToPeer()` only when starting a new voice recording, before requesting microphone access. Correct location for voice notes.
- `_forwardMessagesTo()` checks `ConnectionService.isConnected()` after the user taps a forward target and before creating/sending forwarded messages. Correct location.
- Previously, `_buildDisconnectedInputFeedback()` was used in `build()` when `currentUser == null`, displaying `Connect first to continue.` during chat rendering. Incorrect location; removed so opening/reading a chat stays read-only and warning-free.

### `lib/screens/home/user_info_screen.dart`

- Voice and video call buttons are rendered when the peer is not blocked.
- Their `onPressed` handlers call `CallManager.instance.startCall()`. Correct location because the connection check happens inside the call action path, not during profile/chat rendering.

### `lib/services/call_manager.dart`

- `startCall()` checks `ConnectionService.isConnected()` for outgoing calls and shows `Connect first to continue.` before navigating to the call screen. Correct location for voice/video call actions.
- Incoming calls bypass this outgoing action guard. Correct.

### `lib/services/call_service.dart`

- `makeCall()` checks `ConnectionService.isConnected()` before WebRTC signaling and throws `Connect first to continue.` if disconnected. Correct service-level safeguard.

### `lib/services/chat_service.dart`

- `sendMessage()` checks `ConnectionService.isConnected()` for direct chats before writing messages to Firestore and throws `Connect first to continue.` if disconnected. Correct service-level safeguard.
- `getMessages()` does not perform connection checks. Correct read-only behavior.

### `lib/services/connection_service.dart`

- Defines `isConnected()`, `watchConnection()`, and `canUseChatAction()`.
- No UI warning is shown here. Correct service boundary.

### `lib/main.dart`

- Registers `ConnectionService` with Provider. No permission warning behavior.

## Incorrect Locations

1. `lib/screens/home/chat_detail_screen.dart`: `build()` rendered `_buildDisconnectedInputFeedback()` when `currentUser == null`, showing `Connect first to continue.` during chat opening/read-only rendering. Removed.

## Correct Locations

Connection checks should remain only inside outbound action handlers:

- `_sendMessage()`
- `_retryMessage()`
- `_pickImage()`
- `_pickVideo()`
- `_pickFile()`
- `_uploadAndSend()`
- `_toggleRecording()` when starting a recording
- `_forwardMessagesTo()`
- `CallManager.startCall()`
- `CallService.makeCall()`
- `ChatService.sendMessage()`

## Files Modified

- `CONNECTION_PERMISSION_AUDIT.md`
- `lib/screens/home/chat_detail_screen.dart`
