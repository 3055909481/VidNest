// VidNest Android TV：10 尺大屏界面，遥控器焦点导航 + 聚焦海报电影感背景
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vidnest_core/vidnest_core.dart';

/// 应用版本：CI 构建时通过 `--dart-define=APP_VERSION=<tag>` 注入（如 1.26.5）；本地开发默认 dev
const tvAppVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initVidPlayer(); // 初始化 media_kit（libmpv）播放内核
  final storage = await openAppStorage();
  runApp(VidNestTvApp(state: VidNestAppState(storage: storage, isTv: true)));
}

bool _activateKey(LogicalKeyboardKey k) =>
    k == LogicalKeyboardKey.select ||
    k == LogicalKeyboardKey.enter ||
    k == LogicalKeyboardKey.numpadEnter ||
    k == LogicalKeyboardKey.space ||
    k == LogicalKeyboardKey.gameButtonA;

Route<T> _fade<T>(Widget page) => PageRouteBuilder<T>(
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, anim, __, child) =>
          FadeTransition(opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut), child: child),
    );

/// 通用焦点容器：方向键选中放大/高亮由 builder 决定，OK / 确认键触发
class TvFocusable extends StatefulWidget {
  final Widget Function(BuildContext context, bool focused) builder;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onFocusChange;
  final bool autofocus;
  final VoidCallback? onArrowLeft; // 焦点在本组件时左右键（Hero 切海报用），返回即消费按键
  final VoidCallback? onArrowRight;
  final bool ensureVisibleOnFocus; // 横排行卡片：聚焦时滚动跟随
  const TvFocusable({super.key, required this.builder, this.onTap, this.onFocusChange, this.autofocus = false, this.onArrowLeft, this.onArrowRight, this.ensureVisibleOnFocus = false});

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) {
        setState(() => _focused = f);
        widget.onFocusChange?.call(f);
        if (f && widget.ensureVisibleOnFocus) {
          Scrollable.ensureVisible(context,
              alignment: 0.5, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
        }
      },
      onKeyEvent: (node, e) {
        if (e is KeyDownEvent && _activateKey(e.logicalKey)) {
          widget.onTap?.call();
          return KeyEventResult.handled;
        }
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowLeft && widget.onArrowLeft != null) {
          widget.onArrowLeft!.call();
          return KeyEventResult.handled;
        }
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowRight && widget.onArrowRight != null) {
          widget.onArrowRight!.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: widget.builder(context, _focused),
      ),
    );
  }
}

class VidNestTvApp extends StatefulWidget {
  final VidNestAppState state;
  const VidNestTvApp({super.key, required this.state});

  @override
  State<VidNestTvApp> createState() => _VidNestTvAppState();
}

class _VidNestTvAppState extends State<VidNestTvApp> {
  @override
  void initState() {
    super.initState();
    widget.state.init();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) => MaterialApp(
        title: 'VidRidge TV',
        debugShowCheckedModeBanner: false,
        theme: buildVidTheme(Brightness.dark),
        builder: (context, child) => VinUpdateLayer(
          controller: widget.state.updater,
          child: child ?? const SizedBox.shrink(),
        ),
        home: widget.state.ready ? TvShell(state: widget.state) : const _TvSplash(),
      ),
    );
  }
}

class _TvSplash extends StatelessWidget {
  const _TvSplash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: VidColors.bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('VidRidge', style: TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: 1)),
            SizedBox(height: 10),
            Text('家庭影院', style: TextStyle(color: VidColors.muted, fontSize: 16, letterSpacing: 6)),
            SizedBox(height: 26),
            SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.6, color: VidColors.accent)),
          ],
        ),
      ),
    );
  }
}

class TvShell extends StatefulWidget {
  final VidNestAppState state;
  const TvShell({super.key, required this.state});

  @override
  State<TvShell> createState() => _TvShellState();
}

class _TvShellState extends State<TvShell> {
  int _tab = 0; // 0 媒体库 1 文件源 2 影视服务器 3 搜索(发现) 4 设置
  bool _homeFav = false; // 首页/收藏子页签
  String? _sourceFilter; // 切换来源过滤：null 全部 / 'files' 文件源 / 'server:<id>'
  String? _ambient;
  Color? _ambientBase; // 海报取色压暗后的整页底色（Hero 渐变终点与整页背景同色）

  VidNestAppState get state => widget.state;

  void _setAmbient(String? url) {
    if (url == _ambient) return;
    _ambient = url;
    if (AmbientColor.hasCached(url)) {
      setState(() => _ambientBase = AmbientColor.peek(url));
      return;
    }
    AmbientColor.baseFor(url).then((base) {
      if (mounted && _ambient == url) setState(() => _ambientBase = base);
    });
  }

  Future<void> _openDetail(LibraryItem item) async {
    await Navigator.of(context).push(_fade(DetailScreen(state: state, item: item, tvMode: true)));
    if (mounted) setState(() {});
  }

  Future<void> _openAddServer({MediaServer? existing}) async {
    final outcome = await Navigator.of(context).push<ImportOutcome>(_fade(AddServerPage(state: state, existing: existing)));
    if (!mounted) return;
    if (outcome != null) {
      _toast(existing != null ? '已更新并读取 ${outcome.imported} 部影片' : '已添加「${serverDisplayName(outcome.server)}」· 共 ${outcome.imported} 部影片');
    }
    setState(() {});
  }

  Future<void> _openAddStorage() async {
    int scanned = 0;
    FileSource? added;
    await Navigator.of(context).push(_fade(AddStoragePage(state: state, onDone: (s, n, ok) {
      added = s;
      scanned = n;
    })));
    if (!mounted) return;
    if (added != null) _toast(scanned > 0 ? '已扫描「${added!.name}」· 共 $scanned 部影片' : '配置已保存');
    setState(() {});
  }

