part of 'main.dart';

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
        duration: const Duration(milliseconds: 200),
        curve: _smoothCurve,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: _smoothCurve,
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          transform: Matrix4.translationValues(0, focused ? -1.5 : 0, 0),
          transformAlignment: Alignment.center,
          decoration: BoxDecoration(
            color: primary ? (focused ? kTvPillFocus : kTvBrand) : (focused ? const Color(0x36FFFFFF) : const Color(0x1AFFFFFF)),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: focused ? Colors.white : (primary ? Colors.transparent : const Color(0x29FFFFFF)), width: focused ? 2.2 : 1),
            boxShadow: focused ? tvFocusGlow(strong: primary) : null,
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
    // 启动首帧仅取当前首张 Hero 环境色，避免并发拉 5 张图与首屏海报抢占连接池
    if (widget.items.isNotEmpty) {
      final first = _heroImage(widget.items.first);
      if (first.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onAmbient(first);
        });
      }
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
            color: _tvBg,
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: AnimatedSwitcher(
                      duration: Duration(milliseconds: _tvCuveeTheme ? 740 : 680),
                      switchInCurve: _tvCuveeTheme ? _smoothCurve : Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      transitionBuilder: (child, anim) {
                        if (!_tvCuveeTheme) return FadeTransition(opacity: anim, child: child);
                        return FadeTransition(
                          opacity: anim,
                          child: ScaleTransition(
                            scale: Tween<double>(begin: 1.035, end: 1.0).animate(anim),
                            child: child,
                          ),
                        );
                      },
                      child: SizedBox.expand(
                        key: ValueKey(widget.items[_index].id),
                        child: _TvHeroBackdrop(item: widget.items[_index]),
                      ),
                    ),
                  ),
                  Transform.scale(scaleX: widget.mirror ? -1 : 1, child: const DecoratedBox(decoration: BoxDecoration(gradient: VidAmbient.leftShade))),
                  const DecoratedBox(decoration: BoxDecoration(gradient: VidAmbient.topShade)),
                  // AmbientScrim 必须在 leftShade/topShade 之上：确保底缘 alpha=1 的终点色与整页 ambientBase 完全一致，消除水平接缝线
                  AmbientScrim(base: widget.ambientBase ?? _tvBg),
                  if (focused)
                    Positioned(
                      left: kTvPageX, right: kTvPageX, bottom: 14,
                      child: Center(
                        child: Container(
                          width: 26, height: 3,
                          decoration: BoxDecoration(color: _tvAccentBright, borderRadius: BorderRadius.circular(99)),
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
                              transitionBuilder: (child, anim) => _tvCuveeTheme
                                  ? FadeTransition(
                                      opacity: anim,
                                      child: SlideTransition(
                                        position: Tween<Offset>(begin: const Offset(0, 0.14), end: Offset.zero).animate(anim),
                                        child: child,
                                      ),
                                    )
                                  : FadeTransition(opacity: anim, child: child),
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
                                Icon(Icons.info_outline_rounded, color: focused ? _tvAccentBright : const Color(0xB3FFFFFF), size: 13),
                                const SizedBox(width: 5),
                                Text(focused ? '按 OK 进入详情播放' : '点击 / OK 查看详情',
                                    style: TextStyle(color: focused ? _tvAccentBright : const Color(0xB3FFFFFF), fontSize: 11.5, fontWeight: FontWeight.w500)),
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
                              color: active ? (_tvCuveeTheme ? VidColors.cuveeAccentBright : Colors.white) : Colors.white.withValues(alpha: 0.35),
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
    const placeholder = DecoratedBox(
      decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF1A2230), Color(0xFF0C1017)])),
    );
    if (url.isEmpty) return placeholder;
    // 限制解码宽度到 1080p 屏幕物理宽（避免 4K 原图直接解码占用数十 MB 内存并卡住启动/轮播）
    return VinCachedImage(
      url: url,
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.cover,
      cacheWidth: 1280,
      filterQuality: FilterQuality.medium,
      alignment: const Alignment(0, -0.25),
      highPriority: true,
      placeholder: placeholder,
    );
  }
}

