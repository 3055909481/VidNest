// 本地持久化图片磁盘缓存 + 并发限流优先队列（Android 手机 / Android TV 共享）：
// - 解决 Flutter 内置 Image.network 无磁盘缓存导致每次重进应用都要从 Emby 重新拉取全部海报的问题；
// - 限制最大 4 路并发复用 Keep-Alive 连接，并支持 Hero 大图高优先级插队，避免 50 张海报同时请求挤爆服务器与老旧 TV CPU；
// - 已缓存海报首帧同步直出 Image.file，零网络等待、零闪烁；超过 100 MB 后台自动按 LRU 清理至 75 MB，兼容 8GB eMMC 老旧盒子。
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

class _FetchJob {
  final String url;
  final String key;
  final Completer<File?> completer = Completer<File?>();
  _FetchJob(this.url, this.key);
}

class VinImageCache {
  VinImageCache._();

  static bool _lowMemoryMode = false;
  static bool get lowMemoryMode => _lowMemoryMode;

  static int get _maxConcurrent => _lowMemoryMode ? 2 : 4;
  static int get _maxCacheBytes => _lowMemoryMode ? 40 * 1024 * 1024 : 100 * 1024 * 1024;
  static int get _trimTargetBytes => _lowMemoryMode ? 30 * 1024 * 1024 : 75 * 1024 * 1024;

  static Directory? _cacheDir;
  static final Set<String> _diskIndex = <String>{};
  static bool _indexLoaded = false;
  static bool _cleanupScheduled = false;

  static final Map<String, Future<File?>> _inFlight = <String, Future<File?>>{};
  static final Queue<_FetchJob> _highQueue = Queue<_FetchJob>();
  static final Queue<_FetchJob> _normalQueue = Queue<_FetchJob>();
  static int _active = 0;

  static HttpClient? _http;

