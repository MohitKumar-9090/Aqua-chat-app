# Groups & Communities Module Audit

This audit outlines the issues and root causes in the existing Groups & Communities module and defines the technical design and plan to fix them.

---

## 1. Root Causes

- **Missing Community Architecture:** The community feature has no model, no service, and no Firestore collection. The `communities_screen.dart` is entirely static with hardcoded details.
- **Incomplete Group Lifecycle:** There is no logic for users to join or leave a group, promote/demote admins, or handle member additions/removals outside of the initial group creation bottom sheet.
- **Lack of Member Sync & Security:** Firestore updates are performed directly from the UI files using hardcoded collection names rather than dedicated services, risking race conditions and data corruption.
- **Inconsistent Theme Integration:** Dialogs, lists, and cards use hardcoded white/black backgrounds, making elements invisible, text unreadable, or backgrounds mismatched in Dark Mode.

---

## 2. Files Affected

- `lib/models/chat_model.dart`
- `lib/services/chat_service.dart`
- `lib/screens/home/chats_screen.dart`
- `lib/screens/home/chat_detail_screen.dart`
- `lib/screens/home/communities_screen.dart`
- `lib/screens/home/group_info_screen.dart`
- `lib/widgets/dialogs/new_group_dialog.dart`
- `lib/screens/settings/settings_screen.dart`
- `lib/screens/settings/theme_screen.dart`
- `lib/utils/theme.dart`
- `lib/main.dart`
- `lib/screens/main_navigation.dart`

---

## 3. Database Issues

- **No `/communities` collection:** Communities are not stored in Firestore, meaning users cannot create or join them dynamically.
- **Rules mismatch:** There are no rules in `firestore.rules` for a `/communities` collection.
- **Lack of Announcements mapping:** Announcements are represented as static mock groups instead of a dynamic `type == 'announcement'` chat document in Firestore.

---

## 4. UI Issues

- **Static Views:** The Community page has static cards and dummy list items which map to a nonexistent placeholder group chat.
- **Color Contrast Failures:**
  - Hardcoded `Colors.white` and `Colors.black` used on text, cards, and dialogue headers.
  - Dialogs and bottom sheets in `new_group_dialog.dart` and `group_info_screen.dart` have hardcoded white backgrounds or light mode gradients.
  - Input field text or hint colors become unreadable on dark backgrounds.
  - Navigation bar and status bar colors do not update dynamically.

---

## 5. Logic & Performance Issues

- **Redundant Listeners:** Opening multiple streams to listen for presence or chat info without caching or recycling results in duplicate reads.
- **Race Conditions:** Simultaneous updates to the participants array on group join/leave can overwrite member listings.
- **Null Safety Errors:** Missing null-safe checks on network images, missing participant profiles, and list index out of bounds.

---

## 6. Proposed Fixes

### Database Design & Integration:
1. **Create `/communities` collection:**
   - Document Fields: `id`, `name`, `description`, `iconUrl`, `creatorId`, `admins` (array), `memberIds` (array), `groupIds` (array), `announcementChatId` (string), `createdAt` (timestamp).
2. **Update `firestore.rules`:** Add rules allowing signed-in users to read/write to the `/communities` collection securely.

### Groups & Communities Logic:
1. **Implement Community CRUD & Actions:**
   - Create a `CommunityModel` to map communities.
   - Implement `createCommunity()`, `joinCommunity()`, `leaveCommunity()`, and `linkGroupToCommunity()` inside `ChatService`.
   - On community creation, automatically generate a corresponding announcements group chat in `/chats` (where only admins can send messages).
2. **Implement Group Lifecycle Actions:**
   - Add `joinGroupChat(String chatId, String uid)` and `leaveGroupChat(String chatId, String uid)` to `ChatService`.
   - Clean up group references on leave. Ensure creator transfer or group deletion if the last admin leaves.

### Dark Theme Corrections:
1. **System-wide Theme Refactoring:**
   - Clean up `lib/utils/theme.dart` and remove hardcoded background colors from dialogs, cards, text fields, and bottom sheets.
   - Bind all card and background widgets to `Theme.of(context).cardColor` or `Theme.of(context).colorScheme.surface`.
   - Update navigation bars, status bars, and text colors dynamically.
   - Set up automatic brightness status overlays.