  void _toast(String msg) {
    if (!mounted) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    final entry = OverlayEntry(
      builder: (_) => Positioned(
        bottom: 46,
        left: 0,
        right: 0,
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
            decoration: BoxDecoration(
              color: const Color(0xE61C222D),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            ),
            child: Text(msg, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ),
      ),
    );
    overlay.insert(entry);
    Timer(const Duration(seconds: 2), entry.remove);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) => FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: Scaffold(
          backgroundColor: VidColors.bg,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // 整页底色 = 当前海报取色 base，与 Hero 渐变终点同色；
              // 不再用模糊海报 + 黑罩铺底（终点色不一致会形成黑带/光斑）
              Positioned.fill(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeOut,
                  color: _ambientBase ?? VidColors.bg,
                ),
              ),
              // 顶栏浮在内容之上（VidHub 式）：媒体库 Hero 出血到顶，导航压在海报上；
              // 非媒体库页给内容留出顶栏高度
              SafeArea(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Padding(
                        padding: EdgeInsets.only(top: _tab == 0 ? 0 : 148),
                        child: IndexedStack(
                        index: _tab,
                        children: [
                          _TvHomeTab(state: state, onOpenDetail: _openDetail, onAddServer: _openAddServer, onAddStorage: _openAddStorage, onAmbient: _setAmbient, ambientBase: _ambientBase, favOnly: _homeFav, sourceFilter: _sourceFilter),
                          _TvSourcesTab(state: state, onAdd: _openAddStorage, onToast: _toast),
                          _TvServersTab(state: state, onAdd: _openAddServer, onEdit: (ms) => _openAddServer(existing: ms), onToast: _toast),
                          _TvDiscoverTab(state: state, onOpenDetail: _openDetail, onAmbient: _setAmbient),
                          _TvSettingsTab(state: state, onToast: _toast),
                        ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.black.withValues(alpha: _tab == 0 ? 0.45 : 0.0), Colors.transparent],
                          ),
                        ),
                        child: _buildTopBar(context),
                      ),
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

  // VidHub 式双行顶栏（左右镜像可切换）：
  // 第一行图标动作：设置 | 切换来源 搜索 刷新首页 媒体管理 获取云端数据 添加/修改文件源 添加影视服务器
  // 第二行文字导航：媒体库 文件源 影视服务器（媒体库下再加 首页/收藏 子页签）
  // 镜像开启时整组靠右、时钟+Logo 靠左；关闭时反之。
  Widget _buildTopBar(BuildContext context) {
    final mirror = state.cfg.preferences.mirrorLayout;
    final now = DateTime.now();
    final clock = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final sourceName = _sourceFilter == null
        ? '全部来源'
        : _sourceFilter == 'files'
            ? '文件源'
            : () {
                final id = _sourceFilter!.substring(7);
                final ms = state.cfg.mediaServers.where((m) => m.id == id);
                return ms.isEmpty ? '全部来源' : serverDisplayName(ms.first);
              }();
    Widget iconBtn(IconData icon, String label, VoidCallback onTap) {
      return TvFocusable(
        onTap: onTap,
        builder: (context, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: EdgeInsets.symmetric(horizontal: focused ? 16 : 11, vertical: 9),
          decoration: BoxDecoration(
            color: focused ? const Color(0x33FFFFFF) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 25, color: Colors.white),
            if (focused) ...[
              const SizedBox(width: 7),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700)),
            ],
          ]),
        ),
      );
    }

    Widget tabBtn(String label, int tab) {
      final active = _tab == tab;
      return TvFocusable(
        onTap: () => setState(() {
          _tab = tab;
          _ambient = null;
          _ambientBase = null;
        }),
        builder: (context, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          decoration: BoxDecoration(
            color: focused ? VidColors.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(label,
              style: TextStyle(
                  color: focused ? Colors.white : (active ? Colors.white : const Color(0xFFB9C2D0)),
                  fontSize: 21.5,
                  fontWeight: active || focused ? FontWeight.w800 : FontWeight.w600)),
        ),
      );
    }

    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      iconBtn(Icons.settings_outlined, '设置', () => setState(() => _tab = 4)),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 10),
        child: SizedBox(height: 20, child: VerticalDivider(color: Color(0x55FFFFFF), width: 1)),
      ),
      TvFocusable(
        onTap: _switchSource,
        builder: (context, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: focused ? const Color(0x33FFFFFF) : const Color(0x1AFFFFFF),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.swap_vert_rounded, size: 22, color: Colors.white),
            const SizedBox(width: 5),
            Text(sourceName, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
      const SizedBox(width: 6),
      iconBtn(Icons.search_rounded, '搜索', () => setState(() => _tab = 3)),
      iconBtn(Icons.refresh_rounded, '刷新首页', _refreshAll),
      iconBtn(Icons.edit_outlined, '媒体管理', _mediaManage),
      iconBtn(Icons.cloud_download_outlined, '获取云端数据', () async {
        if (!state.loggedIn) {
          _toast('登录后可用云端同步');
          return;
        }
        final ok = await state.pullCloud();
        _toast(ok ? '已获取云端数据' : '获取失败，请检查服务端地址');
      }),
      iconBtn(Icons.create_new_folder_outlined, '添加/修改文件源', _openAddStorage),
      iconBtn(Icons.playlist_add_rounded, '添加影视服务器', () => _openAddServer()),
    ]);

    final tabs = Row(mainAxisSize: MainAxisSize.min, children: [
      tabBtn('媒体库', 0),
      const SizedBox(width: 14),
      tabBtn('文件源', 1),
      const SizedBox(width: 14),
      tabBtn('影视服务器', 2),
    ]);

    final brand = Row(mainAxisSize: MainAxisSize.min, children: [
      Text(clock, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w600)),
      const SizedBox(width: 12),
      Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(gradient: VidGradients.accent, borderRadius: BorderRadius.circular(10)),
        child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
      ),
      const SizedBox(width: 8),
      const Text('VidRidge', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w800)),
    ]);

    final subTabs = _tab == 0
        ? Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (label, fav) in [('首页', false), ('收藏', true)]) ...[
              TvFocusable(
                onTap: () => setState(() => _homeFav = fav),
                builder: (context, focused) => AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: focused ? VidColors.accent : (_homeFav == fav ? const Color(0x26FFFFFF) : Colors.transparent),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(label,
                      style: TextStyle(
                          color: Colors.white, fontSize: 18.5, fontWeight: _homeFav == fav || focused ? FontWeight.w800 : FontWeight.w600)),
                ),
              ),
              const SizedBox(width: 10),
            ],
          ])
        : const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(56, 28, 56, 12),
      child: Directionality(
        textDirection: mirror ? TextDirection.rtl : TextDirection.ltr,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [actions, const Spacer(), brand]),
            const SizedBox(height: 16),
            tabs,
            if (_tab == 0) ...[const SizedBox(height: 10), subTabs],
          ],
        ),
      ),
    );
  }

  Future<void> _switchSource() async {
    final servers = state.cfg.mediaServers;
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => _TvDialog(
        title: '切换来源',
        options: [
          _TvDialogOption(icon: Icons.folder_outlined, label: '文件源', selected: _sourceFilter == 'files'),
          for (final ms in servers)
            _TvDialogOption(icon: Icons.dns_rounded, label: serverDisplayName(ms), selected: _sourceFilter == 'server:${ms.id}'),
          _TvDialogOption(icon: Icons.all_inclusive_rounded, label: '全部来源', selected: _sourceFilter == null),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    setState(() {
      _tab = 0;
      if (choice == 0) {
        _sourceFilter = 'files';
      } else if (choice <= servers.length) {
        _sourceFilter = 'server:${servers[choice - 1].id}';
      } else {
        _sourceFilter = null;
      }
    });
  }

  Future<void> _refreshAll() async {
    _toast('正在刷新首页…');
    var total = 0;
    for (final ms in state.cfg.mediaServers.where((m) => m.enabled)) {
      try {
        total += (await state.refreshServer(ms)).imported;
      } catch (_) {}
    }
    for (final src in state.cfg.fileSources.where((f) => f.enabled)) {
      try {
        total += await state.refreshSource(src);
      } catch (_) {}
    }
    if (mounted) _toast('刷新完成 · 共 $total 部影片');
  }

  Future<void> _mediaManage() async {
    final rows = buildCategoryRows(state.cfg.libraryIndex, maxRows: 30);
    if (rows.isEmpty) {
      _toast('媒体库为空，先添加服务器或文件源');
      return;
    }
    var hidden = [...state.cfg.preferences.hiddenGenres];
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => _TvDialog(
          title: '媒体管理',
          subtitle: '勾选显示的分类行，点按切换',
          options: [
            for (final row in rows)
              _TvDialogOption(
                icon: hidden.contains(row.name) ? Icons.check_box_outline_blank_rounded : Icons.check_box_rounded,
                label: row.name,
                selected: !hidden.contains(row.name),
              ),
          ],
          onPick: (i) async {
            final name = rows[i].name;
            setLocal(() => hidden.contains(name) ? hidden.remove(name) : hidden.add(name));
            await state.updatePreferences((p) => p.hiddenGenres = [...hidden]);
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }
}

/// TV 主操作按钮
class TvActionButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool primary;
  final bool autofocus;
  const TvActionButton({super.key, required this.label, this.icon, this.onTap, this.primary = true, this.autofocus = false});

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: onTap,
      autofocus: autofocus,
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.06 : 1.0,
        duration: const Duration(milliseconds: 140),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 58,
          padding: const EdgeInsets.symmetric(horizontal: 30),
          decoration: BoxDecoration(
            gradient: primary ? VidGradients.accent : null,
            color: primary ? null : const Color(0x1FFFFFFF),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: focused ? Colors.white : (primary ? Colors.transparent : Colors.white24), width: focused ? 2.5 : 1),
            boxShadow: focused && primary ? [BoxShadow(color: VidColors.accent.withValues(alpha: 0.5), blurRadius: 28)] : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, color: Colors.white, size: 22), const SizedBox(width: 8)],
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}

