// VidNest 移动端（Android 手机）：iOS 风格界面，不登录可用，可选登录同步
import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vidnest_core/vidnest_core.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final storage = await openAppStorage();
  final state = VidNestAppState(storage: storage);
  runApp(VidNestApp(state: state));
  // 与 Android TV 一致：libmpv 原生库体积大，放到首帧后再预热；立即播放时 VidPlayerController.open 会兜底初始化
  Timer(const Duration(milliseconds: 1500), initVidPlayer);
}

/// 应用版本：CI 构建时通过 `--dart-define=APP_VERSION=<tag>` 注入（如 1.26.5）；本地开发默认 dev
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

Route<T> fadeRoute<T>(Widget page) => PageRouteBuilder<T>(
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 190),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, anim, __, child) =>
          FadeTransition(opacity: CurvedAnimation(parent: anim, curve: Curves.easeOutCubic), child: child),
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
  @override
  void initState() {
    super.initState();
    widget.state.init();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) {
        final theme = widget.state.cfg.preferences.theme;
        return MaterialApp(
          title: 'VidRidge',
          debugShowCheckedModeBanner: false,
          theme: buildVidTheme(Brightness.light),
          darkTheme: buildVidTheme(Brightness.dark),
          themeMode: theme == 'light'
              ? ThemeMode.light
              : theme == 'dark'
                  ? ThemeMode.dark
                  : ThemeMode.system,
          builder: (context, child) => VinUpdateLayer(
            controller: widget.state.updater,
            child: child ?? const SizedBox.shrink(),
          ),
          home: widget.state.ready ? HomeShell(state: widget.state) : const _BootSplash(),
        );
      },
    );
  }
}

