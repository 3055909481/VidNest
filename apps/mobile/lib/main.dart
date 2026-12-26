// VidNest 移动端（Android 手机）：iOS 风格界面，不登录可用，可选登录同步
import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vidnest_core/vidnest_core.dart';

part 'mobile_home.dart';
part 'mobile_tabs.dart';
part 'mobile_settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache
    ..maximumSize = 260
    ..maximumSizeBytes = 80 << 20;
  final storage = await openAppStorage();
  final state = VidNestAppState(storage: storage);
  runApp(VidNestApp(state: state));
}

/// 应用版本：CI 构建时通过 `--dart-define=APP_VERSION=<tag>` 注入（如 1.26.5）；本地开发默认 dev
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

/// 是否启用「Cuvee 灵动」主题（由偏好设置 theme == 'cuvee' 同步驱动）
bool _mobileCuveeTheme = false;

Route<T> fadeRoute<T>(Widget page) => PageRouteBuilder<T>(
      transitionDuration: Duration(milliseconds: _mobileCuveeTheme ? 280 : 260),
      reverseTransitionDuration: Duration(milliseconds: _mobileCuveeTheme ? 200 : 190),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, anim, __, child) {
        if (!_mobileCuveeTheme) {
          return FadeTransition(opacity: CurvedAnimation(parent: anim, curve: Curves.easeOutCubic), child: child);
        }
        final curved = CurvedAnimation(parent: anim, curve: const Cubic(0.22, 1.0, 0.36, 1.0), reverseCurve: Curves.easeInCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved), child: child),
        );
      },
    );

Route<T> sheetRoute<T>(Widget page) => PageRouteBuilder<T>(
      transitionDuration: const Duration(milliseconds: 300),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero).animate(curved),
          child: child,
        );
      },
    );

class VidNestApp extends StatefulWidget {
  final VidNestAppState state;
  const VidNestApp({super.key, required this.state});

  @override
  State<VidNestApp> createState() => _VidNestAppState();
}

class _VidNestAppState extends State<VidNestApp> {
  late String _theme;
  late bool _ready;

  @override
  void initState() {
    super.initState();
    _theme = widget.state.cfg.preferences.theme;
    _mobileCuveeTheme = _theme == 'cuvee';
    _ready = widget.state.ready;
    widget.state.addListener(_onStateChanged);
    widget.state.init();
  }

  void _onStateChanged() {
    final nextTheme = widget.state.cfg.preferences.theme;
    final nextReady = widget.state.ready;
    if (nextTheme != _theme || nextReady != _ready) {
      setState(() {
        _theme = nextTheme;
        _mobileCuveeTheme = _theme == 'cuvee';
        _ready = nextReady;
      });
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VidRidge',
      debugShowCheckedModeBanner: false,
      theme: buildVidTheme(Brightness.light),
      darkTheme: buildVidTheme(Brightness.dark, cuvee: _theme == 'cuvee'),
      themeMode: _theme == 'light'
          ? ThemeMode.light
          : (_theme == 'dark' || _theme == 'cuvee')
              ? ThemeMode.dark
              : ThemeMode.system,
      builder: (context, child) => VinUpdateLayer(
        controller: widget.state.updater,
        child: child ?? const SizedBox.shrink(),
      ),
      home: VidLaunchShell(
        ready: _ready,
        builder: (_) => HomeShell(state: widget.state),
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  final double size;
  const _BrandMark({this.size = 40});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: VidGradients.accent,
        borderRadius: BorderRadius.circular(size * 0.29),
        boxShadow: [BoxShadow(color: VidColors.accent.withValues(alpha: 0.36), blurRadius: size * 0.5, offset: Offset(0, size * 0.16))],
      ),
      child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: size * 0.62),
    );
  }
}

// ============================== 主壳 ==============================

class HomeShell extends StatefulWidget {
  final VidNestAppState state;
  const HomeShell({super.key, required this.state});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  String? _ambientUrl; // 当前轮播海报
  Color? _ambientBase; // 海报取色压暗后的整页底色（Hero 渐变终点与整页背景同色）
  String? _sourceFilter; // null 全部来源 / 'files' 文件源 / 'server:<id>'
  bool _dockVisible = true; // Cuvee 主题下随纵向滚动自动隐藏/唤出悬浮底栏

  VidNestAppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    final saved = state.storage.mobileSourceFilter;
    if (saved == 'files' ||
        (saved.startsWith('server:') && state.cfg.mediaServers.any((m) => 'server:${m.id}' == saved))) {
      _sourceFilter = saved;
    }
  }

  void _setSourceFilter(String? next) {
    if (_sourceFilter == next) return;
    HapticFeedback.selectionClick();
    setState(() {
      _sourceFilter = next;
      _ambientUrl = null;
      _ambientBase = null;
    });
    unawaited(state.storage.setMobileSourceFilter(next));
  }

  // 轮播滑动中逐帧插值的底色：直接赋值，与 Hero 渐变终点同帧同色，不出横条
  void _setAmbientColor(Color? color) {
    if (color == null || color == _ambientBase) return;
    setState(() => _ambientBase = color);
  }

  void _setAmbient(String? url) {
    if (url == _ambientUrl) return;
    _ambientUrl = url;
    final cached = AmbientColor.peek(url);
    if (AmbientColor.hasCached(url)) {
      setState(() => _ambientBase = cached);
      return;
    }
    AmbientColor.baseFor(url).then((base) {
      // 取色期间已切到别的海报则丢弃，避免底色串台
      if (mounted && _ambientUrl == url) setState(() => _ambientBase = base);
    });
  }

  Future<void> _openDetail(LibraryItem item) async {
    await Navigator.of(context).push(fadeRoute(DetailScreen(state: state, item: item)));
    if (mounted) setState(() {});
  }

  Future<void> _openAddServer({MediaServer? existing, ServerKind? initialKind}) async {
    final outcome = await Navigator.of(context).push<ImportOutcome>(
      sheetRoute(AddServerPage(state: state, existing: existing, initialKind: initialKind)),
    );
    if (!mounted) return;
    if (outcome != null) {
      showVinToast(context, existing != null
          ? '已更新并读取 ${outcome.imported} 部影片'
          : '已添加「${serverDisplayName(outcome.server)}」· 共 ${outcome.imported} 部影片');
    }
    setState(() {});
  }

  Future<void> _openAddStorage() async {
    FileSource? added;
    int scanned = 0;
    await Navigator.of(context).push(sheetRoute(AddStoragePage(
      state: state,
      onDone: (source, n, ok) {
        added = source;
        scanned = n;
      },
    )));
    if (!mounted) return;
    if (added != null) {
      showVinToast(context, scanned > 0 ? '已扫描「${added!.name}」· 共 $scanned 部影片' : '配置已保存，可在其他设备同步使用');
    }
    setState(() {});
  }

  Future<void> _openLogin() async {
    await Navigator.of(context).push(sheetRoute(LoginPage(state: state)));
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return AmbientBackground(
      baseColor: _tab == 0 ? _ambientBase : null,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        // 首页 Hero 海报全幅出血到屏幕顶部（含状态栏下），不加顶部 SafeArea；
        // 其他 tab 保持 SafeArea 不受影响；每个 Tab 仅在可见时响应全局状态通知，避免隐藏页同步重绘
        body: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) {
            if (!_mobileCuveeTheme || n.metrics.axis != Axis.vertical) return false;
            final delta = n.scrollDelta ?? 0;
            if (n.metrics.pixels <= 24) {
              if (!_dockVisible) setState(() => _dockVisible = true);
            } else if (delta > 6 && _dockVisible) {
              setState(() => _dockVisible = false);
            } else if (delta < -4 && !_dockVisible) {
              setState(() => _dockVisible = true);
            }
            return false;
          },
          child: IndexedStack(
            index: _tab,
            children: [
              _TabLiveBuilder(
                listenable: state,
                active: _tab == 0,
                builder: (_) => _HomeTab(
                  state: state,
                  onOpenDetail: _openDetail,
                  onAddServer: _openAddServer,
                  onAddStorage: _openAddStorage,
                  onGoDiscover: () => setState(() => _tab = 1),
                  onAmbient: _setAmbient,
                  onAmbientColor: _setAmbientColor,
                  ambientBase: _ambientBase,
                  sourceFilter: _sourceFilter,
                  onSourceFilterChanged: _setSourceFilter,
                ),
              ),
              _TabLiveBuilder(
                listenable: state,
                active: _tab == 1,
                builder: (_) => SafeArea(bottom: false, child: _DiscoverTab(state: state, onOpenDetail: _openDetail)),
              ),
              _TabLiveBuilder(
                listenable: state,
                active: _tab == 2,
                builder: (_) => SafeArea(bottom: false, child: _SourcesTab(state: state, onAdd: _openAddStorage, onGoServers: () => setState(() => _tab = 3))),
              ),
              _TabLiveBuilder(
                listenable: state,
                active: _tab == 3,
                builder: (_) => SafeArea(bottom: false, child: _ServersTab(state: state, onAdd: _openAddServer, onEdit: (ms) => _openAddServer(existing: ms), onOpenDetail: _openDetail)),
              ),
              _TabLiveBuilder(
                listenable: state,
                active: _tab == 4,
                builder: (_) => SafeArea(bottom: false, child: _SettingsTab(state: state, onLogin: _openLogin)),
              ),
            ],
          ),
        ),
        bottomNavigationBar: AnimatedSlide(
          duration: const Duration(milliseconds: 260),
          curve: const Cubic(0.22, 1.0, 0.36, 1.0),
          offset: (_mobileCuveeTheme && !_dockVisible) ? const Offset(0, 1.35) : Offset.zero,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 220),
            opacity: (_mobileCuveeTheme && !_dockVisible) ? 0.0 : 1.0,
            child: _GlassTabBar(index: _tab, onChanged: (i) {
              HapticFeedback.selectionClick();
              setState(() {
                _tab = i;
                _dockVisible = true;
              });
            }),
          ),
        ),
      ),
    );
  }
}