/// TV 首页全幅 Hero 轮播：海报直接铺满作为背景，标题/评分/简介叠加其上。
/// 整块聚焦后按 OK 进详情（详情内可播放），不放「播放 / 更多信息」按钮；
/// 自动轮播、聚焦时暂停，聚焦期间把当前海报交给 shell 作为环境背景。
class _TvHeroCarousel extends StatefulWidget {
  final List<LibraryItem> items;
  final Future<void> Function(LibraryItem) onOpen;
  final ValueChanged<String?> onAmbient;
  final Color? ambientBase;
  final bool mirror;
  const _TvHeroCarousel({super.key, required this.items, required this.onOpen, required this.onAmbient, this.ambientBase, this.mirror = true});

  @override
  State<_TvHeroCarousel> createState() => _TvHeroCarouselState();
}

class _TvHeroCarouselState extends State<_TvHeroCarousel> {
  int _index = 0;
  bool _focused = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // 预取全部轮播海报底色，切海报时底色同步过渡
    for (final item in widget.items) {
      AmbientColor.baseFor(_heroImage(item));
    }
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    if (widget.items.length < 2) return;
    _timer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (_focused || !mounted) return;
      setState(() => _index = (_index + 1) % widget.items.length);
      widget.onAmbient(_heroImage(widget.items[_index]));
    });
  }

  void _onFocus(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    if (focused) {
      _timer?.cancel(); // 焦点在 Hero：停播，左右键手动切
      widget.onAmbient(_heroImage(widget.items[_index]));
    } else {
      _startTimer(); // 焦点下移到内容行：恢复轮播，环境色继续跟随当前海报
    }
  }

  void _step(int dir) {
    if (widget.items.length < 2) return;
    setState(() => _index = (_index + dir) % widget.items.length);
    widget.onAmbient(_heroImage(widget.items[_index]));
  }

  String _heroImage(LibraryItem item) =>
      (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final heroH = (MediaQuery.of(context).size.height * 0.74).clamp(460.0, 720.0).toDouble();
    return SizedBox(
        height: heroH,
        child: TvFocusable(
          autofocus: false,
          onTap: () => widget.onOpen(widget.items[_index]),
          onFocusChange: _onFocus,
          onArrowLeft: () => _step(-1),
          onArrowRight: () => _step(1),
          builder: (context, focused) => AnimatedContainer(
            duration: const Duration(milliseconds: 170),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.zero,
              border: Border.all(color: focused ? Colors.white : Colors.transparent, width: focused ? 3 : 0),
              boxShadow: focused
                  ? [BoxShadow(color: VidColors.accent.withValues(alpha: 0.42), blurRadius: 34, spreadRadius: 2)]
                  : [BoxShadow(color: Colors.black.withValues(alpha: 0.42), blurRadius: 20, offset: const Offset(0, 10))],
            ),
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // 当前海报直接铺满整幅作为背景
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 480),
                    switchInCurve: Curves.easeOut,
                    child: _TvHeroBackdrop(key: ValueKey(widget.items[_index].id), item: widget.items[_index]),
                  ),
                  // 多段 smoothstep 渐变溶入整页底色 + 左侧文字压暗 + 顶部压暗
                  AmbientScrim(base: widget.ambientBase ?? VidColors.bg),
                  Transform.scale(scaleX: widget.mirror ? -1 : 1, child: const DecoratedBox(decoration: BoxDecoration(gradient: VidAmbient.leftShade))),
                  const DecoratedBox(decoration: BoxDecoration(gradient: VidAmbient.topShade)),
                  Positioned(
                    left: VidSpace.pageTv,
                    right: VidSpace.pageTv,
                    bottom: 40,
                    child: Column(
                      crossAxisAlignment: widget.mirror ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: widget.mirror ? MainAxisAlignment.end : MainAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(color: VidColors.accent, borderRadius: BorderRadius.circular(7)),
                              child: const Text('精选推荐', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800)),
                            ),
                            const SizedBox(width: 12),
                            const Text('本周热门 · 自动轮播', style: TextStyle(color: Color(0xFFCFD8E6), fontSize: 14, fontWeight: FontWeight.w600)),
                          ],
                        ),
                        const SizedBox(height: 12),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 320),
                          child: Text(
                            widget.items[_index].title,
                            key: ValueKey('title-${widget.items[_index].id}'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: widget.mirror ? TextAlign.right : TextAlign.left,
                            style: const TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w800, height: 1.12, letterSpacing: -0.6),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: widget.mirror ? MainAxisAlignment.end : MainAxisAlignment.start,
                          children: [
                            if (widget.items[_index].rating != null && widget.items[_index].rating! > 0) ...[
                              const Icon(Icons.star_rounded, color: VidColors.gold, size: 20),
                              const SizedBox(width: 4),
                              Text(widget.items[_index].rating!.toStringAsFixed(1), style: const TextStyle(color: VidColors.gold, fontSize: 17, fontWeight: FontWeight.w700)),
                              const SizedBox(width: 16),
                            ],
                            if (widget.items[_index].year != null) ...[
                              Text('${widget.items[_index].year}', style: const TextStyle(color: Color(0xFFD7DEE9), fontSize: 16, fontWeight: FontWeight.w600)),
                              const SizedBox(width: 16),
                            ],
                            Text(widget.items[_index].kind == 'episode' ? '电视剧' : '电影', style: const TextStyle(color: Color(0xFFD7DEE9), fontSize: 16, fontWeight: FontWeight.w600)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 320),
                          child: Text(
                            widget.items[_index].overview ?? '按 OK 查看详情与播放。',
                            key: ValueKey('ov-${widget.items[_index].id}'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: widget.mirror ? TextAlign.right : TextAlign.left,
                            style: const TextStyle(color: Color(0xFFC4CEDC), fontSize: 15, height: 1.55),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: widget.mirror ? MainAxisAlignment.end : MainAxisAlignment.start,
                          children: [
                            Icon(Icons.info_outline_rounded, color: Colors.white, size: 17),
                            SizedBox(width: 7),
                            Text('按 OK 查看详情', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (widget.items.length > 1)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 22,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(widget.items.length, (i) {
                          final active = i == _index;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 240),
                            margin: const EdgeInsets.only(left: 8),
                            width: active ? 30 : 10,
                            height: 5,
                            decoration: BoxDecoration(
                              color: active ? Colors.white : Colors.white.withValues(alpha: 0.38),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          );
                        }),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
    );
  }
}

class _TvHeroBackdrop extends StatelessWidget {
  final LibraryItem item;
  const _TvHeroBackdrop({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final url = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');
    if (url.isEmpty) {
      return const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF1E2A3B), Color(0xFF10141C)])));
    }
    return Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF171C27)));
  }
}