class _BootSplash extends StatelessWidget {
  const _BootSplash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: VidColors.bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _BrandMark(size: 64),
            SizedBox(height: 18),
            Text('VidRidge', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 0.6)),
            SizedBox(height: 18),
            SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2, color: VidColors.accent)),
          ],
        ),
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

  VidNestAppState get state => widget.state;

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
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        return AmbientBackground(
          baseColor: _tab == 0 ? _ambientBase : null,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            extendBody: true,
            // 首页 Hero 海报全幅出血到屏幕顶部（含状态栏下），不加顶部 SafeArea；
            // 其他 tab 保持 SafeArea 不受影响
            body: IndexedStack(
              index: _tab,
              children: [
                _HomeTab(
                  state: state,
                  onOpenDetail: _openDetail,
                  onAddServer: _openAddServer,
                  onAddStorage: _openAddStorage,
                  onGoDiscover: () => setState(() => _tab = 1),
                  onAmbient: _setAmbient,
                  onAmbientColor: _setAmbientColor,
                  ambientBase: _ambientBase,
                ),
                SafeArea(bottom: false, child: _DiscoverTab(state: state, onOpenDetail: _openDetail)),
                SafeArea(bottom: false, child: _SourcesTab(state: state, onAdd: _openAddStorage, onGoServers: () => setState(() => _tab = 3))),
                SafeArea(bottom: false, child: _ServersTab(state: state, onAdd: _openAddServer, onEdit: (ms) => _openAddServer(existing: ms), onOpenDetail: _openDetail)),
                SafeArea(bottom: false, child: _SettingsTab(state: state, onLogin: _openLogin)),
              ],
            ),
            bottomNavigationBar: _GlassTabBar(index: _tab, onChanged: (i) {
              HapticFeedback.selectionClick();
              setState(() => _tab = i);
            }),
          ),
        );
      },
    );
  }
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
          borderRadius: BorderRadius.circular(28),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
            child: Container(
              height: 66,
              decoration: BoxDecoration(
                color: p.dark ? const Color(0xCC161A23) : const Color(0xD9FFFFFF),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: p.dark ? const Color(0x14FFFFFF) : const Color(0x12000000), width: 0.8),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: p.dark ? 0.42 : 0.12), blurRadius: 24, offset: const Offset(0, 8))],
              ),
              child: Row(
                children: List.generate(items.length, (i) {
                  final selected = i == index;
                  return Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(i),
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: selected ? VidColors.accent.withValues(alpha: p.dark ? 0.16 : 0.12) : Colors.transparent,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(items[i].$1, size: 22, color: selected ? VidColors.accentBright : p.muted),
                              const SizedBox(height: 2),
                              Text(
                                items[i].$2,
                                style: TextStyle(
                                  color: selected ? VidColors.accentBright : p.muted,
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

// ============================== 首页 ==============================

class _HomeTab extends StatelessWidget {
  final VidNestAppState state;
  final Future<void> Function(LibraryItem) onOpenDetail;
  final Future<void> Function({MediaServer? existing, ServerKind? initialKind}) onAddServer;
  final Future<void> Function() onAddStorage;
  final VoidCallback onGoDiscover;
  final ValueChanged<String?>? onAmbient;
  final ValueChanged<Color?>? onAmbientColor;
  final Color? ambientBase;
  const _HomeTab({
    required this.state,
    required this.onOpenDetail,
    required this.onAddServer,
    required this.onAddStorage,
    required this.onGoDiscover,
    this.onAmbient,
    this.onAmbientColor,
    this.ambientBase,
  });

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final items = state.cfg.libraryIndex;
    final activeServers = state.cfg.mediaServers.where((m) => m.enabled).toList();
    final visibleItems = activeServers.isEmpty && state.cfg.mediaServers.isNotEmpty
        ? const <LibraryItem>[]
        : items;
    final continueList = continueWatching(state.cfg);
    final width = MediaQuery.of(context).size.width;
    final cols = width >= 600 ? 4 : (width >= 420 ? 3 : 2);
    final browseItems = dedupeBrowseItems(visibleItems);
    final picked = pickHeroItems(visibleItems, limit: 5);
    final heroItems = picked.isNotEmpty
        ? picked
        : ([...visibleItems]..sort((a, b) => b.addedAt.compareTo(a.addedAt))).take(5).toList();
    final genreRows = buildCategoryRows(visibleItems, maxRows: 24);

    if (visibleItems.isEmpty) {
      // 空库无标题栏、无搜索入口（搜索走发现页），仅避开状态栏
      return Column(
        children: [
          SizedBox(height: MediaQuery.of(context).padding.top + 10),
          if (state.importing) Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), child: _ImportBanner(state: state)),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 120),
              child: VinEmptyState(
                icon: Icons.auto_awesome_rounded,
                title: '开始打造你的海报墙',
                message: '添加 Emby / Jellyfin / Plex 影视服务器，或连接 WebDAV / AList 网盘。\n保存后自动读取媒体库，海报直接汇入这里。',
                actions: [
                  SizedBox(
                    width: 260,
                    child: VinPrimaryButton(
                      label: '添加影视服务器',
                      icon: Icons.dns_rounded,
                      onTap: () => onAddServer(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: 260,
                    child: VinGhostButton(
                      label: '添加网盘 / NAS',
                      icon: Icons.folder_open_rounded,
                      onTap: onAddStorage,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    // Hero 出血到状态栏下：状态栏图标强制浅色，配顶部压暗保可读
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (p.dark || heroItems.isNotEmpty) ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: RefreshIndicator(
      color: VidColors.accent,
      backgroundColor: p.card,
      // Hero 出血到顶，下拉指示器避开状态栏与 header
      displacement: MediaQuery.of(context).padding.top + 64,
      onRefresh: () async {
        for (final ms in activeServers) {
          try {
            await state.refreshServer(ms);
          } catch (e) {
            if (context.mounted) showVinToast(context, '刷新「${serverDisplayName(ms)}」失败：$e', error: true);
          }
        }
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          // Hero 全幅出血到屏幕顶部，无标题栏、无搜索按钮（搜索走发现页）
          if (heroItems.isNotEmpty)
            SliverToBoxAdapter(
              child: _HeroCarousel(
                items: heroItems,
                onTap: onOpenDetail,
                onAmbient: onAmbient,
                onAmbientColor: onAmbientColor,
                ambientBase: ambientBase,
              ),
            ),
          if (state.importing)
            SliverToBoxAdapter(
              child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: _ImportBanner(state: state)),
            ),
          if (continueList.isNotEmpty) ...[
            const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: VinSectionTitle('继续观看'))),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 150,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  physics: const BouncingScrollPhysics(),
                  itemCount: continueList.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (context, i) {
                    final it = continueList[i];
                    final pb = state.cfg.playback[it.id];
                    return _ContinueCard(item: it, progress: pb?.progress ?? 0, onTap: () => onOpenDetail(it));
                  },
                ),
              ),
            ),
          ],
          for (final row in genreRows)
            SliverToBoxAdapter(
              child: _GenreRail(state: state, row: row, onOpenDetail: onOpenDetail),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: VinSectionTitle(
                continueList.isNotEmpty ? '全部影片' : '最近添加',
                subtitle: '共 ${browseItems.length} 部',
                actionLabel: '搜索',
                onAction: onGoDiscover,
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisSpacing: 18,
                crossAxisSpacing: 12,
                childAspectRatio: 0.56,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, i) {
                  final it = browseItems[i];
                  final pb = state.cfg.playback[it.id];
                  return PosterCard(
                    item: it,
                    heroTag: 'poster-${it.id}-grid',
                    badge: (pb?.played ?? false) ? '已看' : (it.kind == 'episode' && it.episode != null ? 'S${it.season ?? 1}:E${it.episode}' : null),
                    onTap: () => onOpenDetail(it),
                  );
                },
                childCount: browseItems.length,
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

/// 首页分类行：标题 + 横向海报（剧集一剧一卡）；点「全部」进入该分类全量网格
class _GenreRail extends StatelessWidget {
  final VidNestAppState state;
  final GenreRow row;
  final Future<void> Function(LibraryItem) onOpenDetail;
  const _GenreRail({required this.state, required this.row, required this.onOpenDetail});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final width = MediaQuery.of(context).size.width;
    final cols = width >= 600 ? 4 : 3;
    final cardW = ((width - 32 - (cols - 1) * 12) / cols).clamp(84.0, 160.0);
    final railH = cardW / 0.56 + 4;
    final items = row.items;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 6, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  row.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.text, fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -0.3),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).push(
                  fadeRoute(_GenreItemsPage(state: state, genre: row.name, source: row.source)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(children: [
                    Text('全部', style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    Icon(Icons.chevron_right_rounded, color: p.muted, size: 17),
                  ]),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: railH,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            physics: const BouncingScrollPhysics(),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, i) {
              final it = items[i];
              return SizedBox(
                width: cardW,
                child: PosterCard(
                  item: it,
                  heroTag: 'genre-${row.name}-${it.id}',
                  onTap: () => onOpenDetail(it),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 分类全量页：按真实分类展示全部影片 / 剧集（已去重）
class _GenreItemsPage extends StatelessWidget {
  final VidNestAppState state;
  final String genre;
  final String source;
  const _GenreItemsPage({required this.state, required this.genre, this.source = 'genre'});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final p = VidPalette.of(context);
        final width = MediaQuery.of(context).size.width;
        final cols = width >= 600 ? 5 : (width >= 420 ? 4 : 3);
        final items = categoryBrowseItems(state.cfg.libraryIndex, genre, source: source);
        return Scaffold(
          backgroundColor: p.bg,
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 16, 8),
                  child: Row(children: [
                    VinCircleButton(
                      icon: Icons.arrow_back_ios_new_rounded,
                      onTap: () => Navigator.of(context).maybePop(),
                      tooltip: '返回',
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(genre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
                        Text('共 ${items.length} 部', style: TextStyle(color: p.muted, fontSize: 12.5)),
                      ]),
                    ),
                  ]),
                ),
                Expanded(
                  child: items.isEmpty
                      ? const VinEmptyState(
                          icon: Icons.movie_filter_rounded,
                          title: '这个分类还没有影片',
                          message: '刷新媒体库后再试一次',
                        )
                      : GridView.builder(
                          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 40),
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: cols,
                            mainAxisSpacing: 18,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.56,
                          ),
                          itemCount: items.length,
                          itemBuilder: (context, i) {
                            final it = items[i];
                            return PosterCard(
                              item: it,
                              heroTag: 'genre-all-${it.id}',
                              onTap: () => Navigator.of(context).push(fadeRoute(DetailScreen(state: state, item: it))),
                            );
                          },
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

class _ImportBanner extends StatelessWidget {
  final VidNestAppState state;
  const _ImportBanner({required this.state});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: VidColors.accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: VidColors.accent.withValues(alpha: 0.25), width: 0.8),
      ),
      child: Row(
        children: [
          const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: VidColors.accentBright)),
          const SizedBox(width: 11),
          Expanded(
            child: Text(state.importStep ?? '正在读取媒体库…',
                style: const TextStyle(color: VidColors.accentBright, fontSize: 13, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }
}

class _HeroCarousel extends StatefulWidget {
  final List<LibraryItem> items;
  final Future<void> Function(LibraryItem) onTap;
  final ValueChanged<String?>? onAmbient;
  final ValueChanged<Color?>? onAmbientColor;
  final Color? ambientBase;
  const _HeroCarousel({required this.items, required this.onTap, this.onAmbient, this.onAmbientColor, this.ambientBase});

  @override
  State<_HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<_HeroCarousel> {
  // 全幅海报轮播：出血到屏幕顶部（含状态栏下），约占屏高 58%（含顶部）；
  // 无标题栏、无搜索按钮；海报下缘以多段渐变溶入整页底色（终点与整页同色）；
  // 居中标题（VidHub 式），自动轮播 6.5s，用户拖动时暂停并按 Pager 偏移驱动圆点
  final _controller = PageController(viewportFraction: 1.0);
  int _index = 0;
  double _page = 0;
  Timer? _timer;
  bool _dragging = false;

  String _imageOf(LibraryItem item) =>
      (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final page = _controller.page ?? _index.toDouble();
      if ((page - _page).abs() > 0.001) {
        setState(() => _page = page);
        _reportAmbient(page);
      }
    });
    // 预取全部轮播海报的底色，切页时直接命中缓存、底色同步过渡
    for (final item in widget.items) {
      AmbientColor.baseFor(_imageOf(item));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.items.isNotEmpty) widget.onAmbient?.call(_imageOf(widget.items[_index]));
    });
    _startTimer();
  }

  // 按 Pager 偏移在相邻两张海报的底色间逐帧插值上报，整页背景与渐变终点同步跟随滑动，
  // 不等 onPageChanged 落定后再动画追赶（那会在 Hero 下缘短暂露出横条分隔）
  void _reportAmbient(double page) {
    if (widget.items.isEmpty) return;
    final p = VidPalette.of(context);
    final fallback = widget.ambientBase ?? p.bg;
    Color colorOf(int i) =>
        AmbientColor.peek(_imageOf(widget.items[i.clamp(0, widget.items.length - 1)])) ?? fallback;
    final lo = page.floor().clamp(0, widget.items.length - 1);
    final hi = page.ceil().clamp(0, widget.items.length - 1);
    final t = (page - lo).clamp(0.0, 1.0);
    widget.onAmbientColor?.call(Color.lerp(colorOf(lo), colorOf(hi), t));
  }

  void _startTimer() {
    _timer?.cancel();
    if (widget.items.length < 2) return;
    _timer = Timer.periodic(const Duration(milliseconds: 6500), (_) {
      if (_dragging || !mounted) return;
      final next = (_index + 1) % widget.items.length;
      _controller.animateToPage(next, duration: const Duration(milliseconds: 720), curve: Curves.easeOutCubic);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.of(context).size.height;
    final heroH = (screenH * 0.58).clamp(420.0, 620.0).toDouble();
    return SizedBox(
      height: heroH,
      child: Stack(
        children: [
          // 海报全幅出血到顶；溶入只靠底部渐变终点 = 整页底色完成，
          // 不再用 Clip.none 出血层溢出盖到下方卡片（会形成横贯硬边带）
          NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n is ScrollStartNotification && n.dragDetails != null) {
                _dragging = true;
                _timer?.cancel();
              } else if (n is ScrollEndNotification) {
                _dragging = false;
                _startTimer();
              }
              return false;
            },
            child: PageView.builder(
              controller: _controller,
              itemCount: widget.items.length,
              onPageChanged: (i) {
                setState(() => _index = i);
                widget.onAmbient?.call(_imageOf(widget.items[i]));
              },
              itemBuilder: (context, i) => _HeroSlide(
                item: widget.items[i],
                onTap: () => widget.onTap(widget.items[i]),
                ambientBase: widget.ambientBase,
              ),
            ),
          ),
          // 圆点：叠在海报下缘居中，宽度按 Pager 偏移连续插值（拖到一半就是中间态）
          if (widget.items.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 14,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(widget.items.length, (i) {
                  final t = (1 - (_page - i).abs()).clamp(0.0, 1.0);
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: 6 + 14 * t,
                    height: 6,
                    decoration: BoxDecoration(
                      color: Color.lerp(Colors.white.withValues(alpha: 0.38), Colors.white, t),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  );
                }),
              ),
            ),
        ],
      ),
    );
  }
}

class _HeroSlide extends StatelessWidget {
  final LibraryItem item;
  final VoidCallback onTap;
  final Color? ambientBase;
  const _HeroSlide({required this.item, required this.onTap, this.ambientBase});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final url = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');
    // 海报铺满轮播区；底部多段 smoothstep 渐变终点 = 海报取色整页底色，居中标题
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (url.isNotEmpty)
            Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF171C27)))
          else
            const DecoratedBox(
              decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF1B2333), Color(0xFF0E1118)])),
            ),
          // 渐变终点与整页背景同为取色 base（浅色主题回退固定底色），无黑带
          AmbientScrim(base: p.dark ? (ambientBase ?? p.bg) : p.bg, animate: false),
          // 顶部压暗：状态栏图标叠在海报上保可读
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x9405080C), Color(0x4705080C), Color(0x0005080C)],
                stops: [0, 0.22, 0.40],
              ),
            ),
          ),
          Positioned(
            left: 28,
            right: 28,
            bottom: 44,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(color: VidColors.accent.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(6)),
                      child: Text(item.kind == 'episode' ? '剧集' : '电影',
                          style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
                    ),
                    if (item.year != null) ...[
                      const SizedBox(width: 8),
                      Text('${item.year}', style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                    if (item.rating != null) ...[
                      const SizedBox(width: 8),
                      const Icon(Icons.star_rounded, color: VidColors.gold, size: 14),
                      const SizedBox(width: 2),
                      Text(item.rating!.toStringAsFixed(1), style: const TextStyle(color: VidColors.gold, fontSize: 12, fontWeight: FontWeight.w700)),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                Text(item.title,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w800, height: 1.2, letterSpacing: -0.4,
                        shadows: [Shadow(color: Color(0x99000000), blurRadius: 16, offset: Offset(0, 2))])),
                if ((item.overview ?? '').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(item.overview!,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xD9FFFFFF), fontSize: 12.5, height: 1.55)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  final LibraryItem item;
  final double progress;
  final VoidCallback onTap;
  const _ContinueCard({required this.item, required this.progress, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final url = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 232,
          height: 132,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (url.isNotEmpty)
                Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF171C27)))
              else
                const ColoredBox(color: Color(0xFF171C27)),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black.withValues(alpha: 0.82)],
                  ),
                ),
              ),
              Positioned(
                left: 10,
                right: 10,
                bottom: 10,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: progress.clamp(0.02, 1.0).toDouble(),
                        minHeight: 3,
                        backgroundColor: Colors.white.withValues(alpha: 0.22),
                        valueColor: const AlwaysStoppedAnimation(VidColors.accentBright),
                      ),
                    ),
                  ],
                ),
              ),
              const Center(
                child: Icon(Icons.play_circle_fill_rounded, color: Color(0xE6FFFFFF), size: 38),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================== 发现 ==============================

class _DiscoverTab extends StatefulWidget {
  final VidNestAppState state;
  final Future<void> Function(LibraryItem) onOpenDetail;
  const _DiscoverTab({required this.state, required this.onOpenDetail});

  @override
  State<_DiscoverTab> createState() => _DiscoverTabState();
}

class _DiscoverTabState extends State<_DiscoverTab> {
  final _query = TextEditingController();
  String _filter = 'all';

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<LibraryItem> _results() {
    final cfg = widget.state.cfg;
    final q = _query.text.trim().toLowerCase();
    Iterable<LibraryItem> list = cfg.libraryIndex;
    switch (_filter) {
      case 'movie':
        list = list.where((i) => i.kind != 'episode');
        break;
      case 'episode':
        list = list.where((i) => i.kind == 'episode');
        break;
      case 'fav':
        list = favoriteItems(cfg);
        break;
      case 'unwatched':
        list = list.where((i) => !(cfg.playback[i.id]?.played ?? false));
        break;
    }
    if (q.isNotEmpty) {
      list = list.where((i) =>
          i.title.toLowerCase().contains(q) ||
          i.name.toLowerCase().contains(q) ||
          (i.year != null && '${i.year}'.contains(q)));
    }
    final out = list.toList();
    out.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final results = _results();
    final width = MediaQuery.of(context).size.width;
    final cols = width >= 600 ? 4 : (width >= 420 ? 3 : 2);
    const filters = [
      ('all', '全部'),
      ('movie', '电影'),
      ('episode', '剧集'),
      ('unwatched', '未看'),
      ('fav', '收藏'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: p.card,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
            ),
            child: Row(
              children: [
                Icon(Icons.search_rounded, color: p.muted, size: 21),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _query,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(color: p.text, fontSize: 15),
                    cursorColor: VidColors.accent,
                    decoration: InputDecoration(
                      hintText: '搜索标题、年份或文件名',
                      hintStyle: TextStyle(color: p.muted.withValues(alpha: 0.7), fontSize: 14.5),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                  ),
                ),
                if (_query.text.isNotEmpty)
                  GestureDetector(
                    onTap: () => setState(() => _query.clear()),
                    child: Icon(Icons.cancel_rounded, color: p.muted, size: 19),
                  ),
              ],
            ),
          ),
        ),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            physics: const BouncingScrollPhysics(),
            itemCount: filters.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final selected = _filter == filters[i].$1;
              return GestureDetector(
                onTap: () => setState(() => _filter = filters[i].$1),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 15),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? VidColors.accent.withValues(alpha: p.dark ? 0.22 : 0.14) : p.card,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: selected ? VidColors.accent.withValues(alpha: 0.65) : p.stroke, width: 0.9),
                  ),
                  child: Text(filters[i].$2,
                      style: TextStyle(color: selected ? VidColors.accentBright : p.muted, fontSize: 13, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
          child: Text('找到 ${results.length} 部', style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w500)),
        ),
        Expanded(
          child: results.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 120),
                  children: [
                    VinEmptyState(
                      icon: Icons.search_off_rounded,
                      title: '没有匹配的影片',
                      message: _query.text.trim().isEmpty ? '媒体库还是空的，先去添加服务器或网盘吧。' : '换个关键词或切换筛选条件试试。',
                    ),
                  ],
                )
              : GridView.builder(
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.56,
                  ),
                  itemCount: results.length,
                  itemBuilder: (context, i) {
                    final it = results[i];
                    return PosterCard(
                      item: it,
                      heroTag: 'poster-${it.id}-grid',
                      onTap: () => widget.onOpenDetail(it),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ============================== 文件源 ==============================

class _SourcesTab extends StatelessWidget {
  final VidNestAppState state;
  final Future<void> Function() onAdd;
  final VoidCallback onGoServers;
  const _SourcesTab({required this.state, required this.onAdd, required this.onGoServers});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final sources = state.cfg.fileSources;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: sources.isEmpty
              ? SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 120),
                  child: VinEmptyState(
                    icon: Icons.folder_open_rounded,
                    title: '还没有文件源',
                    message: '添加 WebDAV 或 AList / OpenList 后，手机会直接扫描视频并生成海报墙；\n本地 / SMB / 网盘配置可随账号同步到其他设备。',
                    actions: [
                      SizedBox(width: 260, child: VinPrimaryButton(label: '添加网盘 / NAS', icon: Icons.add_rounded, onTap: onAdd)),
                      const SizedBox(height: 10),
                      SizedBox(width: 260, child: VinGhostButton(label: '我只用影视服务器', onTap: onGoServers)),
                    ],
                  ),
                )
              : ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 120),
                  children: [
                    VinListCard(
                      children: [
                        for (final s in sources)
                          _SourceRow(
                            source: s,
                            count: countBySource(state.cfg, s.id),
                            onTap: () => _sourceActions(context, s),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    VinPrimaryButton(label: '添加网盘 / NAS', icon: Icons.add_rounded, onTap: onAdd),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text('WebDAV / AList 可在手机端直接扫描、播放；长按或点右侧「···」可重新扫描、停用、同步或删除。',
                          style: TextStyle(color: p.muted.withValues(alpha: 0.8), fontSize: 12, height: 1.6)),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Future<void> _sourceActions(BuildContext context, FileSource s) async {
    final canScan = s.kind == SourceKind.webdav || s.kind == SourceKind.alist;
    final selected = await showActionSheet(context, title: s.name, actions: [
      if (canScan)
        _SheetAction(icon: Icons.refresh_rounded, title: '重新扫描', subtitle: '重新读取该目录下的视频文件'),
      _SheetAction(
        icon: s.enabled ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded,
        title: s.enabled ? '停用' : '启用',
        subtitle: s.enabled ? '停用后不参与刷新与同步' : '恢复使用该文件源',
        onTap: () => state.toggleSourceEnabled(s.id),
      ),
      _SheetAction(
        icon: Icons.cloud_outlined,
        title: s.syncEnabled ? '关闭云端同步' : '开启云端同步',
        subtitle: s.syncEnabled ? '当前：开启（同账号设备共享）' : '当前：关闭（仅本机使用）',
        onTap: () => state.toggleSourceSync(s.id),
      ),
      _SheetAction(
        icon: Icons.delete_outline_rounded,
        title: '删除文件源',
        subtitle: '同时移除它导入的影片',
        danger: true,
        onTap: () async {
          final ok = await _confirm(context, '删除「${s.name}」？', '该文件源导入的影片也会从首页移除。');
          if (ok) await state.deleteSource(s.id);
        },
      ),
    ]);
    if (selected == 0 && canScan && context.mounted) {
      try {
        final n = await state.refreshSource(s);
        if (context.mounted) showVinToast(context, '扫描完成，共找到 $n 部影片');
      } catch (e) {
        if (context.mounted) showVinToast(context, '扫描失败：$e', error: true);
      }
    }
  }
}

class _SourceRow extends StatelessWidget {
  final FileSource source;
  final int count;
  final VoidCallback onTap;
  const _SourceRow({required this.source, required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final brand = sourceBrand(source);
    return InkWell(
      onTap: onTap,
      onLongPress: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            VinBrandIcon(text: brand.text, color: brand.color, size: 40),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(source.name, style: TextStyle(color: p.text, fontSize: 15.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('${sourceKindLabel(source)} · $count 部影片',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 12.5)),
                ],
              ),
            ),
            if (!source.enabled)
              Padding(
                padding: const EdgeInsets.only(left: 6, right: 2),
                child: VinMetaTag('已停用'),
              ),
            Icon(Icons.more_horiz_rounded, color: p.muted, size: 22),
          ],
        ),
      ),
    );
  }
}

