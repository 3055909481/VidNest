// 沉浸式播放器：iOS 风自绘控制层（media_kit / libmpv 内核），支持触屏手势与 Android TV 遥控器
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart' show NoVideoControls, Video;

import 'player_engine.dart';

import 'app_state.dart';
import 'media_utils.dart';
import 'models.dart';
import 'theme.dart';
import 'widgets.dart';

class PlayerScreen extends StatefulWidget {
  final VidNestAppState state;
  final LibraryItem item;
  final bool tvMode;
  final VoidCallback? onNextEpisode;

  const PlayerScreen({super.key, required this.state, required this.item, this.tvMode = false, this.onNextEpisode});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  VidPlayerController? _controller;
  bool _loading = true;
  String? _error;
  bool _locked = false;
  bool _controls = true;
  bool _completedHandled = false;
  double _speed = 1;
  Timer? _hideTimer;
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    final prefs = widget.state.cfg.preferences;
    _speed = prefs.rememberRate ? (prefs.rate).clamp(0.5, 3.0).toDouble() : 1.0;
    _enterImmersive();
    _init();
  }

  Future<void> _enterImmersive() async {
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (!widget.tvMode) {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
    } catch (_) {}
  }

  Future<void> _restoreSystem() async {
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      if (!widget.tvMode) await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    } catch (_) {}
  }

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ticket = await widget.state.resolveTicket(widget.item);
      final saved = widget.state.cfg.playback[widget.item.id];
      final startMs = widget.state.cfg.preferences.resumeMode == 'start' ? 0 : (saved?.positionMs ?? 0);
      // media_kit（libmpv）内核：支持 MKV/HEVC/AC3/DTS 等格式，续播起点直接交给内核
      final controller = await VidPlayerController.open(
        ticket.url,
        headers: ticket.headers,
        start: startMs > 5000 ? Duration(milliseconds: startMs) : null,
        rate: _speed,
      );
      if (!mounted) {
        controller.dispose();
        return;
      }
      _controller = controller;
      controller.addListener(_onValue);
      if (controller.value.hasError) {
        setState(() {
          _loading = false;
          _error = controller.value.errorDescription ?? '播放出错';
        });
        return;
      }
      setState(() => _loading = false);
      _scheduleHide();
      _saveTimer?.cancel();
      _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _saveProgress());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _friendly(e);
      });
    }
  }

  String _friendly(Object e) {
    var s = '$e';
    if (s.startsWith('Exception: ')) s = s.substring('Exception: '.length);
    return s;
  }

  void _onValue() {
    final v = _controller?.value;
    if (v == null) return;
    if (v.hasError && !_loading && _error == null) {
      setState(() => _error = v.errorDescription ?? '播放出错');
    }
    final completed = v.isCompleted || (v.duration > Duration.zero && v.position >= v.duration - const Duration(milliseconds: 400));
    if (completed && !_completedHandled) {
      _completedHandled = true;
      widget.state.updatePlayback(widget.item.id, v.duration.inMilliseconds, v.duration.inMilliseconds, played: true);
      if (mounted) setState(() {});
      if (widget.onNextEpisode != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onNextEpisode?.call();
        });
      }
    } else if (!completed && _completedHandled) {
      _completedHandled = false;
    }
  }

  void _saveProgress() {
    final v = _controller?.value;
    if (v == null || !v.isInitialized || v.duration <= Duration.zero) return;
    widget.state.updatePlayback(
      widget.item.id,
      v.position.inMilliseconds,
      v.duration.inMilliseconds,
      played: _completedHandled || (widget.state.cfg.preferences.autoMarkPlayed && v.position.inMilliseconds / v.duration.inMilliseconds > 0.95),
    );
  }

  @override
  void dispose() {
    _saveProgress();
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    final c = _controller;
    _controller = null;
    c?.removeListener(_onValue);
    c?.dispose();
    widget.state.saveNow();
    _restoreSystem();
    super.dispose();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (widget.tvMode) {
      final sec = widget.state.cfg.preferences.controlsHideSec.clamp(2, 30);
      _hideTimer = Timer(Duration(seconds: sec), () {
        if (mounted && (_controller?.value.isPlaying ?? false)) setState(() => _controls = false);
      });
    } else {
      _hideTimer = Timer(const Duration(seconds: 3, milliseconds: 500), () {
        if (mounted && (_controller?.value.isPlaying ?? false)) setState(() => _controls = false);
      });
    }
  }

  void _showControls() {
    if (!_controls) setState(() => _controls = true);
    _scheduleHide();
  }

  void _togglePlay() {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      c.pause();
    } else {
      if (_completedHandled) {
        _completedHandled = false;
        c.seekTo(Duration.zero);
      }
      c.play();
    }
    _showControls();
  }

  void _seekRelative(int seconds) {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final maxMs = c.value.duration.inMilliseconds;
    final next = (c.value.position.inMilliseconds + seconds * 1000).clamp(0, maxMs);
    c.seekTo(Duration(milliseconds: next));
    _showControls();
  }

  int get _seekStep => widget.state.cfg.preferences.seekSeconds.clamp(1, 120);

  void _cycleSpeed() {
    const speeds = [0.75, 1.0, 1.25, 1.5, 2.0];
    final idx = speeds.indexOf(_speed);
    final next = speeds[(idx + 1) % speeds.length];
    setState(() => _speed = next);
    _controller?.setPlaybackSpeed(next);
    if (widget.state.cfg.preferences.rememberRate) {
      unawaited(widget.state.updatePreferences((p) => p.rate = next));
    }
    _showControls();
  }

  void _onDoubleTap(TapDownDetails d, double width) {
    final x = d.localPosition.dx / width;
    if (x < 0.32) {
      _seekRelative(-_seekStep);
    } else if (x > 0.68) {
      _seekRelative(_seekStep);
    } else {
      _togglePlay();
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_error != null || _controller == null) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter || k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.mediaPlayPause) {
      _togglePlay();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind) {
      _seekRelative(-_seekStep);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaFastForward) {
      _seekRelative(_seekStep);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      _cycleSpeed();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final palette = VidPalette.of(context);
    final width = MediaQuery.of(context).size.width;
    Widget body;
    if (_loading) {
      body = _CenteredMessage(
        title: widget.item.title,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: VidColors.accent, strokeWidth: 2.6),
            SizedBox(height: 18),
            Text('正在准备播放…', style: TextStyle(color: Color(0xFF9AA4B2), fontSize: 13.5)),
          ],
        ),
      );
    } else if (_error != null) {
      body = _CenteredMessage(
        title: widget.item.title,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, color: VidColors.danger, size: 44),
            const SizedBox(height: 14),
            const Text('无法播放', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFA7B0BF), fontSize: 13, height: 1.6)),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 130,
                  child: VinPrimaryButton(label: '重试', onTap: () {
                    _controller?.dispose();
                    _controller = null;
                    _init();
                  }),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 110,
                  child: VinGhostButton(label: '返回', onTap: () => Navigator.of(context).maybePop()),
                ),
              ],
            ),
          ],
        ),
      );
    } else {
      body = _buildPlayer(context, palette, width);
    }

    final content = Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: _error == null,
        canRequestFocus: _error == null,
        skipTraversal: _error != null,
        onKeyEvent: _onKey,
        child: body,
      ),
    );
    if (widget.tvMode) return content;
    return PopScope(
      canPop: !_locked,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _locked) {
          setState(() => _locked = false);
          _showControls();
        }
      },
      child: content,
    );
  }

  Widget _buildPlayer(BuildContext context, VidPalette palette, double width) {
    // ignore: unused_local_variable
    final controller = _controller!;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_locked) {
          setState(() => _controls = !_controls);
          return;
        }
        setState(() => _controls = !_controls);
        if (_controls) _scheduleHide();
      },
      onDoubleTapDown: _locked ? null : (d) => _onDoubleTap(d, width),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: AspectRatio(
              aspectRatio: controller.value.aspectRatio == 0 ? 16 / 9 : controller.value.aspectRatio,
              child: Video(
                controller: controller.videoController,
                controls: NoVideoControls,
                fit: BoxFit.contain,
              ),
            ),
          ),
          // 顶部渐变
          IgnorePointer(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 220),
              opacity: _controls ? 1 : 0,
              child: Container(
                height: 150,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xA6000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
          ),
          // 底部渐变
          IgnorePointer(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 220),
              opacity: _controls ? 1 : 0,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  height: 210,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Color(0xD9000000), Color(0x00000000)],
                    ),
                  ),
                ),
              ),
            ),
          ),
          // 顶栏
          if (!_locked)
            AnimatedOpacity(
              duration: const Duration(milliseconds: 220),
              opacity: _controls ? 1 : 0,
              child: IgnorePointer(
                ignoring: !_controls,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 16, 0),
                    child: Row(
                      children: [
                        _glassButton(Icons.chevron_left_rounded, 30, () {
                          _saveProgress();
                          Navigator.of(context).maybePop();
                        }),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(widget.item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                              if (widget.item.year != null)
                                Text('${widget.item.year}',
                                    style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 11.5)),
                            ],
                          ),
                        ),
                        if (widget.tvMode) _speedChip(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // 中央播放/暂停
          if (!_locked)
            ValueListenableBuilder<VidPlayerValue>(
              valueListenable: controller,
              builder: (context, v, _) {
                final showCenter = !v.isPlaying || v.isBuffering || _completedHandled;
                return AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: showCenter ? 1 : 0,
                  child: IgnorePointer(
                    ignoring: !showCenter,
                    child: Center(
                      child: GestureDetector(
                        onTap: _togglePlay,
                        child: Container(
                          width: 78,
                          height: 78,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0x80202228),
                            border: Border.all(color: const Color(0x1FFFFFFF), width: 1),
                          ),
                          child: v.isBuffering && v.isPlaying
                              ? const Padding(
                                  padding: EdgeInsets.all(26),
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.4),
                                )
                              : Icon(_completedHandled ? Icons.replay_rounded : (v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                                  color: Colors.white, size: 46),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          // 底部控制条
          if (!_locked)
            AnimatedOpacity(
              duration: const Duration(milliseconds: 220),
              opacity: _controls ? 1 : 0,
              child: IgnorePointer(
                ignoring: !_controls,
                child: SafeArea(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                      child: ValueListenableBuilder<VidPlayerValue>(
                        valueListenable: controller,
                        builder: (context, v, _) {
                          final durMs = v.duration.inMilliseconds;
                          final posMs = v.position.inMilliseconds;
                          final buffered = _bufferedFraction(v, durMs);
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Text(formatClock(posMs),
                                      style: const TextStyle(color: Colors.white, fontSize: 12.5, fontFeatures: [FontFeature.tabularFigures()])),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 12),
                                      child: _ProgressBar(
                                        position: durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0,
                                        buffered: buffered,
                                        onSeekFraction: (frac) {
                                          controller.seekTo(Duration(milliseconds: (durMs * frac).round()));
                                          _showControls();
                                        },
                                      ),
                                    ),
                                  ),
                                  Text(
                                      widget.state.cfg.preferences.showRemainingTime
                                          ? '-${formatClock(((durMs - posMs) > 0 ? (durMs - posMs) : 0).toInt())}'
                                          : formatClock(durMs),
                                      style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 12.5, fontFeatures: [FontFeature.tabularFigures()])),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  _playerButton(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, _togglePlay, size: 28),
                                  _playerButton(Icons.replay_10_rounded, () => _seekRelative(-_seekStep)),
                                  _playerButton(Icons.forward_10_rounded, () => _seekRelative(_seekStep)),
                                  const Spacer(),
                                  _speedChip(),
                                  const SizedBox(width: 6),
                                  _playerButton(Icons.lock_open_rounded, () {
                                    setState(() {
                                      _locked = true;
                                      _controls = true;
                                    });
                                  }),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // 锁定状态下的解锁按钮
          if (_locked)
            Positioned(
              left: 20,
              bottom: 24,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: _controls ? 1 : 0,
                child: GestureDetector(
                  onTap: () {
                    setState(() => _locked = false);
                    _showControls();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    decoration: BoxDecoration(
                      color: const Color(0xA61C1F26),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0x1FFFFFFF), width: 0.8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock_rounded, color: Colors.white, size: 15),
                        SizedBox(width: 6),
                        Text('点击解锁', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  double _bufferedFraction(VidPlayerValue v, int durMs) {
    if (durMs <= 0) return 0;
    final end = v.buffer.inMilliseconds;
    if (end <= 0) return 0;
    return (end / durMs).clamp(0.0, 1.0);
  }

  Widget _glassButton(IconData icon, double size, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0x521C1F26),
          border: Border.all(color: const Color(0x1FFFFFFF), width: 0.8),
        ),
        child: Icon(icon, color: Colors.white, size: size),
      ),
    );
  }

  Widget _playerButton(IconData icon, VoidCallback onTap, {double size = 24}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        margin: const EdgeInsets.only(right: 4),
        decoration: const BoxDecoration(shape: BoxShape.circle),
        child: Icon(icon, color: Colors.white, size: size),
      ),
    );
  }

  Widget _speedChip() {
    return GestureDetector(
      onTap: _cycleSpeed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0x2EFFFFFF),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: const Color(0x1FFFFFFF), width: 0.8),
        ),
        child: Text(
          _speed == _speed.roundToDouble() ? '${_speed.toStringAsFixed(1)}x' : '${_speed}x',
          style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

class _CenteredMessage extends StatelessWidget {
  final String title;
  final Widget child;
  const _CenteredMessage({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(child: child),
        SafeArea(
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: GestureDetector(
                onTap: () => Navigator.of(context).maybePop(),
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(Icons.chevron_left_rounded, color: Colors.white, size: 30),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 自绘进度条：已播（白色）/ 缓冲（半透明）/ 拖动跳转
class _ProgressBar extends StatelessWidget {
  final double position;
  final double buffered;
  final ValueChanged<double> onSeekFraction;
  const _ProgressBar({required this.position, required this.buffered, required this.onSeekFraction});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        void seekTo(double dx) => onSeekFraction((dx / width).clamp(0.0, 1.0));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => seekTo(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => seekTo(d.localPosition.dx),
          child: SizedBox(
            height: 26,
            width: width,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(height: 4, decoration: BoxDecoration(color: const Color(0x3DFFFFFF), borderRadius: BorderRadius.circular(99))),
                FractionallySizedBox(
                  widthFactor: buffered.clamp(0.0, 1.0),
                  child: Container(height: 4, decoration: BoxDecoration(color: const Color(0x66FFFFFF), borderRadius: BorderRadius.circular(99))),
                ),
                FractionallySizedBox(
                  widthFactor: position.clamp(0.0, 1.0),
                  child: Container(height: 4, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(99))),
                ),
                Align(
                  alignment: Alignment((position.clamp(0.0, 1.0) * 2) - 1, 0),
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: Color(0x66000000), blurRadius: 6, offset: Offset(0, 1))],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
