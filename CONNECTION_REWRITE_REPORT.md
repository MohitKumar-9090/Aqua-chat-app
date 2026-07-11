# Connection Rewrite Report

This report documents the architectural clean-up, consolidation, and rebuild of the AquaChat connection validation layer to fully align with Firestore security rules and eliminate regressions.

---

## 1. Old Architecture vs. New Architecture

### Old Architecture
- **Inconsistent Validation**: The system checked connection status in multiple places using a mixture of two-way checks (`aContainsB && bContainsA`) in fallback methods and one-way checks in real-time UI streams.
- **Rules Block Violation**: In `FirestoreService.acceptConnectionRequest` and `removeConnection`, the transaction modified BOTH `'connections'` AND `'friendIds'` on the other user's document. The database rejected these writes because the deployed Firestore rules require that ONLY `'connections'` is changed on peers.
- **Redundancy**: Duplicate implementations of `removeConnection` and multiple unused/dead methods (`watchConnection`, `canUseChatAction`, `createConnection`) existed in `ConnectionService`.

### New Clean Architecture
- **Single Source of Truth**: The `connections/{connectionId}` document in Firestore serves as the primary authority.
- **Unified Validation Method**: `ConnectionService.isConnected(uidA, uidB)` is the single validation method used across all actions (messaging, voice calling, video calling, media, and voice notes).
- **Graceful Fallback**: If the primary connection document doesn't exist, the method checks the `users` collection. To prevent locks from rules blocks or sync lag, a union check (`aContainsB || bContainsA`) is performed.
- **Strict Rules Compliance**: All writes to a peer's user document update **ONLY** the `'connections'` field, avoiding any `PERMISSION_DENIED` batch commit failures.

---

## 2. Files Removed & Modified

### Files Removed
- None (consolidated code inside service files to prevent import breaks or structure issues).

### Files Modified
1. **[connection_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/connection_service.dart)**:
   - Cleaned up obsolete/dead code (`watchConnection`, `canUseChatAction`, `createConnection`).
   - Re-implemented `isConnected()` to use a clear primary connections doc check and a union fallback check.
   - Re-implemented `removeConnection()` with conforming security-compliant writes.
2. **[firestore_service.dart](file:///d:/Aqua-chat.apk/aquachat_flutter/lib/services/firestore_service.dart)**:
   - Updated `acceptConnectionRequest()` to update only the `'connections'` field on the sender's user document.
   - Delegated `removeConnection()` directly to `ConnectionService` to enforce the clean single implementation.

---

## 3. Why Each Change Was Necessary

- **Removing `friendIds` from Peer updates**: Necessary because the security rule `onlyConnectionsChanged()` blocks any write to another user's document that modifies fields other than `'connections'`. This caused connection acceptance and deletion to fail silently.
- **Changing Fallback to Union Check**: Mismatched user documents could occur if a write was partially blocked or delayed. A union check (`||`) ensures that as long as one side has recorded the connection, communication is allowed, avoiding false blocks.
- **Consolidating `removeConnection` and removing dead validation methods**: Essential for code clarity, preventing duplicate bugs, and satisfying the architecture rewrite requirements.

---

## 4. Firestore Rule Compatibility

- **Connection Acceptance**:
  - Receiver (Self): Updates both `connections` and `friendIds` (allowed: owner check).
  - Sender (Foreign): Updates **only** `connections` (allowed: `onlyConnectionsChanged` & receiver in sender's connections list check).
- **Connection Deletion (Disconnect)**:
  - Initiator (Self): Updates both `connections` and `friendIds` (allowed: owner check).
  - Peer (Foreign): Updates **only** `connections` (allowed: `onlyConnectionsChanged` & initiator in peer's connections list check).
- **Verification**: All batch transactions commit atomically without any rule violation or permissions errors.