  static HttpClient _client() {
    return _http ??= HttpClient()
      ..maxConnectionsPerHost = _maxConcurrent
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 15);
  }

  /// 是否已启用本地磁盘缓存（测试环境未配置目录时返回 false，自动回退 Image.network）
  static bool get enabled => _cacheDir != null;

  /// 按设备档位实时应用内存 / 磁盘 / 并发限制（低内存模式：32 MB 内存、40 MB 磁盘、2 路并发）
  static void applyMemoryProfile({required bool lowMemory, bool isTv = false}) {
    _lowMemoryMode = lowMemory;
    if (_http != null) {
      _http!.maxConnectionsPerHost = _maxConcurrent;
    }
    try {
      final cache = PaintingBinding.instance.imageCache;
      final targetBytes = lowMemory ? (32 << 20) : (isTv ? (64 << 20) : (80 << 20));
      final targetCount = lowMemory ? 100 : (isTv ? 220 : 260);
      cache.maximumSize = targetCount;
      cache.maximumSizeBytes = targetBytes;
      if (lowMemory && cache.currentSizeBytes > targetBytes) {
        cache.clear();
      }
    } catch (_) {
      // 非 Flutter Binding 环境（纯 Dart 单测）忽略
    }
    if (lowMemory && _cacheDir != null) {
      unawaited(_trimCacheIfNeeded(_cacheDir!));
    }
  }

  /// 启动时由 openAppStorage() 调用，配置持久化缓存目录并异步预热目录索引
  static void configure(Directory dir) {
    _cacheDir = dir;
    _indexLoaded = false;
    unawaited(_initDir(dir));
  }

  static Future<void> _initDir(Directory dir) async {
    try {
      if (!await dir.exists()) await dir.create(recursive: true);
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final name = entity.uri.pathSegments.isNotEmpty ? entity.uri.pathSegments.last : '';
          if (name.isNotEmpty && !name.endsWith('.tmp')) {
            _diskIndex.add(name);
          }
        }
      }
      _indexLoaded = true;
    } catch (_) {
      _indexLoaded = true;
    }
    if (!_cleanupScheduled) {
      _cleanupScheduled = true;
      Future<void>.delayed(const Duration(seconds: 15), () => unawaited(_trimCacheIfNeeded(dir)));
    }
  }

  static String _keyOf(String url) => sha1.convert(utf8.encode(url)).toString();

  static File _fileForKey(String key) => File('${_cacheDir!.path}${Platform.pathSeparator}$key');

  /// 同步检查本地磁盘是否已有该图片缓存；命中直接返回 File 供首帧秒出
  static File? peekFile(String url) {
    if (_cacheDir == null || url.isEmpty) return null;
    final key = _keyOf(url);
    if (_diskIndex.contains(key)) {
      return _fileForKey(key);
    }
    if (!_indexLoaded) {
      final f = _fileForKey(key);
      try {
        if (f.existsSync() && f.lengthSync() > 0) {
          _diskIndex.add(key);
          return f;
        }
      } catch (_) {}
    }
    return null;
  }

  /// 拉取并落盘（带去重与并发限流，Hero 背景图可置 highPriority = true 优先加载）
  static Future<File?> fetch(String url, {bool highPriority = false}) {
    if (_cacheDir == null || url.isEmpty) return Future.value(null);
    final key = _keyOf(url);
    if (_diskIndex.contains(key)) {
      return Future.value(_fileForKey(key));
    }
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final job = _FetchJob(url, key);
    final fut = job.completer.future;
    _inFlight[key] = fut;
    if (highPriority) {
      _highQueue.addLast(job);
    } else {
      _normalQueue.addLast(job);
    }
    _pump();
    return fut;
  }

  static void _pump() {
    while (_active < _maxConcurrent && (_highQueue.isNotEmpty || _normalQueue.isNotEmpty)) {
      final job = _highQueue.isNotEmpty ? _highQueue.removeFirst() : _normalQueue.removeFirst();
      _active++;
      unawaited(_runJob(job));
    }
  }

  static Future<void> _runJob(_FetchJob job) async {
    File? result;
    try {
      final dir = _cacheDir;
      if (dir != null) {
        final target = _fileForKey(job.key);
        if (await target.exists() && await target.length() > 0) {
          _diskIndex.add(job.key);
          result = target;
        } else {
          final uri = Uri.tryParse(job.url);
          if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
            final req = await _client().getUrl(uri).timeout(const Duration(seconds: 10));
            final resp = await req.close().timeout(const Duration(seconds: 12));
            if (resp.statusCode >= 200 && resp.statusCode < 300) {
              final chunks = <List<int>>[];
              var total = 0;
              await for (final chunk in resp.timeout(const Duration(seconds: 12))) {
                chunks.add(chunk);
                total += chunk.length;
                if (total > 12 * 1024 * 1024) {
                  // 单张异常大图超 12MB 放弃落盘，避免占满 TV 存储
                  chunks.clear();
                  total = 0;
                  break;
                }
              }
              if (total > 0) {
                if (!await dir.exists()) await dir.create(recursive: true);
                final tmp = File('${target.path}.tmp');
                final sink = tmp.openWrite();
                for (final c in chunks) {
                  sink.add(c);
                }
                await sink.flush();
                await sink.close();
                if (Platform.isWindows && await target.exists()) {
                  await target.delete();
                }
                await tmp.rename(target.path);
                _diskIndex.add(job.key);
                result = target;
              }
            } else {
              await resp.drain<void>();
            }
          }
        }
      }
    } catch (_) {
      result = null;
    } finally {
      _inFlight.remove(job.key);
      _active--;
      if (!job.completer.isCompleted) job.completer.complete(result);
      _pump();
    }
  }

  static Future<void> _trimCacheIfNeeded(Directory dir) async {
    try {
      if (!await dir.exists()) return;
      final files = <({File file, String name, int size, DateTime modified})>[];
      var total = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty ? entity.uri.pathSegments.last : '';
        if (name.endsWith('.tmp')) {
          try {
            await entity.delete();
          } catch (_) {}
          continue;
        }
        try {
          final st = await entity.stat();
          total += st.size;
          files.add((file: entity, name: name, size: st.size, modified: st.modified));
        } catch (_) {}
      }
      if (total <= _maxCacheBytes) return;
      files.sort((a, b) => a.modified.compareTo(b.modified));
      for (final f in files) {
        if (total <= _trimTargetBytes) break;
        try {
          await f.file.delete();
          _diskIndex.remove(f.name);
          total -= f.size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 当磁盘文件意外损坏时从索引移除并删除，下次自动重新下载
  static void evict(String url) {
    if (_cacheDir == null || url.isEmpty) return;
    final key = _keyOf(url);
    _diskIndex.remove(key);
    unawaited(_fileForKey(key).delete().catchError((_) => _fileForKey(key)));
  }

  /// 统计本地海报磁盘缓存总大小与文件数量
  static Future<({int bytes, int count})> stats() async {
    final dir = _cacheDir;
    if (dir == null) return (bytes: 0, count: 0);
    try {
      if (!await dir.exists()) return (bytes: 0, count: 0);
      var bytes = 0;
      var count = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty ? entity.uri.pathSegments.last : '';
        if (name.endsWith('.tmp')) continue;
        try {
          bytes += await entity.length();
          count++;
        } catch (_) {}
      }
      return (bytes: bytes, count: count);
    } catch (_) {
      return (bytes: 0, count: 0);
    }
  }

  /// 格式化字节数为人类可读文本（如 18.4 MB）
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// 一键清空本地海报磁盘缓存与解码内存缓存（不影响媒体库条目与服务器配置）
  static Future<void> clearAll() async {
    _diskIndex.clear();
    final dir = _cacheDir;
    if (dir != null) {
      try {
        if (await dir.exists()) {
          await for (final entity in dir.list(followLinks: false)) {
            if (entity is File) {
              try {
                await entity.delete();
              } catch (_) {}
            }
          }
        }
      } catch (_) {}
    }
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
  }
}

/// 带本地磁盘持久化缓存的图片组件：
/// - 命中本地缓存时首帧即出图，退出重进秒开海报墙；
/// - 未命中时经并发限流队列下载并自动落盘，下载完成平滑淡入。
class VinCachedImage extends StatefulWidget {
  final String url;
  final BoxFit fit;
  final double? width;
  final double? height;
  final int? cacheWidth;
  final AlignmentGeometry alignment;
  final FilterQuality filterQuality;
  final bool highPriority;
  final Widget? placeholder;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;

  const VinCachedImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.cacheWidth,
    this.alignment = Alignment.center,
    this.filterQuality = FilterQuality.low,
    this.highPriority = false,
    this.placeholder,
    this.errorBuilder,
  });

  @override
  State<VinCachedImage> createState() => _VinCachedImageState();
}

