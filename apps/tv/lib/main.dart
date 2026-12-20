import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'api.dart';

void main() {
  runApp(const VidNestTvApp());
}

class VidNestTvApp extends StatelessWidget {
  const VidNestTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VidNest TV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF2D6CDF),
        useMaterial3: true,
      ),
      home: const LoginPage(),
    );
  }
}

String defaultServer() {
  if (kIsWeb) return 'http://127.0.0.1:8080';
  if (defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:8080';
  return 'http://127.0.0.1:8080';
}

/// 大屏可聚焦卡片：遥控器方向键遍历 + 获得焦点高亮放大
class TvFocusCard extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  final double width;
  final double height;
  final bool autofocus;

  const TvFocusCard({
    super.key,
    required this.child,
    required this.onTap,
    this.width = 260,
    this.height = 160,
    this.autofocus = false,
  });

  @override
  State<TvFocusCard> createState() => _TvFocusCardState();
}

class _TvFocusCardState extends State<TvFocusCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: _focused ? 1.06 : 1.0,
      duration: const Duration(milliseconds: 120),
      child: Focus(
        autofocus: widget.autofocus,
        onFocusChange: (f) => setState(() => _focused = f),
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.select ||
                  event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              color: const Color(0xFF1B1F26),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _focused ? const Color(0xFF4D8DFF) : const Color(0xFF2C323D),
                width: _focused ? 3 : 1,
              ),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final TextEditingController _server = TextEditingController(text: defaultServer());
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _submit(bool register) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = ApiClient(baseUrl: _server.text.trim(), deviceId: 'flutter-tv-${_username.text.trim()}');
      if (register) {
        await api.register(_username.text.trim(), _password.text);
      } else {
        await api.login(_username.text.trim(), _password.text);
      }
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => TvHomePage(api: api)),
      );
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('VidNest TV',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 36, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                const Text('大屏媒体中心',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54, fontSize: 14)),
                const SizedBox(height: 24),
                TextField(
                  controller: _server,
                  style: const TextStyle(fontSize: 16),
                  decoration: const InputDecoration(labelText: '服务器地址'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _username,
                  autofocus: true,
                  style: const TextStyle(fontSize: 16),
                  decoration: const InputDecoration(labelText: '用户名'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _password,
                  obscureText: true,
                  style: const TextStyle(fontSize: 16),
                  decoration: const InputDecoration(labelText: '密码'),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : () => _submit(false),
                  child: Text(_busy ? '请稍候…' : '登录'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _submit(true),
                  child: const Text('没有账号？注册'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TvHomePage extends StatefulWidget {
  final ApiClient api;
  const TvHomePage({super.key, required this.api});

  @override
  State<TvHomePage> createState() => _TvHomePageState();
}

class _TvHomePageState extends State<TvHomePage> {
  late Future<List<MediaItem>> _movies;
  late Future<List<MediaItem>> _continue;

  @override
  void initState() {
    super.initState();
    _reload();
    widget.api
        .registerDevice(widget.api.deviceId, 'TV', 'androidtv')
        .catchError((_) {});
  }

  void _reload() {
    _movies = widget.api.movies();
    _continue = widget.api.continueWatching();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(40, 28, 40, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('VidNest TV',
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  Text(widget.api.user?.username ?? '',
                      style: const TextStyle(color: Colors.white60, fontSize: 14)),
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: () async {
                      await widget.api.logout();
                      if (!context.mounted) return;
                      Navigator.of(context).pushReplacement(MaterialPageRoute(
                          builder: (_) => const LoginPage()));
                    },
                    child: const Text('退出'),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Expanded(
                child: ListView(
                  children: [
                    _sectionTitle('继续观看'),
                    FutureBuilder<List<MediaItem>>(
                      future: _continue,
                      builder: (context, snap) => _row(snap, empty: '暂无续播记录'),
                    ),
                    const SizedBox(height: 24),
                    _sectionTitle('全部电影'),
                    FutureBuilder<List<MediaItem>>(
                      future: _movies,
                      builder: (context, snap) => _row(snap, empty: '媒体库为空'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(t, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
      );

  Widget _row(AsyncSnapshot<List<MediaItem>> snap, {required String empty}) {
    if (snap.connectionState != ConnectionState.done) {
      return const SizedBox(
        height: 160,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (snap.hasError) {
      return Text('加载失败：${snap.error}', style: const TextStyle(color: Colors.redAccent));
    }
    final items = snap.data ?? const <MediaItem>[];
    if (items.isEmpty) {
      return Text(empty, style: const TextStyle(color: Colors.white54));
    }
    return SizedBox(
      height: 180,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 16),
        itemBuilder: (context, i) {
          final it = items[i];
          return TvFocusCard(
            autofocus: i == 0,
            onTap: () {
              Navigator.of(context)
                  .push(MaterialPageRoute(
                      builder: (_) => TvPlayerPage(api: widget.api, item: it)))
                  .then((_) => setState(_reload));
            },
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(it.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  Text(
                    it.kind == 'episode'
                        ? 'S${it.season ?? 0}E${it.episode ?? 0}'
                        : (it.year?.toString() ?? '电影'),
                    style: const TextStyle(fontSize: 12, color: Colors.white54),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class TvPlayerPage extends StatefulWidget {
  final ApiClient api;
  final MediaItem item;
  const TvPlayerPage({super.key, required this.api, required this.item});

  @override
  State<TvPlayerPage> createState() => _TvPlayerPageState();
}

class _TvPlayerPageState extends State<TvPlayerPage> {
  VideoPlayerController? _controller;
  PlaybackState? _state;
  Timer? _saveTimer;
  Timer? _hideControlsTimer;
  bool _ready = false;
  bool _showControls = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      _state = await widget.api.state(widget.item.id);
      final url = await widget.api.directStreamUrl(widget.item.id);
      final c = VideoPlayerController.networkUrl(Uri.parse(url));
      _controller = c;
      await c.initialize();
      final dur = c.value.duration.inMilliseconds;
      if (_state!.positionMs > 0 && dur > 0 && _state!.positionMs < dur * 0.95) {
        await c.seekTo(Duration(milliseconds: _state!.positionMs));
      }
      await c.play();
      // 大屏端也需要上报播放进度，否则手机/网页无法续播
      _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _save());
      c.addListener(_onTick);
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _onTick() {
    final c = _controller;
    if (c == null || !mounted) return;
    if (!c.value.isPlaying && !c.value.isBuffering) {
      // 结束/暂停时尽量立即落库（节流交给服务端版本控制）
      if (c.value.position.inMilliseconds > 0) _save();
    }
  }

  Future<void> _save() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final pos = c.value.position.inMilliseconds;
    final dur = c.value.duration.inMilliseconds;
    if (dur <= 0) return;
    try {
      _state = await widget.api.saveState(widget.item.id,
          positionMs: pos, durationMs: dur, version: _state?.version ?? 0, deviceId: 'flutter-tv');
    } catch (_) {
      // 版本冲突：拉取最新版本，下次上报重试
      try {
        _state = await widget.api.state(widget.item.id);
      } catch (_) {}
    }
  }

  void _togglePlay() {
    final c = _controller;
    if (c == null) return;
    setState(() {
      if (c.value.isPlaying) {
        c.pause();
      } else {
        c.play();
      }
    });
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _hideControlsTimer?.cancel();
    widget.api.stopTranscode(widget.item.id);
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) {
            if (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.space) {
              _togglePlay();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.escape ||
                event.logicalKey == LogicalKeyboardKey.goBack) {
              Navigator.of(context).maybePop();
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: () => setState(() => _showControls = !_showControls),
          child: Stack(
            children: [
              Center(
                child: _error != null
                    ? Text('播放失败：$_error', style: const TextStyle(color: Colors.redAccent))
                    : !_ready || _controller == null
                        ? const CircularProgressIndicator()
                        : AspectRatio(
                            aspectRatio: _controller!.value.aspectRatio,
                            child: VideoPlayer(_controller!),
                          ),
              ),
              if (_showControls)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 20),
                    color: Colors.black54,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(widget.item.title,
                              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
                        ),
                        IconButton(
                          iconSize: 36,
                          icon: Icon((_controller?.value.isPlaying ?? false)
                              ? Icons.pause_circle
                              : Icons.play_circle),
                          onPressed: _togglePlay,
                        ),
                        TextButton(
                          onPressed: () => Navigator.of(context).maybePop(),
                          child: const Text('返回', style: TextStyle(fontSize: 16)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
