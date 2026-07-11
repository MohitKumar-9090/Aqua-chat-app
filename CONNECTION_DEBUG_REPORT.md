# Connection Debug Report

## 1. Complete Execution Flow

When a user triggers an action (e.g., sending a text message, media, or starting a voice/video call):

1. **User Action Ingress**: 
   - **Text Send**: User presses the send icon button in [chat_detail_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart#L363), triggering `_sendMessage()`.
   - **Call Ingest**: User presses call icon in [user_info_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/user_info_screen.dart#L490), calling `CallManager.instance.startCall()`.
2. **Action Validation Call**:
   - `_sendMessage()`, `_retryMessage()`, `_pickImage()`, etc., invoke the local helper `_canSendToPeer()` in `chat_detail_screen.dart`.
3. **Connection Check Delegation**:
   - `_canSendToPeer()` checks block lists, and then (if not a group chat) calls `ConnectionService.isConnected(currentUid, peerUid)` at [chat_detail_screen.dart:L216](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart#L216).
4. **Firestore Document Fetch**:
   - `ConnectionService.isConnected()` reads the document `connections/{connectionId}` where the ID is generated alphabetically using `connectionIdFor(uidA, uidB)`.
   - If the document does not exist, it falls back to fetching both user documents from `users/{uidA}` and `users/{uidB}`.
5. **Fallback Checks**:
   - It parses connection lists from the fetched user data and checks if `aContainsB && bContainsA`.
6. **Rejection & UI Warning**:
   - If `isConnected()` returns `false`, `_canSendToPeer()` triggers a `SnackBar` displaying `"Connect first to continue."` and returns `false`, blocking the action.

---

## 2. Firestore Queries & Collection Paths

- **Primary Path**: `connections/{connectionId}`
  - Document ID format: `alphabeticallySortedUidA_alphabeticallySortedUidB`
  - E.g., `uid1_uid2`
- **Fallback Paths**:
  - `users/{uidA}`
  - `users/{uidB}`
- **Connection Request Path**:
  - `connectionRequests` (queried inside `isConnected()` only for debug/request ID logging using `.where('senderId', whereIn: [uidA, uidB])`).

---

## 3. Actual Document Structures & Status Values

### Connections Collection
- **Path**: `connections/{connectionId}`
- **Field Name**: `status`
- **Expected Connected Value**: `'connected'`
- **Actual Status Mismatch**:
  - In `acceptConnectionRequest()`, the status of the connection document is set to `'connected'`.
  - In `connectionRequests`, the status of the request document is set to `'accepted'`.
  - In `ConnectionService.isConnected()`, it checks `connectionStatus == 'connected'`.
  - There is no status mismatch in values between the code and database schema (both use `'connected'` for active connections).

---

## 4. Failing Conditions (Why it returns false)

### Condition 1: Missing Connection Document
If two users were connected before the `connections` collection was introduced (or if the batch write to create it failed), the document `connections/{connectionId}` does **not** exist in Firestore. The code falls back to checking the user documents.

### Condition 2: Mismatched/One-Way Fallback lists (The Final False)
In the fallback path:
```dart
      final aContainsB = firstConnections.contains(uidB);
      final bContainsA = secondConnections.contains(uidA);
      
      isConnectedResult = aContainsB && bContainsA;
```
If one-way connection list updates succeeded, but the other side did not (due to security rule blocks or sync lags), `aContainsB && bContainsA` evaluates to `false`.

### Condition 3: Security Rule Rejection during Connection Acceptance (Root Cause)
The database write in `acceptConnectionRequest` is **entirely rejected** by Firestore.
- **The Rule**: `canChangeConnectionList(userId)` calls `onlyConnectionsChanged()`, which requires that ONLY the `'connections'` key is updated on another user's document.
- **The Code**: `FirestoreService.acceptConnectionRequest` updates BOTH `'connections'` AND `'friendIds'` on the sender's document (`request.senderId`).
- **The Result**: The write to `users/senderId` fails with `PERMISSION_DENIED`. Because it is executed inside a Firestore `WriteBatch`, the entire batch transaction fails, preventing the connection document from ever being created or user fields from updating.

---

## 5. Mismatched Status / Code Values

- **`users` Collection**: Stores connection arrays in `'connections'` or `'friendIds'`.
- **Mismatch**: There is no mismatch of status string literals between the code and Firestore collections. However, the update of `'friendIds'` on foreign documents violates the security constraints, causing database operations to silently fail.

---

## 6. Project-Wide Search Results

Below is the complete list of occurrences of the requested terms with their files and line numbers in the `lib/` directory:

### Term 1: `_canSendToPeer`
- [lib/screens/home/chat_detail_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart): Lines 180, 192, 211, 222, 236, 243, 363, 480, 531, 541, 551, 569, 626, 2474, 2487

### Term 2: `isConnected`
- [lib/screens/home/chat_detail_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart): Lines 216, 226, 1383
- [lib/services/call_manager.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/call_manager.dart): Line 154
- [lib/services/call_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/call_service.dart): Line 90
- [lib/services/chat_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/chat_service.dart): Line 193
- [lib/services/connection_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/connection_service.dart): Lines 16, 19, 29, 59, 74, 75, 76, 105, 110, 112, 117, 168

### Term 3: `ConnectionService`
- [lib/main.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/main.dart): Line 60
- [lib/screens/home/chat_detail_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart): Lines 186, 1379
- [lib/services/call_manager.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/call_manager.dart): Line 154
- [lib/services/call_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/call_service.dart): Line 89
- [lib/services/chat_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/chat_service.dart): Line 10
- [lib/services/connection_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/connection_service.dart): Lines 5, 8, 19, 29, 80, 115, 135, 171
- [lib/services/firestore_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/firestore_service.dart): Lines 525, 708

### Term 4: `"Connect first to continue."`
- [lib/screens/home/chat_detail_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart): Lines 232, 1390
- [lib/services/call_manager.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/call_manager.dart): Line 165
- [lib/services/call_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/call_service.dart): Line 95
- [lib/services/chat_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/chat_service.dart): Line 198

### Term 5: `ConnectionRequest`
- [lib/models/connection_request_model.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/models/connection_request_model.dart): Lines 3, 10, 18, 19
- [lib/screens/home/chats_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chats_screen.dart): Line 86
- [lib/screens/home/people_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/people_screen.dart): Lines 59, 234, 239, 258
- [lib/services/firestore_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/firestore_service.dart): Lines 347, 349, 360, 374, 379, 381, 420, 501, 503, 542, 726, 728, 734, 736
- [lib/widgets/dialogs/connection_requests_dialog.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/widgets/dialogs/connection_requests_dialog.dart): Lines 10, 11, 47, 48, 96, 104

### Term 6: `connections`
- [lib/models/user_model.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/models/user_model.dart): Lines 74, 76, 145
- [lib/screens/home/chat_detail_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart): Line 1346
- [lib/screens/home/group_info_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/group_info_screen.dart): Lines 209, 225, 227, 239
- [lib/screens/home/people_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/people_screen.dart): Lines 83, 94, 105
- [lib/screens/settings/status_privacy_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/settings/status_privacy_screen.dart): Line 170
- [lib/services/connection_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/connection_service.dart): Lines 26, 63, 81, 87, 96, 99, 108, 109, 115, 129, 130, 132, 180, 192, 196, 207, 216, 220
- [lib/services/firestore_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/firestore_service.dart): Lines 440, 441, 442, 513, 515, 519, 524, 561, 579, 684, 698, 702, 707
- [lib/utils/schema_verifier.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/utils/schema_verifier.dart): Line 43
- [lib/widgets/dialogs/new_group_dialog.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/widgets/dialogs/new_group_dialog.dart): Lines 317, 325, 358

### Term 7: `connectionRequests`
- [lib/services/connection_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/connection_service.dart): Line 38
- [lib/services/firestore_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/firestore_service.dart): Lines 349, 352, 357, 372, 386, 411, 470, 480, 509, 731
- [lib/utils/schema_verifier.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/utils/schema_verifier.dart): Line 13

### Term 8: `status ==`
- [lib/screens/home/people_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/people_screen.dart): Lines 204, 219, 224
- [lib/services/firestore_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/firestore_service.dart): Line 363

### Term 9: `status !=`
- None

### Term 10: `participants`
- [lib/models/chat_model.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/models/chat_model.dart): Lines 9, 30, 63, 86
- [lib/screens/home/group_info_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/group_info_screen.dart): Lines 138, 141, 148, 149, 155, 156, 158, 164, 165
- [lib/services/call_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/call_service.dart): Line 119
- [lib/services/chat_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/chat_service.dart): Lines 182, 469, 512, 762, 763, 764, 766, 767, 786, 788, 791, 795, 796, 799, 800, 832, 890, 891, 892, 894, 895, 947, 955
- [lib/services/connection_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/connection_service.dart): Lines 72, 153, 184, 208
- [lib/services/firestore_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/firestore_service.dart): Lines 530, 710
- [lib/utils/schema_verifier.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/utils/schema_verifier.dart): Line 32

### Term 11: `accepted`
- [lib/models/connection_request_model.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/models/connection_request_model.dart): Line 7
- [lib/screens/call/call_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/call/call_screen.dart): Lines 313, 1182, 1294, 1299, 1483
- [lib/screens/home/people_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/people_screen.dart): Line 242
- [lib/services/firestore_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/firestore_service.dart): Line 510

### Term 12: `connected`
- [lib/models/user_model.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/models/user_model.dart): Line 79
- [lib/screens/auth/login_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/auth/login_screen.dart): Line 151
- [lib/screens/auth/signup_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/auth/signup_screen.dart): Line 107
- [lib/screens/call/call_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/call/call_screen.dart): Lines 90, 239, 770, 772, 814, 816, 1211, 1382
- [lib/screens/home/chat_detail_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart): Lines 216, 226, 229, 237, 1383, 1387
- [lib/screens/home/people_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/people_screen.dart): Lines 110, 148, 204
- [lib/screens/settings/status_privacy_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/settings/status_privacy_screen.dart): Lines 122, 134, 146
- [lib/services/call_manager.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/call_manager.dart): Lines 153, 158, 160
- [lib/services/call_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/call_service.dart): Lines 90, 91, 93
- [lib/services/chat_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/chat_service.dart): Lines 193, 197
- [lib/services/connection_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/connection_service.dart): Lines 74, 186
- [lib/services/firestore_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/firestore_service.dart): Lines 443, 532

### Term 13: `pending`
- [lib/models/connection_request_model.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/models/connection_request_model.dart): Lines 7, 23
- [lib/screens/call/call_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/call/call_screen.dart): Lines 75, 1030, 1034, 1035, 1042, 1053, 1058
- [lib/screens/home/chat_detail_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart): Lines 67, 68, 409, 410, 439, 442, 455, 485, 504, 507, 522, 1546, 1553, 1674, 1681, 1682, 1947
- [lib/screens/home/people_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/people_screen.dart): Lines 219, 224
- [lib/screens/main_navigation.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/main_navigation.dart): Lines 212, 214, 222
- [lib/screens/settings/status_privacy_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/settings/status_privacy_screen.dart): Line 122
- [lib/services/call_manager.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/call_manager.dart): Lines 70, 71, 128, 172, 182, 282, 324
- [lib/services/firestore_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/firestore_service.dart): Lines 362, 363, 366, 368, 384, 389, 393, 416, 448, 452

### Term 14: `active`
- [lib/screens/call/call_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/call/call_screen.dart): Lines 352, 368, 432, 440, 455, 461, 894, 1183, 1543, 1590, 1641
- [lib/screens/home/chat_detail_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/chat_detail_screen.dart): Lines 78, 87, 135, 156, 211, 282, 291, 299, 311, 312, 329, 330, 336, 337, 338, 339, 344, 372, 870, 887, 895
- [lib/screens/home/group_info_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/group_info_screen.dart): Lines 845, 860, 875
- [lib/screens/home/user_info_screen.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/home/user_info_screen.dart): Lines 41, 64, 101, 103, 122, 124, 220, 375, 708, 810, 912, 1034, 1120
- [lib/screens/main_navigation.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/screens/main_navigation.dart): Lines 117