/// TV 海报卡：支持竖版（2:3）与横版（16:9，Cuvee 主题默认横版），聚焦放大 + 白边光晕
class TvPosterCard extends StatelessWidget {
  final LibraryItem item;
  final VoidCallback onTap;
  final ValueChanged<String?>? onFocusImage;
  final bool autofocus;
  final bool showRatingBadge;
  final bool landscape;
  const TvPosterCard({super.key, required this.item, required this.onTap, this.onFocusImage, this.autofocus = false, this.showRatingBadge = true, this.landscape = false});

  @override
  Widget build(BuildContext context) {
    final poster = landscape
        ? ((item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? ''))
        : ((item.poster ?? '').isNotEmpty ? item.poster! : (item.backdrop ?? ''));
    final ambient = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : poster;
    return TvFocusable(
      onTap: onTap,
      autofocus: autofocus,
      ensureVisibleOnFocus: true,
      onFocusChange: (f) => onFocusImage?.call(f ? ambient : null),
      builder: (context, focused) => AnimatedScale(
        scale: focused ? (_tvCuveeTheme ? 1.065 : 1.055) : 1.0,
        duration: const Duration(milliseconds: 220),
        curve: _smoothCurve,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: _smoothCurve,
                transform: Matrix4.translationValues(0, focused ? (_tvCuveeTheme ? -4.5 : -4) : 0, 0),
                transformAlignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _tvCardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 2.8),
                  boxShadow: focused
                      ? [
                          ...tvFocusGlow(strong: true),
                          BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 14, offset: const Offset(0, 6)),
                        ]
                      : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(9.2),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (poster.isNotEmpty)
                        VinCachedImage(
                          url: poster,
                          fit: BoxFit.cover,
                          cacheWidth: landscape ? 420 : 256,
                          placeholder: ColoredBox(color: _tvCardBg),
                          errorBuilder: (_, __, ___) => Container(
                            decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF26303C), Color(0xFF171C25)])),
                            alignment: Alignment.center,
                            child: const Icon(Icons.movie_outlined, color: Color(0x59FFFFFF), size: 30),
                          ),
                        )
                      else
                        Container(
                          decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF1E2A3B), Color(0xFF10141C)])),
                          alignment: Alignment.center,
                          child: Text(item.title.isNotEmpty ? item.title.substring(0, 1) : 'V',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 30, fontWeight: FontWeight.w800)),
                        ),
                      if (showRatingBadge && item.rating != null && item.rating! > 0)
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: _tvPillBg, borderRadius: const BorderRadius.only(topLeft: Radius.circular(7))),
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
                style: TextStyle(color: focused ? Colors.white : const Color(0xFFD7DDE6), fontSize: 13, fontWeight: focused ? FontWeight.w700 : FontWeight.w600, height: 1.2)),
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

class _TvHomeTab extends StatefulWidget {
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
  State<_TvHomeTab> createState() => _TvHomeTabState();
}

class _TvHomeTabState extends State<_TvHomeTab> {
  VidNestAppState get state => widget.state;
  Future<void> Function(LibraryItem) get onOpenDetail => widget.onOpenDetail;
  Future<void> Function({MediaServer? existing}) get onAddServer => widget.onAddServer;
  Future<void> Function() get onAddStorage => widget.onAddStorage;
  ValueChanged<String?> get onAmbient => widget.onAmbient;
  Color? get ambientBase => widget.ambientBase;
  bool get favOnly => widget.favOnly;
  String? get sourceFilter => widget.sourceFilter;

  int? _sig;
  List<LibraryItem> _items = const [];
  List<GenreRow> _genreRowsCache = const [];
  List<LibraryItem> _dedupedCache = const [];
  List<LibraryItem> _heroItemsCache = const [];

