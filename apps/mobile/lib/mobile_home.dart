part of 'main.dart';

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