/// TV 海报卡：聚焦放大 + 白边光晕
class TvPosterCard extends StatelessWidget {
  final LibraryItem item;
  final VoidCallback onTap;
  final ValueChanged<String?>? onFocusImage;
  final bool autofocus;
  const TvPosterCard({super.key, required this.item, required this.onTap, this.onFocusImage, this.autofocus = false});

  @override
  Widget build(BuildContext context) {
    final poster = (item.poster ?? '').isNotEmpty ? item.poster! : (item.backdrop ?? '');
    final ambient = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : poster;
    return TvFocusable(
      onTap: onTap,
      autofocus: autofocus,
      ensureVisibleOnFocus: true,
      onFocusChange: (f) => onFocusImage?.call(f ? ambient : null),
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.06 : 1.0,
        duration: const Duration(milliseconds: 170),
        curve: Curves.easeOutCubic,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 170),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: focused ? Colors.white : Colors.transparent, width: focused ? 3 : 0),
                  boxShadow: focused
                      ? [BoxShadow(color: VidColors.accent.withValues(alpha: 0.42), blurRadius: 34, spreadRadius: 2)]
                      : [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 18, offset: const Offset(0, 10))],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (poster.isNotEmpty)
                        Image.network(poster, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF171C27)))
                      else
                        Container(
                          decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF1E2A3B), Color(0xFF10141C)])),
                          alignment: Alignment.center,
                          child: Text(item.title.isNotEmpty ? item.title.substring(0, 1) : 'V',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 52, fontWeight: FontWeight.w800)),
                        ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 70,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black.withValues(alpha: 0.72)]),
                          ),
                        ),
                      ),
                      if (item.rating != null && item.rating! > 0)
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.62), borderRadius: BorderRadius.circular(7)),
                            child: Text(item.rating!.toStringAsFixed(1), style: const TextStyle(color: VidColors.gold, fontSize: 12.5, fontWeight: FontWeight.w700)),
                          ),
                        ),
                      if (item.kind == 'episode' && item.episode != null)
                        Positioned(
                          left: 8,
                          top: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(7)),
                            child: Text('S${item.season ?? 1}:E${item.episode}', style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 9),
            Text(item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: focused ? Colors.white : const Color(0xFFD7DDE6), fontSize: 16, fontWeight: FontWeight.w600)),
            if (item.year != null)
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text('${item.year}', style: const TextStyle(color: VidColors.muted, fontSize: 13)),
              ),
          ],
        ),
      ),
    );
  }
}

class _TvPageTitle extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<Widget> trailing;
  const _TvPageTitle({required this.title, required this.subtitle, this.trailing = const []});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(52, 8, 52, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(title, style: const TextStyle(color: Colors.white, fontSize: 42, fontWeight: FontWeight.w800, letterSpacing: -0.9)),
          const SizedBox(width: 16),
          Padding(padding: const EdgeInsets.only(bottom: 7), child: Text(subtitle, style: const TextStyle(color: VidColors.muted, fontSize: 16))),
          const Spacer(),
          ...trailing,
        ],
      ),
    );
  }
}

// ============================== 媒体库 ==============================

class _TvHomeTab extends StatelessWidget {
  final VidNestAppState state;
  final Future<void> Function(LibraryItem) onOpenDetail;
  final Future<void> Function({MediaServer? existing}) onAddServer;
  final Future<void> Function() onAddStorage;
  final ValueChanged<String?> onAmbient;
  final Color? ambientBase;
  final bool favOnly;
  final String? sourceFilter;
  const _TvHomeTab({
    required this.state,
    required this.onOpenDetail,
    required this.onAddServer,
    required this.onAddStorage,
    required this.onAmbient,
    this.ambientBase,
    this.favOnly = false,
    this.sourceFilter,
  });