class _VinCachedImageState extends State<VinCachedImage> {
  File? _file;
  bool _failed = false;
  bool _fromNetwork = false;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant VinCachedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _resolve();
    }
  }

  void _resolve() {
    _gen++;
    _failed = false;
    _fromNetwork = false;
    if (!VinImageCache.enabled || widget.url.isEmpty) {
      _file = null;
      return;
    }
    final hit = VinImageCache.peekFile(widget.url);
    if (hit != null) {
      _file = hit;
      return;
    }
    _file = null;
    final myGen = _gen;
    final url = widget.url;
    VinImageCache.fetch(url, highPriority: widget.highPriority).then((f) {
      if (!mounted || _gen != myGen) return;
      if (f != null) {
        setState(() {
          _file = f;
          _fromNetwork = true;
        });
      } else {
        setState(() => _failed = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final fallback = widget.placeholder ?? const ColoredBox(color: Color(0xFF151A22));
    if (widget.url.isEmpty) {
      return widget.errorBuilder?.call(context, 'empty url', null) ?? fallback;
    }
    // 测试环境或未配置磁盘缓存时直接回退 Image.network
    if (!VinImageCache.enabled) {
      return Image.network(
        widget.url,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        cacheWidth: widget.cacheWidth,
        alignment: widget.alignment,
        filterQuality: widget.filterQuality,
        errorBuilder: widget.errorBuilder ?? (_, __, ___) => fallback,
      );
    }
    if (_failed) {
      return widget.errorBuilder?.call(context, 'load failed', null) ?? fallback;
    }
    final f = _file;
    if (f == null) return fallback;

    return Image.file(
      f,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      cacheWidth: widget.cacheWidth,
      alignment: widget.alignment,
      filterQuality: widget.filterQuality,
      gaplessPlayback: true,
      frameBuilder: _fromNetwork
          ? (ctx, child, frame, syncLoaded) => syncLoaded
              ? child
              : AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: child,
                )
          : null,
      errorBuilder: (ctx, err, st) {
        VinImageCache.evict(widget.url);
        return widget.errorBuilder?.call(ctx, err, st) ?? fallback;
      },
    );
  }
}
