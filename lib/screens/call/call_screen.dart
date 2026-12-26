import '../../services/ice_service.dart';
import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:audioplayers/audioplayers.dart';
import '../../models/user_model.dart';
import '../../models/message_model.dart';
import '../../services/call_service.dart';
import '../../services/chat_service.dart';
import '../../utils/constants.dart';
import '../../utils/logger.dart';
import '../../widgets/user_avatar.dart';
import '../../providers/auth_provider.dart';
import '../../services/call_manager.dart';
import '../../services/presence_service.dart';
import '../../services/call_debug_service.dart';

class CallScreen extends StatefulWidget {
  final AppUser otherParticipant;
  final bool isVideo;
  final bool isIncoming;
  final Map<String, dynamic>? initialOffer;
  final String? callId;

  const CallScreen({
    super.key,
    required this.otherParticipant,
    required this.isVideo,
    this.isIncoming = false,
    this.initialOffer,
    this.callId,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> with WidgetsBindingObserver {
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;

  bool _isMuted = false;
  bool _isSpeakerOn = false;
  String _callStatus = 'Connecting...';

  // --- NEW: Incoming call accept/reject state ---
  bool _isCallAccepted = false;

  StreamSubscription? _callSubscription;
  StreamSubscription? _iceSubscription;
  AudioPlayer? _ringtonePlayer;

  // --- NEW: Call timeout timer ---
  Timer? _callTimeoutTimer;

  // --- NEW: Video Call UX states ---
  bool _isFrontCamera = true;
  bool _isVideoEnabled = true;
  bool _controlsVisible = true;
  Timer? _controlsTimer;
  Timer? _callDurationTimer;
  Timer? _iceRecoveryTimer;
  Duration _callDuration = Duration.zero;
  bool _timerStarted = false;
  bool _isLeaving = false;
  int _iceRecoveryAttempts = 0;

  // --- FIX: Cache callId to avoid context access in async callbacks ---
  late final String _callId;
  bool _remoteAnswerApplied = false;
  bool _remoteDescriptionSet = false;
  final List<RTCIceCandidate> _pendingRemoteIceCandidates = [];
  bool _isGenuinelyConnected = false;
  double? _pipX;
  double? _pipY;

  String get _platform => kIsWeb ? 'WEB' : 'NATIVE';

  void _resetControlsTimer() {
    _controlsTimer?.cancel();
    // Voice calls NEVER hide controls
    if (!widget.isVideo) {
      if (!_controlsVisible && mounted) {
        setState(() => _controlsVisible = true);
      } else {
        _controlsVisible = true;
      }
      return;
    }
    // Video calls only auto-hide when genuinely connected and controls are visible
    if (!_controlsVisible || !_isGenuinelyConnected) return;
    _controlsTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && widget.isVideo && _isGenuinelyConnected) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _onCallConnected() {
    AppLogger.debug(
      "[CallScreen] [callId: $_callId] _onCallConnected() invoked. "
      "genuinelyConnected=$_isGenuinelyConnected, currentStatus=$_callStatus",
    );
    _iceRecoveryAttempts = 0;
    _iceRecoveryTimer?.cancel();

    // Reconnection handling: if already genuinely connected and recovering from temporary disconnection
    if (_isGenuinelyConnected && _callStatus == 'Reconnecting...') {
      if (mounted) {
        setState(() {
          _callStatus = 'Connected';
        });
      }
      _resumeCallDurationTimer();
      CallManager.instance.updateCallStatus('connected');
      return;
    }

    // Duplicate guard: avoid re-initializing if already active and connected
    if (_isGenuinelyConnected && _callStatus == 'Connected') {
      return;
    }

    _isGenuinelyConnected = true;
    _cancelCallTimeout();
    _stopRingtone();

    CallDebugService.log('CALL_CONNECTED', data: {'callId': _callId});
    CallManager.instance.callConnectedTime ??= DateTime.now();
    CallManager.instance.updateCallStatus('connected');

    try {
      final callService = Provider.of<CallService>(context, listen: false);
      unawaited(callService.updateCallStatus(_callId, 'connected'));
    } catch (e) {
      AppLogger.warn("[CallScreen] Error updating call status in RTDB: $e");
    }

    _markPresenceOnCall();

    if (mounted) {
      setState(() {
        _callStatus = 'Connected';
        _isCallAccepted = true;
      });
    }

    if (!_timerStarted) {
      _timerStarted = true;
      _startCallDurationTimer();
    } else {
      _resumeCallDurationTimer();
    }

    if (widget.isVideo) {
      _isSpeakerOn = true;
      Helper.setSpeakerphoneOn(true);
      _resetControlsTimer();
    } else {
      _controlsVisible = true;
    }
  }

  void _startCallDurationTimer() {
    _callDurationTimer?.cancel();
    _callDuration = Duration.zero;
    _callDurationTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          _callDuration += const Duration(seconds: 1);
        });
      }
    });
  }

  void _pauseCallDurationTimer() {
    _callDurationTimer?.cancel();
    _callDurationTimer = null;
    if (mounted) {
      setState(() {
        _callStatus = 'Reconnecting...';
      });
    }
  }

  void _scheduleIceRecovery(String reason) {
    if (_isLeaving || _peerConnection == null) return;
    if (_iceRecoveryAttempts >= 3) {
      AppLogger.error(
        "[CallScreen] [callId: $_callId] ICE recovery exhausted after $_iceRecoveryAttempts attempts ($reason)",
      );
      return;
    }

    _iceRecoveryTimer?.cancel();
    _iceRecoveryTimer = Timer(const Duration(seconds: 2), () async {
      if (_isLeaving || _peerConnection == null) return;
      _iceRecoveryAttempts++;
      AppLogger.callTrace(
        'ICE_RECOVERY_RESTART',
        input: {'reason': reason, 'attempt': _iceRecoveryAttempts},
        output: _stateSnapshot(),
      );
      try {
        await _peerConnection!.restartIce();
        AppLogger.debug(
          "[CallScreen] [callId: $_callId] ICE restart requested (attempt $_iceRecoveryAttempts)",
        );
      } catch (e) {
        AppLogger.error(
          "[CallScreen] [callId: $_callId] ICE restart failed: $e",
        );
      }
    });
  }

  void _markPresenceOnCall() {
    final uid = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).firebaseUser?.uid;
    if (uid == null) return;
    Provider.of<PresenceService>(
      context,
      listen: false,
    ).setOnCall(uid, isVideo: widget.isVideo);
  }

  void _markPresenceOnline() {
    final uid = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).firebaseUser?.uid;
    if (uid == null) return;
    Provider.of<PresenceService>(context, listen: false).setOnline(uid);
  }

  void _resumeCallDurationTimer() {
    if (_callDurationTimer != null) return;
    if (mounted) {
      setState(() {
        _callStatus = 'Connected';
      });
    }
    _callDurationTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          _callDuration += const Duration(seconds: 1);
        });
      }
    });
  }

  String _formatDuration(Duration d) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(d.inMinutes.remainder(60));
    final seconds = twoDigits(d.inSeconds.remainder(60));
    if (d.inHours > 0) {
      return '${twoDigits(d.inHours)}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  String _formatSavedDuration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    final seconds = d.inSeconds.remainder(60);

    List<String> parts = [];
    if (hours > 0) parts.add('${hours}h');
    if (minutes > 0) parts.add('${minutes}m');
    if (seconds > 0 || parts.isEmpty) parts.add('${seconds}s');

    return parts.join(' ');
  }

  Future<void> _leaveCallScreen() async {
    if (_isLeaving) return;
    _isLeaving = true;

    CallDebugService.log('CALL_LEAVE', data: {
      'callId': _callId,
      'durationSeconds': _callDuration.inSeconds,
    });

    AppLogger.debug("[CallScreen] _leaveCallScreen() initiating cleanup");

    // Stop players and timers
    _stopRingtone();
    _cancelCallTimeout();
    _callDurationTimer?.cancel();
    _iceRecoveryTimer?.cancel();

    final currentUser = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).appUser!;

    // Instantly stop call session and remove UI route
    CallManager.instance.stopCall();
    _markPresenceOnline();

    // Fire and forget Firestore call logging and RTDB signaling end in background
    _performBackgroundSignalingCleanup(currentUser);
  }

  void _performBackgroundSignalingCleanup(AppUser currentUser) {
    // Write call log in background
    if (_timerStarted && _callDuration > Duration.zero) {
      final isCaller = !widget.isIncoming;
      if (isCaller) {
        final chatService = Provider.of<ChatService>(context, listen: false);
        chatService.getOrCreateDirectChat(
          currentUser.uid,
          widget.otherParticipant.uid,
          widget.otherParticipant.displayName ?? 'User',
        ).then((chatId) {
          final callTypeName = widget.isVideo ? 'Video call' : 'Voice call';
          final durationStr = _formatSavedDuration(_callDuration);
          final logBody = '$callTypeName • $durationStr';

          final message = MessageModel(
            id: '',
            senderId: currentUser.uid,
            senderName: currentUser.displayName ?? 'User',
            type: 'call',
            body: logBody,
            createdAt: DateTime.now(),
            sent: true,
          );

          AppLogger.debug("[CallScreen] Saving call log in background: $logBody");
          return chatService.sendMessage(chatId, message);
        }).catchError((e) {
          AppLogger.error("[CallScreen] Failed to save call log in background: $e");
        });
      }
    }

    // Call service endCall in background
    try {
      final callService = Provider.of<CallService>(context, listen: false);
      final receiverId = widget.isIncoming
          ? currentUser.uid
          : widget.otherParticipant.uid;
      callService.endCall(_callId, receiverId).catchError((e) {
        AppLogger.error("[CallScreen] Error in background endCall: $e");
      });
    } catch (e) {
      AppLogger.error("[CallScreen] Failed to invoke callService.endCall: $e");
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    
    // Initialize drag position from CallManager cache
    _dragX = CallManager.instance.dragX;
    _dragY = CallManager.instance.dragY;
    // Cache _callId immediately while context is safe
    final currentUser = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).appUser!;
    _callId =
        widget.callId ??
        CallService.generateCallId(
          currentUser.uid,
          widget.otherParticipant.uid,
        );
    AppLogger.debug(
      "[CallScreen] initState() — callId: $_callId, isIncoming: ${widget.isIncoming}, isVideo: ${widget.isVideo}",
    );

    // For outgoing calls, mark as accepted immediately (no accept UI needed)
    if (!widget.isIncoming) {
      _isCallAccepted = true;
    }

    _isSpeakerOn = widget.isVideo;
    Helper.setSpeakerphoneOn(_isSpeakerOn);

    final callManager = CallManager.instance;
    callManager.onMuteToggledFromNotification = () {
      if (mounted) {
        setState(() {
          _isMuted = !_isMuted;
          _localStream?.getAudioTracks().forEach((track) {
            track.enabled = !_isMuted;
          });
        });
        callManager.updateMuteStatus(_isMuted);
      }
    };
    callManager.onHangupFromNotification = () {
      if (mounted) {
        _leaveCallScreen();
      }
    };

    _initWebRTC();
  }

  // ---------------------------------------------------------------------------
  // Ringtone management
  // ---------------------------------------------------------------------------
  Future<void> _startOutgoingRingtone() async {
    try {
      AppLogger.debug("[CallScreen] Starting outgoing ringtone...");
      _ringtonePlayer = AudioPlayer();
      await _ringtonePlayer!.setReleaseMode(ReleaseMode.loop);
      await _ringtonePlayer!.play(
        UrlSource(
          'https://assets.mixkit.co/active_storage/sfx/1358/1358-preview.mp3',
        ),
      );
      AppLogger.debug("[CallScreen] Outgoing ringtone playing successfully");
    } catch (e) {
      AppLogger.error("[CallScreen] Error playing outgoing ringtone: $e");
    }
  }

  Future<void> _startIncomingRingtone() async {
    try {
      AppLogger.debug("[CallScreen] Starting incoming ringtone...");
      _ringtonePlayer = AudioPlayer();
      await _ringtonePlayer!.setReleaseMode(ReleaseMode.loop);
      await _ringtonePlayer!.play(
        UrlSource(
          'https://assets.mixkit.co/active_storage/sfx/2869/2869-preview.mp3',
        ),
      );
      AppLogger.debug("[CallScreen] Incoming ringtone playing successfully");
    } catch (e) {
      AppLogger.error("[CallScreen] Error playing incoming ringtone: $e");
    }
  }

  Future<void> _stopRingtone() async {
    try {
      if (_ringtonePlayer != null) {
        AppLogger.debug("[CallScreen] Stopping ringtone...");
        await _ringtonePlayer!.stop();
        await _ringtonePlayer!.dispose();
        _ringtonePlayer = null;
        AppLogger.debug("[CallScreen] Ringtone stopped and disposed");
      }
    } catch (e) {
      AppLogger.error("[CallScreen] Error stopping ringtone: $e");
    }
  }

  // ---------------------------------------------------------------------------
  // Call timeout
  // ---------------------------------------------------------------------------
  void _startCallTimeout() {
    _callTimeoutTimer?.cancel();
    _callTimeoutTimer = Timer(const Duration(seconds: 60), () async {
      AppLogger.debug(
        "[CallScreen] [callId: $_callId] Call timeout after 60 seconds — ending call",
      );
      if (mounted && _callStatus != 'Connected') {
        await _leaveCallScreen();
      }
    });
  }

  void _cancelCallTimeout() {
    _callTimeoutTimer?.cancel();
    _callTimeoutTimer = null;
  }

  // ---------------------------------------------------------------------------
  // Dispose
  // ---------------------------------------------------------------------------
  @override
  void dispose() {
    AppLogger.debug("[CallScreen] dispose() — cleaning up resources");
    WidgetsBinding.instance.removeObserver(this);
    _stopRingtone();
    _cancelCallTimeout();
    _controlsTimer?.cancel();
    _callDurationTimer?.cancel();
    _iceRecoveryTimer?.cancel();
    _callSubscription?.cancel();
    _iceSubscription?.cancel();
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    try {
      _peerConnection?.close();
      _peerConnection?.dispose();
    } catch (e) {
      AppLogger.error("[CallScreen] Error disposing local peerConnection: $e");
    }
    try {
      _localStream?.dispose();
    } catch (e) {
      AppLogger.error("[CallScreen] Error disposing local stream: $e");
    }

    if (CallManager.instance.isCallActive) {
      AppLogger.warn("[CallScreen] dispose() called while call is still active. Stopping call as safety failsafe.");
      CallManager.instance.stopCall();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppLogger.debug(
      "[CallScreen] didChangeAppLifecycleState() — state: $state, active: ${CallManager.instance.isCallActive}, video: ${widget.isVideo}",
    );

    if (!CallManager.instance.isCallActive || _isLeaving) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _markPresenceOnCall();
      if (widget.isVideo && _isCallAccepted) {
        AppLogger.debug(
          "[CallScreen] App backgrounded during video call, requesting native PiP",
        );
        unawaited(CallManager.instance.triggerNativePiP());
      } else if (!widget.isVideo) {
        AppLogger.debug(
          "[CallScreen] App backgrounded during voice call, keeping foreground service active",
        );
        CallManager.instance.minimize();
      }
    } else if (state == AppLifecycleState.resumed) {
      _markPresenceOnCall();
      AppLogger.debug("[CallScreen] App resumed with active call");
    }
  }

  // ---------------------------------------------------------------------------
  // Permissions
  // ---------------------------------------------------------------------------
  Future<bool> _checkAndRequestPermissions() async {
    final micStatus = await Permission.microphone.status;
    AppLogger.debug(
      "[CallScreen] Initial Microphone permission status: $micStatus",
    );

    if (widget.isVideo) {
      final cameraStatus = await Permission.camera.status;
      AppLogger.debug(
        "[CallScreen] Initial Camera permission status: $cameraStatus",
      );

      if (!micStatus.isGranted || !cameraStatus.isGranted) {
        AppLogger.debug(
          "[CallScreen] Requesting both microphone and camera permissions...",
        );
        final statuses = await [
          Permission.microphone,
          Permission.camera,
        ].request();

        final newMicStatus =
            statuses[Permission.microphone] ?? PermissionStatus.denied;
        final newCameraStatus =
            statuses[Permission.camera] ?? PermissionStatus.denied;

        AppLogger.debug(
          "[CallScreen] Requested permissions — mic: $newMicStatus, camera: $newCameraStatus",
        );
        return newMicStatus.isGranted && newCameraStatus.isGranted;
      }
      return true;
    } else {
      if (!micStatus.isGranted) {
        AppLogger.debug("[CallScreen] Requesting microphone permission...");
        final newMicStatus = await Permission.microphone.request();
        AppLogger.debug("[CallScreen] Requested mic permission: $newMicStatus");
        return newMicStatus.isGranted;
      }
      return true;
    }
  }

  Future<void> _showPermissionDeniedDialog() async {
    if (!mounted) return;
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text("Permissions Required"),
          content: Text(
            widget.isVideo
                ? "This video call requires access to both your camera and microphone. Please enable them in your device settings."
                : "This voice call requires access to your microphone. Please enable it in your device settings.",
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context); // Close dialog
                _leaveCallScreen(); // Exit CallScreen
              },
              child: const Text("Cancel"),
            ),
            TextButton(
              onPressed: () async {
                Navigator.pop(context); // Close dialog
                await openAppSettings();
                if (mounted) {
                  _leaveCallScreen(); // Exit CallScreen so they can try again
                }
              },
              child: const Text("Settings"),
            ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // WebRTC initialization
  // ---------------------------------------------------------------------------
  Future<void> _initWebRTC() async {
    AppLogger.debug("[CallScreen] _initWebRTC() starting...");

    // Check and request permissions before creating local media or offer/answer
    final permissionsGranted = await _checkAndRequestPermissions();
    if (!permissionsGranted) {
      AppLogger.error(
        "[CallScreen] WebRTC permissions denied. Showing settings dialog.",
      );
      await _showPermissionDeniedDialog();
      return;
    }

    await _localRenderer.initialize();
    await _remoteRenderer.initialize();

    final callManager = CallManager.instance;
    if (callManager.isWebRTCInitialized && callManager.peerConnection != null) {
      AppLogger.debug("[CallScreen] Reusing existing WebRTC session");
      _peerConnection = callManager.peerConnection;
      _localStream = callManager.localStream;

      // Ensure local audio tracks are explicitly enabled when reusing session
      _localStream?.getAudioTracks().forEach((track) {
        track.enabled = true;
      });

      _localRenderer.srcObject = _localStream;
      final remoteStreams = _peerConnection!.getRemoteStreams();
      if (remoteStreams.isNotEmpty) {
        _remoteRenderer.srcObject = remoteStreams[0];
      }

      _setupPeerConnectionCallbacks();

      _isSpeakerOn = widget.isVideo;
      Helper.setSpeakerphoneOn(_isSpeakerOn);

      if (callManager.callConnectedTime != null) {
        _callDuration = DateTime.now().difference(callManager.callConnectedTime!);
      }

      setState(() {
        _isGenuinelyConnected = true;
        _callStatus = 'Connected';
        _isCallAccepted = true;
        _timerStarted = true;
      });
      _startCallDurationTimer();
      return;
    }

    final Map<String, dynamic> configuration = {
      'iceServers': await iceServers(),
      'iceCandidatePoolSize': 10,
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
    };

    _peerConnection = await createPeerConnection(configuration, {
      'mandatory': {},
      'optional': [
        {'DtlsSrtpKeyAgreement': true},
      ],
    });

    _setupPeerConnectionCallbacks();

    final Map<String, dynamic> mediaConstraints = {
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
        'googEchoCancellation': true,
        'googNoiseSuppression': true,
        'googAutoGainControl': true,
        'googHighpassFilter': true,
      },
      'video': widget.isVideo
          ? {
              'facingMode': 'user',
              'width': {'ideal': 1280, 'min': 640},
              'height': {'ideal': 720, 'min': 480},
              'frameRate': {'ideal': 30, 'max': 30},
            }
          : false,
    };

    try {
      AppLogger.debug(
        "[CallScreen] Requesting getUserMedia with constraints: $mediaConstraints",
      );
      _localStream = await navigator.mediaDevices.getUserMedia(
        mediaConstraints,
      );
      _localRenderer.srcObject = _localStream;

      _localStream!.getTracks().forEach((track) {
        if (track.kind == 'audio') {
          track.enabled = true;
          AppLogger.debug("[CallScreen] Local audio track explicitly enabled: ${track.id}");
        }
        _peerConnection!.addTrack(track, _localStream!);
      });
      await _configureSenderBitrates();

      // Cache references in CallManager for subsequent reuse
      callManager.peerConnection = _peerConnection;
      callManager.localStream = _localStream;
      callManager.isWebRTCInitialized = true;

      _logMediaState("getUserMedia");
      AppLogger.debug(
        "[CallScreen] getUserMedia SUCCESS — local media acquired successfully",
      );
    } catch (e, s) {
      AppLogger.error("[CallScreen] getUserMedia FAILED: $e\nStack trace:\n$s");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to access camera/microphone: $e')),
        );
      }
      return;
    }

    if (widget.isIncoming) {
      setState(() => _callStatus = 'Incoming Call...');
      _handleIncomingCall();
    } else {
      setState(() => _callStatus = 'Calling...');
      _makeOutgoingCall();
    }

    if (mounted) setState(() {});
  }

  void _setupPeerConnectionCallbacks() {
    _peerConnection!.onIceCandidate = (candidate) {
      AppLogger.debug("[DEBUG_LOG] ICE send: ${candidate.candidate}");
      AppLogger.debug("[WEBRTC_TRACE_10_14] [$_platform] ICE candidate generated | callId=$_callId | sdpMid=${candidate.sdpMid} | sdpMLineIndex=${candidate.sdpMLineIndex} | candidate=${candidate.candidate?.substring(0, (candidate.candidate?.length ?? 0) > 80 ? 80 : (candidate.candidate?.length ?? 0))}...");
      final candidatePayload = _iceCandidateToPayload(candidate);
      AppLogger.callTrace(
        'ICE_GENERATED',
        output: {
          'callId': _callId,
          'candidate': candidatePayload,
          'states': _stateSnapshot(),
        },
      );
      AppLogger.debug(
        "[CallScreen] [callId: $_callId] [ICE candidate generated] candidate: ${candidate.candidate?.substring(0, candidate.candidate!.length > 30 ? 30 : candidate.candidate!.length)}...",
      );
      final callService = Provider.of<CallService>(context, listen: false);
      final currentUser = Provider.of<AuthProvider>(
        context,
        listen: false,
      ).appUser!;
      AppLogger.debug(
        "[CallScreen] [callId: $_callId] [ICE candidate storage] Writing candidate to RTDB path: /calls/$_callId/candidates/${currentUser.uid}",
      );
      AppLogger.callTrace(
        'ICE_WRITE_REQUESTED',
        input: {
          'path': '/calls/$_callId/candidates/${currentUser.uid}',
          'candidate': candidatePayload,
        },
      );
      unawaited(
        callService
            .addIceCandidate(_callId, currentUser.uid, candidatePayload)
            .then((_) {
              AppLogger.debug("[WEBRTC_TRACE_11_15] [$_platform] ICE candidate uploaded to RTDB | callId=$_callId | path=/calls/$_callId/candidates/${currentUser.uid}");
            })
            .catchError((error) {
              AppLogger.debug("[WEBRTC_TRACE_11_15] [$_platform] ICE candidate upload FAILED | callId=$_callId | error=$error");
              AppLogger.callTrace(
                'ICE_FAILED',
                input: candidatePayload,
                error: error,
              );
            }),
      );
      AppLogger.debug(
        "[CallScreen] [ICE_CANDIDATE_SENT] candidate written to RTDB: ${candidate.candidate?.substring(0, candidate.candidate!.length > 30 ? 30 : candidate.candidate!.length)}...",
      );
    };

    _peerConnection!.onTrack = (event) {
      AppLogger.debug(
        "[CallScreen] [ONTRACK_FIRED] kind: ${event.track.kind}",
      );
      AppLogger.debug("[CallScreen] [PROFILE] ONTRACK FIRED");
      AppLogger.debug(
        "[CallScreen] onTrack fired — streams: ${event.streams.length}, track: ${event.track.kind}",
      );
      MediaStream? remoteStream;
      if (event.streams.isNotEmpty) {
        remoteStream = event.streams[0];
        AppLogger.debug("[CallScreen] [PROFILE] REMOTE STREAM RECEIVED");
      } else {
        AppLogger.debug(
          "[CallScreen] [PROFILE] event.streams is empty. Checking remote streams from peer connection...",
        );
        final remoteStreams = _peerConnection!.getRemoteStreams();
        if (remoteStreams.isNotEmpty) {
          remoteStream = remoteStreams[0];
          AppLogger.debug(
            "[CallScreen] [PROFILE] REMOTE STREAM RECEIVED from getRemoteStreams",
          );
        }
      }
      if (remoteStream != null) {
        _remoteRenderer.srcObject = remoteStream;
        remoteStream.getAudioTracks().forEach((track) {
          track.enabled = true;
        });
        _logMediaState("onTrack");
        if (!_isGenuinelyConnected) {
          AppLogger.debug(
            "[CallScreen] onTrack received active remote media tracks -> triggering _onCallConnected()",
          );
          _onCallConnected();
        }
        if (mounted) setState(() {});
      }
    };

    _peerConnection!.onIceConnectionState = (state) {
      AppLogger.debug("[WEBRTC_TRACE_19] [$_platform] iceConnectionState=$state | callId=$_callId");
      AppLogger.debug("[CallScreen] [ICE_STATE_CHANGED] $state");
      AppLogger.callTrace(
        'ICE_CONNECTION_STATE_CHANGED',
        output: _stateSnapshot(iceConnectionState: state),
      );
      if (mounted) {
        setState(() {
          switch (state) {
            case RTCIceConnectionState.RTCIceConnectionStateConnected:
            case RTCIceConnectionState.RTCIceConnectionStateCompleted:
              _onCallConnected();
              break;
            case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
              _pauseCallDurationTimer();
              _scheduleIceRecovery('ice_disconnected');
              break;
            case RTCIceConnectionState.RTCIceConnectionStateFailed:
              _pauseCallDurationTimer();
              _scheduleIceRecovery('ice_failed');
              break;
            default:
              break;
          }
        });
      }
    };

    _peerConnection!.onSignalingState = (state) {
      AppLogger.debug("[WEBRTC_TRACE_20] [$_platform] signalingState=$state | callId=$_callId");
      AppLogger.debug("[DEBUG_LOG] Signaling State: $state");
      AppLogger.callTrace(
        'SIGNALING_STATE_CHANGED',
        output: _stateSnapshot(signalingState: state),
      );
    };

    _peerConnection!.onConnectionState = (state) {
      AppLogger.debug("[WEBRTC_TRACE_18] [$_platform] connectionState=$state | callId=$_callId");
      AppLogger.debug("[DEBUG_LOG] PeerConnection State: $state");
      AppLogger.debug("[CallScreen] [CONNECTION_STATE_CHANGED] $state");
      AppLogger.debug("[CallScreen] onConnectionState: $state");
      AppLogger.callTrace(
        'PEER_CONNECTION_STATE_CHANGED',
        output: _stateSnapshot(connectionState: state),
      );
      if (mounted) {
        setState(() {
          switch (state) {
            case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
              _onCallConnected();
              _logMediaState("ConnectionConnected");
              break;
            case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
              _pauseCallDurationTimer();
              _scheduleIceRecovery('peer_disconnected');
              break;
            case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
              _pauseCallDurationTimer();
              _scheduleIceRecovery('peer_failed');
              break;
            default:
              break;
          }
        });
      }
    };
  }

  void _logMediaState(String tag) {
    if (_localStream != null) {
      final audioTracks = _localStream!.getAudioTracks();
      final videoTracks = _localStream!.getVideoTracks();
      AppLogger.debug(
        "[$tag] [PROFILE] LOCAL AUDIO TRACK COUNT: ${audioTracks.length}",
      );
      AppLogger.debug(
        "[$tag] [PROFILE] LOCAL VIDEO TRACK COUNT: ${videoTracks.length}",
      );
      for (var i = 0; i < audioTracks.length; i++) {
        AppLogger.debug(
          "[$tag] Local Audio Track $i — enabled: ${audioTracks[i].enabled}, muted: ${audioTracks[i].muted}",
        );
      }
      for (var i = 0; i < videoTracks.length; i++) {
        AppLogger.debug(
          "[$tag] Local Video Track $i — enabled: ${videoTracks[i].enabled}, muted: ${videoTracks[i].muted}",
        );
      }
    } else {
      AppLogger.debug("[$tag] [PROFILE] LOCAL STREAM IS NULL");
    }

    if (_peerConnection != null) {
      _peerConnection!.getReceivers().then((receivers) {
        int remoteAudioCount = 0;
        int remoteVideoCount = 0;
        for (var receiver in receivers) {
          final track = receiver.track;
          if (track != null) {
            AppLogger.debug(
              "[$tag] Receiver Track: kind = ${track.kind}, id = ${track.id}, enabled = ${track.enabled}",
            );
            if (track.kind == 'audio') remoteAudioCount++;
            if (track.kind == 'video') remoteVideoCount++;
          }
        }
        AppLogger.debug(
          "[$tag] [PROFILE] REMOTE AUDIO TRACK COUNT: $remoteAudioCount",
        );
        AppLogger.debug(
          "[$tag] [PROFILE] REMOTE VIDEO TRACK COUNT: $remoteVideoCount",
        );
      });
    }
  }

  Future<void> _configureSenderBitrates() async {
    final peerConnection = _peerConnection;
    if (peerConnection == null) return;

    try {
      final senders = await peerConnection.getSenders();
      for (final sender in senders) {
        final track = sender.track;
        if (track == null) continue;

        final parameters = sender.parameters;
        final encodings = parameters.encodings?.isNotEmpty == true
            ? parameters.encodings!
            : <RTCRtpEncoding>[RTCRtpEncoding()];

        for (final encoding in encodings) {
          encoding.active = true;
          if (track.kind == 'video') {
            encoding.maxBitrate = 1800 * 1000;
            encoding.minBitrate = 250 * 1000;
            encoding.maxFramerate = 30;
            encoding.scaleResolutionDownBy ??= 1.0;
            encoding.priority = RTCPriorityType.high;
            encoding.networkPriority = RTCPriorityType.high;
          } else if (track.kind == 'audio') {
            encoding.maxBitrate = 64 * 1000;
            encoding.priority = RTCPriorityType.high;
            encoding.networkPriority = RTCPriorityType.high;
          }
        }

        parameters.encodings = encodings;
        if (track.kind == 'video') {
          parameters.degradationPreference =
              RTCDegradationPreference.BALANCED;
        }
        await sender.setParameters(parameters);
      }
      AppLogger.debug(
        "[CallScreen] Sender bitrate parameters applied for adaptive media",
      );
    } catch (e) {
      AppLogger.error("[CallScreen] Failed to apply sender parameters: $e");
    }
  }

  Map<String, dynamic> _stateSnapshot({
    RTCPeerConnectionState? connectionState,
    RTCIceConnectionState? iceConnectionState,
    RTCSignalingState? signalingState,
  }) {
    return {
      'connectionState': (connectionState ?? _peerConnection?.connectionState)
          ?.toString(),
      'iceConnectionState':
          (iceConnectionState ?? _peerConnection?.iceConnectionState)
              ?.toString(),
      'signalingState': (signalingState ?? _peerConnection?.signalingState)
          ?.toString(),
    };
  }

  Map<String, dynamic> _describeSessionDescription(
    RTCSessionDescription description,
  ) {
    final sdp = description.sdp ?? '';
    return {
      'type': description.type,
      'sdpLength': sdp.length,
      'mids': _sdpValues(sdp, r'a=mid:([^\r\n]+)'),
      'setup': _firstSdpValue(sdp, r'a=setup:([^\r\n]+)'),
      'iceUfrag': _firstSdpValue(sdp, r'a=ice-ufrag:([^\r\n]+)'),
    };
  }



  List<String> _sdpValues(String sdp, String pattern) {
    return RegExp(
      pattern,
    ).allMatches(sdp).map((match) => match.group(1) ?? '').toList();
  }

  String? _firstSdpValue(String sdp, String pattern) {
    return RegExp(pattern).firstMatch(sdp)?.group(1);
  }

  Map<String, dynamic> _iceCandidateToPayload(RTCIceCandidate candidate) {
    final payload = Map<String, dynamic>.from(candidate.toMap() as Map);
    final usernameFragment = _extractUsernameFragment(candidate.candidate);
    if (usernameFragment != null && !payload.containsKey('usernameFragment')) {
      payload['usernameFragment'] = usernameFragment;
    }
    final sdpMLineIndex = payload['sdpMLineIndex'] ?? payload['sdpMlineIndex'];
    if (sdpMLineIndex != null) {
      payload['sdpMLineIndex'] = sdpMLineIndex;
      payload['sdpMlineIndex'] = sdpMLineIndex;
    }
    return payload;
  }

  String? _extractUsernameFragment(String? candidate) {
    if (candidate == null) return null;
    return RegExp(r'\bufrag ([^\s]+)').firstMatch(candidate)?.group(1);
  }

  int? _toNullableInt(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  RTCIceCandidate _candidateFromMap(Map<String, dynamic> candidateMap) {
    Map<String, dynamic> actualMap = candidateMap;
    if (candidateMap['candidate'] is Map) {
      actualMap = Map<String, dynamic>.from(candidateMap['candidate'] as Map);
    }
    return RTCIceCandidate(
      actualMap['candidate']?.toString(),
      actualMap['sdpMid']?.toString(),
      _toNullableInt(actualMap['sdpMLineIndex'] ?? actualMap['sdpMlineIndex']),
    );
  }

  Future<void> _setRemoteDescriptionWithTrace(
    RTCSessionDescription description, {
    required String source,
  }) async {
    final descriptionSummary = _describeSessionDescription(description);
    AppLogger.callTrace(
      'SET_REMOTE_DESCRIPTION_START',
      input: {'source': source, 'description': descriptionSummary},
      output: _stateSnapshot(),
    );

    try {
      await _peerConnection!.setRemoteDescription(description);
      _remoteDescriptionSet = true;
      AppLogger.debug("[DEBUG_LOG] setRemoteDescription() succeeded");
      AppLogger.callTrace(
        'SET_REMOTE_DESCRIPTION_SUCCESS',
        input: {'source': source, 'description': descriptionSummary},
        output: _stateSnapshot(),
      );
      await _flushPendingRemoteIceCandidates(source);
    } catch (e, s) {
      AppLogger.callTrace(
        'SET_REMOTE_DESCRIPTION_FAILED',
        input: {'source': source, 'description': descriptionSummary},
        output: _stateSnapshot(),
        error: e,
      );
      AppLogger.error(
        "[CallScreen] [callId: $_callId] setRemoteDescription failed from $source: $e\nStack trace:\n$s",
      );
      rethrow;
    }
  }

  Future<void> _flushPendingRemoteIceCandidates(String reason) async {
    if (!_remoteDescriptionSet || _pendingRemoteIceCandidates.isEmpty) {
      return;
    }

    final pending = List<RTCIceCandidate>.from(_pendingRemoteIceCandidates);
    _pendingRemoteIceCandidates.clear();
    AppLogger.callTrace(
      'ICE_QUEUE_FLUSH_START',
      input: {'reason': reason, 'queuedCount': pending.length},
      output: _stateSnapshot(),
    );

    for (final candidate in pending) {
      await _applyRemoteIceCandidate(candidate, source: 'queued:$reason');
    }
  }

  Future<void> _applyRemoteIceCandidate(
    RTCIceCandidate candidate, {
    required String source,
  }) async {
    final candidatePayload = _iceCandidateToPayload(candidate);
    if (!_remoteDescriptionSet) {
      _pendingRemoteIceCandidates.add(candidate);
      AppLogger.callTrace(
        'ICE_QUEUED_REMOTE_DESCRIPTION_MISSING',
        input: {'source': source, 'candidate': candidatePayload},
        output: {
          'queuedCount': _pendingRemoteIceCandidates.length,
          'states': _stateSnapshot(),
        },
      );
      return;
    }

    AppLogger.callTrace(
      'ICE_APPLY_START',
      input: {'source': source, 'candidate': candidatePayload},
      output: _stateSnapshot(),
    );
    try {
      await _peerConnection!.addCandidate(candidate);
      AppLogger.debug("[WEBRTC_TRACE_13_17] [$_platform] addCandidate() SUCCEEDED | callId=$_callId | source=$source | sdpMid=${candidate.sdpMid} | sdpMLineIndex=${candidate.sdpMLineIndex} | iceConnectionState=${_peerConnection?.iceConnectionState}");
      AppLogger.callTrace(
        'ICE_APPLIED',
        input: {'source': source, 'candidate': candidatePayload},
        output: _stateSnapshot(),
      );
    } catch (e, s) {
      AppLogger.debug("[WEBRTC_TRACE_13_17] [$_platform] addCandidate() FAILED | callId=$_callId | source=$source | sdpMid=${candidate.sdpMid} | error=$e");
      AppLogger.callTrace(
        'ICE_FAILED',
        input: {'source': source, 'candidate': candidatePayload},
        output: _stateSnapshot(),
        error: e,
      );
      AppLogger.error(
        "[CallScreen] [callId: $_callId] addCandidate failed from $source: $e\nStack trace:\n$s",
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Outgoing call
  // ---------------------------------------------------------------------------
  Future<void> _makeOutgoingCall() async {
    AppLogger.debug("[CallScreen] _makeOutgoingCall() starting...");
    AppLogger.debug(
      "[CallScreen] Outgoing call started: callId = $_callId",
    );
    final callService = Provider.of<CallService>(context, listen: false);
    final currentUser = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).appUser!;

    AppLogger.debug(
      "[CallScreen] [callId: $_callId] [offer creation] Creating WebRTC offer",
    );
    final Map<String, dynamic> sdpConstraints = {
      'mandatory': {
        'OfferToReceiveAudio': true,
        'offerToReceiveAudio': true,
        'OfferToReceiveVideo': widget.isVideo,
        'offerToReceiveVideo': widget.isVideo,
      },
      'optional': [],
    };
    RTCSessionDescription offer = await _peerConnection!.createOffer(sdpConstraints);
    AppLogger.debug("[WEBRTC_TRACE_1] [$_platform] Offer created | callId=$_callId | type=${offer.type} | sdpLength=${offer.sdp?.length ?? 0}");
    AppLogger.debug("[DEBUG_LOG] createOffer() succeeded");
    AppLogger.debug(
      "[CallScreen] [callId: $_callId] [offer creation] WebRTC offer generated successfully.",
    );

    AppLogger.debug(
      "[CallScreen] [callId: $_callId] [write] Initializing makeCall write to RTDB path: /calls/$_callId and trigger path: /userIncoming/${widget.otherParticipant.uid}",
    );

    try {
      await callService.makeCall(
        _callId,
        widget.otherParticipant.uid,
        currentUser.uid,
        currentUser.displayName ?? 'User',
        widget.isVideo,
        offer.toMap(),
      );
      AppLogger.debug("[WEBRTC_TRACE_2] [$_platform] Offer uploaded to RTDB | callId=$_callId | path=/calls/$_callId | offerKeys=${offer.toMap().keys.toList()}");
      AppLogger.debug(
        "[CallScreen] [callId: $_callId] [write success] successfully registered outgoing call on RTDB paths",
      );
      await _peerConnection!.setLocalDescription(offer);
      AppLogger.debug("[WEBRTC_TRACE_2a] [$_platform] setLocalDescription(offer) succeeded | callId=$_callId | signalingState=${_peerConnection?.signalingState}");
      AppLogger.debug("[DEBUG_LOG] setLocalDescription() succeeded for Offer");
      AppLogger.debug(
        "[CallScreen] [callId: $_callId] [offer creation] Local description set.",
      );
      await _startOutgoingRingtone();
      _startCallTimeout();
    } catch (e) {
      AppLogger.error(
        "[CallScreen] [callId: $_callId] [write failed] makeCall failed: $e",
      );
      await _stopRingtone();
      _cancelCallTimeout();
      rethrow;
    }

    AppLogger.debug(
      "[CallScreen] [callId: $_callId] [read success] Listening for answer updates on RTDB path: /calls/$_callId",
    );

    // FIX: Start listening for ICE candidates AFTER local description is set (for outgoing)
    _listenForIceCandidates();

    // Listen for answer from RTDB
    _callSubscription?.cancel();
    _callSubscription = callService
        .listenForCallUpdates(_callId)
        .listen(
          (event) async {
            final snapshot = event.snapshot;
            AppLogger.debug(
              "[CallScreen] [callId: $_callId] [read success] Call updates stream callback. Snapshot exists: ${snapshot.exists}",
            );

            if (!snapshot.exists) {
              AppLogger.debug(
                "[CallScreen] [callId: $_callId] Call node deleted by receiver. Ending call.",
              );
              await _leaveCallScreen();
              return;
            }

            final data = snapshot.value;
            if (data != null && data is Map) {
              final callData = Map<String, dynamic>.from(data);
              AppLogger.debug(
                "[CallScreen] [callId: $_callId] [read success] Call status: ${callData['status']}",
              );

              if (callData['status'] == 'ringing' &&
                  _callStatus == 'Calling...' &&
                  mounted) {
                setState(() => _callStatus = 'Ringing...');
              }

              final answers = callData['answers'];
              final answerData =
                  callData['answer'] ??
                  (answers is Map
                      ? answers[widget.otherParticipant.uid]
                      : null);
              AppLogger.debug("[WEBRTC_TRACE_8] [$_platform] Call update received | callId=$_callId | status=${callData['status']} | hasAnswer=${callData['answer'] != null} | hasAnswers=${answers != null} | answerDataNull=${answerData == null} | remoteAnswerApplied=$_remoteAnswerApplied | answerDataType=${answerData?.runtimeType} | answerKeys=${answerData is Map ? answerData.keys.toList() : 'N/A'}");
              if ((callData['status'] == 'accepted' ||
                      callData['status'] == 'active') &&
                  answerData != null &&
                  !_remoteAnswerApplied) {
                AppLogger.debug(
                  "[CallScreen] [ANSWER_RECEIVED] Answer SDP received from RTDB",
                );
                // Stop outgoing ringtone when answered
                await _stopRingtone();
                _cancelCallTimeout();

                final answerMap = Map<String, dynamic>.from(answerData as Map);
                AppLogger.debug("[WEBRTC_TRACE_8a] [$_platform] Answer parsed from RTDB | callId=$_callId | answerKeys=${answerMap.keys.toList()} | sdpLength=${answerMap['sdp']?.toString().length ?? 0} | type=${answerMap['type']}");
                var answer = RTCSessionDescription(
                  answerMap['sdp'],
                  answerMap['type'],
                );
                AppLogger.debug(
                  "[CallScreen] [callId: $_callId] [read success] Setting remote description from receiver's answer SDP",
                );
                AppLogger.debug("[WEBRTC_TRACE_9] [$_platform] setRemoteDescription(answer) STARTING | callId=$_callId | signalingState=${_peerConnection?.signalingState}");
                try {
                  await _setRemoteDescriptionWithTrace(
                    answer,
                    source: 'outgoing-answer',
                  );
                  AppLogger.debug("[WEBRTC_TRACE_9] [$_platform] setRemoteDescription(answer) SUCCEEDED | callId=$_callId | signalingState=${_peerConnection?.signalingState} | iceConnectionState=${_peerConnection?.iceConnectionState} | connectionState=${_peerConnection?.connectionState}");
                } catch (e) {
                  AppLogger.debug("[WEBRTC_TRACE_9] [$_platform] setRemoteDescription(answer) FAILED | callId=$_callId | error=$e");
                  return;
                }
                _remoteAnswerApplied = true;
                AppLogger.debug(
                  "[CallScreen] [SET_REMOTE_DESCRIPTION_SUCCESS] Caller applied remote answer SDP successfully",
                );
                if (mounted) setState(() => _callStatus = 'Connecting...');
                AppLogger.debug("[WEBRTC_TRACE_DIAG] [$_platform] POST-ANSWER STATE DUMP | callId=$_callId | remoteDescriptionSet=$_remoteDescriptionSet | remoteAnswerApplied=$_remoteAnswerApplied | pendingIceCandidates=${_pendingRemoteIceCandidates.length} | signalingState=${_peerConnection?.signalingState} | connectionState=${_peerConnection?.connectionState} | iceConnectionState=${_peerConnection?.iceConnectionState}");
                AppLogger.debug(
                  "[CallScreen] [callId: $_callId] Remote description set from answer. Waiting for WebRTC connected state.",
                );
              } else if (callData['status'] == 'rejected' ||
                  callData['status'] == 'ended') {
                AppLogger.debug(
                  "[CallScreen] [callId: $_callId] Call ended/rejected by remote. Popping call screen.",
                );
                await _leaveCallScreen();
              }
            }
          },
          onError: (err) {
            AppLogger.error(
              "[CallScreen] [callId: $_callId] Error in outgoing call updates listener: $err",
            );
          },
        );
  }

  // ---------------------------------------------------------------------------
  // Incoming call — Phase 1: Ringing (wait for user to accept)
  // ---------------------------------------------------------------------------
  Future<void> _handleIncomingCall() async {
    AppLogger.debug(
      "[CallScreen] _handleIncomingCall() starting — Phase 1: Ringing UI",
    );
    final callService = Provider.of<CallService>(context, listen: false);

    // Start incoming ringtone
    await _startIncomingRingtone();

    // Start call timeout
    _startCallTimeout();

    AppLogger.debug(
      "[CallScreen] [callId: $_callId] [read success] Attaching call updates listener for incoming call at RTDB path: /calls/$_callId",
    );
    _callSubscription?.cancel();
    _callSubscription = callService
        .listenForCallUpdates(_callId)
        .listen(
          (event) async {
            final snapshot = event.snapshot;
            AppLogger.debug(
              "[CallScreen] [callId: $_callId] [read success] Call update received (incoming): snapshot exists = ${snapshot.exists}",
            );

            if (!snapshot.exists) {
              AppLogger.debug(
                "[CallScreen] [callId: $_callId] Call node deleted by caller. Ending call.",
              );
              await _leaveCallScreen();
              return;
            }

            final data = snapshot.value;
            if (data != null && data is Map) {
              final callData = Map<String, dynamic>.from(data);
              AppLogger.debug(
                "[CallScreen] [callId: $_callId] [read success] Call status: ${callData['status']}",
              );

              if (callData['status'] == 'ringing' &&
                  _callStatus == 'Calling...' &&
                  mounted) {
                setState(() => _callStatus = 'Ringing...');
              }

              if (callData['status'] == 'rejected' ||
                  callData['status'] == 'ended') {
                AppLogger.debug(
                  "[CallScreen] [callId: $_callId] Call rejected/ended by caller. Popping call screen.",
                );
                await _leaveCallScreen();
              }
            }
          },
          onError: (err) {
            AppLogger.error(
              "[CallScreen] [callId: $_callId] Error in incoming call updates listener: $err",
            );
          },
        );

    // NOTE: We do NOT set remote description or create answer here.
    // That happens in _acceptIncomingCall() when the user taps Accept.
  }

  // ---------------------------------------------------------------------------
  // Incoming call — Phase 2: User accepted → create answer & connect
  // ---------------------------------------------------------------------------
  Future<void> _acceptIncomingCall() async {
    CallDebugService.log('CALL_ACCEPT', data: {'callId': _callId});
    AppLogger.debug(
      "[CallScreen] [CALL_ACCEPTED] User accepted incoming call. Phase 2: User accepted, creating answer",
    );
    final callService = Provider.of<CallService>(context, listen: false);
    final currentUser = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).appUser!;

    // Stop incoming ringtone and native incoming ring status/vibration
    await _stopRingtone();
    _cancelCallTimeout();
    CallManager.instance.updateCallStatus('connecting');

    setState(() {
      _isCallAccepted = true;
      _callStatus = 'Connecting...';
    });

    Map<String, dynamic>? offerPayload = widget.initialOffer;
    AppLogger.debug("[WEBRTC_TRACE_3a] [$_platform] Accept incoming call | callId=$_callId | hasInitialOffer=${widget.initialOffer != null} | initialOfferKeys=${widget.initialOffer?.keys.toList()} | sdpLength=${widget.initialOffer?['sdp']?.toString().length ?? 0}");
    if (offerPayload == null) {
      AppLogger.debug(
        "[CallScreen] [callId: $_callId] initialOffer missing, fetching current call offer from RTDB",
      );
      final snapshot = await callService.getCallData(_callId);
      if (snapshot.exists && snapshot.value is Map) {
        final callData = Map<String, dynamic>.from(snapshot.value as Map);
        final offers = callData['offers'];
        final remoteOffer =
            callData['offer'] ??
            (offers is Map ? offers[currentUser.uid] : null);
        if (remoteOffer is Map) {
          offerPayload = Map<String, dynamic>.from(remoteOffer);
        }
      }
    }

    if (offerPayload != null) {
      var offer = RTCSessionDescription(
        offerPayload['sdp'],
        offerPayload['type'],
      );
      AppLogger.debug(
        "[CallScreen] [callId: $_callId] [read success] Initial offer SDP parsed successfully. Setting remote description.",
      );
      AppLogger.debug("[WEBRTC_TRACE_4] [$_platform] setRemoteDescription(offer) STARTING | callId=$_callId | offerType=${offer.type} | sdpLength=${offer.sdp?.length ?? 0} | signalingState=${_peerConnection?.signalingState}");
      await _setRemoteDescriptionWithTrace(offer, source: 'incoming-offer');
      AppLogger.debug("[WEBRTC_TRACE_4] [$_platform] setRemoteDescription(offer) SUCCEEDED | callId=$_callId | signalingState=${_peerConnection?.signalingState}");
      AppLogger.debug(
        "[CallScreen] [SET_REMOTE_DESCRIPTION_SUCCESS] Receiver applied remote offer SDP successfully",
      );
      AppLogger.debug(
        "[CallScreen] [callId: $_callId] Remote description set from initial offer",
      );

      AppLogger.debug(
        "[CallScreen] [callId: $_callId] [answer creation] Generating WebRTC answer SDP",
      );
      final Map<String, dynamic> sdpConstraints = {
        'mandatory': {
          'OfferToReceiveAudio': true,
          'offerToReceiveAudio': true,
          'OfferToReceiveVideo': widget.isVideo,
          'offerToReceiveVideo': widget.isVideo,
        },
        'optional': [],
      };
      RTCSessionDescription answer = await _peerConnection!.createAnswer(sdpConstraints);
      AppLogger.debug("[WEBRTC_TRACE_5] [$_platform] createAnswer() succeeded | callId=$_callId | type=${answer.type} | sdpLength=${answer.sdp?.length ?? 0}");
      AppLogger.debug("[DEBUG_LOG] createAnswer() succeeded");
      await _peerConnection!.setLocalDescription(answer);
      AppLogger.debug("[WEBRTC_TRACE_6] [$_platform] setLocalDescription(answer) succeeded | callId=$_callId | signalingState=${_peerConnection?.signalingState}");
      AppLogger.debug("[DEBUG_LOG] setLocalDescription() succeeded for Answer");
      AppLogger.debug(
        "[CallScreen] [ANSWER_CREATED] WebRTC answer generated and local description set.",
      );

      AppLogger.debug(
        "[CallScreen] [callId: $_callId] [write] Writing answer SDP and accepting call on RTDB path: /calls/$_callId",
      );
      try {
        final answerPayload = answer.toMap();
        AppLogger.debug("[WEBRTC_TRACE_7] [$_platform] Uploading answer to RTDB | callId=$_callId | path=/calls/$_callId | answerKeys=${answerPayload.keys.toList()} | sdpLength=${answerPayload['sdp']?.toString().length ?? 0} | type=${answerPayload['type']}");
        await callService.acceptCall(
          _callId,
          currentUser.uid, // receiverUid
          answerPayload,
        );
        AppLogger.debug("[WEBRTC_TRACE_7] [$_platform] Answer uploaded to RTDB SUCCEEDED | callId=$_callId");
        AppLogger.debug(
          "[CallScreen] [ANSWER_WRITTEN] acceptCall completed successfully in RTDB.",
        );
      } catch (e) {
        AppLogger.debug("[WEBRTC_TRACE_7] [$_platform] Answer upload FAILED | callId=$_callId | error=$e");
        AppLogger.error(
          "[CallScreen] [callId: $_callId] [write failed] acceptCall failed: $e",
        );
        return;
      }
      if (mounted) setState(() => _callStatus = 'Connecting...');
      
      // Start listening for remote ICE candidates AFTER local description (SDP Answer) is applied
      _listenForIceCandidates();

      AppLogger.debug("[WEBRTC_TRACE_DIAG] [$_platform] POST-ACCEPT STATE DUMP | callId=$_callId | remoteDescriptionSet=$_remoteDescriptionSet | remoteAnswerApplied=$_remoteAnswerApplied | pendingIceCandidates=${_pendingRemoteIceCandidates.length} | signalingState=${_peerConnection?.signalingState} | connectionState=${_peerConnection?.connectionState} | iceConnectionState=${_peerConnection?.iceConnectionState}");
      AppLogger.debug(
        "[CallScreen] [callId: $_callId] Answer sent to RTDB. Waiting for WebRTC connected state.",
      );
    } else {
      AppLogger.error(
        "[CallScreen] [callId: $_callId] _acceptIncomingCall() initialOffer is null!",
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Incoming call — Reject
  // ---------------------------------------------------------------------------
  Future<void> _rejectIncomingCall() async {
    CallDebugService.log('CALL_REJECT', data: {'callId': _callId});
    AppLogger.debug(
      "[CallScreen] _rejectIncomingCall() — User rejected incoming call",
    );
    await _stopRingtone();
    _cancelCallTimeout();

    final callService = Provider.of<CallService>(context, listen: false);
    final currentUser = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).appUser!;

    await callService.rejectCall(_callId, currentUser.uid);
    AppLogger.debug(
      "[CallScreen] [callId: $_callId] Call rejected successfully",
    );

    if (mounted) {
      _leaveCallScreen();
    }
  }

  // ---------------------------------------------------------------------------
  // ICE candidates
  // ---------------------------------------------------------------------------
  void _listenForIceCandidates() {
    AppLogger.debug(
      "[CallScreen] [callId: $_callId] [ICE candidate read success] _listenForIceCandidates() starting. Listening to RTDB path: /calls/$_callId/candidates/${widget.otherParticipant.uid}",
    );
    final callService = Provider.of<CallService>(context, listen: false);

    // RTDB onChildAdded stream — each event is a single candidate
    _iceSubscription?.cancel();
    _iceSubscription = callService
        .getIceCandidates(_callId, widget.otherParticipant.uid)
        .listen(
          (event) {
            final snapshot = event.snapshot;
            AppLogger.debug(
              "[CallScreen] [callId: $_callId] [ICE candidate read success] candidate childAdded fired",
            );
            final data = snapshot.value;
            if (data != null && data is Map) {
              final candidateMap = Map<String, dynamic>.from(data);
              AppLogger.debug("[WEBRTC_TRACE_12_16] [$_platform] ICE candidate received from RTDB | callId=$_callId | remoteUid=${widget.otherParticipant.uid} | candidateKeys=${candidateMap.keys.toList()} | sdpMid=${candidateMap['sdpMid']} | sdpMLineIndex=${candidateMap['sdpMLineIndex'] ?? candidateMap['sdpMlineIndex']} | candidate=${candidateMap['candidate']?.toString().substring(0, (candidateMap['candidate']?.toString().length ?? 0) > 80 ? 80 : (candidateMap['candidate']?.toString().length ?? 0))}...");
              AppLogger.debug("[DEBUG_LOG] ICE receive: ${candidateMap['candidate']}");
              AppLogger.debug(
                "[CallScreen] [callId: $_callId] [ICE candidate read success] candidate data: ${candidateMap['candidate']?.toString().substring(0, candidateMap['candidate']!.toString().length > 30 ? 30 : candidateMap['candidate']!.toString().length)}...",
              );
              unawaited(
                _applyRemoteIceCandidate(
                  _candidateFromMap(candidateMap),
                  source: 'rtdb:${widget.otherParticipant.uid}',
                ),
              );
              AppLogger.debug(
                "[CallScreen] [ICE_CANDIDATE_RECEIVED] candidate queued/applied to peer connection",
              );
            }
          },
          onError: (err) {
            AppLogger.error(
              "[CallScreen] [callId: $_callId] Error in ICE candidate stream: $err",
            );
          },
        );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------
  Widget _buildFullscreenView() {
    final opacity = (!_isCallAccepted || _controlsVisible) ? 1.0 : 0.0;
    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final screenHeight = mediaQuery.size.height;
    final double pipWidth = 110.0;
    final double pipHeight = 160.0;
    final double minX = 16.0;
    final double maxX = (screenWidth - pipWidth - 16.0).clamp(minX, double.infinity);
    final double minY = mediaQuery.padding.top + 50.0;
    final double maxY = (screenHeight - pipHeight - mediaQuery.padding.bottom - 110.0).clamp(minY, double.infinity);

    _pipX ??= maxX;
    _pipY ??= minY + 20.0;

    final currentPipX = _pipX!.clamp(minX, maxX);
    final currentPipY = _pipY!.clamp(minY, maxY);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        AppLogger.debug("[CallScreen] System back button intercepted, minimizing call");
        CallManager.instance.minimize();
      },
      child: Scaffold(
        backgroundColor: kDarkBackgroundColor,
        body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          if (widget.isVideo && _isGenuinelyConnected) {
            setState(() {
              _controlsVisible = !_controlsVisible;
            });
            if (_controlsVisible) {
              _resetControlsTimer();
            } else {
              _controlsTimer?.cancel();
            }
          }
        },
        child: Stack(
          children: [

            // Video renderers (only when call is accepted and it's video)
            if (widget.isVideo && _isCallAccepted)
              Positioned.fill(
                child: _isVideoEnabled
                    ? RTCVideoView(_remoteRenderer)
                    : Container(
                        color: Colors.black,
                        child: const Center(
                          child: Icon(
                            Icons.videocam_off,
                            color: Colors.white38,
                            size: 80,
                          ),
                        ),
                      ),
              ),

            // Local video picture-in-picture (PiP) - Draggable with snap-to-edge
            if (widget.isVideo && _isCallAccepted)
              Positioned(
                left: currentPipX,
                top: currentPipY,
                child: AnimatedOpacity(
                  opacity: _controlsVisible ? 1.0 : 0.85,
                  duration: const Duration(milliseconds: 300),
                  child: GestureDetector(
                    onTap: () {
                      setState(() => _isFrontCamera = !_isFrontCamera);
                      _localStream?.getVideoTracks().forEach((track) {
                        Helper.switchCamera(track);
                      });
                      _resetControlsTimer();
                    },
                    onPanUpdate: (details) {
                      setState(() {
                        _pipX = (_pipX! + details.delta.dx).clamp(minX, maxX);
                        _pipY = (_pipY! + details.delta.dy).clamp(minY, maxY);
                      });
                    },
                    onPanEnd: (details) {
                      final midX = screenWidth / 2;
                      setState(() {
                        if ((_pipX! + pipWidth / 2) < midX) {
                          _pipX = minX;
                        } else {
                          _pipX = maxX;
                        }
                      });
                    },
                    child: Container(
                      height: pipHeight,
                      width: pipWidth,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white38, width: 1.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.4),
                            blurRadius: 8,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: _isVideoEnabled
                            ? RTCVideoView(_localRenderer, mirror: _isFrontCamera)
                            : Container(
                                color: Colors.black87,
                                child: const Center(
                                  child: Icon(
                                    Icons.videocam_off,
                                    color: Colors.white54,
                                    size: 26,
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),

            // Header Info for incoming / audio call or active call
            if (!_isCallAccepted || !widget.isVideo)
              SafeArea(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Column(
                    children: [
                      const SizedBox(height: 30),
                      Text(
                        widget.isVideo ? 'Video Call' : 'Voice Call',
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 30),
                      UserAvatar(
                        radius: 60,
                        imageUrl: widget.otherParticipant.photoUrl,
                        name: widget.otherParticipant.displayName,
                      ),
                      const SizedBox(height: 20),
                      Text(
                        widget.otherParticipant.displayName ?? 'User',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _callStatus == 'Connected'
                            ? _formatDuration(_callDuration)
                            : _callStatus,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Top Bar Overlay during active Video Call
            if (_isCallAccepted && widget.isVideo)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AnimatedOpacity(
                  opacity: opacity,
                  duration: const Duration(milliseconds: 300),
                  child: IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(20, 50, 20, 30),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.black.withOpacity(0.6),
                            Colors.transparent,
                          ],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.otherParticipant.displayName ?? 'User',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _callStatus == 'Connected'
                                ? _formatDuration(_callDuration)
                                : _callStatus,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 15,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Controls (Incoming accept/reject or active call controls)
            Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 40),
                decoration: widget.isVideo && _isCallAccepted
                    ? BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.transparent,
                            Colors.black.withOpacity(0.6),
                          ],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                      )
                    : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // --- INCOMING CALL: Accept/Reject buttons (before user accepts) ---
                    if (widget.isIncoming && !_isCallAccepted)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          // Reject button
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildCallAction(
                                icon: Icons.call_end,
                                color: Colors.red,
                                onTap: _rejectIncomingCall,
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Decline',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                          // Accept button
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildCallAction(
                                icon: widget.isVideo
                                    ? Icons.videocam
                                    : Icons.call,
                                color: Colors.green,
                                onTap: _acceptIncomingCall,
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Accept',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),

                    // --- ACTIVE CALL: WhatsApp-style controls ---
                    if (_isCallAccepted) ...[
                      // Voice Call Controls Row (Always visible, clean, no video buttons)
                      if (!widget.isVideo)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            // 1. Mute button
                            _buildCallAction(
                              icon: _isMuted ? Icons.mic_off : Icons.mic,
                              color: _isMuted ? Colors.white : Colors.white24,
                              iconColor: _isMuted ? Colors.black : Colors.white,
                              onTap: () {
                                setState(() => _isMuted = !_isMuted);
                                _localStream?.getAudioTracks().forEach((
                                  track,
                                ) {
                                  track.enabled = !_isMuted;
                                });
                                CallManager.instance.updateMuteStatus(
                                  _isMuted,
                                );
                              },
                            ),
                            // 2. Audio Route Selector (Speaker, Earpiece, Bluetooth)
                            _buildCallAction(
                              icon: _isSpeakerOn
                                  ? Icons.volume_up
                                  : Icons.phone_in_talk,
                              color: _isSpeakerOn
                                  ? Colors.white
                                  : Colors.white24,
                              iconColor: _isSpeakerOn
                                  ? Colors.black
                                  : Colors.white,
                              onTap: () {
                                _showAudioRouteSelector(context);
                              },
                            ),
                            // 3. End call button (red, accessible)
                            _buildCallAction(
                              icon: Icons.call_end,
                              color: Colors.red,
                              iconColor: Colors.white,
                              onTap: () async {
                                AppLogger.debug(
                                  "[CallScreen] End call button pressed (voice)",
                                );
                                await _leaveCallScreen();
                              },
                            ),
                          ],
                        ),

                      // Video Call Controls Row (Auto-hiding after 5s)
                      if (widget.isVideo)
                        AnimatedOpacity(
                          opacity: opacity,
                          duration: const Duration(milliseconds: 300),
                          child: IgnorePointer(
                            ignoring: !_controlsVisible,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                // 1. Video toggle button
                                _buildCallAction(
                                  icon: _isVideoEnabled
                                      ? Icons.videocam
                                      : Icons.videocam_off,
                                  color: _isVideoEnabled
                                      ? Colors.white24
                                      : Colors.white,
                                  iconColor: _isVideoEnabled
                                      ? Colors.white
                                      : Colors.black,
                                  onTap: () {
                                    setState(
                                      () => _isVideoEnabled = !_isVideoEnabled,
                                    );
                                    _localStream?.getVideoTracks().forEach(
                                      (t) => t.enabled = _isVideoEnabled,
                                    );
                                    _resetControlsTimer();
                                  },
                                ),
                                // 2. Camera Switch button
                                _buildCallAction(
                                  icon: Icons.cameraswitch,
                                  color: Colors.white24,
                                  iconColor: Colors.white,
                                  onTap: () {
                                    setState(
                                      () => _isFrontCamera = !_isFrontCamera,
                                    );
                                    _localStream?.getVideoTracks().forEach((
                                      track,
                                    ) {
                                      Helper.switchCamera(track);
                                    });
                                    _resetControlsTimer();
                                  },
                                ),
                                // 3. Mute button
                                _buildCallAction(
                                  icon: _isMuted ? Icons.mic_off : Icons.mic,
                                  color: _isMuted ? Colors.white : Colors.white24,
                                  iconColor: _isMuted
                                      ? Colors.black
                                      : Colors.white,
                                  onTap: () {
                                    setState(() => _isMuted = !_isMuted);
                                    _localStream?.getAudioTracks().forEach((
                                      track,
                                    ) {
                                      track.enabled = !_isMuted;
                                    });
                                    CallManager.instance.updateMuteStatus(
                                      _isMuted,
                                    );
                                    _resetControlsTimer();
                                  },
                                ),
                                // 4. Audio Route Selector (Speaker, Bluetooth, Earpiece)
                                _buildCallAction(
                                  icon: _isSpeakerOn
                                      ? Icons.volume_up
                                      : Icons.bluetooth,
                                  color: _isSpeakerOn
                                      ? Colors.white
                                      : Colors.white24,
                                  iconColor: _isSpeakerOn
                                      ? Colors.black
                                      : Colors.white,
                                  onTap: () {
                                    _showAudioRouteSelector(context);
                                  },
                                ),
                                // 5. End call button (red)
                                _buildCallAction(
                                  icon: Icons.call_end,
                                  color: Colors.red,
                                  iconColor: Colors.white,
                                  onTap: () async {
                                    AppLogger.debug(
                                      "[CallScreen] End call button pressed (video)",
                                    );
                                    await _leaveCallScreen();
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            // Minimize button (placed at the bottom of the Stack to render on top of video)
            Positioned(
              top: 50,
              left: 20,
              child: SafeArea(
                child: AnimatedOpacity(
                  opacity: (!widget.isVideo || _controlsVisible) ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 300),
                  child: IgnorePointer(
                    ignoring: widget.isVideo && !_controlsVisible,
                    child: CircleAvatar(
                      backgroundColor: Colors.black45,
                      radius: 20,
                      child: IconButton(
                        icon: const Icon(
                          Icons.keyboard_arrow_down,
                          color: Colors.white,
                        ),
                        onPressed: () {
                          CallManager.instance.minimize();
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

  void _showAudioRouteSelector(BuildContext context) {
    _resetControlsTimer();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E2C34) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  height: 4,
                  width: 40,
                  decoration: BoxDecoration(
                    color: Colors.grey[400],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'Select Audio Route',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.phone_android),
                  title: const Text('Earpiece'),
                  trailing: !_isSpeakerOn
                      ? const Icon(Icons.check, color: kPrimaryColor)
                      : null,
                  onTap: () {
                    setState(() => _isSpeakerOn = false);
                    Helper.setSpeakerphoneOn(false);
                    Navigator.pop(context);
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(content: Text('Routed to Earpiece')),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.volume_up),
                  title: const Text('Speakerphone'),
                  trailing: _isSpeakerOn
                      ? const Icon(Icons.check, color: kPrimaryColor)
                      : null,
                  onTap: () {
                    setState(() => _isSpeakerOn = true);
                    Helper.setSpeakerphoneOn(true);
                    Navigator.pop(context);
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(content: Text('Routed to Speakerphone')),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.bluetooth),
                  title: const Text('Bluetooth Audio Device'),
                  onTap: () {
                    setState(() => _isSpeakerOn = false);
                    Helper.setSpeakerphoneOn(false);
                    Navigator.pop(context);
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(
                        content: Text('Routed to Bluetooth Device'),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCallAction({
    required IconData icon,
    required Color color,
    Color iconColor = Colors.white,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 60,
        width: 60,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: Icon(icon, color: iconColor, size: 30),
      ),
    );
  }

  // --- NEW: Minimization, Dragging, Snap & Overlay layouts ---
  late double _dragX;
  late double _dragY;
  bool _isDragging = false;

  @override
  Future<bool> didPopRoute() async {
    final callManager = CallManager.instance;
    final currentRoute = ModalRoute.of(context)?.settings.name ?? 'unknown';
    AppLogger.debug(
      "[CallScreen] didPopRoute() intercepted back press | currentRoute: $currentRoute | context type: ${context.runtimeType}",
    );
    if (callManager.isCallActive && !callManager.isMinimized) {
      AppLogger.debug(
        "[CallScreen] Back button pressed in call via didPopRoute, minimizing inside app",
      );
      callManager.minimize();
      return true; // Intercepted
    }
    return false; // Propagate to underlying screens/system
  }

  @override
  Widget build(BuildContext context) {
    final callManager = CallManager.instance;
    return AnimatedBuilder(
      animation: callManager,
      builder: (context, child) {
        if (callManager.isInSystemPiP) {
          return _buildSystemPiPView();
        }
        if (callManager.isMinimized) {
          // Wrapped in Stack so the rest of the Overlay space is hit-test transparent, allowing the user to chat while calling
          return Stack(
            children: [
              _buildMinimizedView(),
            ],
          );
        }
        return _buildFullscreenView();
      },
    );
  }

  Widget _buildSystemPiPView() {
    return Container(
      color: Colors.black,
      child: widget.isVideo && _isCallAccepted && _isVideoEnabled
          ? RTCVideoView(_remoteRenderer)
          : const Center(
              child: Icon(Icons.videocam_off, color: Colors.white38, size: 80),
            ),
    );
  }

  Widget _buildMinimizedView() {
    if (widget.isVideo) {
      return _buildMinimizedVideoView();
    } else {
      return _buildMinimizedVoiceView();
    }
  }

  Widget _buildMinimizedVideoView() {
    return AnimatedPositioned(
      duration: _isDragging ? Duration.zero : const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      left: _dragX,
      top: _dragY,
      child: GestureDetector(
        onPanStart: (details) {
          setState(() {
            _isDragging = true;
          });
        },
        onPanUpdate: (details) {
          setState(() {
            _dragX += details.delta.dx;
            _dragY += details.delta.dy;
          });
          CallManager.instance.updateDragPosition(_dragX, _dragY);
        },
        onPanEnd: (details) {
          final size = MediaQuery.of(context).size;
          final middle = size.width / 2;
          // snap to left or right screen edge with padding
          final targetX = (_dragX + 60) < middle ? 16.0 : size.width - 120 - 16.0;

          double targetY = _dragY;
          if (targetY < 50) targetY = 50;
          if (targetY > size.height - 240) targetY = size.height - 240;

          setState(() {
            _isDragging = false;
            _dragX = targetX;
            _dragY = targetY;
          });
          CallManager.instance.updateDragPosition(_dragX, _dragY);
        },
        onTap: () {
          CallManager.instance.maximize();
        },
        child: Container(
          width: 120,
          height: 180,
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white30, width: 2),
            boxShadow: const [
              BoxShadow(
                color: Colors.black54,
                blurRadius: 10,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              children: [
                widget.isVideo && _isCallAccepted && _isVideoEnabled
                    ? Stack(
                        children: [
                          RTCVideoView(
                            _remoteRenderer,
                            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                          ),
                          // Corner Local Preview Window (mirror: true)
                          Positioned(
                            right: 8,
                            bottom: 8,
                            width: 32,
                            height: 48,
                            child: Container(
                              decoration: BoxDecoration(
                                border: Border.all(color: Colors.white, width: 1),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: RTCVideoView(
                                  _localRenderer,
                                  mirror: true,
                                  objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : Container(
                        color: Colors.black54,
                        child: const Center(
                          child: Icon(
                            Icons.videocam_off,
                            color: Colors.white,
                            size: 24,
                          ),
                        ),
                      ),
                // Top-Left: Close/End Call action
                Positioned(
                  top: 6,
                  left: 6,
                  child: GestureDetector(
                    onTap: () async {
                      await _leaveCallScreen();
                    },
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: Colors.red,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.call_end,
                        color: Colors.white,
                        size: 14,
                      ),
                    ),
                  ),
                ),
                // Top-Right: Expand action
                Positioned(
                  top: 6,
                  right: 6,
                  child: GestureDetector(
                    onTap: () {
                      CallManager.instance.maximize();
                    },
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.open_in_full,
                        color: Colors.white,
                        size: 14,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMinimizedVoiceView() {
    return Positioned(
      left: 10,
      right: 10,
      top: 50,
      child: GestureDetector(
        onTap: () {
          CallManager.instance.maximize();
        },
        child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(30),
          color: kPrimaryColor,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                UserAvatar(
                  radius: 20,
                  imageUrl: widget.otherParticipant.photoUrl,
                  name: widget.otherParticipant.displayName,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.otherParticipant.displayName ?? 'User',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        _callStatus == 'Connected'
                            ? 'Tap to return • ${_formatDuration(_callDuration)}'
                            : _callStatus,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(
                    _isMuted ? Icons.mic_off : Icons.mic,
                    color: Colors.white,
                    size: 20,
                  ),
                  onPressed: () {
                    setState(() {
                      _isMuted = !_isMuted;
                      _localStream?.getAudioTracks().forEach((track) {
                        track.enabled = !_isMuted;
                      });
                    });
                    CallManager.instance.updateMuteStatus(_isMuted);
                  },
                ),
                IconButton(
                  icon: const Icon(
                    Icons.call_end,
                    color: Colors.redAccent,
                    size: 20,
                  ),
                  onPressed: () async {
                    await _leaveCallScreen();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
