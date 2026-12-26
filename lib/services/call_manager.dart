import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../models/user_model.dart';
import '../screens/call/call_screen.dart';
import '../utils/navigation.dart';
import '../utils/logger.dart';
import 'call_debug_service.dart';

class CallManager extends ChangeNotifier {
  // Singleton instance
  static final CallManager instance = CallManager._internal();

  CallManager._internal() {
    _initMethodChannel();
  }

  static const _channel = MethodChannel('com.aquachat/call');

  // Persistent WebRTC state cache
  RTCPeerConnection? peerConnection;
  MediaStream? localStream;
  bool isWebRTCInitialized = false;
  DateTime? callConnectedTime;

  // Persistent drag positions
  double dragX = 20.0;
  double dragY = 80.0;

  // Route state tracking variables to prevent navigator locking and duplicate triggers
  bool _isRoutePushed = false;
  bool _isRoutePushPending = false;
  bool _isRoutePopPending = false;

  void updateDragPosition(double x, double y) {
    dragX = x;
    dragY = y;
  }

  void bringOverlayToTop() {
    if (_overlayEntry == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigatorState = navigatorKey.currentState;
      if (navigatorState != null) {
        final overlay = navigatorState.overlay;
        if (overlay != null && _overlayEntry != null) {
          try {
            _overlayEntry!.remove();
          } catch (_) {}
          try {
            overlay.insert(_overlayEntry!);
            AppLogger.debug("[CallManager] Brought call overlay entry to top of Navigator stack");
          } catch (e) {
            AppLogger.error("[CallManager] Error bringing call overlay to top: $e");
          }
        }
      }
    });
  }

  OverlayEntry? _overlayEntry;
  Route? _dummyRoute;

  // Call state tracking variables
  bool _isCallActive = false;
  bool get isCallActive => _isCallActive;

  String? _pendingCallId;
  String? get pendingCallId => _pendingCallId;

  bool _isMinimized = false;
  bool get isMinimized => _isMinimized;

  bool _isInSystemPiP = false;
  bool get isInSystemPiP => _isInSystemPiP;

  AppUser? _otherParticipant;
  AppUser? get otherParticipant => _otherParticipant;

  bool _isVideo = false;
  bool get isVideo => _isVideo;

  bool _isIncoming = false;
  bool get isIncoming => _isIncoming;

  Map<String, dynamic>? _initialOffer;
  Map<String, dynamic>? get initialOffer => _initialOffer;

  String? _callId;
  String? get callId => _callId;

  // Callbacks registered by CallScreenState to sync WebRTC tracks
  VoidCallback? onMuteToggledFromNotification;
  VoidCallback? onHangupFromNotification;

  void _initMethodChannel() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onNotificationAction':
          final action = call.arguments['action'] as String;
          if (action == 'mute') {
            onMuteToggledFromNotification?.call();
          } else if (action == 'hangup') {
            AppLogger.debug("[CallManager] Hangup action received from native notification drawer");
            instance.stopCall();
            onHangupFromNotification?.call();
          }
          break;
        case 'onPiPModeChanged':
          _isInSystemPiP = call.arguments['inPiP'] as bool;
          AppLogger.debug(
            _isInSystemPiP
                ? "[CallManager] PiP entered from native callback"
                : "[CallManager] PiP exited from native callback",
          );
          if (_isInSystemPiP) {
            CallDebugService.log('ENTER_PIP', data: {'callId': _callId});
          } else {
            CallDebugService.log('EXIT_PIP', data: {'callId': _callId});
          }
          notifyListeners();
          break;
      }
    });
  }

  void setPendingCallId(String? id) {
    _pendingCallId = id;
    notifyListeners();
  }

  Future<void> startCall({
    required AppUser otherParticipant,
    required bool isVideo,
    bool isIncoming = false,
    Map<String, dynamic>? initialOffer,
    String? callId,
  }) async {
    AppLogger.debug("[DEBUG_LOG] startCall() called | otherParticipant: ${otherParticipant.uid} | isVideo: $isVideo | isIncoming: $isIncoming | callId: $callId");
    String? currentRouteName;
    try {
      final context = navigatorKey.currentContext;
      if (context != null) {
        currentRouteName = ModalRoute.of(context)?.settings.name;
      }
    } catch (_) {}

    AppLogger.debug(
      "[CallManager] Navigation requested to open CallScreen | callId: $callId | isIncoming: $isIncoming | currentRoute: ${currentRouteName ?? 'unknown'}",
    );

    // Connection check is performed downstream in CallService.makeCall()
    // to avoid blocking the call screen UI.

    // Call screen route guard: check if already open, push pending, or active
    final bool callScreenAlreadyOpen = _isCallActive || _overlayEntry != null || _isRoutePushed || _isRoutePushPending;
    if (callScreenAlreadyOpen) {
      AppLogger.warn(
        "[CallManager] startCall navigation blocked: call screen is already open (isCallActive=$_isCallActive, overlayEntry=${_overlayEntry != null}, routePushed=$_isRoutePushed, routePushPending=$_isRoutePushPending)",
      );
      return;
    }

    _isCallActive = true;
    _pendingCallId = null;
    _isMinimized = false;
    _isInSystemPiP = false;
    _otherParticipant = otherParticipant;
    _isVideo = isVideo;
    _isIncoming = isIncoming;
    _initialOffer = initialOffer;
    _callId = callId;

    // Reset drag position for the new call
    dragX = 20.0;
    dragY = 80.0;

    notifyListeners();

    CallDebugService.log('CALL_START', data: {
      'callId': callId,
      'otherUid': otherParticipant.uid,
      'isVideo': isVideo,
      'isIncoming': isIncoming,
    });

    // Start Foreground Service
    try {
      await _channel.invokeMethod('startCallService', {
        'name': otherParticipant.displayName ?? 'User',
        'isVideo': isVideo,
        'isMuted': false,
        'isIncoming': isIncoming,
        'status': isIncoming ? 'ringing' : 'calling',
        'callId': callId ?? '',
      });
      AppLogger.debug(
        "[CallManager] Background service started | callId: $callId | status: ${isIncoming ? 'ringing' : 'calling'}",
      );
    } catch (e) {
      AppLogger.error('[CallManager] Error starting foreground call service: $e');
    }

    final navigatorState = navigatorKey.currentState;
    if (navigatorState != null) {
      final overlay = navigatorState.overlay;
      if (overlay != null) {
        // Push opaque dummy route with settings name 'call_screen_route' to guard it from popUntil
        _dummyRoute = PageRouteBuilder(
          settings: const RouteSettings(name: 'call_screen_route'),
          opaque: true,
          pageBuilder: (context, animation, secondaryAnimation) =>
              Container(color: Colors.black),
          transitionsBuilder: (context, animation, secondaryAnimation, child) =>
              child,
        );

        _overlayEntry = OverlayEntry(
          builder: (context) {
            return CallScreen(
              otherParticipant: otherParticipant,
              isVideo: isVideo,
              isIncoming: isIncoming,
              initialOffer: initialOffer,
              callId: callId,
            );
          },
        );

        final routeToPush = _dummyRoute!;
        final entryToInsert = _overlayEntry!;

        _isRoutePushPending = true;
        CallDebugService.log('OPEN_CALL_SCREEN', data: {
          'callId': _callId,
          'isVideo': isVideo,
        });

        WidgetsBinding.instance.addPostFrameCallback((_) {
          _isRoutePushPending = false;
          if (_isCallActive && navigatorKey.currentState != null) {
            SafeNavigator.push(routeToPush);
            _isRoutePushed = true;
            try {
              overlay.insert(entryToInsert);
            } catch (e) {
              AppLogger.error("[CallManager] Error inserting call screen overlay entry: $e");
            }
          }
        });
      }
    } else {
      AppLogger.error(
        "[CallManager] startCall navigation failed: navigatorKey.currentState is null!",
      );
    }
  }

  Future<void> stopCall() async {
    if (!_isCallActive) return;

    CallDebugService.log('CALL_STOP', data: {'callId': _callId});

    _isCallActive = false;
    _pendingCallId = null;
    _isMinimized = false;
    _isInSystemPiP = false;
    _otherParticipant = null;
    _callId = null;

    // Clean up WebRTC session stored in CallManager
    if (isWebRTCInitialized) {
      try {
        localStream?.dispose();
        peerConnection?.close();
        peerConnection?.dispose();
      } catch (e) {
        AppLogger.error("[CallManager] Error cleaning up WebRTC on stopCall: $e");
      }
      localStream = null;
      peerConnection = null;
      isWebRTCInitialized = false;
      callConnectedTime = null;
    }

    notifyListeners();

    // Stop Foreground Service
    try {
      await _channel.invokeMethod('stopCallService');
      AppLogger.debug("[CallManager] Background service stopped");
    } catch (e) {
      AppLogger.error('[CallManager] Error stopping foreground call service: $e');
    }

    final entryToRemove = _overlayEntry;
    _overlayEntry = null;

    final routeToRemove = _dummyRoute;
    _dummyRoute = null;

    final bool routeWasPushed = _isRoutePushed;
    _isRoutePushed = false;
    _isRoutePushPending = false;

    if (_isRoutePopPending) {
      AppLogger.debug("[CallManager] stopCall: pop already pending, skipping redundant pop/remove");
      return;
    }
    _isRoutePopPending = true;

    AppLogger.debug(
      "[CallManager] Navigation action: stopCall | source: stopCall() | routeWasPushed: $routeWasPushed | navigatorKey state available: ${navigatorKey.currentState != null}",
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isRoutePopPending = false;
      if (entryToRemove != null) {
        try {
          entryToRemove.remove();
        } catch (e) {
          AppLogger.debug('Error removing overlay entry in stopCall: $e');
        }
      }
      if (routeToRemove != null && navigatorKey.currentState != null && routeWasPushed) {
        try {
          SafeNavigator.removeRoute(routeToRemove);
        } catch (e) {
          AppLogger.error("[CallManager] Error in SafeNavigator.removeRoute: $e");
        }
      }
    });

    onMuteToggledFromNotification = null;
    onHangupFromNotification = null;
  }

  Future<void> updateMuteStatus(bool isMuted) async {
    try {
      await _channel.invokeMethod('updateMuteStatus', {'isMuted': isMuted});
    } catch (e) {
      AppLogger.error('[CallManager] Error updating mute status in native service: $e');
    }
  }

  Future<void> updateCallStatus(String status) async {
    try {
      await _channel.invokeMethod('updateCallStatus', {'status': status});
    } catch (e) {
      AppLogger.error('[CallManager] Error updating call status in native service: $e');
    }
  }

  void minimize() {
    if (!_isCallActive) return;
    if (_isMinimized) return;
    _isMinimized = true;
    notifyListeners();

    CallDebugService.log('CALL_MINIMIZE');

    AppLogger.debug(
      "[CallManager] Navigation action: minimize | source: minimize() | _isRoutePushed: $_isRoutePushed",
    );

    // Pop the dummy route to make the underlying chat screen visible
    if (_dummyRoute != null && _isRoutePushed && !_isRoutePopPending) {
      final routeToRemove = _dummyRoute!;
      _dummyRoute = null;
      _isRoutePushed = false;
      _isRoutePopPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _isRoutePopPending = false;
        if (navigatorKey.currentState != null) {
          try {
            SafeNavigator.removeRoute(routeToRemove);
          } catch (e) {
            AppLogger.error("[CallManager] Error removing route in minimize: $e");
          }
        }
      });
    }
  }

  void maximize() {
    if (!_isCallActive) return;
    if (!_isMinimized) return;
    _isMinimized = false;
    notifyListeners();

    CallDebugService.log('CALL_MAXIMIZE');
    CallDebugService.log('RESTORE_CALL_SCREEN', data: {'callId': _callId});

    AppLogger.debug(
      "[CallManager] Navigation action: maximize | source: maximize() | _isRoutePushed: $_isRoutePushed",
    );

    // Push the opaque dummy route again to hide the chat screen
    if (_dummyRoute == null && !_isRoutePushed && !_isRoutePushPending) {
      final navigatorState = navigatorKey.currentState;
      if (navigatorState != null) {
        _dummyRoute = PageRouteBuilder(
          settings: const RouteSettings(name: 'call_screen_route'),
          opaque: true,
          pageBuilder: (context, animation, secondaryAnimation) =>
              Container(color: Colors.black),
          transitionsBuilder: (context, animation, secondaryAnimation, child) =>
              child,
        );
        final routeToPush = _dummyRoute!;
        _isRoutePushPending = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _isRoutePushPending = false;
          if (_isCallActive && !_isMinimized && _dummyRoute == routeToPush && navigatorKey.currentState != null) {
            SafeNavigator.push(routeToPush);
            _isRoutePushed = true;
          }
        });
      }
    }
  }

  Future<void> triggerNativePiP() async {
    if (!_isCallActive || !_isVideo) return;
    try {
      await _channel.invokeMethod('enterPiP');
      AppLogger.debug("[CallManager] Native PiP requested for active video call");
    } catch (e) {
      AppLogger.error('[CallManager] Error entering native PiP: $e');
    }
  }
}

class CallNavigatorObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    CallManager.instance.bringOverlayToTop();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    CallManager.instance.bringOverlayToTop();
  }
}
