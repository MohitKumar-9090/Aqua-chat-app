# Chat List Module Audit

This audit examines the root causes of invalid, blank, or garbage chat rows appearing in the Chats screen, and defines the proposed fix.

---

## 1. Root Cause

- **No Validation on Chat Data:** The `chats_screen.dart` and `chat_service.dart` streams load and render all Firestore documents in the `/chats` collection that contain the user's UID in `participantIds`, regardless of whether the document has valid fields.
- **Corrupted/Empty Documents:** Documents with missing participants, missing `lastMessage` (empty conversations), or missing title/icon metadata are processed and sent to the UI, leading to blank rows, "?" avatars, and layout errors.
- **Null Safety/Parsing Crashes:** If a document fails to parse in `ChatModel.fromMap`, it can crash the stream mapping or render default fallback values (like empty title or null fields) resulting in dummy list items.
- **Duplicate Entries:** Inconsistent deduplication logic when merging or parsing direct and group chats.

---

## 2. Affected Files

- `lib/services/chat_service.dart` (where chats are queried and parsed)
- `lib/screens/home/chats_screen.dart` (where the ListView is built and rendered)
- `lib/models/chat_model.dart` (where Firestore maps are parsed into models)

---

## 3. Invalid Query & Parsing Logic

- **Direct Mapping without Validation:**
  ```dart
  final chats = snapshot.docs
      .map((doc) => ChatModel.fromMap(doc.data(), doc.id))
      .toList();
  ```
  If `doc.data()` is empty or missing required fields, it is still added to the list and passed to the ListView.
- **Missing Checks in ListView Builder:** The `ListView.builder` inside `chats_screen.dart` renders the items directly without checking if the parsed `ChatModel` is valid or contains the required non-null fields (like `lastMessage`, `participantIds` length, and `title`).

---

## 4. Proposed Fix

1. **Implement Safe Parsing in `ChatModel` / `ChatService`:**
   - Wrap `ChatModel.fromMap` parsing inside a `try-catch` block.
   - If parsing fails, log the document ID and data, and return `null` instead of crashing.
2. **Implement Validation Filter in `ChatService.getChats`:**
   - Verify that:
     - `chatId` is non-empty.
     - `type` is valid (`direct`, `group`, or `announcement`).
     - `participantIds` is non-empty.
     - `lastMessage` is present (not null or empty).
     - For direct chats, `participantIds` must contain at least 2 entries.
   - Filter out invalid/corrupted models before returning the stream.
3. **Filter and Deduplicate in `chats_screen.dart`:**
   - Double check validation checks inside the UI stream builder.
   - Gracefully skip any null or invalid entries.