  @override
  Widget build(BuildContext context) {
    final cfg = state.cfg;
    final prefs = cfg.preferences;
    final favCount = favOnly ? cfg.playback.values.where((p) => p.favorite).length : 0;
    final sig = Object.hash(
      identityHashCode(cfg.libraryIndex),
      cfg.libraryIndex.length,
      sourceFilter,
      favOnly,
      favCount,
      prefs.showCategoryRows,
      prefs.sortOrder,
      prefs.hiddenGenres.join('|'),
      cfg.mediaServers.map((m) => '${m.id}:${m.enabled ? 1 : 0}').join(','),
    );
    // 大媒体库下每次顶栏显隐/取色 setState 都全量分组去重排序会导致滚动卡顿：仅在输入真实变化时重算
    if (sig != _sig) {
      _sig = sig;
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
      _items = items;
      final bool unfiltered = sourceFilter == null && !favOnly && identical(items, cfg.libraryIndex);
      final deduped = [...(unfiltered ? state.dedupedLibrary : dedupeBrowseItems(items))];
      _genreRowsCache = prefs.showCategoryRows
          ? buildCategoryRows(deduped, maxRows: 14).where((r) => !prefs.hiddenGenres.contains(r.name)).toList()
          : [];
      switch (prefs.sortOrder) {
        case 'year':
          deduped.sort((a, b) => (b.year ?? 0).compareTo(a.year ?? 0));
          break;
        case 'rating':
          deduped.sort((a, b) => (b.rating ?? 0).compareTo(a.rating ?? 0));
          break;
        case 'title':
          deduped.sort((a, b) => a.title.compareTo(b.title));
          break;
        default:
          break;
      }
      _dedupedCache = deduped;
      final picked = pickHeroItems(deduped, limit: 5, preDeduped: deduped);
      _heroItemsCache = picked.isNotEmpty
          ? picked
          : ([...deduped]..sort((a, b) => b.addedAt.compareTo(a.addedAt))).take(5).toList();
    }
    final items = _items;
    final genreRows = _genreRowsCache;
    final deduped = _dedupedCache;
    final heroItems = _heroItemsCache;
    final continueList = state.continueWatchingFast();
    final width = MediaQuery.of(context).size.width;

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
      cacheExtent: 360,
      physics: const ClampingScrollPhysics(),
      slivers: [
        if (heroItems.isNotEmpty && prefs.showHeroCarousel)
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
          SliverToBoxAdapter(
            child: _TvSectionTitle(
              '继续观看',
              actionLabel: continueList.length > 1 ? '查看全部 ›' : null,
              onAction: continueList.length > 1 ? () => _openBrowse(context, '继续观看', continueList, prefs.showRatingBadge) : null,
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 176,
              child: ListView.separated(
                clipBehavior: Clip.none,
                cacheExtent: 260,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: kTvPageX),
                physics: const ClampingScrollPhysics(),
                itemCount: continueList.length + (continueList.length > 4 ? 1 : 0),
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, i) {
                  if (i >= continueList.length) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: _TvSeeAllTile(
                        count: continueList.length,
                        onTap: () => _openBrowse(context, '继续观看', continueList, prefs.showRatingBadge),
                      ),
                    );
                  }
                  final it = continueList[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: _TvContinueCard(
                      item: it,
                      playback: cfg.playback[it.id],
                      onTap: () => onOpenDetail(it),
                      onFocusImage: onAmbient,
                    ),
                  );
                },
              ),
            ),
          ),
        ],
        if (genreRows.isNotEmpty) ...[
          const SliverToBoxAdapter(child: _TvSectionTitle('媒体库', hint: '点击分类卡片，快速浏览该分类的全部影片')),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 108,
              child: Builder(builder: (context) {
                final libOnly = genreRows.where((r) => r.source == 'library').toList();
                final tiles = libOnly.isNotEmpty ? libOnly : genreRows;
                return ListView.separated(
                  clipBehavior: Clip.none,
                  cacheExtent: 260,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: kTvPageX),
                  physics: const ClampingScrollPhysics(),
                  itemCount: tiles.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (context, i) {
                    final row = tiles[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: _TvLibraryTileCard(
                        row: row,
                        onTap: () => _openBrowse(context, row.name, row.items, prefs.showRatingBadge),
                        onFocusImage: onAmbient,
                      ),
                    );
                  },
                );
              }),
            ),
          ),
        ],
        for (final row in genreRows) ...[
          SliverToBoxAdapter(
            child: _TvSectionTitle(
              row.name,
              actionLabel: row.items.length > 14 ? '查看全部 ›' : null,
              onAction: row.items.length > 14 ? () => _openBrowse(context, row.name, row.items, prefs.showRatingBadge, landscape: prefs.isLandscapePoster) : null,
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: prefs.isLandscapePoster ? 186 : 256,
              child: ListView.separated(
                clipBehavior: Clip.none,
                cacheExtent: 260,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: kTvPageX),
                physics: const ClampingScrollPhysics(),
                itemCount: (row.items.length > 14 ? 14 : row.items.length) + (row.items.length > 14 ? 1 : 0),
                separatorBuilder: (_, __) => const SizedBox(width: 16),
                itemBuilder: (context, i) {
                  final isLand = prefs.isLandscapePoster;
                  final cap = row.items.length > 14 ? 14 : row.items.length;
                  if (i >= cap) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: _TvSeeAllTile(
                        count: row.items.length,
                        width: isLand ? 206 : 128,
                        height: isLand ? 116 : 192,
                        onTap: () => _openBrowse(context, row.name, row.items, prefs.showRatingBadge, landscape: isLand),
                      ),
                    );
                  }
                  final it = row.items[i];
                  // 上下各留 10dp 安全余量：聚焦放大 + 抬升 + 外光晕绝不被相邻行或视口裁切
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: SizedBox(
                      width: isLand ? 206 : 128,
                      child: TvPosterCard(item: it, onTap: () => onOpenDetail(it), onFocusImage: onAmbient, showRatingBadge: prefs.showRatingBadge, landscape: isLand),
                    ),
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
        if (deduped.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: _TvSectionTitle(
              '全部影片',
              actionLabel: deduped.length > 14 ? '查看全部 ›' : null,
              onAction: deduped.length > 14 ? () => _openBrowse(context, '全部影片', deduped, prefs.showRatingBadge, landscape: prefs.isLandscapePoster) : null,
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 36),
              child: SizedBox(
                height: prefs.isLandscapePoster ? 186 : 256,
                child: ListView.separated(
                  clipBehavior: Clip.none,
                  cacheExtent: 260,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: kTvPageX),
                  physics: const ClampingScrollPhysics(),
                  itemCount: (deduped.length > 14 ? 14 : deduped.length) + (deduped.length > 14 ? 1 : 0),
                  separatorBuilder: (_, __) => const SizedBox(width: 16),
                  itemBuilder: (context, i) {
                    final isLand = prefs.isLandscapePoster;
                    final cap = deduped.length > 14 ? 14 : deduped.length;
                    if (i >= cap) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: _TvSeeAllTile(
                          count: deduped.length,
                          width: isLand ? 206 : 128,
                          height: isLand ? 116 : 192,
                          onTap: () => _openBrowse(context, '全部影片', deduped, prefs.showRatingBadge, landscape: isLand),
                        ),
                      );
                    }
                    final it = deduped[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: SizedBox(
                        width: isLand ? 206 : 128,
                        child: TvPosterCard(item: it, onTap: () => onOpenDetail(it), onFocusImage: onAmbient, showRatingBadge: prefs.showRatingBadge, landscape: isLand),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  void _openBrowse(BuildContext context, String title, List<LibraryItem> list, bool showRatingBadge, {bool landscape = false}) {
    Navigator.of(context).push(_fade(_TvCategoryBrowseScreen(
      title: title,
      items: list,
      onOpenDetail: onOpenDetail,
      showRatingBadge: showRatingBadge,
      landscape: landscape,
    )));
  }
}

class _TvSectionTitle extends StatelessWidget {
  final String title;
  final String? hint;
  final String? actionLabel;
  final VoidCallback? onAction;
  const _TvSectionTitle(this.title, {this.hint, this.actionLabel, this.onAction});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(kTvPageX, 20, kTvPageX, 10),
      child: Row(
        children: [
          Text(title, style: const TextStyle(color: Color(0xFFF2F5F8), fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
          const Spacer(),
          // 标题右上「查看全部 ›」仅供触控/鼠标点击，不抢占遥控器焦点：
          // 防止遥控器从 Hero 按下键时偏航到右上角，再按一次下键跨过继续观看直落到下一排最右端。
          if (actionLabel != null && onAction != null)
            GestureDetector(
              onTap: onAction,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Text(actionLabel!, style: const TextStyle(color: Color(0xFF9AA4B2), fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
            )
          else if (hint != null)
            Text(hint!, style: const TextStyle(color: Color(0xFF8C96A4), fontSize: 12)),
        ],
      ),
    );
  }
}

/// 继续观看超过 4 部时附在行尾的「查看全部」焦点卡，方便遥控器右键直达全部记录
class _TvSeeAllTile extends StatelessWidget {
  final int count;
  final VoidCallback onTap;
  final double width;
  final double height;
  const _TvSeeAllTile({required this.count, required this.onTap, this.width = 140, this.height = 118});

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: onTap,
      ensureVisibleOnFocus: true,
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.05 : 1.0,
        duration: const Duration(milliseconds: 220),
        curve: _smoothCurve,
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: _smoothCurve,
                height: height,
                transform: Matrix4.translationValues(0, focused ? -3 : 0, 0),
                transformAlignment: Alignment.center,
                decoration: BoxDecoration(
                  color: focused ? const Color(0x2EFFFFFF) : const Color(0x16FFFFFF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.12), width: focused ? 2.4 : 1),
                  boxShadow: focused ? tvFocusGlow(strong: true) : null,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.grid_view_rounded, color: focused ? Colors.white : kTvBrandBright, size: 26),
                    const SizedBox(height: 8),
                    const Text('查看全部', style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('共 $count 部', style: const TextStyle(color: Color(0xFF9AA4B2), fontSize: 11.5)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _fmtTvClock(int ms) {
  if (ms <= 0) return '00:00';
  final totalSec = ms ~/ 1000;
  final h = totalSec ~/ 3600;
  final m = (totalSec % 3600) ~/ 60;
  final s = totalSec % 60;
  String pad(int n) => n < 10 ? '0$n' : '$n';
  return h > 0 ? '$h:${pad(m)}:${pad(s)}' : '${pad(m)}:${pad(s)}';
}

class _TvContinueCard extends StatelessWidget {
  final LibraryItem item;
  final PlaybackEntry? playback;
  final VoidCallback onTap;
  final ValueChanged<String?> onFocusImage;
  const _TvContinueCard({required this.item, required this.playback, required this.onTap, required this.onFocusImage});

  @override
  Widget build(BuildContext context) {
    final url = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');
    final progress = playback?.progress ?? 0.0;
    final posMs = playback?.positionMs ?? 0;
    final durMs = playback?.durationMs ?? 0;
    final timeLabel = durMs > 0 ? '${_fmtTvClock(posMs)} / ${_fmtTvClock(durMs)}' : '';
    final sub = item.kind == 'episode'
        ? '第${item.season ?? 1}季 · 第${item.episode ?? 1}集'
        : (item.year != null ? '${item.year}' : (item.libraryName ?? '电影'));
    return TvFocusable(
      onTap: onTap,
      ensureVisibleOnFocus: true,
      onFocusChange: (f) => onFocusImage(f ? url : null),
      builder: (context, focused) => AnimatedScale(
        scale: focused ? (_tvCuveeTheme ? 1.06 : 1.05) : 1.0,
        duration: const Duration(milliseconds: 220),
        curve: _smoothCurve,
        child: SizedBox(
          width: 228,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: _smoothCurve,
                height: 118,
                transform: Matrix4.translationValues(0, focused ? (_tvCuveeTheme ? -4 : -3) : 0, 0),
                transformAlignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _tvCardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 2.6),
                  boxShadow: focused
                      ? [
                          ...tvFocusGlow(strong: true),
                          BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 16, offset: const Offset(0, 6)),
                        ]
                      : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(9.4),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (url.isNotEmpty)
                        VinCachedImage(url: url, fit: BoxFit.cover, cacheWidth: 456, placeholder: ColoredBox(color: _tvCardBg))
                      else
                        ColoredBox(color: _tvCardBg),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black.withValues(alpha: 0.72)]),
                        ),
                      ),
                      if (timeLabel.isNotEmpty)
                        Positioned(
                          right: 8,
                          bottom: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: const Color(0xB8000000), borderRadius: BorderRadius.circular(5)),
                            child: Text(timeLabel, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600)),
                          ),
                        ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: progress.clamp(0.02, 1.0),
                          minHeight: 3.2,
                          backgroundColor: Colors.white.withValues(alpha: 0.22),
                          valueColor: AlwaysStoppedAnimation(_tvAccentBright),
                        ),
                      ),
                      AnimatedOpacity(
                        opacity: focused ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 180),
                        child: const Center(child: Icon(Icons.play_circle_fill_rounded, color: Color(0xE6FFFFFF), size: 36)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: focused ? Colors.white : const Color(0xFFE6ECF2), fontSize: 13.5, fontWeight: focused ? FontWeight.w700 : FontWeight.w600)),
              const SizedBox(height: 2),
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF8C96A4), fontSize: 11.5)),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvLibraryTileCard extends StatefulWidget {
  final GenreRow row;
  final VoidCallback onTap;
  final ValueChanged<String?> onFocusImage;
  const _TvLibraryTileCard({required this.row, required this.onTap, required this.onFocusImage});

  @override
  State<_TvLibraryTileCard> createState() => _TvLibraryTileCardState();
}