  @override
  Widget build(BuildContext context) {
    final cfg = state.cfg;
    final activeServers = cfg.mediaServers.where((m) => m.enabled).toList();
    var items = activeServers.isEmpty && cfg.mediaServers.isNotEmpty ? const <LibraryItem>[] : cfg.libraryIndex;
    if (sourceFilter == 'files') {
      items = items.where((it) => !it.sourceId.startsWith('server:')).toList();
    } else if (sourceFilter != null) {
      items = items.where((it) => it.sourceId == sourceFilter).toList();
    }
    if (favOnly) {
      items = items.where((it) => cfg.playback[it.id]?.favorite ?? false).toList();
    }
    final continueList = continueWatching(cfg);
    final width = MediaQuery.of(context).size.width;
    final cols = width >= 1700 ? 6 : (width >= 1200 ? 5 : 4);
    final genreRows = buildCategoryRows(items, maxRows: 14).where((r) => !cfg.preferences.hiddenGenres.contains(r.name)).toList();
    final deduped = dedupeBrowseItems(items);
    final picked = pickHeroItems(items, limit: 5);
    final heroItems = picked.isNotEmpty
        ? picked
        : ([...items]..sort((a, b) => b.addedAt.compareTo(a.addedAt))).take(5).toList();

    if (items.isEmpty && cfg.libraryIndex.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(52, 128, 52, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: Container(
                height: 420,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF122029), Color(0xFF0D1118)]),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                  borderRadius: BorderRadius.circular(30),
                ),
                padding: const EdgeInsets.fromLTRB(48, 44, 48, 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), color: VidColors.accent.withValues(alpha: 0.16)),
                      child: const Icon(Icons.movie_rounded, color: VidColors.accentBright, size: 38),
                    ),
                    const SizedBox(height: 22),
                    const Text('打造你的家庭影院', style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 10),
                    const SizedBox(
                      width: 620,
                      child: Text('添加 Emby / Jellyfin / Plex 影视服务器，或连接 WebDAV / AList 网盘。\n保存后自动读取媒体库，用遥控器在海报墙里挑选影片。',
                          style: TextStyle(color: VidColors.muted, fontSize: 17, height: 1.65)),
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        TvActionButton(label: '添加影视服务器', icon: Icons.add_rounded, autofocus: true, onTap: () => onAddServer()),
                        const SizedBox(width: 18),
                        TvActionButton(label: '添加网盘 / NAS', icon: Icons.folder_open_rounded, primary: false, onTap: onAddStorage),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (state.importing)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Row(
                  children: [
                    const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: VidColors.accentBright)),
                    const SizedBox(width: 12),
                    Text(state.importStep ?? '正在读取媒体库…', style: const TextStyle(color: VidColors.accentBright, fontSize: 16)),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        if (heroItems.isNotEmpty)
          SliverToBoxAdapter(
            child: _TvHeroCarousel(
              items: heroItems,
              onOpen: onOpenDetail,
              onAmbient: onAmbient,
              ambientBase: ambientBase,
              mirror: state.cfg.preferences.mirrorLayout,
            ),
          ),
        if (continueList.isNotEmpty) ...[
          const SliverToBoxAdapter(child: _TvSectionTitle('继续观看')),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 186,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 52),
                physics: const BouncingScrollPhysics(),
                itemCount: continueList.length,
                separatorBuilder: (_, __) => const SizedBox(width: 18),
                itemBuilder: (context, i) {
                  final it = continueList[i];
                  return _TvContinueCard(item: it, progress: cfg.playback[it.id]?.progress ?? 0, onTap: () => onOpenDetail(it), onFocusImage: onAmbient);
                },
              ),
            ),
          ),
        ],
        for (final row in genreRows) ...[
          SliverToBoxAdapter(child: _TvSectionTitle(row.name)),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 292,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 52),
                physics: const BouncingScrollPhysics(),
                itemCount: row.items.length > 14 ? 14 : row.items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 20),
                itemBuilder: (context, i) {
                  final it = row.items[i];
                  return SizedBox(
                    width: 168,
                    child: TvPosterCard(item: it, onTap: () => onOpenDetail(it), onFocusImage: onAmbient),
                  );
                },
              ),
            ),
          ),
        ],
        const SliverToBoxAdapter(child: _TvSectionTitle('全部影片')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(52, 0, 52, 46),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 26, crossAxisSpacing: 20, childAspectRatio: 0.56),
            delegate: SliverChildBuilderDelegate(
              (context, i) => TvPosterCard(item: deduped[i], onTap: () => onOpenDetail(deduped[i]), onFocusImage: onAmbient),
              childCount: deduped.length,
            ),
          ),
        ),
      ],
    );
  }
}

class _TvSectionTitle extends StatelessWidget {
  final String title;
  const _TvSectionTitle(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(52, 22, 52, 14),
      child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
    );
  }
}

class _TvContinueCard extends StatelessWidget {
  final LibraryItem item;
  final double progress;
  final VoidCallback onTap;
  final ValueChanged<String?> onFocusImage;
  const _TvContinueCard({required this.item, required this.progress, required this.onTap, required this.onFocusImage});

  @override
  Widget build(BuildContext context) {
    final url = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');
    return TvFocusable(
      onTap: onTap,
      ensureVisibleOnFocus: true,
      onFocusChange: (f) => onFocusImage(f ? url : null),
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.06 : 1.0,
        duration: const Duration(milliseconds: 160),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 300,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: focused ? Colors.white : Colors.transparent, width: focused ? 3 : 0),
            boxShadow: focused ? [BoxShadow(color: VidColors.accent.withValues(alpha: 0.4), blurRadius: 28)] : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(15),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (url.isNotEmpty)
                  Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF171C27)))
                else
                  const ColoredBox(color: Color(0xFF171C27)),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black.withValues(alpha: 0.86)]),
                  ),
                ),
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 14,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: progress.clamp(0.02, 1.0),
                          minHeight: 4,
                          backgroundColor: Colors.white.withValues(alpha: 0.24),
                          valueColor: const AlwaysStoppedAnimation(VidColors.accentBright),
                        ),
                      ),
                    ],
                  ),
                ),
                const Center(child: Icon(Icons.play_circle_fill_rounded, color: Color(0xE6FFFFFF), size: 54)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ============================== 发现 ==============================

class _TvDiscoverTab extends StatefulWidget {
  final VidNestAppState state;
  final Future<void> Function(LibraryItem) onOpenDetail;
  final ValueChanged<String?> onAmbient;
  const _TvDiscoverTab({required this.state, required this.onOpenDetail, required this.onAmbient});

  @override
  State<_TvDiscoverTab> createState() => _TvDiscoverTabState();
}

class _TvDiscoverTabState extends State<_TvDiscoverTab> {
  String _filter = 'all';

  List<LibraryItem> _items() {
    final cfg = widget.state.cfg;
    Iterable<LibraryItem> list = cfg.libraryIndex;
    switch (_filter) {
      case 'movie':
        list = list.where((i) => i.kind != 'episode');
        break;
      case 'episode':
        list = list.where((i) => i.kind == 'episode');
        break;
      case 'unwatched':
        list = list.where((i) => !(cfg.playback[i.id]?.played ?? false));
        break;
      case 'fav':
        list = favoriteItems(cfg);
        break;
    }
    final out = list.toList()..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final items = _items();
    final width = MediaQuery.of(context).size.width;
    final cols = width >= 1700 ? 6 : (width >= 1200 ? 5 : 4);
    const filters = [('all', '全部'), ('movie', '电影'), ('episode', '剧集'), ('unwatched', '未看'), ('fav', '收藏')];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _TvPageTitle(title: '发现', subtitle: '共 ${items.length} 部', trailing: [
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(
              children: [
                for (final f in filters) ...[
                  TvFocusable(
                    onTap: () => setState(() => _filter = f.$1),
                    builder: (context, focused) {
                      final selected = _filter == f.$1;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        height: 40,
                        padding: EdgeInsets.symmetric(horizontal: focused ? 22 : 18),
                        decoration: BoxDecoration(
                          color: selected ? VidColors.accent.withValues(alpha: 0.22) : (focused ? const Color(0x24FFFFFF) : const Color(0x14FFFFFF)),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: focused ? Colors.white : (selected ? VidColors.accent.withValues(alpha: 0.6) : Colors.transparent), width: focused ? 2 : 1),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(f.$2, style: TextStyle(color: selected || focused ? Colors.white : VidColors.muted, fontSize: 15, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 10),
                ],
              ],
            ),
          ),
        ]),
        Expanded(
          child: items.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.search_off_rounded, color: VidColors.muted, size: 64),
                      SizedBox(height: 14),
                      Text('没有符合条件的影片', style: TextStyle(color: VidColors.muted, fontSize: 18)),
                    ],
                  ),
                )
              : GridView.builder(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(52, 22, 52, 46),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 26, crossAxisSpacing: 20, childAspectRatio: 0.56),
                  itemCount: items.length,
                  itemBuilder: (context, i) => TvPosterCard(item: items[i], onTap: () => widget.onOpenDetail(items[i]), onFocusImage: widget.onAmbient),
                ),
        ),
      ],
    );
  }
}

