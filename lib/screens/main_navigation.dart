import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart' hide AuthProvider;
import 'package:provider/provider.dart';
import '../services/call_manager.dart';
import '../utils/theme.dart';
import '../utils/logger.dart';
import '../services/firestore_service.dart';
import '../services/call_service.dart';
import '../services/presence_service.dart';
import 'package:firebase_database/firebase_database.dart';
import '../models/user_model.dart';
import '../providers/auth_provider.dart';
import '../services/notification_service.dart';
import 'home/chats_screen.dart';
import 'home/communities_screen.dart';
import 'home/people_screen.dart';
import 'settings/settings_screen.dart';

class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});

  @override
  MainNavigationState createState() => MainNavigationState();
}

class MainNavigationState extends State<MainNavigation>
    with WidgetsBindingObserver {
  int _selectedIndex = 0;
  StreamSubscription? _incomingCallSub;

  void setSelectedIndex(int index) {
    if (mounted) {
      setState(() {
        _selectedIndex = index;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    final u = FirebaseAuth.instance.currentUser;
    AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] HOME_SCREEN_OPENED | MainNavigation.initState | uid=${u?.uid} | providers=${u?.providerData.map((p) => p.providerId).toList()}");
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    AppLogger.debug("[STARTUP_TRACE_11] [$platform] MainNavigation initState() | adding WidgetsBindingObserver");
    WidgetsBinding.instance.addObserver(this);
    AppLogger.debug("[STARTUP_TRACE_6] [$platform] MainNavigation initState() | triggering _updateStatus(true)");
    _updateStatus(true);
    AppLogger.debug("[STARTUP_TRACE_8] [$platform] MainNavigation initState() | triggering _listenForCalls()");
    _listenForCalls();
    AppLogger.debug("[STARTUP_TRACE_10] [$platform] MainNavigation initState() | triggering _setupNotifications()");
    _setupNotifications();
  }

  void _setupNotifications() async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final notificationService = Provider.of<NotificationService>(
      context,
      listen: false,
    );
    final firestoreService = Provider.of<FirestoreService>(
      context,
      listen: false,
    );

    if (authProvider.firebaseUser != null) {
      String? token = await notificationService.getToken();
      if (token != null) {
        await firestoreService.updateFCMToken(
          authProvider.firebaseUser!.uid,
          token,
        );
      }
    }
  }
  Future<void> _clearStaleIncomingCall(String uid) async {
    try {
      final callService = Provider.of<CallService>(context, listen: false);
      final ref = FirebaseDatabase.instance.ref('userIncoming/$uid');
      final incomingSnap = await ref.get();
      if (incomingSnap.exists) {
        final data = incomingSnap.value;
        if (data is Map) {
          final directCallId =
              data['callId']?.toString() ?? data['callerId']?.toString();
          if (directCallId != null) {
            await _clearIncomingCallIfStale(
              ref,
              callService,
              uid,
              directCallId,
              false,
            );
            return;
          }

          for (final entry in data.entries) {
            if (entry.value is Map && entry.key.toString() != 'offer') {
              await _clearIncomingCallIfStale(
                ref,
                callService,
                uid,
                entry.key.toString(),
                true,
              );
            }
          }
        }
      }
    } catch (e) {
      AppLogger.error(
        "[MainNavigation] Error clearing stale incoming call: $e",
      );
    }
  }

  Future<void> _clearIncomingCallIfStale(
    DatabaseReference ref,
    CallService callService,
    String uid,
    String callId,
    bool isNested,
  ) async {
    final callSnap = await callService.getCallData(callId);
    if (!callSnap.exists) {
      AppLogger.debug(
        "[MainNavigation] Clearing stale /userIncoming/$uid/$callId â€” no active call at /calls/$callId",
      );
      await (isNested ? ref.child(callId) : ref).remove();
      return;
    }

    final callData = Map<String, dynamic>.from(callSnap.value as Map);
    if (callData['status'] != 'ringing') {
      AppLogger.debug(
        "[MainNavigation] Clearing stale /userIncoming/$uid/$callId â€” call status is '${callData['status']}', not ringing",
      );
      await (isNested ? ref.child(callId) : ref).remove();
    } else {
      AppLogger.debug(
        "[MainNavigation] /userIncoming/$uid/$callId has active ringing call â€” keeping it",
      );
    }
  }

  Future<void> _listenForCalls() async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final callService = Provider.of<CallService>(context, listen: false);
    final firestoreService = Provider.of<FirestoreService>(
      context,
      listen: false,
    );

    if (authProvider.firebaseUser != null) {
      final uid = authProvider.firebaseUser!.uid;
      AppLogger.debug(
        "[MainNavigation] Clearing stale incoming call data and subscribing to /userIncoming/$uid",
      );

      AppLogger.debug("[PERF_PROFILE] START: Call listener initialization");
      final callListenerSw = Stopwatch()..start();

      // Clear stale data concurrently in background to prevent startup blocking
      unawaited(_clearStaleIncomingCall(uid));
      AppLogger.debug(
        "[MainNavigation] Stale data clearing initiated. Subscribing to incoming calls stream at /userIncoming/$uid",
      );

      _incomingCallSub?.cancel();
      _incomingCallSub = callService
          .listenForIncomingCalls(uid)
          .listen(
            (event) async {
               final snapshot = event.snapshot;
              AppLogger.debug(
                "[MainNavigation] userIncoming/$uid onValue callback: snapshot exists = ${snapshot.exists}",
              );
              if (snapshot.exists) {
                final data = snapshot.value;
                AppLogger.debug(
                  "[MainNavigation] userIncoming/$uid value payload: $data",
                );
                if (data != null && data is Map) {
                  String? callId =
                      data['callId']?.toString() ??
                      data['callerId']?.toString();
                  Map<String, dynamic>? triggerData;

                  List<MapEntry<String, Map<String, dynamic>>> activeRingingCalls = [];

                  if (callId == null) {
                    final entries = data.entries
                        .where((e) => e.value is Map && e.key.toString() != 'offer')
                        .toList();
                    for (final entry in entries) {
                      final cId = entry.key.toString();
                      final cData = Map<String, dynamic>.from(entry.value as Map);
                      final callSnap = await callService.getCallData(cId);
                      if (callSnap.exists) {
                        final callData = Map<String, dynamic>.from(callSnap.value as Map);
                        if (callData['status'] == 'ringing') {
                          activeRingingCalls.add(MapEntry(cId, cData));
                        } else {
                          unawaited(FirebaseDatabase.instance.ref('userIncoming/$uid/$cId').remove());
                        }
                      } else {
                        unawaited(FirebaseDatabase.instance.ref('userIncoming/$uid/$cId').remove());
                      }
                    }
                  } else {
                    triggerData = Map<String, dynamic>.from(data);
                    final callSnap = await callService.getCallData(callId);
                    if (callSnap.exists) {
                      final callData = Map<String, dynamic>.from(callSnap.value as Map);
                      if (callData['status'] == 'ringing') {
                        activeRingingCalls.add(MapEntry(callId, triggerData));
                      } else {
                        unawaited(FirebaseDatabase.instance.ref('userIncoming/$uid').remove());
                      }
                    } else {
                      unawaited(FirebaseDatabase.instance.ref('userIncoming/$uid').remove());
                    }
                  }

                  if (activeRingingCalls.isEmpty) {
                    AppLogger.debug("[MainNavigation] No active ringing calls found in payload.");
                    return;
                  }

                  final activeEntry = activeRingingCalls.first;
                  callId = activeEntry.key;
                  triggerData = activeEntry.value;

                  final fromUid = triggerData['from']?.toString() ??
                      data['callerId']?.toString() ??
                      data['from']?.toString();

                  if (CallManager.instance.isCallActive ||
                      CallManager.instance.pendingCallId == callId) {
                    AppLogger.warn(
                      "[MainNavigation] Navigation blocked: Call $callId is already active or pending. Rejecting from $fromUid as busy.",
                    );
                    if (fromUid != null) {
                      unawaited(callService.rejectCall(callId, fromUid));
                    }
                    return;
                  }

                  // Synchronously register this callId as pending to prevent concurrent triggers
                  CallManager.instance.setPendingCallId(callId);

                  // Get full call details including offer from /calls/{callId}
                  AppLogger.debug(
                    "[MainNavigation] Fetching detailed call signaling from /calls/$callId",
                  );
                  try {
                    final callSnapshot = await callService.getCallData(callId);
                    AppLogger.debug(
                      "[MainNavigation] /calls/$callId detailed snapshot exists: ${callSnapshot.exists}",
                    );
                    if (callSnapshot.exists && callSnapshot.value != null) {
                      final callData = Map<String, dynamic>.from(
                        callSnapshot.value as Map,
                      );
                      AppLogger.debug(
                        "[MainNavigation] Detailed call data: $callData",
                      );
                      if (callData['status'] == 'ringing') {
                        final callerId =
                            callData['from']?.toString() ??
                            triggerData['from']?.toString() ??
                            callData['callerId']?.toString();
                        if (callerId == null) {
                          AppLogger.error(
                            "[MainNavigation] No caller UID found for /calls/$callId.",
                          );
                          CallManager.instance.setPendingCallId(null);
                          return;
                        }
                        AppLogger.debug(
                          "[MainNavigation] Fetching caller profile for caller UID: $callerId",
                        );

                        AppUser? caller;
                        try {
                          caller = await firestoreService.getUserData(callerId);
                        } catch (e) {
                          AppLogger.error(
                            "[MainNavigation] Error fetching caller data from Firestore: $e. Using fallback.",
                          );
                        }

                        // Safe fallback to placeholder user if Firestore query fails
                        caller ??= AppUser(
                          uid: callerId,
                          email: '',
                          displayName:
                              callData['callerName']?.toString() ??
                              triggerData['callerName']?.toString() ??
                              'User',
                        );

                        if (mounted) {
                          final offerData =
                              callData['offer'] ?? triggerData['offer'];
                          AppLogger.debug(
                            "[MainNavigation] Launching CallScreen (isIncoming: true, caller: ${caller.displayName})",
                          );
                          CallManager.instance.startCall(
                            otherParticipant: caller,
                            isVideo:
                                callData['callType'] == 'video' ||
                                callData['type'] == 'video',
                            isIncoming: true,
                            initialOffer: offerData is Map
                                ? Map<String, dynamic>.from(offerData)
                                : null,
                            callId: callId,
                          );
                        } else {
                          AppLogger.error(
                            "[MainNavigation] MainNavigation not mounted.",
                          );
                          CallManager.instance.setPendingCallId(null);
                        }
                      } else {
                        AppLogger.debug(
                          "[MainNavigation] Call status is '${callData['status']}' (not ringing). Ignoring trigger.",
                        );
                        CallManager.instance.setPendingCallId(null);
                      }
                    } else {
                      AppLogger.error(
                        "[MainNavigation] No call document found at /calls/$callId.",
                      );
                      CallManager.instance.setPendingCallId(null);
                    }
                  } catch (e) {
                    AppLogger.error(
                      "[MainNavigation] Error loading call signaling: $e.",
                    );
                    CallManager.instance.setPendingCallId(null);
                  }
                }
              }
            },
            onError: (err) {
              AppLogger.error(
                "[MainNavigation] Error in userIncoming stream listener: $err",
              );
            },
          );

      callListenerSw.stop();
      AppLogger.debug("[PERF_PROFILE] END: Call listener initialization");
      AppLogger.debug(
        "[PERF_PROFILE] Duration: ${callListenerSw.elapsedMilliseconds} ms",
      );
    } else {
      AppLogger.error(
        "[MainNavigation] Cannot initialize incoming call listener: authenticated firebaseUser is null",
      );
    }
  }

  @override
  void dispose() {
    AppLogger.debug(
      "[MainNavigation] dispose() â€” cancelling incoming call subscription and removing observer",
    );
    _incomingCallSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppLogger.debug("[DIAG] [${DateTime.now().toIso8601String()}] APP_LIFECYCLE_CHANGED | at=MainNavigation | state=$state | currentUser=${FirebaseAuth.instance.currentUser?.uid}");
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    AppLogger.debug("[STARTUP_TRACE_11] [$platform] didChangeAppLifecycleState() fired | state=$state");
    AppLogger.debug(
      "[MainNavigation] didChangeAppLifecycleState() fired â€” state: $state",
    );
    if (state == AppLifecycleState.paused) {
      AppLogger.debug("[AppLifecycle] App paused");
    } else if (state == AppLifecycleState.detached) {
      AppLogger.debug("[AppLifecycle] App detached");
    }

    if (state == AppLifecycleState.resumed) {
      AppLogger.debug(
        "[MainNavigation] App resumed, setting user status to ONLINE",
      );
      _updateStatus(true);
    } else if (CallManager.instance.isCallActive) {
      AppLogger.debug(
        "[MainNavigation] App backgrounded with active call, keeping presence as onCall",
      );
      _updateStatus(true, forceOnCall: true);
    } else {
      AppLogger.debug(
        "[MainNavigation] App paused/inactive/detached, setting user status to OFFLINE",
      );
      _updateStatus(false);
    }
  }

  void _updateStatus(bool isOnline, {bool forceOnCall = false}) {
    final platform = kIsWeb ? 'WEB' : 'NATIVE';
    final user = Provider.of<AuthProvider>(context, listen: false).firebaseUser;
    AppLogger.debug("[STARTUP_TRACE_6] [$platform] _updateStatus() called | uid=${user?.uid} | isOnline=$isOnline | forceOnCall=$forceOnCall");
    if (user != null) {
      AppLogger.debug(
        "[MainNavigation] _updateStatus() called for UID: ${user.uid} with isOnline: $isOnline, forceOnCall: $forceOnCall",
      );
      final presenceService = Provider.of<PresenceService>(
        context,
        listen: false,
      );
      if (forceOnCall) {
        presenceService.setOnCall(
          user.uid,
          isVideo: CallManager.instance.isVideo,
        );
      } else if (isOnline) {
        AppLogger.debug("[PERF_PROFILE] START: Presence initialization");
        final presenceSw = Stopwatch()..start();
        presenceService.configurePresence(user.uid).then((_) {
          presenceSw.stop();
          AppLogger.debug("[PERF_PROFILE] END: Presence initialization");
          AppLogger.debug(
            "[PERF_PROFILE] Duration: ${presenceSw.elapsedMilliseconds} ms",
          );
        });
      } else {
        presenceService.setOffline(user.uid);
      }
    } else {
      AppLogger.error(
        "[MainNavigation] _updateStatus() ignored: firebaseUser is null",
      );
    }
  }

  final List<Widget> _screens = [
    const ChatsScreen(),
    const CommunitiesScreen(),
    const PeopleScreen(),
    const SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: IndexedStack(index: _selectedIndex, children: _screens),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xFF0D1117) // Secondary Background #0D1117
              : Theme.of(context).colorScheme.surface,
          boxShadow: [
            BoxShadow(
              color: isDark
                  ? const Color(0x0FFFFFFF) // Subtle white glow instead of black shadow
                  : Colors.black.withOpacity(0.05),
              blurRadius: 20,
              offset: const Offset(0, -5),
            ),
          ],
          border: Border(
            top: BorderSide(
              color: isDark
                  ? const Color(0x0FFFFFFF) // rgba(255,255,255,0.06) soft separator
                  : Colors.grey.shade200,
              width: 1,
            ),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _buildNavItem(
              0,
              Icons.chat_bubble_outline,
              Icons.chat_bubble,
              'Chats',
            ),
            _buildNavItem(
              1,
              Icons.groups_outlined,
              Icons.groups,
              'Communities',
            ),
            _buildNavItem(2, Icons.people_outline, Icons.people, 'People'),
            _buildNavItem(
              3,
              Icons.settings_outlined,
              Icons.settings,
              'Profile',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNavItem(
    int index,
    IconData outlineIcon,
    IconData solidIcon,
    String label,
  ) {
    bool isSelected = _selectedIndex == index;
    final unselectedColor = AppTheme.textSecondary(context);
    return GestureDetector(
      onTap: () => setState(() => _selectedIndex = index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180), // Snappier transitions
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? Theme.of(context).primaryColor : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isSelected ? solidIcon : outlineIcon,
              color: isSelected ? Colors.white : unselectedColor,
            ),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : unselectedColor,
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