class _TvLibraryTileCardState extends State<_TvLibraryTileCard> {
  int _frameIdx = 0;
  Timer? _previewTimer;

  List<String> get _frames {
    final seen = <String>{};
    final out = <String>[];
    for (final it in widget.row.items) {
      final u = (it.backdrop ?? '').isNotEmpty ? it.backdrop! : (it.poster ?? '');
      if (u.isEmpty || !seen.add(u)) continue;
      out.add(u);
      if (out.length >= 5) break;
    }
    return out;
  }

  void _onFocusChanged(bool focused) {
    final frames = _frames;
    widget.onFocusImage(focused && frames.isNotEmpty ? frames[_frameIdx % frames.length] : null);
    _previewTimer?.cancel();
    _previewTimer = null;
    if (!focused) {
      if (_frameIdx != 0 && mounted) setState(() => _frameIdx = 0);
      return;
    }
    if (frames.length < 2) return;
    _previewTimer = Timer.periodic(const Duration(milliseconds: 1600), (_) {
      if (!mounted) return;
      setState(() => _frameIdx = (_frameIdx + 1) % frames.length);
    });
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frames = _frames;
    final url = frames.isNotEmpty ? frames[_frameIdx % frames.length] : '';
    return TvFocusable(
      onTap: widget.onTap,
      ensureVisibleOnFocus: true,
      onFocusChange: _onFocusChanged,
      builder: (context, focused) => AnimatedScale(
        scale: focused ? (_tvCuveeTheme ? 1.065 : 1.055) : 1.0,
        duration: const Duration(milliseconds: 220),
        curve: _smoothCurve,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: _smoothCurve,
          width: 158,
          transform: Matrix4.translationValues(0, focused ? (_tvCuveeTheme ? -4 : -3) : 0, 0),
          transformAlignment: Alignment.center,
          decoration: BoxDecoration(
            color: _tvCardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: _tvCuveeTheme ? 0.14 : 0.08), width: focused ? 2.4 : 1),
            boxShadow: focused
                ? [
                    ...tvFocusGlow(strong: true),
                    BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 14, offset: const Offset(0, 5)),
                  ]
                : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(9.8),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (url.isNotEmpty)
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 480),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeIn,
                    child: SizedBox.expand(
                      key: ValueKey(url),
                      child: VinCachedImage(url: url, fit: BoxFit.cover, cacheWidth: 320, placeholder: ColoredBox(color: _tvCardBg)),
                    ),
                  )
                else
                  ColoredBox(color: _tvCardBg),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black.withValues(alpha: 0.14), Colors.black.withValues(alpha: 0.82)],
                    ),
                  ),
                ),
                Positioned(
                  left: 11,
                  right: 11,
                  bottom: 9,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(widget.row.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text('${widget.row.items.length} 部', style: const TextStyle(color: Color(0xFFB7C2CF), fontSize: 11.5, fontWeight: FontWeight.w500)),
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

class _TvCategoryBrowseScreen extends StatelessWidget {
  final String title;
  final List<LibraryItem> items;
  final ValueChanged<LibraryItem> onOpenDetail;
  final bool showRatingBadge;
  final bool landscape;
  const _TvCategoryBrowseScreen({
    required this.title,
    required this.items,
    required this.onOpenDetail,
    required this.showRatingBadge,
    this.landscape = false,
  });

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: const Color(0xFF0A0D12),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(kTvPageX, 18, kTvPageX, 14),
              child: Row(
                children: [
                  TvFocusable(
                    autofocus: true,
                    onTap: () => Navigator.of(context).pop(),
                    builder: (context, focused) => AnimatedScale(
                      scale: focused ? 1.06 : 1.0,
                      duration: const Duration(milliseconds: 200),
                      curve: _smoothCurve,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        curve: _smoothCurve,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: focused ? kTvPillFocus : const Color(0x18FFFFFF),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: focused ? Colors.white : Colors.transparent, width: focused ? 2.0 : 1.0),
                          boxShadow: focused ? tvFocusGlow() : null,
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.arrow_back_rounded, color: Colors.white, size: 18),
                            SizedBox(width: 6),
                            Text('返回', style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(title, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 10),
                  Text('共 ${items.length} 部', style: const TextStyle(color: VidColors.muted, fontSize: 14)),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(kTvPageX, 6, kTvPageX, 36),
                physics: const BouncingScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: landscape ? (width >= 1300 ? 5 : 4) : (width >= 1300 ? 7 : 6),
                  mainAxisSpacing: 20,
                  crossAxisSpacing: 14,
                  childAspectRatio: landscape ? 1.24 : 0.53,
                ),
                itemCount: items.length,
                itemBuilder: (context, i) => TvPosterCard(
                  item: items[i],
                  onTap: () => onOpenDetail(items[i]),
                  onFocusImage: (_) {},
                  showRatingBadge: showRatingBadge,
                  landscape: landscape,
                ),
              ),
            ),
          ],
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
  int? _cacheSig;
  List<LibraryItem> _itemsCache = const [];

  List<LibraryItem> _items() {
    final cfg = widget.state.cfg;
    final pbLen = (_filter == 'unwatched' || _filter == 'fav') ? cfg.playback.length : 0;
    final sig = Object.hash(widget.state.librarySig, _filter, pbLen);
    if (_cacheSig == sig) return _itemsCache;
    _cacheSig = sig;
    // 基于去重后的剧/电影列表筛选排序，避免 10w+ 单集每次重排卡顿
    Iterable<LibraryItem> list = widget.state.dedupedLibrary;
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
        list = list.where((i) => cfg.playback[i.id]?.favorite ?? false);
        break;
    }
    final out = list.toList()..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    _itemsCache = out;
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
                      return AnimatedScale(
                        scale: focused ? 1.06 : 1.0,
                        duration: const Duration(milliseconds: 200),
                        curve: _smoothCurve,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: _smoothCurve,
                          height: 40,
                          padding: EdgeInsets.symmetric(horizontal: focused ? 22 : 18),
                          decoration: BoxDecoration(
                            color: selected ? kTvBrand.withValues(alpha: 0.28) : (focused ? const Color(0x36FFFFFF) : const Color(0x14FFFFFF)),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: focused ? Colors.white : (selected ? kTvBrand.withValues(alpha: 0.6) : Colors.transparent), width: focused ? 2.0 : 1),
                            boxShadow: focused ? tvFocusGlow(strong: selected) : null,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(f.$2, style: TextStyle(color: selected || focused ? Colors.white : VidColors.muted, fontSize: 15, fontWeight: selected || focused ? FontWeight.w700 : FontWeight.w500)),
                            ],
                          ),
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
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: widget.state.cfg.preferences.isLandscapePoster ? (cols >= 6 ? 4 : 3) : cols,
                    mainAxisSpacing: 26,
                    crossAxisSpacing: 20,
                    childAspectRatio: widget.state.cfg.preferences.isLandscapePoster ? 1.24 : 0.56,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, i) => TvPosterCard(
                    item: items[i],
                    onTap: () => widget.onOpenDetail(items[i]),
                    onFocusImage: widget.onAmbient,
                    landscape: widget.state.cfg.preferences.isLandscapePoster,
                  ),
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
                  scale: focused ? 1.04 : 1.0,
                  duration: const Duration(milliseconds: 220),
                  curve: _smoothCurve,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: _smoothCurve,
                    width: 404,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF282828),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.06), width: focused ? 2.2 : 1),
                      boxShadow: focused ? tvFocusGlow() : null,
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
                            movies: state.countKindForSource('server:${ms.id}', 'movie'),
                            shows: state.countKindForSource('server:${ms.id}', 'episode'),
                            refreshStatus: state.serverRefreshMap['server:${ms.id}'],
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
  final ServerRefreshStatus? refreshStatus;
  final VoidCallback onTap;
  const _TvServerCard({
    required this.server,
    required this.movies,
    required this.shows,
    this.refreshStatus,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final sp = serverSpecOf(server.kind);
    final st = refreshStatus;
    final isErr = st?.status == 'error';
    final isLoading = st?.status == 'loading';
    return TvFocusable(
      onTap: onTap,
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.05 : 1.0,
        duration: const Duration(milliseconds: 220),
        curve: _smoothCurve,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: _smoothCurve,
          width: 420,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: server.enabled ? const Color(0xFF192D21) : const Color(0xFF282828),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: focused ? Colors.white : (server.enabled ? const Color(0x3327E29C) : Colors.white.withValues(alpha: 0.06)), width: focused ? 2.2 : 1),
            boxShadow: focused ? tvFocusGlow(strong: server.enabled) : null,
          ),
          child: Opacity(
            opacity: server.enabled ? 1 : 0.65,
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
                if (st != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: isErr ? const Color(0x28FF5252) : const Color(0x2200A66C),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        if (isLoading)
                          const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: kTvBrandBright))
                        else
                          Icon(isErr ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded, size: 14, color: isErr ? const Color(0xFFFF8A80) : kTvBrandBright),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            st.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: isErr ? const Color(0xFFFF8A80) : kTvBrandBright, fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: (st.progress / 100.0).clamp(0.03, 1.0),
                      minHeight: 3.5,
                      backgroundColor: Colors.white.withValues(alpha: 0.14),
                      valueColor: AlwaysStoppedAnimation(isErr ? const Color(0xFFFF8A80) : kTvBrandBright),
                    ),
                  ),
                ],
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
