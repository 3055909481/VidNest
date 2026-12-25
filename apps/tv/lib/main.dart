// VidNest Android TV：10 尺大屏界面，遥控器焦点导航 + 聚焦海报电影感背景
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vidnest_core/vidnest_core.dart';

/// 应用版本：CI 构建时通过 `--dart-define=APP_VERSION=<tag>` 注入（如 1.26.5）；本地开发默认 dev
const tvAppVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

/// VidHub / Windows 同步的 TV 品牌祖母绿（替代旧青色 VidColors.accent）
const kTvBrand = Color(0xFF00B574);
const kTvPill = Color(0xFF008B56); // VidHub TV 实测选中胶囊绿
const kTvPillFocus = Color(0xFF00A468);
const kTvBrandBright = Color(0xFF00C67B);
const kTvPageBg = Color(0xFF060708);
const kTvPageX = 34.0; // 逻辑页边距（1080p ratio=2 时物理 68px，防过扫描且视觉对齐 VidHub）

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
        theme: () {
          final base = buildVidTheme(Brightness.dark);
          return base.copyWith(
            scaffoldBackgroundColor: kTvPageBg,
            colorScheme: base.colorScheme.copyWith(
              primary: kTvBrand,
              secondary: kTvBrandBright,
              onPrimary: Colors.white,
              surface: kTvPageBg,
            ),
          );
        }(),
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
            SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.6, color: kTvBrand)),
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
          backgroundColor: _tab == 0 ? kTvPageBg : Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // 媒体库底色跟随当前海报取色 base；非媒体库页统一纯黑底（与 Windows 端一致）
              Positioned.fill(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 700),
                  curve: Curves.easeOut,
                  color: _tab == 0 ? (_ambientBase ?? kTvPageBg) : Colors.black,
                ),
              ),
              // 顶栏浮在内容之上（VidHub 式）：媒体库 Hero 出血到顶，导航压在海报上；
              // 非媒体库页给内容留出紧凑顶栏高度（顶栏实际高约 106dp）
              SafeArea(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Padding(
                        padding: EdgeInsets.only(top: _tab == 0 ? 0 : 116),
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
                            colors: _tab == 0
                                ? [Colors.black.withValues(alpha: 0.64), Colors.black.withValues(alpha: 0.22), Colors.transparent]
                                : [Colors.black.withValues(alpha: 0.92), Colors.black.withValues(alpha: 0.85), Colors.transparent],
                            stops: const [0, 0.58, 1],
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

    // 所有图标按钮统一 19px 图标、恒定内边距基准；聚焦时只平滑展开浅底与短文字，图标本身不缩放
    Widget iconBtn(IconData icon, String label, VoidCallback onTap, {bool alwaysLabel = false, bool active = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: TvFocusable(
          onTap: onTap,
          builder: (context, focused) {
            final showText = alwaysLabel || focused;
            final highlighted = focused || active;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              padding: EdgeInsets.symmetric(horizontal: showText ? 11 : 7, vertical: 7),
              decoration: BoxDecoration(
                color: highlighted ? const Color(0x30FFFFFF) : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: focused ? Colors.white.withValues(alpha: 0.85) : Colors.transparent, width: 1.4),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 19, color: highlighted ? Colors.white : const Color(0xE6FFFFFF)),
                if (showText) ...[
                  const SizedBox(width: 6),
                  Text(label, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600, height: 1.1)),
                ],
              ]),
            );
          },
        ),
      );
    }

    Widget tabBtn(String label, int tab) {
      final active = _tab == tab;
      return Padding(
        padding: const EdgeInsets.only(right: 10),
        child: TvFocusable(
          onTap: () => setState(() {
            _tab = tab;
            _ambient = null;
            _ambientBase = null;
          }),
          builder: (context, focused) => AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: active ? kTvPill : (focused ? kTvPillFocus : Colors.transparent),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 1.5),
            ),
            child: Text(label,
                style: TextStyle(
                    color: active || focused ? Colors.white : const Color(0xA8FFFFFF),
                    fontSize: 17,
                    fontWeight: active || focused ? FontWeight.w700 : FontWeight.w500,
                    height: 1.15)),
          ),
        ),
      );
    }

    // 整组动作（外层定位随镜像方向，内部图标-文字顺序固定 LTR）
    final actions = Directionality(
      textDirection: TextDirection.ltr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        iconBtn(Icons.settings_outlined, '设置', () => setState(() => _tab = 4), alwaysLabel: true, active: _tab == 4),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: SizedBox(height: 18, child: VerticalDivider(color: Color(0x44FFFFFF), width: 1)),
        ),
        TvFocusable(
          onTap: _switchSource,
          builder: (context, focused) => AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 35,
            constraints: const BoxConstraints(maxWidth: 224),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: focused ? const Color(0x30FFFFFF) : const Color(0x1FFFFFFF),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 1.4),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.swap_vert_rounded, size: 18, color: Colors.white),
              const SizedBox(width: 6),
              Flexible(
                child: Text(sourceName, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w600, height: 1.1)),
              ),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        iconBtn(Icons.search_rounded, '搜索', () => _showSearch()),
        iconBtn(Icons.refresh_rounded, '刷新首页', _refreshAll),
        iconBtn(Icons.edit_outlined, '媒体管理', _mediaManage),
        iconBtn(Icons.cloud_download_outlined, '云端同步', () async {
          if (!state.loggedIn) {
            _toast('登录后可用云端同步');
            return;
          }
          final ok = await state.pullCloud();
          _toast(ok ? '已获取云端数据' : '获取失败，请检查服务端地址');
        }),
      ]),
    );

    final tabs = Directionality(
      textDirection: mirror ? TextDirection.rtl : TextDirection.ltr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        tabBtn('媒体库', 0),
        tabBtn('文件源', 1),
        tabBtn('影视服务器', 2),
      ]),
    );

    final brand = Directionality(
      textDirection: TextDirection.ltr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(clock, style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 16, fontWeight: FontWeight.w500)),
        const SizedBox(width: 14),
        Image.asset('assets/brand_play.png', height: 30, fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const Icon(Icons.play_arrow_rounded, color: kTvBrandBright, size: 26)),
        const SizedBox(width: 8),
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('个人媒体中心', style: TextStyle(color: Color(0x8CFFFFFF), fontSize: 8, fontWeight: FontWeight.w500, height: 1.1, letterSpacing: 0.5)),
            SizedBox(height: 3),
            Text('VidRidge', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800, height: 1.1, letterSpacing: -0.4)),
          ],
        ),
      ]),
    );

    final subTabs = _tab == 0
        ? Directionality(
            textDirection: mirror ? TextDirection.rtl : TextDirection.ltr,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final (label, fav) in [('首页', false), ('收藏', true)]) ...[
                TvFocusable(
                  onTap: () => setState(() => _homeFav = fav),
                  builder: (context, focused) {
                    final active = _homeFav == fav;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: fav && active ? kTvPill : (focused ? const Color(0x2EFFFFFF) : Colors.transparent),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(label,
                          style: TextStyle(
                              color: active || focused ? Colors.white : const Color(0x96FFFFFF),
                              fontSize: 14.5,
                              fontWeight: active || focused ? FontWeight.w700 : FontWeight.w500,
                              height: 1.15)),
                    );
                  },
                ),
              ],
            ]),
          )
        : const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(kTvPageX, 22, kTvPageX, 6),
      child: Directionality(
        textDirection: mirror ? TextDirection.rtl : TextDirection.ltr,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Align(
                  alignment: mirror ? Alignment.centerRight : Alignment.centerLeft,
                  child: actions,
                ),
              ),
              brand,
            ]),
            const SizedBox(height: 12),
            tabs,
            if (_tab == 0) ...[const SizedBox(height: 8), subTabs],
          ],
        ),
      ),
    );
  }

  Future<void> _showSearch() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _TvSearchDialog(
        items: state.cfg.libraryIndex,
        onOpen: (it) {
          Navigator.of(context).pop();
          unawaited(_openDetail(it));
        },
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
        scale: focused ? 1.04 : 1.0,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: primary ? kTvBrand : const Color(0x1AFFFFFF),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: focused ? Colors.white : (primary ? Colors.transparent : const Color(0x29FFFFFF)), width: focused ? 2 : 1),
            boxShadow: focused && primary ? [BoxShadow(color: kTvBrand.withValues(alpha: 0.32), blurRadius: 18)] : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, color: Colors.white, size: 18), const SizedBox(width: 7)],
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w600)),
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
    // 逻辑高 540dp 的 1080p TV 下取 0.72 屏高（约 389dp），首屏露出下方海报行，不再撑满整屏
    final heroH = (MediaQuery.sizeOf(context).height * 0.72).clamp(330.0, 600.0).toDouble();
    return SizedBox(
        height: heroH,
        child: TvFocusable(
          autofocus: false,
          onTap: () => widget.onOpen(widget.items[_index]),
          onFocusChange: _onFocus,
          onArrowLeft: () => _step(-1),
          onArrowRight: () => _step(1),
          builder: (context, focused) => ColoredBox(
            color: kTvPageBg,
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 680),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      child: SizedBox.expand(
                        key: ValueKey(widget.items[_index].id),
                        child: _TvHeroBackdrop(item: widget.items[_index]),
                      ),
                    ),
                  ),
                  AmbientScrim(base: widget.ambientBase ?? kTvPageBg),
                  Transform.scale(scaleX: widget.mirror ? -1 : 1, child: const DecoratedBox(decoration: BoxDecoration(gradient: VidAmbient.leftShade))),
                  const DecoratedBox(decoration: BoxDecoration(gradient: VidAmbient.topShade)),
                  if (focused)
                    Positioned(
                      left: kTvPageX, right: kTvPageX, bottom: 14,
                      child: Center(
                        child: Container(
                          width: 26, height: 3,
                          decoration: BoxDecoration(color: kTvBrandBright, borderRadius: BorderRadius.circular(99)),
                        ),
                      ),
                    ),
                  Positioned(
                    left: kTvPageX,
                    right: kTvPageX,
                    bottom: 32,
                    child: Align(
                      alignment: widget.mirror ? Alignment.centerRight : Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: widget.mirror ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                          children: [
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              child: Text(
                                widget.items[_index].title,
                                key: ValueKey('title-${widget.items[_index].id}'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: widget.mirror ? TextAlign.right : TextAlign.left,
                                style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, height: 1.2, letterSpacing: -0.4),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: widget.mirror ? MainAxisAlignment.end : MainAxisAlignment.start,
                              children: [
                                if (widget.items[_index].rating != null && widget.items[_index].rating! > 0) ...[
                                  Text('★ ${widget.items[_index].rating!.toStringAsFixed(1)}', style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 13.5, fontWeight: FontWeight.w700)),
                                  const SizedBox(width: 12),
                                  Text('|', style: TextStyle(color: Colors.white.withValues(alpha: 0.32), fontSize: 13)),
                                  const SizedBox(width: 12),
                                ],
                                if (widget.items[_index].year != null) ...[
                                  Text('${widget.items[_index].year}', style: const TextStyle(color: Color(0xE0FFFFFF), fontSize: 13.5, fontWeight: FontWeight.w500)),
                                  const SizedBox(width: 12),
                                  Text('|', style: TextStyle(color: Colors.white.withValues(alpha: 0.32), fontSize: 13)),
                                  const SizedBox(width: 12),
                                ],
                                Text(widget.items[_index].kind == 'episode' ? '电视剧' : '电影',
                                    style: const TextStyle(color: Color(0xE0FFFFFF), fontSize: 13.5, fontWeight: FontWeight.w500)),
                              ],
                            ),
                            const SizedBox(height: 8),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              child: Text(
                                widget.items[_index].overview ?? '',
                                key: ValueKey('ov-${widget.items[_index].id}'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: widget.mirror ? TextAlign.right : TextAlign.left,
                                style: const TextStyle(color: Color(0xFFD4DCE8), fontSize: 13, height: 1.5),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.info_outline_rounded, color: focused ? kTvBrandBright : const Color(0xB3FFFFFF), size: 13),
                                const SizedBox(width: 5),
                                Text(focused ? '按 OK 进入详情播放' : '点击 / OK 查看详情',
                                    style: TextStyle(color: focused ? kTvBrandBright : const Color(0xB3FFFFFF), fontSize: 11.5, fontWeight: FontWeight.w500)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (widget.items.length > 1)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 14,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(widget.items.length, (i) {
                          final active = i == _index;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 240),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: active ? 20 : 6,
                            height: 4,
                            decoration: BoxDecoration(
                              color: active ? Colors.white : Colors.white.withValues(alpha: 0.35),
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
  const _TvHeroBackdrop({required this.item});

  @override
  Widget build(BuildContext context) {
    final url = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');
    if (url.isEmpty) {
      return const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF1E2A3B), Color(0xFF10141C)])));
    }
    return Image.network(url, width: double.infinity, height: double.infinity, fit: BoxFit.cover,
        alignment: const Alignment(0, -0.25),
        errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF171C27)));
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
        scale: focused ? 1.05 : 1.0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: focused ? Colors.white : Colors.transparent, width: focused ? 2.4 : 0),
                  boxShadow: focused
                      ? [BoxShadow(color: Colors.black.withValues(alpha: 0.65), blurRadius: 22, offset: const Offset(0, 8))]
                      : [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 12, offset: const Offset(0, 5))],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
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
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 30, fontWeight: FontWeight.w800)),
                        ),
                      if (item.rating != null && item.rating! > 0)
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: const BoxDecoration(color: kTvPill, borderRadius: BorderRadius.only(topLeft: Radius.circular(7))),
                            child: Text(item.rating!.toStringAsFixed(1), style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700, height: 1.2)),
                          ),
                        ),
                      if (item.kind == 'episode' && item.episode != null)
                        Positioned(
                          left: 5,
                          top: 5,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.62), borderRadius: BorderRadius.circular(5)),
                            child: Text('S${item.season ?? 1}:E${item.episode}', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: focused ? Colors.white : const Color(0xFFD7DDE6), fontSize: 13, fontWeight: FontWeight.w600, height: 1.2)),
            if (item.year != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('${item.year}', style: const TextStyle(color: VidColors.muted, fontSize: 11, height: 1.15)),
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
      padding: const EdgeInsets.fromLTRB(kTvPageX, 4, kTvPageX, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(title, style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w700, letterSpacing: -0.4)),
          const SizedBox(width: 12),
          Text(subtitle, style: const TextStyle(color: VidColors.muted, fontSize: 13)),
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
    final genreRows = buildCategoryRows(items, maxRows: 14).where((r) => !cfg.preferences.hiddenGenres.contains(r.name)).toList();
    final deduped = dedupeBrowseItems(items);
    final picked = pickHeroItems(items, limit: 5);
    final heroItems = picked.isNotEmpty
        ? picked
        : ([...items]..sort((a, b) => b.addedAt.compareTo(a.addedAt))).take(5).toList();

    if (items.isEmpty && cfg.libraryIndex.isEmpty) {
      // VidHub 式无框空态：无笨重描边大盒子，小图标 + 适中标题 + 短说明 + 紧凑按钮，顶栏下方留白充足
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(kTvPageX, 176, kTvPageX, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: kTvBrand.withValues(alpha: 0.13)),
              child: const Icon(Icons.movie_outlined, color: kTvBrandBright, size: 26),
            ),
            const SizedBox(height: 18),
            const Text('打造你的家庭影院', style: TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
            const SizedBox(height: 10),
            const SizedBox(
              width: 600,
              child: Text('添加 Emby / Jellyfin / Plex 影视服务器，或连接 WebDAV / AList 网盘。\n保存后自动读取媒体库，用遥控器在海报墙里挑选影片。',
                  style: TextStyle(color: Color(0xFF9AA4B2), fontSize: 14.5, height: 1.6)),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                TvActionButton(label: '添加影视服务器', icon: Icons.add_rounded, autofocus: true, onTap: () => onAddServer()),
                TvActionButton(label: '添加网盘 / NAS', icon: Icons.folder_open_rounded, primary: false, onTap: onAddStorage),
              ],
            ),
            if (state.importing)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: kTvBrandBright)),
                    const SizedBox(width: 10),
                    Flexible(child: Text(state.importStep ?? '正在读取媒体库…', style: const TextStyle(color: kTvBrandBright, fontSize: 13))),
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
          )
        else
          const SliverToBoxAdapter(child: SizedBox(height: 150)),
        if (continueList.isNotEmpty) ...[
          const SliverToBoxAdapter(child: _TvSectionTitle('继续观看')),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 126,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: kTvPageX),
                physics: const BouncingScrollPhysics(),
                itemCount: continueList.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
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
              height: 234,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: kTvPageX),
                physics: const BouncingScrollPhysics(),
                itemCount: row.items.length > 14 ? 14 : row.items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 16),
                itemBuilder: (context, i) {
                  final it = row.items[i];
                  return SizedBox(
                    width: 128,
                    child: TvPosterCard(item: it, onTap: () => onOpenDetail(it), onFocusImage: onAmbient),
                  );
                },
              ),
            ),
          ),
        ],
        if (items.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(kTvPageX, 12, kTvPageX, 24),
              child: Text('当前来源暂无影片，点击顶部「全部来源」切换来源或点刷新图标重新读取。',
                  style: TextStyle(color: VidColors.muted, fontSize: 14)),
            ),
          ),
        const SliverToBoxAdapter(child: _TvSectionTitle('全部影片')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(kTvPageX, 0, kTvPageX, 40),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: width >= 1300 ? 7 : 6, mainAxisSpacing: 20, crossAxisSpacing: 14, childAspectRatio: 0.53),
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
      padding: const EdgeInsets.fromLTRB(kTvPageX, 20, kTvPageX, 10),
      child: Text(title, style: const TextStyle(color: Color(0xFFF2F5F8), fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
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
        scale: focused ? 1.05 : 1.0,
        duration: const Duration(milliseconds: 160),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 216,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: focused ? Colors.white : Colors.transparent, width: focused ? 2.4 : 0),
            boxShadow: focused ? [BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 18)] : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (url.isNotEmpty)
                  Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF171C27)))
                else
                  const ColoredBox(color: Color(0xFF171C27)),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black.withValues(alpha: 0.84)]),
                  ),
                ),
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 10,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: progress.clamp(0.02, 1.0),
                          minHeight: 3,
                          backgroundColor: Colors.white.withValues(alpha: 0.24),
                          valueColor: const AlwaysStoppedAnimation(kTvBrandBright),
                        ),
                      ),
                    ],
                  ),
                ),
                if (focused) const Center(child: Icon(Icons.play_circle_fill_rounded, color: Color(0xD9FFFFFF), size: 32)),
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
                          color: selected ? kTvBrand.withValues(alpha: 0.22) : (focused ? const Color(0x24FFFFFF) : const Color(0x14FFFFFF)),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: focused ? Colors.white : (selected ? kTvBrand.withValues(alpha: 0.6) : Colors.transparent), width: focused ? 2 : 1),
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
                  padding: const EdgeInsets.fromLTRB(kTvPageX, 22, kTvPageX, 46),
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
        padding: const EdgeInsets.fromLTRB(kTvPageX, 18, kTvPageX, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('还没有文件源', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          const Text('添加 WebDAV / AList / NAS 网盘后，海报汇入「媒体库」。', style: TextStyle(color: VidColors.muted, fontSize: 14)),
          const SizedBox(height: 20),
          TvActionButton(label: '添加文件源', icon: Icons.create_new_folder_outlined, autofocus: true, onTap: onAdd),
        ]),
      );
    }
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(kTvPageX, 14, kTvPageX, 40),
      children: [
        Wrap(
          spacing: 18,
          runSpacing: 16,
          children: [
            for (final src in sources)
              TvFocusable(
                onTap: () => _actions(context, src),
                builder: (context, focused) => AnimatedScale(
                  scale: focused ? 1.03 : 1.0,
                  duration: const Duration(milliseconds: 150),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 404,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF282828),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.06), width: focused ? 2 : 1),
                    ),
                    child: Opacity(
                      opacity: src.enabled ? 1 : 0.55,
                      child: Row(children: [
                        const Icon(Icons.folder_rounded, color: Color(0xFFFFC107), size: 34),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(src.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 4),
                            Text('${src.kind.name} · ${src.enabled ? '已启用' : '已隐藏'}',
                                style: const TextStyle(color: Color(0xFFB0B6C0), fontSize: 12)),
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
            padding: const EdgeInsets.fromLTRB(kTvPageX, 16, kTvPageX, 0),
            child: Row(
              children: [
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: kTvBrandBright)),
                const SizedBox(width: 10),
                Text(state.importStep ?? '正在刷新…', style: const TextStyle(color: kTvBrandBright, fontSize: 15)),
              ],
            ),
          ),
        Expanded(
          child: servers.isEmpty
              ? SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Padding(
                  padding: const EdgeInsets.fromLTRB(kTvPageX, 14, kTvPageX, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.dns_outlined, color: kTvBrandBright, size: 30),
                      const SizedBox(height: 12),
                      const Text('还没有影视服务器', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      const Text('支持 Emby、Jellyfin、Plex，以及飞牛 / 绿联 / 极空间等 NAS 影视中心。\n添加后自动读取媒体库，海报汇入「媒体库」。',
                          style: TextStyle(color: VidColors.muted, fontSize: 14, height: 1.6)),
                      const SizedBox(height: 20),
                      TvActionButton(label: '添加服务器', icon: Icons.add_rounded, onTap: () => onAdd()),
                    ],
                  ),
                ),
                )
              : ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(kTvPageX, 14, kTvPageX, 40),
                  children: [
                    Wrap(
                      spacing: 16,
                      runSpacing: 16,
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
          width: 420,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF282828),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.06), width: focused ? 2 : 1),
          ),
          child: Opacity(
            opacity: server.enabled ? 1 : 0.55,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    VinBrandIcon(text: sp.brandText, color: sp.brandColor, size: 34, fontSize: 15, iconUrl: server.icon),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(serverDisplayName(server), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(serverBaseUrl(server), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFB0B6C0), fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _chip('电影 $movies'),
                    const SizedBox(width: 6),
                    _chip('剧集 $shows'),
                    const Spacer(),
                    Container(width: 7, height: 7, decoration: BoxDecoration(shape: BoxShape.circle, color: server.enabled ? kTvBrandBright : VidColors.muted)),
                    const SizedBox(width: 5),
                    Flexible(child: Text('${sp.label} · ${server.enabled ? '已启用' : '已隐藏'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: VidColors.muted, fontSize: 11.5))),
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
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(6)),
        child: Text(t, style: const TextStyle(color: Color(0xFFB9C2D0), fontSize: 11.5, fontWeight: FontWeight.w500)),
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
      padding: const EdgeInsets.fromLTRB(kTvPageX, 4, kTvPageX, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('设置', style: TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w700, letterSpacing: -0.4)),
          const SizedBox(height: 4),
          const Text('账号同步、播放偏好与数据管理', style: TextStyle(color: VidColors.muted, fontSize: 13)),
          const SizedBox(height: 16),
          Wrap(
            spacing: 20,
            runSpacing: 20,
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
      width: 414,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(title, style: const TextStyle(color: VidColors.muted, fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: 0.3)),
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
      padding: const EdgeInsets.only(bottom: 10),
      child: TvFocusable(
        onTap: onTap,
        builder: (context, focused) => AnimatedScale(
          scale: focused ? 1.02 : 1.0,
          duration: const Duration(milliseconds: 140),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
            decoration: BoxDecoration(
              color: focused ? const Color(0xFF333A46) : const Color(0xFF232528),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.05), width: focused ? 1.8 : 1),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(color: kTvBrand.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(9)),
                  child: Icon(icon, color: kTvBrandBright, size: 18),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: VidColors.muted, fontSize: 12, height: 1.4)),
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
      insetPadding: const EdgeInsets.symmetric(horizontal: 48, vertical: 36),
      child: Container(
        width: 450,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xF61C1E23),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
          boxShadow: const [BoxShadow(color: Color(0xB3000000), blurRadius: 44, offset: Offset(0, 16))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700))),
            if (subtitle != null) ...[
              const SizedBox(height: 5),
              Center(child: Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: VidColors.muted, fontSize: 12))),
            ],
            const SizedBox(height: 14),
            Flexible(
              child: SingleChildScrollView(
                child: Column(children: [
            for (var i = 0; i < options.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: TvFocusable(
                  autofocus: i == 0,
                  onTap: () => onPick != null ? onPick!(i) : Navigator.pop(context, i),
                  builder: (context, focused) => AnimatedContainer(
                    duration: const Duration(milliseconds: 130),
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                    decoration: BoxDecoration(
                      color: options[i].selected
                          ? (focused ? kTvPillFocus : kTvPill)
                          : (focused ? const Color(0x2BFFFFFF) : const Color(0x12FFFFFF)),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 1.4),
                    ),
                    child: Row(
                      children: [
                        Icon(options[i].icon, color: options[i].danger ? VidColors.danger : Colors.white, size: 19),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(options[i].label, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: options[i].danger ? VidColors.danger : Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
                        ),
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

/// TV 搜索弹窗：替代原先点击「搜索」却跳进「发现」页的问题；支持系统软键盘输入与实时网格结果
class _TvSearchDialog extends StatefulWidget {
  final List<LibraryItem> items;
  final ValueChanged<LibraryItem> onOpen;
  const _TvSearchDialog({required this.items, required this.onOpen});

  @override
  State<_TvSearchDialog> createState() => _TvSearchDialogState();
}

class _TvSearchDialogState extends State<_TvSearchDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final matches = q.isEmpty
        ? const <LibraryItem>[]
        : widget.items.where((it) => it.title.toLowerCase().contains(q) || it.name.toLowerCase().contains(q)).take(30).toList();
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 56, vertical: 32),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 860),
        height: (MediaQuery.sizeOf(context).height - 96).clamp(280.0, 560.0).toDouble(),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFA17191E),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          boxShadow: const [BoxShadow(color: Color(0xB3000000), blurRadius: 44, offset: Offset(0, 16))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('搜索媒体库', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
                const Spacer(),
                if (q.isNotEmpty) Text('找到 ${matches.length} 部', style: const TextStyle(color: VidColors.muted, fontSize: 13)),
                const SizedBox(width: 10),
                TvFocusable(
                  onTap: () => Navigator.of(context).pop(),
                  builder: (context, focused) => Container(
                    width: 30, height: 30,
                    decoration: BoxDecoration(
                      color: focused ? Colors.white : const Color(0x1AFFFFFF),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.close_rounded, size: 17, color: focused ? Colors.black : Colors.white),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ctrl,
              autofocus: true,
              onChanged: (v) => setState(() => _query = v),
              textInputAction: TextInputAction.search,
              style: const TextStyle(color: Colors.white, fontSize: 15),
              decoration: InputDecoration(
                hintText: '输入片名关键字，按确定键调起键盘…',
                hintStyle: const TextStyle(color: Color(0x7AFFFFFF), fontSize: 14),
                prefixIcon: const Icon(Icons.search_rounded, color: Color(0xB3FFFFFF), size: 20),
                filled: true,
                fillColor: const Color(0x14FFFFFF),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: kTvBrandBright, width: 1.6)),
              ),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: q.isEmpty
                  ? const Center(child: Text('输入关键字即可实时匹配媒体库影片', style: TextStyle(color: VidColors.muted, fontSize: 14)))
                  : matches.isEmpty
                      ? const Center(child: Text('没有找到匹配的影片', style: TextStyle(color: VidColors.muted, fontSize: 14)))
                      : GridView.builder(
                          physics: const BouncingScrollPhysics(),
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 6, mainAxisSpacing: 16, crossAxisSpacing: 12, childAspectRatio: 0.54,
                          ),
                          itemCount: matches.length,
                          itemBuilder: (context, i) {
                            final it = matches[i];
                            return TvPosterCard(item: it, onTap: () => widget.onOpen(it));
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