// ============================== 服务器 ==============================

class _ServersTab extends StatefulWidget {
  final VidNestAppState state;
  final Future<void> Function({MediaServer? existing, ServerKind? initialKind}) onAdd;
  final void Function(MediaServer) onEdit;
  final Future<void> Function(LibraryItem) onOpenDetail;
  const _ServersTab({required this.state, required this.onAdd, required this.onEdit, required this.onOpenDetail});

  @override
  State<_ServersTab> createState() => _ServersTabState();
}

class _ServersTabState extends State<_ServersTab> {
  bool editMode = false;
  final Set<String> selected = {};
  bool _batchBusy = false;

  VidNestAppState get state => widget.state;



  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final prefs = state.cfg.preferences;
    final detail = prefs.srvViewDetail;
    final allServers = state.cfg.mediaServers;
    final servers = allServers.where((m) => !(prefs.srvHidePrivacy && m.privacy)).toList();
    final activeId = () {
      for (final m in servers) {
        if (m.enabled && prefs.srvActiveServer == m.id) return m.id;
      }
      for (final m in servers) {
        if (m.enabled) return m.id;
      }
      return '';
    }();

    // 单次遍历聚合统计与观看时间：避免 GridView 每构建一张卡就全表扫两遍 libraryIndex（O(服务器×条目) 卡顿）
    final movieCounts = <String, int>{};
    final episodeCounts = <String, int>{};
    final latestWatch = <String, int>{};
    final watchedServers = <String>{};
    for (final it in state.cfg.libraryIndex) {
      if (!it.sourceId.startsWith('server:')) continue;
      final sid = it.sourceId.substring(7);
      if (it.kind == 'movie') {
        movieCounts[sid] = (movieCounts[sid] ?? 0) + 1;
      } else if (it.kind == 'episode') {
        episodeCounts[sid] = (episodeCounts[sid] ?? 0) + 1;
      }
      if (!prefs.srvHideWatchTime) {
        final pb = state.cfg.playback[it.id];
        if (pb != null && (pb.positionMs > 0 || pb.played)) {
          watchedServers.add(sid);
          if (pb.updatedAt > (latestWatch[sid] ?? 0)) latestWatch[sid] = pb.updatedAt;
        }
      }
    }
    String watchLabelOf(String sid) {
      final latest = latestWatch[sid] ?? 0;
      if (latest <= 0) return watchedServers.contains(sid) ? '已观看' : '未观看';
      final diffMin = DateTime.now().millisecondsSinceEpoch - latest;
      if (diffMin < 60000) return '刚刚看过';
      if (diffMin < 3600000) return '${diffMin ~/ 60000}分钟前';
      if (diffMin < 86400000) return '${diffMin ~/ 86400000}小时前';
      return '${diffMin ~/ 86400000}天前';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶部栏：左 + 类型添加、居中「影视服务器」、右 ··· 菜单（对齐 VidHub 影视服务器顶栏）
        SizedBox(
          height: 50,
          child: Row(
            children: [
              const SizedBox(width: 14),
              if (editMode)
                TextButton(
                  onPressed: () => setState(() {
                    selected.clear();
                    editMode = false;
                  }),
                  child: const Text('取消', style: TextStyle(fontSize: 14)),
                )
              else
                InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: _showAddKindMenu,
                  child: Container(
                    width: 36, height: 36,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: p.dark ? const Color(0x1AFFFFFF) : const Color(0x0F000000)),
                    child: Icon(Icons.add_rounded, color: p.text, size: 22),
                  ),
                ),
              Expanded(
                child: Text(editMode ? '批量管理（已选 ${selected.length}）' : '影视服务器',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              if (editMode)
                TextButton(
                  onPressed: () => setState(() {
                    editMode = false;
                    selected.clear();
                  }),
                  child: Text('完成', style: TextStyle(color: p.accent, fontSize: 14.5, fontWeight: FontWeight.w700)),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: _showPageMenu,
                    child: Container(
                      width: 36, height: 36,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: p.dark ? const Color(0x1AFFFFFF) : const Color(0x0F000000)),
                      child: Icon(Icons.more_horiz_rounded, color: p.text, size: 22),
                    ),
                  ),
                ),
              if (editMode) const SizedBox(width: 2),
            ],
          ),
        ),
        if (state.importing) Padding(padding: const EdgeInsets.fromLTRB(16, 2, 16, 8), child: _ImportBanner(state: state)),
        Expanded(
          child: servers.isEmpty
              ? SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 120),
                  child: VinEmptyState(
                    icon: Icons.dns_rounded,
                    title: allServers.isNotEmpty && prefs.srvHidePrivacy ? '隐私服务器已隐藏' : '添加你的影视服务器',
                    message: allServers.isNotEmpty && prefs.srvHidePrivacy ? '关闭右上角「···」菜单中的「隐藏隐私服务器」即可重新显示。' : '支持 Emby、Jellyfin、Plex，以及飞牛 / 绿联 / 极空间等 NAS 影视中心。\n添加后自动读取媒体库，海报汇入首页。',
                    actions: [
                      SizedBox(width: 260, child: VinPrimaryButton(label: '添加服务器', icon: Icons.add_rounded, onTap: () => widget.onAdd())),
                    ],
                  ),
                )
              : GridView.builder(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 116),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: detail ? 1.04 : 1.48,
                  ),
                  itemCount: servers.length,
                  itemBuilder: (context, i) {
                    final ms = servers[i];
                    return _ServerCard(
                      server: ms,
                      movies: movieCounts[ms.id] ?? 0,
                      shows: episodeCounts[ms.id] ?? 0,
                      active: ms.id == activeId,
                      detail: detail,
                      watchText: prefs.srvHideWatchTime ? '' : watchLabelOf(ms.id),
                      editMode: editMode,
                      selected: selected.contains(ms.id),
                      onTap: () {
                        if (editMode) {
                          setState(() {
                            if (selected.contains(ms.id)) {
                              selected.remove(ms.id);
                            } else {
                              selected.add(ms.id);
                            }
                          });
                        } else {
                          _serverActions(context, ms);
                        }
                      },
                    );
                  },
                ),
        ),
        if (editMode)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 108),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.muted.withValues(alpha: 0.2))),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text('已选择 ${selected.length} 项', style: TextStyle(color: p.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setState(() {
                          selected.clear();
                          for (final m in servers) {
                            selected.add(m.id);
                          }
                        }),
                        child: const Text('全选', style: TextStyle(fontSize: 13)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(child: _batchBtn('设为隐私', selected.isNotEmpty && !_batchBusy ? () =>
                        _runBatch(() => state.setServersPrivacy(selected.toList(), true), successText: '已标记为隐私服务器', prunePrivacySelection: true) : null)),
                      const SizedBox(width: 8),
                      Expanded(child: _batchBtn('取消隐私', selected.isNotEmpty && !_batchBusy ? () =>
                        _runBatch(() => state.setServersPrivacy(selected.toList(), false)) : null)),
                      const SizedBox(width: 8),
                      Expanded(child: _batchBtn('删除', selected.isNotEmpty && !_batchBusy ? () async {
                        final ids = selected.toList();
                        final ok = await _confirm(context, '删除选中的服务器？', '将删除 ${ids.length} 台服务器及其导入的影片条目。');
                        if (ok && context.mounted) {
                          await _runBatch(() => state.deleteServers(ids), successText: '已删除 ${ids.length} 台服务器');
                          if (mounted) setState(() => selected.clear());
                        }
                      } : null, danger: true)),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _runBatch(Future<void> Function() action, {String? successText, bool prunePrivacySelection = false}) async {
    if (_batchBusy) return;
    setState(() => _batchBusy = true);
    try {
      await action();
      if (!mounted) return;
      setState(() {
        if (prunePrivacySelection && state.cfg.preferences.srvHidePrivacy) {
          final hiddenIds = state.cfg.mediaServers.where((m) => m.privacy).map((m) => m.id).toSet();
          selected.removeWhere(hiddenIds.contains);
        }
      });
      if (successText != null && context.mounted) showVinToast(context, successText);
    } catch (e) {
      if (mounted && context.mounted) showVinToast(context, '操作失败：$e', error: true);
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Widget _batchBtn(String label, Future<void> Function()? onTap, {bool danger = false}) {
    return Material(
      color: danger ? VidColors.danger.withValues(alpha: 0.16) : VidColors.accent.withValues(alpha: (onTap == null || _batchBusy) ? 0.06 : 0.2),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: (onTap == null || _batchBusy) ? null : () { onTap(); },
        child: Container(
          height: 36,
          alignment: Alignment.center,
          child: Text(label, style: TextStyle(color: onTap == null ? VidColors.muted : (danger ? VidColors.danger : VidColors.accentBright), fontSize: 12.5, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }

  // 右上角浮层下拉菜单容器（对齐 VidHub 圆角深灰浮层样式）
  Future<T?> _showTopMenuSheet<T>({required Widget Function(BuildContext context, StateSetter setLocal) builder}) {
    return showDialog<T>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.32),
      builder: (ctx) => Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 68, left: 36, right: 14),
          child: Material(
            color: const Color(0xF2282A2E),
            elevation: 18,
            borderRadius: BorderRadius.circular(16),
            child: StatefulBuilder(
              builder: (c, setLocal) => ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height - 110),
                  child: SingleChildScrollView(child: builder(c, setLocal)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _menuItem(BuildContext context, {required IconData icon, required String label, VoidCallback? onTap, bool switchMode = false, bool switchVal = false}) {
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w500))),
            if (switchMode)
              Container(
                width: 38, height: 22,
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(11), color: switchVal ? const Color(0xFF00B574) : const Color(0x33FFFFFF)),
                child: Align(
                  alignment: switchVal ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(margin: const EdgeInsets.all(2), width: 18, height: 18, decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white)),
                ),
              )
            else
              Icon(icon, color: Colors.white.withValues(alpha: 0.85), size: 20),
          ],
        ),
      ),
    );
  }

  // 左上角「+」添加类型菜单（对齐参考图 23-43-14）
  Future<void> _showAddKindMenu() async {
    const kinds = [
      (ServerKind.emby, 'Emby'),
      (ServerKind.jellyfin, 'Jellyfin'),
      (ServerKind.plex, 'Plex'),
      (ServerKind.fnos, '飞牛私有云'),
      (ServerKind.zspace, '极空间影视'),
      (ServerKind.ugnas, '绿联云影视'),
      (ServerKind.kinoflow, 'KinoFlow'),
    ];
    final chosen = await _showTopMenuSheet<ServerKind>(
      builder: (ctx, setLocal) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < kinds.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 0.6, color: Colors.white.withValues(alpha: 0.08)),
            InkWell(
              onTap: () => Navigator.pop(ctx, kinds[i].$1),
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                alignment: Alignment.centerLeft,
                child: Text(kinds[i].$2, style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w500)),
              ),
            ),
          ],
          const SizedBox(height: 6),
        ],
      ),
    );
    if (chosen != null && mounted) await widget.onAdd(initialKind: chosen);
  }

  // 右上角「···」七项菜单（编辑 / 排序 / 获取云端影视服务器 / 刷新详情数据 / 显示 - 详细或简洁 / 隐藏观看时间 / 隐藏隐私服务器）
  Future<void> _showPageMenu() async {
    await _showTopMenuSheet(
      builder: (ctx, setLocal) {
        final prefs = state.cfg.preferences;
        final detail = prefs.srvViewDetail;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _menuItem(ctx, icon: Icons.edit_outlined, label: editMode ? '退出编辑' : '编辑', onTap: () {
              Navigator.pop(ctx);
              setState(() { editMode = !editMode; selected.clear(); });
            }),
            Divider(height: 1, thickness: 0.6, color: Colors.white.withValues(alpha: 0.07)),
            _menuItem(ctx, icon: Icons.format_list_numbered_rounded, label: '排序', onTap: () {
              Navigator.pop(ctx);
              _showSortSheet();
            }),
            Divider(height: 1, thickness: 0.6, color: Colors.white.withValues(alpha: 0.07)),
            _menuItem(ctx, icon: Icons.cloud_download_outlined, label: '获取云端影视服务器', onTap: () async {
              Navigator.pop(ctx);
              if (!state.loggedIn) {
                showVinToast(context, '请先登录账号后再获取云端服务器配置', error: true);
                return;
              }
              if (state.syncing) {
                showVinToast(context, '正在同步云端配置，请稍候…');
                return;
              }
              showVinToast(context, '正在从云端获取服务器配置…');
              final ok = await state.pullCloud();
              if (mounted) showVinToast(context, ok ? '已从云端获取影视服务器配置' : '获取失败：请检查网络或云端配置状态', error: !ok);
            }),
            Divider(height: 1, thickness: 0.6, color: Colors.white.withValues(alpha: 0.07)),
            _menuItem(ctx, icon: Icons.refresh_rounded, label: '刷新详情数据', onTap: () async {
              Navigator.pop(ctx);
              if (state.importing) {
                showVinToast(context, '已有刷新任务正在进行，请稍候…');
                return;
              }
              showVinToast(context, '正在刷新全部影视服务器…');
              try {
                final r = await state.refreshAllServers();
                if (mounted) showVinToast(context, '刷新完成：成功 ${r.ok}/${r.total} 台服务器');
              } catch (e) {
                if (mounted) showVinToast(context, e is StateError ? e.message : '刷新中断：$e', error: true);
              }
            }),
            Divider(height: 1, thickness: 0.6, color: Colors.white.withValues(alpha: 0.07)),
            _menuItem(ctx, icon: Icons.view_agenda_outlined, label: '显示 - ${detail ? '详细' : '简洁'}', onTap: () async {
              await state.updatePreferences((p) => p.srvViewDetail = !p.srvViewDetail);
              setLocal(() {});
              if (mounted) setState(() {});
            }),
            Divider(height: 1, thickness: 0.6, color: Colors.white.withValues(alpha: 0.07)),
            _menuItem(ctx, icon: Icons.visibility_off_outlined, label: '隐藏观看时间', switchMode: true, switchVal: prefs.srvHideWatchTime, onTap: () async {
              await state.updatePreferences((p) => p.srvHideWatchTime = !p.srvHideWatchTime);
              setLocal(() {});
              if (mounted) setState(() {});
            }),
            _menuItem(ctx, icon: Icons.privacy_tip_outlined, label: '隐藏隐私服务器', switchMode: true, switchVal: prefs.srvHidePrivacy, onTap: () async {
              final next = !prefs.srvHidePrivacy;
              if (next) {
                final privacyIds = state.cfg.mediaServers.where((m) => m.privacy).map((m) => m.id).toSet();
                setState(() => selected.removeWhere(privacyIds.contains));
              }
              await state.updatePreferences((p) => p.srvHidePrivacy = next);
              setLocal(() {});
              if (mounted) setState(() {});
            }),
            const SizedBox(height: 6),
          ],
        );
      },
    );
  }

  // 排序弹窗：逐台上移 / 下移，实时持久化顺序
  Future<void> _showSortSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1F2125),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        final list = state.cfg.mediaServers;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text('服务器排序', style: TextStyle(color: Colors.white.withValues(alpha: 0.95), fontSize: 16.5, fontWeight: FontWeight.w700)),
                    const Spacer(),
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('完成')),
                  ],
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.55),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: list.length,
                    itemBuilder: (context, i) => Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(color: const Color(0xFF2C2E33), borderRadius: BorderRadius.circular(10)),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(serverDisplayName(list[i]) + (list[i].privacy ? ' · 隐私' : ''),
                                maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500)),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: i == 0 ? null : () async { await state.reorderServers(i, i - 1); setLocal(() {}); },
                            icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: i == list.length - 1 ? null : () async { await state.reorderServers(i, i + 1); setLocal(() {}); },
                            icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

  Future<void> _serverActions(BuildContext context, MediaServer ms) async {
    await showActionSheet(context, title: serverDisplayName(ms), actions: [
      _SheetAction(icon: Icons.refresh_rounded, title: '刷新媒体库', subtitle: serverBaseUrl(ms), onTap: () async {
        try {
          final out = await state.refreshServer(ms);
          if (mounted) showVinToast(context, '已刷新「${serverDisplayName(ms)}」· 共 ${out.imported} 部影片');
        } catch (e) {
          if (mounted) showVinToast(context, '刷新失败：$e', error: true);
        }
      }),
      _SheetAction(icon: Icons.play_circle_outline_rounded, title: '设为当前启用来源', onTap: () async {
        await state.updatePreferences((p) => p.srvActiveServer = ms.id);
        if (mounted) showVinToast(context, '已将「${serverDisplayName(ms)}」设为当前启用服务器');
      }),
      _SheetAction(
        icon: Icons.privacy_tip_outlined,
        title: ms.privacy ? '取消隐私服务器标记' : '标记为隐私服务器',
        subtitle: ms.privacy ? '取消后归入普通类别' : '归入隐私类别，可受「隐藏隐私服务器」开关控制',
        onTap: () => state.setServersPrivacy([ms.id], !ms.privacy),
      ),
      _SheetAction(
        icon: ms.enabled ? Icons.visibility_off_outlined : Icons.visibility_outlined,
        title: ms.enabled ? '从首页隐藏' : '在首页显示',
        onTap: () => state.toggleServerEnabled(ms.id),
      ),
      _SheetAction(
        icon: Icons.cloud_outlined,
        title: ms.syncEnabled ? '关闭云端同步' : '开启云端同步',
        subtitle: ms.syncEnabled ? '当前：开启（同账号设备共享）' : '当前：关闭（仅本机使用）',
        onTap: () => state.toggleServerSync(ms.id),
      ),
      _SheetAction(icon: Icons.edit_outlined, title: '编辑配置', onTap: () => widget.onEdit(ms)),
      _SheetAction(
        icon: Icons.delete_outline_rounded,
        title: '删除服务器',
        subtitle: '同时移除它导入的影片',
        danger: true,
        onTap: () async {
          final ok = await _confirm(context, '删除「${serverDisplayName(ms)}」？', '该服务器导入的影片也会从首页移除。');
          if (ok) await state.deleteServer(ms.id);
        },
      ),
    ]);
  }
}