// ============================== 服务器 ==============================


// ============================== 文件源 ==============================

class _TvSourcesTab extends StatelessWidget {
  final VidNestAppState state;
  final Future<void> Function() onAdd;
  final void Function(String) onToast;
  const _TvSourcesTab({required this.state, required this.onAdd, required this.onToast});

  @override
  Widget build(BuildContext context) {
    final sources = state.cfg.fileSources;
    if (sources.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(52, 34, 52, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('还没有文件源', style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          const Text('添加 WebDAV / AList / NAS 网盘后，海报汇入「媒体库」。', style: TextStyle(color: VidColors.muted, fontSize: 16)),
          const SizedBox(height: 24),
          TvActionButton(label: '添加文件源', icon: Icons.create_new_folder_outlined, autofocus: true, onTap: onAdd),
        ]),
      );
    }
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(52, 26, 52, 46),
      children: [
        Wrap(
          spacing: 22,
          runSpacing: 22,
          children: [
            for (final src in sources)
              TvFocusable(
                onTap: () => _actions(context, src),
                builder: (context, focused) => AnimatedScale(
                  scale: focused ? 1.04 : 1.0,
                  duration: const Duration(milliseconds: 150),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 620,
                    padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 22),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      gradient: const LinearGradient(
                          begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2A2438), Color(0xFF14101E)]),
                      border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.08), width: focused ? 2.5 : 1),
                    ),
                    child: Opacity(
                      opacity: src.enabled ? 1 : 0.55,
                      child: Row(children: [
                        const Icon(Icons.folder_rounded, color: Color(0xFFFFB020), size: 52),
                        const SizedBox(width: 18),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(src.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            Text('${src.kind.name} · ${src.enabled ? '已启用' : '已隐藏'}',
                                style: const TextStyle(color: VidColors.muted, fontSize: 14)),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _actions(BuildContext context, FileSource src) async {
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => _TvDialog(
        title: src.name,
        options: [
          const _TvDialogOption(icon: Icons.refresh_rounded, label: '刷新扫描'),
          _TvDialogOption(icon: src.enabled ? Icons.visibility_off_outlined : Icons.visibility_outlined, label: src.enabled ? '从媒体库隐藏' : '在媒体库显示'),
          _TvDialogOption(icon: Icons.cloud_outlined, label: src.syncEnabled ? '关闭云端同步' : '开启云端同步'),
          const _TvDialogOption(icon: Icons.delete_outline_rounded, label: '删除文件源', danger: true),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 0:
        try {
          final n = await state.refreshSource(src);
          onToast('已刷新「${src.name}」· $n 部影片');
        } catch (e) {
          onToast('刷新失败：$e');
        }
        break;
      case 1:
        await state.toggleSourceEnabled(src.id);
        break;
      case 2:
        await state.toggleSourceSync(src.id);
        break;
      case 3:
        await state.deleteSource(src.id);
        break;
    }
  }
}

class _TvServersTab extends StatelessWidget {
  final VidNestAppState state;
  final Future<void> Function({MediaServer? existing}) onAdd;
  final void Function(MediaServer) onEdit;
  final void Function(String) onToast;
  const _TvServersTab({required this.state, required this.onAdd, required this.onEdit, required this.onToast});

  @override
  Widget build(BuildContext context) {
    final servers = state.cfg.mediaServers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _TvPageTitle(
          title: '影视服务器',
          subtitle: '${servers.length} 台 · 影片汇入媒体库',
          trailing: [TvActionButton(label: '添加服务器', icon: Icons.add_rounded, autofocus: true, onTap: () => onAdd())],
        ),
        if (state.importing)
          Padding(
            padding: const EdgeInsets.fromLTRB(52, 16, 52, 0),
            child: Row(
              children: [
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: VidColors.accentBright)),
                const SizedBox(width: 10),
                Text(state.importStep ?? '正在刷新…', style: const TextStyle(color: VidColors.accentBright, fontSize: 15)),
              ],
            ),
          ),
        Expanded(
          child: servers.isEmpty
              ? SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Padding(
                  padding: const EdgeInsets.fromLTRB(52, 34, 52, 40),
                  child: Container(
                    padding: const EdgeInsets.all(30),
                    constraints: const BoxConstraints(maxWidth: 860),
                    decoration: BoxDecoration(
                      color: const Color(0xCC12161F),
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.dns_rounded, color: VidColors.accentBright, size: 44),
                        const SizedBox(height: 16),
                        const Text('还没有影视服务器', style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 10),
                        const Text('支持 Emby、Jellyfin、Plex，以及飞牛 / 绿联 / 极空间等 NAS 影视中心。\n添加后自动读取媒体库，海报汇入「媒体库」。',
                            style: TextStyle(color: VidColors.muted, fontSize: 16, height: 1.65)),
                        const SizedBox(height: 24),
                        TvActionButton(label: '添加服务器', icon: Icons.add_rounded, onTap: () => onAdd()),
                      ],
                    ),
                  ),
                ),
                )
              : ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(52, 26, 52, 46),
                  children: [
                    Wrap(
                      spacing: 22,
                      runSpacing: 22,
                      children: [
                        for (final ms in servers)
                          _TvServerCard(
                            server: ms,
                            movies: countKindBySource(state.cfg, 'server:${ms.id}', 'movie'),
                            shows: countKindBySource(state.cfg, 'server:${ms.id}', 'episode'),
                            onTap: () => _actions(context, ms),
                          ),
                      ],
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Future<void> _actions(BuildContext context, MediaServer ms) async {
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => _TvDialog(
        title: serverDisplayName(ms),
        subtitle: serverBaseUrl(ms),
        options: [
          const _TvDialogOption(icon: Icons.refresh_rounded, label: '刷新媒体库'),
          _TvDialogOption(icon: ms.enabled ? Icons.visibility_off_outlined : Icons.visibility_outlined, label: ms.enabled ? '从媒体库隐藏' : '在媒体库显示'),
          _TvDialogOption(icon: Icons.cloud_outlined, label: ms.syncEnabled ? '关闭云端同步' : '开启云端同步'),
          const _TvDialogOption(icon: Icons.edit_outlined, label: '编辑配置'),
          const _TvDialogOption(icon: Icons.delete_outline_rounded, label: '删除服务器', danger: true),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 0:
        try {
          final out = await state.refreshServer(ms);
          onToast('已刷新「${serverDisplayName(ms)}」· ${out.imported} 部影片');
        } catch (e) {
          onToast('刷新失败：$e');
        }
        break;
      case 1:
        await state.toggleServerEnabled(ms.id);
        break;
      case 2:
        await state.toggleServerSync(ms.id);
        break;
      case 3:
        onEdit(ms);
        break;
      case 4:
        final ok = await showDialog<int>(
          context: context,
          builder: (_) => _TvDialog(
            title: '删除「${serverDisplayName(ms)}」？',
            subtitle: '该服务器导入的影片也会从媒体库移除',
            options: const [
              _TvDialogOption(icon: Icons.delete_outline_rounded, label: '确认删除', danger: true),
              _TvDialogOption(icon: Icons.close_rounded, label: '取消'),
            ],
          ),
        );
        if (ok == 0) await state.deleteServer(ms.id);
        break;
    }
  }
}

class _TvServerCard extends StatelessWidget {
  final MediaServer server;
  final int movies;
  final int shows;
  final VoidCallback onTap;
  const _TvServerCard({required this.server, required this.movies, required this.shows, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final sp = serverSpecOf(server.kind);
    return TvFocusable(
      onTap: onTap,
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.05 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 430,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color.lerp(const Color(0xFF15202A), Color(sp.brandColor), 0.2)!, const Color(0xFF0F131A)],
            ),
            border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.08), width: focused ? 2.5 : 1),
            boxShadow: focused ? [BoxShadow(color: VidColors.accent.withValues(alpha: 0.35), blurRadius: 34)] : null,
          ),
          child: Opacity(
            opacity: server.enabled ? 1 : 0.55,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    VinBrandIcon(text: sp.brandText, color: sp.brandColor, size: 50, fontSize: 21, iconUrl: server.icon),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(serverDisplayName(server), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 3),
                          Text(serverBaseUrl(server), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: VidColors.muted, fontSize: 13.5)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    _chip('电影 $movies'),
                    const SizedBox(width: 8),
                    _chip('剧集 $shows'),
                    const Spacer(),
                    Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: server.enabled ? VidColors.accentBright : VidColors.muted)),
                    const SizedBox(width: 6),
                    Text('${sp.label} · ${server.enabled ? '已启用' : '已隐藏'}', style: const TextStyle(color: VidColors.muted, fontSize: 12.5)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip(String t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(8)),
        child: Text(t, style: const TextStyle(color: VidColors.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
      );
}

// ============================== 设置 ==============================

class _TvSettingsTab extends StatelessWidget {
  final VidNestAppState state;
  final void Function(String) onToast;
  const _TvSettingsTab({required this.state, required this.onToast});

  @override
  Widget build(BuildContext context) {
    final prefs = state.cfg.preferences;
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(52, 8, 52, 46),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('设置', style: TextStyle(color: Colors.white, fontSize: 42, fontWeight: FontWeight.w800, letterSpacing: -0.9)),
          const SizedBox(height: 6),
          const Text('账号同步、播放偏好与数据管理', style: TextStyle(color: VidColors.muted, fontSize: 16)),
          const SizedBox(height: 24),
          Wrap(
            spacing: 26,
            runSpacing: 26,
            children: [
              _column('账号', [
                _TvSettingTile(
                  icon: state.loggedIn ? Icons.verified_user_rounded : Icons.cloud_outlined,
                  title: state.loggedIn ? state.user!.username : '登录以跨设备同步',
                  subtitle: state.loggedIn ? '已登录 · 同步服务器 / 文件源 / 播放进度' : '可选；不登录也能完整使用本地媒体库',
                  onTap: () => _accountActions(context),
                ),
                _TvSettingTile(
                  icon: Icons.sync_rounded,
                  title: state.syncing ? '正在同步…' : '立即同步云端配置',
                  subtitle: state.loggedIn ? '拉取同账号其他设备的配置' : '登录后可用',
                  onTap: state.loggedIn
                      ? () async {
                          final ok = await state.pullCloud();
                          onToast(ok ? '已同步云端配置' : '同步失败，请检查服务端地址');
                        }
                      : null,
                ),
              ]),
              _column('播放与外观', [
                _TvSettingTile(
                  icon: Icons.speed_rounded,
                  title: '默认倍速',
                  subtitle: prefs.rate == prefs.rate.roundToDouble() ? '${prefs.rate.toStringAsFixed(1)}x' : '${prefs.rate}x',
                  onTap: () => _pickRate(context),
                ),
                _TvSettingTile(
                  icon: Icons.swap_horiz_rounded,
                  title: '左右镜像布局',
                  subtitle: prefs.mirrorLayout ? '开启 · 导航右上、标题右下' : '关闭 · 导航左上、标题左下',
                  onTap: () async {
                    await state.updatePreferences((p) => p.mirrorLayout = !p.mirrorLayout);
                    onToast(prefs.mirrorLayout ? '已切换为镜像布局' : '已切换为常规布局');
                  },
                ),
                _TvSettingTile(
                  icon: Icons.dark_mode_rounded,
                  title: '外观',
                  subtitle: prefs.theme == 'auto' ? '跟随系统 · 当前深色' : (prefs.theme == 'light' ? '浅色' : '深色'),
                  onTap: () => _pickTheme(context),
                ),
              ]),
              _column('数据与关于', [
                _TvSettingTile(
                  icon: Icons.video_library_outlined,
                  title: '媒体库条目',
                  subtitle: '${state.cfg.libraryIndex.length} 部影片 · ${state.cfg.mediaServers.length} 台服务器',
                ),
                _TvSettingTile(
                  icon: Icons.cleaning_services_outlined,
                  title: '清理媒体库缓存',
                  subtitle: '保留服务器配置，移除已导入的海报',
                  onTap: () async {
                    final choice = await showDialog<int>(
                      context: context,
                      builder: (_) => const _TvDialog(
                        title: '清理媒体库缓存？',
                        subtitle: '服务器与网盘配置会保留，重新连接即可再次读取',
                        options: [
                          _TvDialogOption(icon: Icons.cleaning_services_outlined, label: '确认清理', danger: true),
                          _TvDialogOption(icon: Icons.close_rounded, label: '取消'),
                        ],
                      ),
                    );
                    if (choice == 0) {
                      await state.clearCache();
                      onToast('已清理媒体库缓存');
                    }
                  },
                ),
                _TvSettingTile(
                  icon: Icons.system_update_rounded,
                  title: '检查更新',
                  subtitle: '${tvAppVersion == 'dev' ? '开发版' : 'v$tvAppVersion'} · 发现新版本自动下载并调起安装器',
                  onTap: () async {
                    final found = await state.updater.check(manual: true);
                    if (found && state.updater.phase == UpdatePhase.available) {
                      unawaited(state.updater.downloadAndInstall());
                    } else {
                      onToast(state.updater.message.isEmpty ? '已是最新版本' : state.updater.message);
                    }
                  },
                ),
                _TvSettingTile(
                  icon: Icons.info_outline_rounded,
                  title: 'VidRidge TV',
                  subtitle: '${tvAppVersion == 'dev' ? '开发版' : 'v$tvAppVersion'} · Flutter 大屏客户端 · libmpv 硬解',
                ),
              ]),
            ],
          ),
        ],
      ),
    );
  }

  Widget _column(String title, List<Widget> children) {
    return SizedBox(
      width: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 12),
            child: Text(title, style: const TextStyle(color: VidColors.muted, fontSize: 14, fontWeight: FontWeight.w600, letterSpacing: 0.4)),
          ),
          ...children,
        ],
      ),
    );
  }

  Future<void> _accountActions(BuildContext context) async {
    if (!state.loggedIn) {
      await Navigator.of(context).push(_fade(LoginPage(state: state)));
      return;
    }
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => _TvDialog(
        title: state.user!.username,
        subtitle: '已登录 · 跨设备同步',
        options: const [
          _TvDialogOption(icon: Icons.cloud_upload_outlined, label: '上传本机配置到云端'),
          _TvDialogOption(icon: Icons.logout_rounded, label: '退出登录', danger: true),
          _TvDialogOption(icon: Icons.close_rounded, label: '取消'),
        ],
      ),
    );
    if (choice == 0) {
      final ok = await state.pushCloud(syncKeys);
      onToast(ok ? '已上传本机配置' : '上传失败，请检查服务端');
    } else if (choice == 1) {
      await state.logout();
      onToast('已退出登录，本地配置保留');
    }
  }

  Future<void> _pickRate(BuildContext context) async {
    const rates = [0.75, 1.0, 1.25, 1.5, 2.0];
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => _TvDialog(
        title: '默认倍速',
        options: [
          for (final r in rates)
            _TvDialogOption(icon: r == state.cfg.preferences.rate ? Icons.check_circle_rounded : Icons.speed_rounded, label: r == r.roundToDouble() ? '${r.toStringAsFixed(1)}x' : '${r}x'),
        ],
      ),
    );
    if (choice != null) {
      final r = rates[choice];
      await state.updatePreferences((p) => p.rate = r);
      onToast('默认倍速已设为 ${r}x');
    }
  }

  Future<void> _pickTheme(BuildContext context) async {
    final opts = [('auto', '跟随系统'), ('dark', '深色'), ('light', '浅色')];
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => _TvDialog(
        title: '外观',
        options: [
          for (final o in opts)
            _TvDialogOption(icon: state.cfg.preferences.theme == o.$1 ? Icons.check_circle_rounded : Icons.palette_outlined, label: o.$2),
        ],
      ),
    );
    if (choice != null) {
      await state.updatePreferences((p) => p.theme = opts[choice].$1);
      onToast('外观已切换为「${opts[choice].$2}」');
    }
  }
}

