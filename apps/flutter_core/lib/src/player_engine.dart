// 播放内核适配层：media_kit（libmpv）→ 供 PlayerScreen 使用的 ValueListenable 控制器。
//
// 替代 video_player（Android 默认 ExoPlayer）：
// - 支持 MKV / HEVC(H.265) / AC3 / DTS / PGS 字幕等 Emby/Jellyfin/Plex 常见封装与编码；
// - 硬解自动选择（Android 默认 vo=gpu / hwdec=auto-safe），Android 手机与 Android TV 通用；
// - 暴露的状态字段与旧 VideoPlayerValue 对齐，播放页自绘控制层几乎无需改动。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

bool _vidPlayerInited = false;

/// 初始化 libmpv 内核（幂等）。可在首帧后后台预热，也会在首次打开播放器前兜底调用，
/// 避免在 runApp 之前同步加载数十 MB native 库卡死启动画面。
void initVidPlayer() {
  if (_vidPlayerInited) return;
  MediaKit.ensureInitialized();
  _vidPlayerInited = true; // 初始化成功后才置位，失败时下次打开播放器可重试
}

/// 播放器状态快照（字段命名与旧 VideoPlayerValue 对齐，降低 UI 改动）。
@immutable
class VidPlayerValue {
  final bool isInitialized;
  final bool isPlaying;
  final bool isBuffering;
  final bool isCompleted;
  final bool hasError;
  final String? errorDescription;
  final Duration position;
  final Duration duration;
  final Duration buffer;
  final double aspectRatio;

  const VidPlayerValue({
    this.isInitialized = false,
    this.isPlaying = false,
    this.isBuffering = false,
    this.isCompleted = false,
    this.hasError = false,
    this.errorDescription,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.buffer = Duration.zero,
    this.aspectRatio = 16 / 9,
  });

  VidPlayerValue copyWith({
    bool? isInitialized,
    bool? isPlaying,
    bool? isBuffering,
    bool? isCompleted,
    bool? hasError,
    String? errorDescription,
    Duration? position,
    Duration? duration,
    Duration? buffer,
    double? aspectRatio,
  }) {
    return VidPlayerValue(
      isInitialized: isInitialized ?? this.isInitialized,
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      isCompleted: isCompleted ?? this.isCompleted,
      hasError: hasError ?? this.hasError,
      errorDescription: errorDescription ?? this.errorDescription,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      buffer: buffer ?? this.buffer,
      aspectRatio: aspectRatio ?? this.aspectRatio,
    );
  }
}

/// media_kit Player + VideoController 的轻量封装。
class VidPlayerController extends ValueNotifier<VidPlayerValue> {
  final Player _player;
  final VideoController _video;
  final List<StreamSubscription<dynamic>> _subs = [];
  bool _disposed = false;
  int? _width;
  int? _height;

  VidPlayerController._(this._player, this._video) : super(const VidPlayerValue());

  VideoController get videoController => _video;

  /// 打开网络/本地媒体并开始播放。
  /// [start] 用于续播起点（直接交给 libmpv，避免等 duration 就绪后再 seek）。
  static Future<VidPlayerController> open(
    String url, {
    Map<String, String>? headers,
    Duration? start,
    double rate = 1,
    double volume = 1,
  }) async {
    initVidPlayer();
    final player = Player();
    final video = VideoController(player);
    final controller = VidPlayerController._(player, video);
    controller._bind();
    try {
      await player.open(Media(url, httpHeaders: headers, start: start), play: true);
      if (rate > 0 && rate != 1) await player.setRate(rate);
      if (volume >= 0 && volume <= 1) await player.setVolume(volume * 100);
      controller._syncFromState();
    } catch (e) {
      controller.dispose();
      rethrow;
    }
    return controller;
  }

  void _bind() {
    _subs.add(_player.stream.position.listen((p) => _update(position: p)));
    _subs.add(_player.stream.duration.listen((d) => _update(duration: d)));
    _subs.add(_player.stream.playing.listen((p) => _update(isPlaying: p)));
    _subs.add(_player.stream.buffering.listen((b) => _update(isBuffering: b)));
    _subs.add(_player.stream.completed.listen((c) => _update(isCompleted: c)));
    _subs.add(_player.stream.buffer.listen((b) => _update(buffer: b)));
    _subs.add(_player.stream.width.listen((w) {
      _width = w;
      _update(aspectRatio: _aspectRatio());
    }));
    _subs.add(_player.stream.height.listen((h) {
      _height = h;
      _update(aspectRatio: _aspectRatio());
    }));
    _subs.add(_player.stream.error.listen((e) {
      final msg = e.trim();
      if (msg.isEmpty) return;
      _update(hasError: true, errorDescription: msg);
    }));
  }

  void _syncFromState() {
    final s = _player.state;
    _width = s.width;
    _height = s.height;
    _update(
      isInitialized: true,
      isPlaying: s.playing,
      isBuffering: s.buffering,
      isCompleted: s.completed,
      position: s.position,
      duration: s.duration,
      buffer: s.buffer,
      aspectRatio: _aspectRatio(),
    );
  }

  double _aspectRatio() {
    final w = _width, h = _height;
    if (w != null && h != null && w > 0 && h > 0) return w / h;
    return 16 / 9;
  }

  void _update({
    bool? isInitialized,
    bool? isPlaying,
    bool? isBuffering,
    bool? isCompleted,
    bool? hasError,
    String? errorDescription,
    Duration? position,
    Duration? duration,
    Duration? buffer,
    double? aspectRatio,
  }) {
    if (_disposed) return;
    value = value.copyWith(
      isInitialized: isInitialized,
      isPlaying: isPlaying,
      isBuffering: isBuffering,
      isCompleted: isCompleted,
      hasError: hasError,
      errorDescription: errorDescription,
      position: position,
      duration: duration,
      buffer: buffer,
      aspectRatio: aspectRatio,
    );
  }

  Future<void> play() async {
    if (_disposed) return;
    try {
      await _player.play();
    } catch (_) {}
  }

  Future<void> pause() async {
    if (_disposed) return;
    try {
      await _player.pause();
    } catch (_) {}
  }

  Future<void> seekTo(Duration position) async {
    if (_disposed) return;
    final target = position < Duration.zero ? Duration.zero : position;
    _update(position: target);
    try {
      await _player.seek(target);
    } catch (_) {}
  }

  Future<void> setPlaybackSpeed(double rate) async {
    if (_disposed) return;
    try {
      await _player.setRate(rate);
    } catch (_) {}
  }

  /// 音量范围 0.0–1.0（media_kit 内部为 0–100）。
  Future<void> setVolume(double volume) async {
    if (_disposed) return;
    try {
      await _player.setVolume(volume.clamp(0.0, 1.0) * 100);
    } catch (_) {}
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    // Player.dispose 异步释放 libmpv 资源；不阻塞同步的 dispose 调用
    unawaited(_player.dispose());
    super.dispose();
  }
}