class _ServerCard extends StatelessWidget {
  final MediaServer server;
  final int movies;
  final int shows;
  final bool active;
  final bool detail;
  final String watchText;
  final bool editMode;
  final bool selected;
  final VoidCallback onTap;

  const _ServerCard({
    required this.server,
    required this.movies,
    required this.shows,
    required this.active,
    required this.detail,
    required this.watchText,
    required this.editMode,
    required this.selected,
    required this.onTap,
  });

  String _fmtNum(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final sp = serverSpecOf(server.kind);
    // 三分类配色与桌面端一致：当前启用深墨绿、隐私深灰、其他蓝灰
    final List<Color> gradColors = !p.dark
        ? (active
            ? [const Color(0xFFE2F3E8), const Color(0xFFD6ECE0)]
            : (server.privacy ? [const Color(0xFFEDEFF2), const Color(0xFFE5E7EB)] : [const Color(0xFFE6EEF2), const Color(0xFFDAE5EB)]))
        : (active
            ? [const Color(0xFF203B2B), const Color(0xFF162A1E)]
            : (server.privacy ? [const Color(0xFF2A2D32), const Color(0xFF222428)] : [const Color(0xFF3E4D55), const Color(0xFF2F3B42)]));

    return GestureDetector(
      onTap: onTap,
      onLongPress: onTap,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: gradColors),
          border: Border.all(color: selected ? p.accent : (active ? const Color(0x3350C890) : (p.dark ? const Color(0x14FFFFFF) : const Color(0x14000000))), width: selected ? 1.6 : 1),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  VinBrandIcon(text: sp.brandText, color: sp.brandColor, size: 28, fontSize: 13, iconUrl: server.icon),
                  const Spacer(),
                  if (editMode)
                    Container(
                      width: 21, height: 21,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: selected ? p.accent : Colors.transparent,
                        border: Border.all(color: selected ? p.accent : p.muted, width: 1.6),
                      ),
                      child: selected ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
                    )
                  else if (active)
                    Container(width: 7, height: 7, decoration: BoxDecoration(shape: BoxShape.circle, color: p.dark ? const Color(0xFF19C37D) : const Color(0xFF00995D)))
                  else if (!server.enabled)
                    Icon(Icons.visibility_off_outlined, size: 14, color: p.muted.withValues(alpha: 0.7)),
                ],
              ),
              const SizedBox(height: 8),
              Text(serverDisplayName(server), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w700, height: 1.2)),
              if (detail) ...[
                const SizedBox(height: 4),
                Text(serverBaseUrl(server), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.muted, fontSize: 11, height: 1.2)),
                const SizedBox(height: 4),
                Text('电影: ${_fmtNum(movies)} 剧集: ${_fmtNum(shows)}', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.muted, fontSize: 11, height: 1.2)),
              ],
              const Spacer(),
              Row(
                children: [
                  Flexible(
                    child: Text(server.enabled ? sp.label : '${sp.label} · 首页隐藏', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.muted, fontSize: 11, fontWeight: FontWeight.w500)),
                  ),
                  if ((server.privacy && !active) || watchText.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(server.privacy && !active ? '隐私' : watchText, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: server.privacy && !active ? const Color(0xFF7CE3AE) : p.muted,
                            fontSize: 11, fontWeight: FontWeight.w500)),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================== 设置 ==============================

class _SettingsTab extends StatelessWidget {
  final VidNestAppState state;
  final Future<void> Function() onLogin;
  const _SettingsTab({required this.state, required this.onLogin});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final prefs = state.cfg.preferences;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 120),
            children: [
              // 账号卡片
              GestureDetector(
                onTap: () async {
                  if (!state.loggedIn) {
                    await onLogin();
                  } else {
                    await _showAccountSheet(context);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: p.dark ? [const Color(0xFF15222B), const Color(0xFF11151D)] : [Colors.white, const Color(0xFFF2F5F9)],
                    ),
                    border: Border.all(color: p.dark ? const Color(0x12FFFFFF) : const Color(0x0D000000), width: 0.9),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: state.loggedIn ? VidGradients.accent : null,
                          color: state.loggedIn ? null : p.cardHi,
                        ),
                        alignment: Alignment.center,
                        child: state.loggedIn
                            ? Text((state.user?.username ?? 'U').substring(0, 1).toUpperCase(),
                                style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800))
                            : Icon(Icons.cloud_outlined, color: p.muted, size: 23),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(state.loggedIn ? state.user!.username : '登录以跨设备同步',
                                style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 3),
                            Text(
                              state.loggedIn ? '已开启云端配置同步 · 点此管理' : '可选；不登录也能使用全部本地功能',
                              style: TextStyle(color: p.muted, fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: p.muted, size: 24),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              _groupLabel(context, '服务端'),
              VinListCard(children: [
                _SettingRow(
                  icon: Icons.dns_outlined,
                  title: '服务端地址',
                  value: state.serverBase.replaceFirst(RegExp(r'^https?://'), ''),
                  onTap: () => _editServerUrl(context),
                ),
                InkWell(
                  onTap: () async {
                    final res = await state.testServerConnection();
                    if (context.mounted) showVinToast(context, res.ok ? res.detail : res.detail, error: !res.ok);
                  },
                  child: _SettingRow(icon: Icons.wifi_tethering_rounded, title: '测试连接', subtitle: '仅认证与配置同步使用；媒体由手机直连'),
                ),
                InkWell(
                  onTap: () => _approveDevicePairing(context),
                  child: const _SettingRow(
                      icon: Icons.qr_code_scanner_rounded,
                      title: '配对电视登录',
                      subtitle: '输入电视上的配对码，免密码授权电视同步'),
                ),
              ]),

              _groupLabel(context, '播放与外观'),
              VinListCard(children: [
                _SettingRow(
                  icon: Icons.speed_rounded,
                  title: '默认倍速',
                  value: prefs.rate == prefs.rate.roundToDouble() ? '${prefs.rate.toStringAsFixed(1)}x' : '${prefs.rate}x',
                  onTap: () => _pickRate(context),
                ),
                InkWell(
                  onTap: () => _pickTheme(context),
                  child: _SettingRow(
                    icon: Icons.dark_mode_outlined,
                    title: '外观',
                    value: prefs.theme == 'auto' ? '跟随系统' : (prefs.theme == 'light' ? '浅色' : '深色'),
                  ),
                ),
                VinSwitchRow(
                  title: '自动记录播放进度',
                  subtitle: '退出播放器与每 5 秒保存一次，下次继续观看',
                  value: true,
                  onChanged: null,
                ),
              ]),

              _groupLabel(context, '数据'),
              VinListCard(children: [
                _SettingRow(
                  icon: Icons.video_library_outlined,
                  title: '媒体库条目',
                  value: '${state.cfg.libraryIndex.length} 部',
                ),
                _SettingRow(
                  icon: Icons.cleaning_services_outlined,
                  title: '清理媒体库缓存',
                  subtitle: '移除已导入的海报与条目，不影响服务器和网盘配置',
                  onTap: () async {
                    final ok = await _confirm(context, '清理媒体库缓存？', '服务器与网盘配置会保留，重新连接即可再次读取。');
                    if (!ok) return;
                    await state.clearCache();
                    if (context.mounted) showVinToast(context, '已清理媒体库缓存');
                  },
                ),
              ]),

              _groupLabel(context, '关于'),
              VinListCard(children: [
                _SettingRow(
                  icon: Icons.system_update_rounded,
                  title: '检查更新',
                  subtitle: '发现新版本先弹窗确认，再下载、校验签名并安装',
                  value: state.updater.phase == UpdatePhase.downloading ? '下载中' : null,
                  onTap: () async {
                    final found = await state.updater.check(manual: true);
                    if (!context.mounted) return;
                    // 发现新版本时由全局更新确认弹窗展示，不再重复提示 toast
                    if (!found) {
                      final msg = state.updater.message;
                      showVinToast(context, msg.isNotEmpty ? msg : '已是最新版本');
                    }
                  },
                ),
                _SettingRow(icon: Icons.info_outline_rounded, title: 'VidRidge for Android', value: appVersion == 'dev' ? '开发版' : 'v$appVersion'),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Text(
                    '界面语言与交互参考 iOS / VidHub 的克制与留白；播放内核使用 media_kit（libmpv）硬解，兼容 MKV / HEVC / AC3 / DTS / ASS。\n服务端只负责认证与配置同步，所有媒体均从手机直接连接服务器 / 网盘。',
                    style: TextStyle(color: VidColors.muted, fontSize: 12, height: 1.7),
                  ),
                ),
              ]),
            ],
          ),
        ),
      ],
    );
  }

  Widget _groupLabel(BuildContext context, String text) {
    final p = VidPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Text(text, style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: 0.2)),
    );
  }

  Future<void> _showAccountSheet(BuildContext context) async {
    final state = this.state;
    if (state.user == null) return;
    await showActionSheet(context, title: '${state.user!.username} · 已登录', actions: [
      _SheetAction(
        icon: Icons.sync_rounded,
        title: state.syncing ? '正在同步…' : '立即同步云端配置',
        subtitle: '拉取同账号其他设备的服务器 / 文件源 / 播放进度',
        onTap: () async {
          final ok = await state.pullCloud();
          if (context.mounted) showVinToast(context, ok ? '已同步云端配置' : '同步失败，请检查服务端地址', error: !ok);
        },
      ),
      _SheetAction(
        icon: Icons.cloud_upload_outlined,
        title: '上传本机配置到云端',
        subtitle: '用当前设备的配置覆盖云端',
        onTap: () async {
          final ok = await state.pushCloud(syncKeys);
          if (context.mounted) showVinToast(context, ok ? '已上传本机配置' : '上传失败', error: !ok);
        },
      ),
      _SheetAction(
        icon: Icons.logout_rounded,
        title: '退出登录',
        subtitle: '本地配置与媒体库会保留在本机',
        danger: true,
        onTap: () async {
          await state.logout();
          if (context.mounted) showVinToast(context, '已退出登录，配置仅保留在本机');
        },
      ),
    ]);
  }

  Future<void> _editServerUrl(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ServerUrlSheet(state: state),
    );
  }

  Future<void> _approveDevicePairing(BuildContext context) async {
    if (!state.loggedIn) {
      showVinToast(context, '请先登录账号后再确认电视配对', error: true);
      return;
    }
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF171C26),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('配对电视登录', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('在电视的 VidNest「扫码配对」页面输入 8 位配对码（如 ABCD-EFGH），确认后电视会自动登录并同步你的配置。',
                style: TextStyle(color: Color(0xFFA7B0BF), fontSize: 13, height: 1.55)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: 2),
              decoration: InputDecoration(
                hintText: 'ABCD-EFGH',
                hintStyle: const TextStyle(color: Color(0xFF5F6C7C)),
                filled: true,
                fillColor: const Color(0x14FFFFFF),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消', style: TextStyle(color: Color(0xFF8E97A6)))),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('确认授权', style: TextStyle(color: VidColors.accentBright, fontWeight: FontWeight.w700))),
        ],
      ),
    );
    // 弹窗退场动画期间仍会用到 controller，延后释放避免 used after disposed
    Future<void>.delayed(const Duration(milliseconds: 400), ctrl.dispose);
    if (code == null || code.isEmpty || !context.mounted) return;
    try {
      final res = await state.approveDeviceCode(code);
      if (context.mounted) {
        showVinToast(context, res['approved'] == true ? '已授权「${res['device_name'] ?? '电视'}」登录' : '已处理配对请求');
      }
    } catch (e) {
      final msg = '$e';
      if (context.mounted) {
        showVinToast(
          context,
          msg.contains('404') ? '配对码无效或已过期，请在电视上重新生成' : '配对失败：${msg.length > 60 ? msg.substring(0, 60) : msg}',
          error: true,
        );
      }
    }
  }

  Future<void> _pickRate(BuildContext context) async {
    const rates = [0.75, 1.0, 1.25, 1.5, 2.0];
    final current = state.cfg.preferences.rate;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final p = VidPalette.of(ctx);
        return _SheetFrame(
          title: '默认倍速',
          child: Column(
            children: [
              for (final r in rates)
                _SheetRow(
                  icon: r == current ? Icons.check_circle_rounded : Icons.circle_outlined,
                  iconColor: r == current ? VidColors.accentBright : p.muted,
                  title: r == r.roundToDouble() ? '${r.toStringAsFixed(1)}x' : '${r}x',
                  onTap: () {
                    state.updatePreferences((pref) => pref.rate = r);
                    Navigator.pop(ctx);
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _pickTheme(BuildContext context) async {
    final current = state.cfg.preferences.theme;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final p = VidPalette.of(ctx);
        final opts = [('auto', '跟随系统', Icons.brightness_auto_rounded), ('dark', '深色', Icons.dark_mode_rounded), ('light', '浅色', Icons.light_mode_rounded)];
        return _SheetFrame(
          title: '外观',
          child: Column(
            children: [
              for (final o in opts)
                _SheetRow(
                  icon: current == o.$1 ? Icons.check_circle_rounded : o.$3,
                  iconColor: current == o.$1 ? VidColors.accentBright : p.muted,
                  title: o.$2,
                  onTap: () {
                    state.updatePreferences((pref) => pref.theme = o.$1);
                    Navigator.pop(ctx);
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SettingRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? value;
  final VoidCallback? onTap;
  const _SettingRow({required this.icon, required this.title, this.subtitle, this.value, this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: p.cardHi, borderRadius: BorderRadius.circular(9)),
            child: Icon(icon, color: VidColors.accentBright, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w500)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!, style: TextStyle(color: p.muted, fontSize: 12, height: 1.4)),
                  ),
              ],
            ),
          ),
          if (value != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 170),
                child: Text(value!, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right,
                    style: TextStyle(color: p.muted, fontSize: 13.5, fontWeight: FontWeight.w500)),
              ),
            ),
          if (onTap != null) ...[
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, color: p.muted.withValues(alpha: 0.7), size: 20),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

class _ServerUrlSheet extends StatefulWidget {
  final VidNestAppState state;
  const _ServerUrlSheet({required this.state});

  @override
  State<_ServerUrlSheet> createState() => _ServerUrlSheetState();
}

class _ServerUrlSheetState extends State<_ServerUrlSheet> {
  late final TextEditingController _url;
  bool _testing = false;
  String? _msg;
  bool _ok = false;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(text: widget.state.serverBase);
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: _SheetFrame(
        title: '服务端地址',
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text('仅用于登录与跨设备配置同步；添加影视服务器 / 网盘时，手机直接连接它们，不经过服务端。',
                    style: TextStyle(color: VidColors.muted, fontSize: 12.5, height: 1.6)),
              ),
              VinField(
                controller: _url,
                placeholder: 'http://192.168.1.10:8080',
                keyboardType: TextInputType.url,
                onChanged: (_) => setState(() {
                  _msg = null;
                }),
              ),
              if (_msg != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_msg!, style: TextStyle(color: _ok ? VidColors.accentBright : VidColors.danger, fontSize: 12.5)),
                ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: VinGhostButton(
                      label: _testing ? '测试中…' : '测试连接',
                      onTap: _testing
                          ? null
                          : () async {
                              setState(() {
                                _testing = true;
                                _msg = null;
                              });
                              final res = await widget.state.testServerConnection(_url.text);
                              if (!mounted) return;
                              setState(() {
                                _testing = false;
                                _ok = res.ok;
                                _msg = res.ok ? '连接成功：${res.detail}' : res.detail;
                              });
                            },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: VinPrimaryButton(
                      label: '保存',
                      onTap: () async {
                        final raw = _url.text.trim();
                        if (raw.isEmpty) {
                          setState(() {
                            _ok = false;
                            _msg = '请填写服务端地址';
                          });
                          return;
                        }
                        await widget.state.setServerUrl(raw);
                        if (context.mounted) {
                          Navigator.pop(context);
                          showVinToast(context, '服务端地址已保存');
                        }
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================== 通用弹层与工具 ==============================

class _SheetAction {
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool danger;
  final FutureOr<void> Function()? onTap;
  const _SheetAction({required this.icon, required this.title, this.subtitle, this.danger = false, this.onTap});
}

class _SheetRow extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final VoidCallback onTap;
  const _SheetRow({required this.icon, this.iconColor, required this.title, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: iconColor ?? p.muted, size: 21),
            const SizedBox(width: 12),
            Expanded(child: Text(title, style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w500))),
          ],
        ),
      ),
    );
  }
}

class _SheetFrame extends StatelessWidget {
  final String title;
  final Widget child;
  const _SheetFrame({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: p.dark ? const Color(0xFF12161F) : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: Border.all(color: p.dark ? const Color(0x1FFFFFFF) : const Color(0x0F000000), width: 0.8),
        ),
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 38, height: 4, decoration: BoxDecoration(color: p.muted.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(99))),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
              child: Text(title, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            Flexible(child: SingleChildScrollView(child: child)),
          ],
        ),
      ),
    );
  }
}

