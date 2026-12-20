import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'api.dart';

void main() {
  runApp(const VidNestApp());
}

class VidNestApp extends StatelessWidget {
  const VidNestApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VidNest',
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
      final api = ApiClient(baseUrl: _server.text.trim(), deviceId: 'flutter-mobile-${_username.text.trim()}');
      if (register) {
        await api.register(_username.text.trim(), _password.text);
      } else {
        await api.login(_username.text.trim(), _password.text);
      }
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => HomePage(api: api)),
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
          constraints: const BoxConstraints(maxWidth: 340),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('VidNest',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                const Text('个人媒体中心 · 移动端',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white60, fontSize: 12)),
                const SizedBox(height: 20),
                TextField(
                  controller: _server,
                  decoration: const InputDecoration(labelText: '服务器地址'),
                ),
                TextField(
                  controller: _username,
                  decoration: const InputDecoration(labelText: '用户名'),
                ),
                TextField(
                  controller: _password,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: '密码'),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: _busy ? null : () => _submit(false),
                  child: Text(_busy ? '请稍候…' : '登录'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _submit(true),
                  child: const Text('没有账号？注册并登录'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  final ApiClient api;
  const HomePage({super.key, required this.api});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late Future<List<MediaItem>> _movies;
  late Future<List<MediaItem>> _continue;

  @override
  void initState() {
    super.initState();
    _reload();
    widget.api
        .registerDevice(widget.api.deviceId, 'Mobile', 'flutter')
        .catchError((_) {});
  }

  void _reload() {
    _movies = widget.api.movies();
    _continue = widget.api.continueWatching();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('VidNest · ${widget.api.user?.username ?? ''}'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(_reload),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => setState(_reload),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _sectionTitle('继续观看'),
            FutureBuilder<List<MediaItem>>(
              future: _continue,
              builder: (context, snap) => _itemWrap(snap, empty: '暂无续播记录'),
            ),
            const SizedBox(height: 20),
            _sectionTitle('全部电影'),
            FutureBuilder<List<MediaItem>>(
              future: _movies,
              builder: (context, snap) => _itemWrap(snap, empty: '媒体库为空'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(t, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      );

  Widget _itemWrap(AsyncSnapshot<List<MediaItem>> snap, {required String empty}) {
    if (snap.connectionState != ConnectionState.done) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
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
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: items.map((it) => _itemCard(it)).toList(),
    );
  }

  Widget _itemCard(MediaItem it) {
    return InkWell(
      onTap: () {
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => PlayerPage(api: widget.api, item: it)))
            .then((_) => setState(_reload));
      },
      child: Container(
        width: 140,
        height: 90,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFF1B1F26),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF2C323D)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(it.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            Text(
              it.kind == 'episode'
                  ? 'S${it.season ?? 0}E${it.episode ?? 0}'
                  : (it.year?.toString() ?? '电影'),
              style: const TextStyle(fontSize: 11, color: Colors.white54),
            ),
          ],
        ),
      ),
    );
  }
}

class PlayerPage extends StatefulWidget {
  final ApiClient api;
  final MediaItem item;
  const PlayerPage({super.key, required this.api, required this.item});

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? _controller;
  Timer? _saveTimer;
  PlaybackState? _state;
  String? _error;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      _state = await widget.api.state(widget.item.id);
      final url = await widget.api.directStreamUrl(widget.item.id);
      final controller = VideoPlayerController.networkUrl(Uri.parse(url));
      _controller = controller;
      await controller.initialize();
      final dur = controller.value.duration.inMilliseconds;
      final resumeMs = _state?.positionMs ?? 0;
      if (resumeMs > 0 && dur > 0 && resumeMs < (dur * 0.95)) {
        await controller.seekTo(Duration(milliseconds: resumeMs));
      }
      await controller.play();
      _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _save());
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _save() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final pos = c.value.position.inMilliseconds;
    final dur = c.value.duration.inMilliseconds;
    if (dur <= 0) return;
    try {
      _state = await widget.api.saveState(
        widget.item.id,
        positionMs: pos,
        durationMs: dur,
        version: _state?.version ?? 0,
      );
    } catch (_) {
      // 版本冲突：拉取最新版本，下次上报重试
      try {
        _state = await widget.api.state(widget.item.id);
      } catch (_) {}
    }
  }

  Future<void> _playNext() async {
    try {
      final next = await widget.api.nextEpisode(widget.item.id);
      if (!mounted) return;
      await _save();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => PlayerPage(api: widget.api, item: next)),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('没有下一集')));
      }
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    // 退出播放页时停止转码并清理分片
    widget.api.stopTranscode(widget.item.id);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item.title),
        actions: [
          if (widget.item.kind == 'episode')
            TextButton(onPressed: _playNext, child: const Text('下一集')),
        ],
      ),
      body: Center(
        child: _error != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text('播放失败：$_error', style: const TextStyle(color: Colors.redAccent)),
              )
            : !_ready || _controller == null
                ? const CircularProgressIndicator()
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AspectRatio(
                        aspectRatio: _controller!.value.aspectRatio,
                        child: VideoPlayer(_controller!),
                      ),
                      const SizedBox(height: 12),
                      VideoProgressIndicator(_controller!, allowScrubbing: true),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            icon: Icon(_controller!.value.isPlaying
                                ? Icons.pause
                                : Icons.play_arrow),
                            onPressed: () {
                              setState(() {
                                _controller!.value.isPlaying
                                    ? _controller!.pause()
                                    : _controller!.play();
                              });
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
      ),
    );
  }
}
