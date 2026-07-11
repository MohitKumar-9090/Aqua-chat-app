# Implementation Plan - Fixing Firestore PERMISSION_DENIED and Critical Features

This plan addresses several runtime issues in the AquaChat Flutter project, focusing on Firestore permissions, presence UI, message composer behavior, and missing media/call/connection functionality.

## User Review Required

> [!IMPORTANT]
> This plan assumes that the `seenBy` and `readBy` fields in Firestore are intended to be managed via `arrayUnion`. If the backend logic strictly enforces that these fields cannot be modified by participants (only by a backend trigger), then `markMessagesAsSeen` may require a different approach or is intentionally restricted.

## Proposed Changes

### [Firestore & Chat Service]

- Fix `PERMISSION_DENIED` in `markMessagesAsSeen` by ensuring the update payload only touches permitted fields.
- Improve error handling and logging for transparency.

#### [chat_service.dart](file:///D:/Aqua-chat.apk/aquachat_flutter/lib/services/chat_service.dart)

- Refactor `markMessagesAsSeen` to use a more precise update strategy.
- Add detailed debug logs for Firestore operations.

### [User Model & Presence UI]

- Ensure `AppUser` correctly maps `isOnline` and `lastSeen` from Firestore.
- Fix the chat detail header to reactively update when presence data changes.

#### [user_model.dart](file:///D:/Aqua-chat.apk/aquachat_flutter/lib/models/user_model.dart)

- Add debug logs to `fromMap` to verify presence field types and values.

#### [chat_detail_screen.dart](file:///D:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart)

- Clear `_messageController` *after* a successful message send.
- Ensure `StreamBuilder` for user profile is efficient and correctly keyed.

### [Media & Calls]

- Connect media buttons to their respective handlers.
- Ensure `CallService` and `CloudinaryService` are correctly invoked with proper logging.

#### [call_screen.dart](file:///D:/Aqua-chat.apk/aquachat_flutter/lib/screens/call/call_screen.dart)

- Ensure call signaling logic is correctly started on initialization.

### [Connections]

- Fix the "Send Connection" button logic in `PeopleScreen`.
- Implement "Disconnect" UI for already connected users.

#### [people_screen.dart](file:///D:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/people_screen.dart)

- Update `_buildPeopleCard` to show "Disconnect" if user is already a friend.
- Ensure `friendIds` is correctly utilized for UI state.

---

## Verification Plan

### Automated Tests
- Run `flutter analyze` to ensure no regressions.
- `flutter test` (if applicable) for unit logic.

### Manual Verification
1. **Firestore Permissions**: Open a chat, send a message from another user, and verify that the "seen" status updates without `PERMISSION_DENIED` in logs.
2. **Presence**: Background/Foreground the app on one device and check the chat header on another.
3. **Message Composer**: Send a text message and verify the text field clears.
4. **Media**: Upload an image and verify it appears in the chat.
5. **Calls**: Press the call button and verify the `calls` collection document is created.
6. **Connections**: Send a request and verify it appears in the `connectionRequests` collection.
