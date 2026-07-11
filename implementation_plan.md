# Implementation Plan: Calling and Performance Optimizations

This plan outlines the diagnosis, design, and changes required to resolve the calling bugs (App → App call failure and PWA → App connection failure) and to optimize overall app responsiveness and loading performance.

---

## Proposed Changes

### 1. [BUG 1] Resolving App → App Outgoing Call Failure

#### Diagnosis
- Tapping the Voice/Video Call button triggers `CallManager.startCall()`.
- If a previous call was not fully cleaned up or got closed abruptly (e.g. popped from the route stack without calling `stopCall()`), `CallManager._isCallActive` remains `true` forever, blocking all subsequent call starts at the route guard.
- Additionally, calling `SafeNavigator.push()` during frame updates can cause navigation to fail silently if the context or navigator state changes.

#### Fix
- Implement a safety check inside `CallScreen.dispose()`: if the call screen is being disposed, ensure we call `CallManager.instance.stopCall()` to reset the active flags and release WebRTC resources.
- Clean up route state flags and ensure all route push/pop actions are fully wrapped in safety handlers to prevent lock-outs.

---

### 2. [BUG 2] Resolving PWA → App "Connecting..." Failure

#### Diagnosis
- The incoming call from PWA arrives, but after pressing Accept, it stays stuck in `Connecting...`.
- In WebRTC, this occurs because:
  1. The status change is written as `'active'` instead of `'accepted'`, which the PWA does not recognize, preventing the PWA from applying the answer and initiating candidate gathering.
  2. The candidate format or properties (such as nested candidate structures or casing mismatches like `sdpMLineIndex` vs `sdpMlineIndex`) cause exceptions or silent failures during candidate parsing.

#### Fix
- Modify `CallService.acceptCall()` to set `'status': 'accepted'` instead of `'active'` (which aligns with standard calling states and PWA expectations).
- Enhance `CallScreen._candidateFromMap()` to handle both flat and nested maps, and check for both lowercase/uppercase `sdpMLineIndex` casings to prevent parsing errors.

---

### 3. [BUG 3] Optimizing Performance & Firestore Reads

#### Diagnosis
- **Duplicate Listeners in User List**: `PeopleScreen` instantiates `getConnectionStatus()` for *every single card* in the discovery list. Since `getConnectionStatus()` sets up **3 separate Firestore snapshots**, a list of 20 users instantiates 60 active real-time listeners. Rebuilding the screen recreates all of them.
- **Chats list and ChatDetailScreen queries**: Ensuring all stream lookups are cached to avoid duplicated database reads.

#### Fix
- Implement connection status stream caching inside `FirestoreService` using a private `_connectionStatusStreamCache` map. This reduces the number of active listeners to at most **one** per peer relationship.
- Ensure all timing metrics (screen open times, message send times) are logged correctly using `AppLogger` or `debugPrint`.

---

## Verification Plan

### Automated Tests
- Run `flutter analyze` to ensure static analysis passes.
- Run `flutter build apk --release` to verify compilation.

### Manual Verification
- Verify App → App outgoing calls launch the calling screen UI successfully.
- Verify incoming calls from PWA connect and transition to "Connected" state upon acceptance.
- Measure screen transition responsiveness using performance logging.