/// 仅在当前标签页可见时响应 state 通知，避免后台 4 个隐藏 Tab 随播放进度/刷库同时 rebuild
class _TabLiveBuilder extends StatefulWidget {
  final Listenable listenable;
  final bool active;
  final WidgetBuilder builder;
  const _TabLiveBuilder({required this.listenable, required this.active, required this.builder});

  @override
  State<_TabLiveBuilder> createState() => _TabLiveBuilderState();
}

class _TabLiveBuilderState extends State<_TabLiveBuilder> {
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_onNotify);
  }

  @override
  void didUpdateWidget(covariant _TabLiveBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_onNotify);
      widget.listenable.addListener(_onNotify);
    }
    if (widget.active && _dirty) {
      _dirty = false;
    }
  }

  void _onNotify() {
    if (!mounted) return;
    if (widget.active) {
      setState(() {});
    } else {
      _dirty = true;
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_onNotify);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class _GlassTabBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onChanged;
  const _GlassTabBar({required this.index, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    const items = [
      (Icons.movie_rounded, '媒体库'),
      (Icons.explore_rounded, '发现'),
      (Icons.folder_rounded, '文件源'),
      (Icons.dns_rounded, '服务器'),
      (Icons.settings_rounded, '设置'),
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(p.cuvee ? 99 : 28),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
            child: Container(
              height: 66,
              decoration: BoxDecoration(
                color: p.cuvee ? const Color(0xCC131E30) : (p.dark ? const Color(0xCC161A23) : const Color(0xD9FFFFFF)),
                borderRadius: BorderRadius.circular(p.cuvee ? 99 : 28),
                border: Border.all(color: p.cuvee ? const Color(0x22FFFFFF) : (p.dark ? const Color(0x14FFFFFF) : const Color(0x12000000)), width: p.cuvee ? 0.9 : 0.8),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: p.dark ? 0.44 : 0.12), blurRadius: 24, offset: const Offset(0, 8)),
                  if (p.cuvee) BoxShadow(color: VidColors.cuveeAccent.withValues(alpha: 0.12), blurRadius: 18),
                ],
              ),
              child: Row(
                children: List.generate(items.length, (i) {
                  final selected = i == index;
                  final activeColor = p.cuvee ? VidColors.cuveeAccentBright : VidColors.accentBright;
                  return Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(i),
                      child: Center(
                        child: AnimatedContainer(
                          duration: Duration(milliseconds: p.cuvee ? 240 : 200),
                          curve: p.cuvee ? const Cubic(0.22, 1.0, 0.36, 1.0) : Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: selected ? p.accent.withValues(alpha: p.cuvee ? 0.22 : (p.dark ? 0.16 : 0.12)) : Colors.transparent,
                            borderRadius: BorderRadius.circular(p.cuvee ? 99 : 16),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(items[i].$1, size: 22, color: selected ? activeColor : p.muted),
                              const SizedBox(height: 2),
                              Text(
                                items[i].$2,
                                style: TextStyle(
                                  color: selected ? activeColor : p.muted,
                                  fontSize: 10,
                                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