class _TvSettingTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  const _TvSettingTile({required this.icon, required this.title, required this.subtitle, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TvFocusable(
        onTap: onTap,
        builder: (context, focused) => AnimatedScale(
          scale: focused ? 1.03 : 1.0,
          duration: const Duration(milliseconds: 140),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: BoxDecoration(
              color: focused ? const Color(0x26202B3A) : const Color(0xCC12161F),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.07), width: focused ? 2.2 : 1),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: VidColors.accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
                  child: Icon(icon, color: VidColors.accentBright, size: 23),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: VidColors.muted, fontSize: 13.5, height: 1.45)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TvDialogOption {
  final IconData icon;
  final String label;
  final bool danger;
  final bool selected;
  const _TvDialogOption({required this.icon, required this.label, this.danger = false, this.selected = false});
}

class _TvDialog extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<_TvDialogOption> options;
  final void Function(int)? onPick; // 非空时点按不关闭（多选勾选）
  const _TvDialog({required this.title, this.subtitle, required this.options, this.onPick});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(60),
      child: Container(
        width: 560,
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: const Color(0xF212161F),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          boxShadow: const [BoxShadow(color: Color(0xB3000000), blurRadius: 60, offset: Offset(0, 20))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(subtitle!, style: const TextStyle(color: VidColors.muted, fontSize: 14)),
            ],
            const SizedBox(height: 20),
            Flexible(
              child: SingleChildScrollView(
                child: Column(children: [
            for (var i = 0; i < options.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TvFocusable(
                  autofocus: i == 0,
                  onTap: () => onPick != null ? onPick!(i) : Navigator.pop(context, i),
                  builder: (context, focused) => AnimatedContainer(
                    duration: const Duration(milliseconds: 130),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    decoration: BoxDecoration(
                      color: focused ? const Color(0x2AFFFFFF) : (options[i].selected ? VidColors.accent.withValues(alpha: 0.85) : Colors.transparent),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.08), width: focused ? 2 : 1),
                    ),
                    child: Row(
                      children: [
                        Icon(options[i].icon, color: options[i].danger ? VidColors.danger : Colors.white, size: 23),
                        const SizedBox(width: 12),
                        Text(options[i].label,
                            style: TextStyle(color: options[i].danger ? VidColors.danger : Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              ),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