Future<int?> showActionSheet(BuildContext context, {required String title, required List<_SheetAction> actions}) {
  return showModalBottomSheet<int>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final p = VidPalette.of(ctx);
      return _SheetFrame(
        title: title,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            children: [
              for (var i = 0; i < actions.length; i++)
                InkWell(
                  onTap: () async {
                    final action = actions[i];
                    if (action.title == '刷新媒体库' || action.title == '重新扫描') {
                      Navigator.pop(ctx, i);
                      await action.onTap?.call();
                    } else {
                      Navigator.pop(ctx);
                      await action.onTap?.call();
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    child: Row(
                      children: [
                        Icon(actions[i].icon, color: actions[i].danger ? VidColors.danger : p.text, size: 22),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(actions[i].title,
                                  style: TextStyle(color: actions[i].danger ? VidColors.danger : p.text, fontSize: 15, fontWeight: FontWeight.w600)),
                              if (actions[i].subtitle != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(actions[i].subtitle!, style: TextStyle(color: p.muted, fontSize: 12)),
                                ),
                            ],
                          ),
                        ),
                      ],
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

Future<bool> _confirm(BuildContext context, String title, String message) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF171C26),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
      content: Text(message, style: const TextStyle(color: Color(0xFFA7B0BF), fontSize: 14, height: 1.55)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消', style: TextStyle(color: Color(0xFF8E97A6)))),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('确定', style: TextStyle(color: VidColors.accentBright, fontWeight: FontWeight.w700))),
      ],
    ),
  );
  return r ?? false;
}
