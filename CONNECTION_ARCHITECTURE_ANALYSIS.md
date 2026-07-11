# Connection Architecture Analysis

This document provides a comprehensive audit of the Firestore backend layout, security rules, and code verification for the connection system in AquaChat.

---

## 1. Deployed Firestore Security Rules Analysis

From `firestore.rules`, the security model for user connections is governed by the following rules:

```javascript
    function onlyConnectionsChanged() {
      return request.resource.data.diff(resource.data).affectedKeys().hasOnly(['connections']);
    }
    
    function connectionsOf(userData) {
      return 'connections' in userData ? userData.connections : [];
    }
    
    function canChangeConnectionList(userId) {
      return (request.auth.uid != userId) && onlyConnectionsChanged() && (
        request.auth.uid in connectionsOf(request.resource.data) ||
        request.auth.uid in connectionsOf(resource.data)
      );
    }

    match /users/{userId} {
      allow read: if signedIn();
      allow create: if signedIn() && request.auth.uid == userId;
      allow update: if signedIn() && (request.auth.uid == userId || canChangeConnectionList(userId));
    }
```

### Key Architectural Constraints:
1. **Self-Updates**: A user can freely update any field (including `'friendIds'`, `'connections'`, profile details, etc.) on their own document `users/{request.auth.uid}`.
2. **Foreign-Updates**: A user `A` (`request.auth.uid`) can update another user `B`'s (`userId`) document ONLY under the following strict conditions:
   - The **only** field modified in the update is `'connections'` (enforced by `onlyConnectionsChanged()`). Modifying `'friendIds'` or any other field on a foreign document results in `PERMISSION_DENIED`.
   - User `A` must be adding themselves to `B`'s `'connections'` list, or removing themselves from it (enforced by `request.auth.uid in connectionsOf(...)`).

---

## 2. Firestore Collections & Document Structures

### A. `users` Collection
- **Path**: `users/{userId}`
- **Standard Field**: `connections` (Array of UIDs). This is the only field updateable by peers.
- **Legacy Field**: `friendIds` (Array of UIDs). This field is only updateable by the owner of the document.

### B. `connections` Collection
- **Path**: `connections/{connectionId}`
  - `connectionId` format: `alphabeticallySortedUid1_alphabeticallySortedUid2` (e.g. `uidA_uidB`).
- **Fields**:
  - `participants` / `participantIds`: `[uidA, uidB]`
  - `status`: `'connected'` (active connection) or `'disconnected'` (inactive/removed connection)
  - `requestId`: Link to the initiating `connectionRequests` document.
  - `createdAt` / `updatedAt` / `disconnectedAt`: Timestamps.
- **Authoritative Nature**: The `connections/{connectionId}` document is the primary, single source of truth for whether two users are connected.

### C. `connectionRequests` Collection
- **Path**: `connectionRequests/{requestId}`
- **Fields**:
  - `senderId`: Initiating user.
  - `receiverId`: Target user.
  - `status`: `'pending'` or `'accepted'` or `'rejected'`.

---

## 3. Allowed vs. Forbidden Database Writes

| Collection | Operation | Allowed Fields | Forbidden Fields / Rules |
| :--- | :--- | :--- | :--- |
| `users/{userId}` (Self) | Update | Any (including `connections`, `friendIds`) | N/A (authenticated owner) |
| `users/{userId}` (Foreign) | Update | **ONLY** `connections` | Any other field (e.g., `friendIds`) will fail the entire batch |
| `connections/{connectionId}` | Create/Update | Any (e.g., `status`, `participants`) | Allowed for any authenticated user |
| `connectionRequests/{requestId}`| Create/Update | Any (e.g., `status`, `senderId`) | Allowed for any authenticated user |

---

## 4. Proposed Clean Architecture Implementation

### A. Unifying Connection Status Checking
We will maintain exactly **ONE** validation method in `ConnectionService` to verify active connections:

```dart
Future<bool> isConnected(String uidA, String uidB);
```

This method will:
1. Fetch `connections/{connectionId}`. If it exists, return `true` if `status == 'connected'`, and `false` if `status == 'disconnected'`.
2. Fall back to reading both user documents `users/{uidA}` and `users/{uidB}` only if no connection document exists (for legacy/backward compatibility).
3. The fallback check will allow connection if either user has the other in their `connections`/`friendIds`/`contacts` lists (union check `aContainsB || bContainsA` to avoid locking users due to mismatched state/rules blocks).

### B. Conforming Connection Acceptance Writes
In `FirestoreService.acceptConnectionRequest(ConnectionRequestModel request)`:
- We will update the receiver's document (self) with both `connections` and `friendIds`.
- We will update the sender's document (foreign) **ONLY** using `connections` to comply with `firestore.rules`.

### C. Conforming Disconnection Writes
In `ConnectionService.removeConnection(String uidA, String uidB)`:
- We will update the initiator's document (self) with both `connections` and `friendIds`.
- We will update the peer's document (foreign) **ONLY** using `connections`.
- We will update the connection document `status` to `'disconnected'`.
