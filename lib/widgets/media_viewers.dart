import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:dio/dio.dart';
import 'package:permission_handler/permission_handler.dart';
import '../utils/constants.dart';
import '../utils/logger.dart';

// ----------------------------------------------------
// FULL SCREEN IMAGE VIEWER
// ----------------------------------------------------
class FullScreenImageViewer extends StatelessWidget {
  final String imageUrl;
  final String name;

  const FullScreenImageViewer({
    super.key,
    required this.imageUrl,
    required this.name,
  });

  void _closeOnSwipe(BuildContext context, DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity > 700) {
      Navigator.maybePop(context);
    }
  }

  Future<void> _downloadImage(BuildContext context) async {
    try {
      // Request storage permission if needed (API < 33)
      if (Platform.isAndroid) {
        final status = await Permission.storage.request();
        if (status.isDenied) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Storage permission denied')),
            );
          }
          return;
        }
      }

      final dio = Dio();
      final String extension = imageUrl.split('?').first.split('.').last;
      final String fileName =
          'image_${DateTime.now().millisecondsSinceEpoch}.$extension';

      // On Android, download directly to public Downloads directory
      String savePath;
      if (Platform.isAndroid) {
        savePath = '/storage/emulated/0/Download/$fileName';
      } else {
        final appDocDir = await getApplicationDocumentsDirectory();
        savePath = '${appDocDir.path}/$fileName';
      }

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Downloading image...'),
            duration: Duration(seconds: 1),
          ),
        );
      }

      await dio.download(imageUrl, savePath);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved to $savePath'),
            backgroundColor: kSuccessColor,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      AppLogger.error("[FullScreenImageViewer] Download error: $e");
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Download failed: $e'),
            backgroundColor: kErrorColor,
          ),
        );
      }
    }
  }

  Future<void> _shareImage() async {
    try {
      await Share.share(imageUrl, subject: 'Share Image from AquaChat');
    } catch (e) {
      AppLogger.error("[FullScreenImageViewer] Share error: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          name,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.download, color: Colors.white),
            onPressed: () => _downloadImage(context),
          ),
          IconButton(
            icon: const Icon(Icons.share, color: Colors.white),
            onPressed: _shareImage,
          ),
        ],
      ),
      body: GestureDetector(
        onVerticalDragEnd: (details) => _closeOnSwipe(context, details),
        child: Center(
          child: InteractiveViewer(
            minScale: 0.5,
            maxScale: 4.0,
            child: Hero(
              tag: imageUrl,
              child: Image.network(
                imageUrl,
                fit: BoxFit.contain,
                loadingBuilder: (context, child, loadingProgress) {
                  if (loadingProgress == null) return child;
                  return const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  );
                },
                errorBuilder: (context, error, stackTrace) => const Icon(
                  Icons.broken_image,
                  color: Colors.white,
                  size: 60,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ----------------------------------------------------
// NATIVE VIDEO PLAYER WIDGET
// ----------------------------------------------------
class VideoPlayerWidget extends StatefulWidget {
  final String videoUrl;
  final String name;

  const VideoPlayerWidget({
    super.key,
    required this.videoUrl,
    this.name = 'Video',
  });

  @override
  State<VideoPlayerWidget> createState() => _VideoPlayerWidgetState();
}

class _VideoPlayerWidgetState extends State<VideoPlayerWidget> {
  late VideoPlayerController _controller;
  bool _isInitialized = false;
  bool _showControls = true;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl))
      ..initialize()
          .then((_) {
            setState(() {
              _isInitialized = true;
            });
            _controller.play();
          })
          .catchError((error) {
            AppLogger.error("[VideoPlayerWidget] Initialization error: $error");
          });

    // Auto hide controls after 3 seconds
    _controller.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    return '$minutes:$seconds';
  }

  Future<void> _downloadVideo() async {
    try {
      if (Platform.isAndroid) {
        await Permission.storage.request();
      }
      final dio = Dio();
      final String fileName =
          'video_${DateTime.now().millisecondsSinceEpoch}.mp4';
      String savePath = Platform.isAndroid
          ? '/storage/emulated/0/Download/$fileName'
          : '${(await getApplicationDocumentsDirectory()).path}/$fileName';

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Downloading video...'),
          duration: Duration(seconds: 1),
        ),
      );

      await dio.download(widget.videoUrl, savePath);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved to $savePath'),
            backgroundColor: kSuccessColor,
          ),
        );
      }
    } catch (e) {
      AppLogger.error("[VideoPlayerWidget] Download failed: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Download failed: $e'),
            backgroundColor: kErrorColor,
          ),
        );
      }
    }
  }

  void _closeOnSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity > 700) {
      Navigator.maybePop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          widget.name,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.download, color: Colors.white),
            onPressed: _downloadVideo,
          ),
          IconButton(
            icon: const Icon(Icons.share, color: Colors.white),
            onPressed: () => Share.share(widget.videoUrl),
          ),
        ],
      ),
      body: GestureDetector(
        onVerticalDragEnd: _closeOnSwipe,
        child: Center(
          child: _isInitialized
              ? GestureDetector(
                  onTap: () {
                    setState(() {
                      _showControls = !_showControls;
                    });
                  },
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      AspectRatio(
                        aspectRatio: _controller.value.aspectRatio,
                        child: VideoPlayer(_controller),
                      ),
                      if (_showControls) ...[
                        // Dark Overlay
                        Container(color: Colors.black38),
                        // Play Pause Center Trigger
                        IconButton(
                          iconSize: 64,
                          icon: Icon(
                            _controller.value.isPlaying
                                ? Icons.pause_circle_filled
                                : Icons.play_circle_filled,
                            color: Colors.white,
                          ),
                          onPressed: () {
                            setState(() {
                              if (_controller.value.isPlaying) {
                                _controller.pause();
                              } else {
                                _controller.play();
                              }
                            });
                          },
                        ),
                        // Bottom Progress Slider & Duration
                        Positioned(
                          bottom: 20,
                          left: 20,
                          right: 20,
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _formatDuration(_controller.value.position),
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                  Text(
                                    _formatDuration(_controller.value.duration),
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                ],
                              ),
                              VideoProgressIndicator(
                                _controller,
                                allowScrubbing: true,
                                colors: const VideoProgressColors(
                                  playedColor: kPrimaryColor,
                                  bufferedColor: Colors.white24,
                                  backgroundColor: Colors.white12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              : const CircularProgressIndicator(color: Colors.white),
        ),
      ),
    );
  }
}

// ----------------------------------------------------
// WHATSAPP-STYLE VOICE NOTES PLAYER WIDGET
// ----------------------------------------------------
class VoicePlayerWidget extends StatefulWidget {
  final String audioUrl;
  final bool isMe;

  const VoicePlayerWidget({
    super.key,
    required this.audioUrl,
    this.isMe = false,
  });

  @override
  State<VoicePlayerWidget> createState() => _VoicePlayerWidgetState();
}

class _VoicePlayerWidgetState extends State<VoicePlayerWidget> {
  final AudioPlayer _audioPlayer = AudioPlayer();
  bool _isPlaying = false;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  double _speed = 1.0;

  bool _isSourceSet = false;

  @override
  void initState() {
    super.initState();

    _audioPlayer.onDurationChanged.listen((d) {
      if (mounted) setState(() => _duration = d);
    });

    _audioPlayer.onPositionChanged.listen((p) {
      if (mounted) setState(() => _position = p);
    });

    _audioPlayer.onPlayerStateChanged.listen((state) {
      if (mounted) {
        setState(() {
          _isPlaying = state == PlayerState.playing;
        });
      }
    });

    _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _position = Duration.zero;
          _isPlaying = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _audioPlayer.dispose();
    super.dispose();
  }

  void _togglePlay() async {
    try {
      if (widget.audioUrl.isEmpty) {
        AppLogger.error("[VoicePlayerWidget] Audio URL is empty!");
        return;
      }
      if (!_isSourceSet) {
        AppLogger.debug("[VoicePlayerWidget] Lazily initializing source audio: ${widget.audioUrl}");
        await _audioPlayer.setSourceUrl(widget.audioUrl);
        _isSourceSet = true;
      }
      if (_isPlaying) {
        await _audioPlayer.pause();
      } else {
        await _audioPlayer.resume();
      }
    } catch (e) {
      AppLogger.error("[VoicePlayerWidget] Playback error: $e");
    }
  }

  void _changeSpeed() async {
    double nextSpeed = 1.0;
    if (_speed == 1.0)
      nextSpeed = 1.5;
    else if (_speed == 1.5)
      nextSpeed = 2.0;
    else
      nextSpeed = 1.0;

    await _audioPlayer.setPlaybackRate(nextSpeed);
    setState(() {
      _speed = nextSpeed;
    });
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = widget.isMe ? Colors.white : kPrimaryColor;
    final textColor = widget.isMe ? Colors.white70 : kTextSecondaryColor;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: widget.isMe
            ? kPrimaryColor.withOpacity(0.9)
            : (isDark ? kDarkSurfaceColor : Colors.grey.shade100),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          // Play Pause Button
          IconButton(
            iconSize: 32,
            icon: Icon(
              _isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
              color: accentColor,
            ),
            onPressed: _togglePlay,
          ),
          // Audio Slider
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 12,
                    ),
                    activeTrackColor: accentColor,
                    inactiveTrackColor: accentColor.withOpacity(0.2),
                    thumbColor: accentColor,
                  ),
                  child: Slider(
                    value: _position.inMilliseconds.toDouble(),
                    max: _duration.inMilliseconds > 0
                        ? _duration.inMilliseconds.toDouble()
                        : 100.0,
                    onChanged: (value) async {
                      await _audioPlayer.seek(
                        Duration(milliseconds: value.toInt()),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _formatDuration(_position),
                        style: TextStyle(color: textColor, fontSize: 10),
                      ),
                      Text(
                        _formatDuration(_duration),
                        style: TextStyle(color: textColor, fontSize: 10),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // Speed control badge
          GestureDetector(
            onTap: _changeSpeed,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: accentColor.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${_speed.toStringAsFixed(1).replaceFirst('.0', '')}x',
                style: TextStyle(
                  color: accentColor,
                  fontWeight: FontWeight.bold,
                  fontSize: 11,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
