// Android TV 专属影片详情页（参考 VidHub Android TV 详情示例）：
// - 模糊暗调氛围背景（不拉近特写人脸），左侧紧凑胶囊播放键 + 圆形收藏/已看，右侧元信息与三行简介；
// - 剧集区：第 N 季胶囊（弹选择季框） + 左右滚动键 + 查看全部（四列网格页） + 16:9 剧集缩略图横排 + 1-10/11-16 区间胶囊；
// - 下方演职人员 / 相关影片 / 影片详情全部可聚焦；方向键平滑滚动，遥控器上下左右均可到达。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'image_cache.dart';
import 'media_utils.dart';
import 'models.dart';
import 'player_screen.dart';
import 'server_gateway.dart';
import 'theme.dart';

/// 清洗单集展示标题：优先服务器官方单集标题，否则去掉扩展名、分辨率/编码/音频参数与重复剧名前缀
String _cleanEpisodeCaption(LibraryItem ep) {
  final official = (ep.episodeTitle ?? '').trim();
  if (official.isNotEmpty && official != ep.title.trim() && official != (ep.seriesTitle ?? '').trim()) {
    if (ep.episode != null && ep.episode! > 0) return '${ep.episode}. $official';
    return official;
  }
  var raw = ep.name.trim();
  if (raw.isEmpty) raw = ep.title.trim();
  raw = raw.replaceFirst(RegExp(r'\.(mkv|mp4|avi|mov|ts|m2ts|wmv|flv|webm|iso|strm)$', caseSensitive: false), '');
  raw = raw
      .replaceAll(RegExp(r'[\[\(【（][^\]\)】）]{0,36}(2160p|1080p|720p|480p|4k|8k|hdr|dv|dolby|web[- ]?dl|webrip|bluray|remux|x26[45]|h\.?26[45]|hevc|avc|ddp|aac|dts|atmos|hq|60fps)[^\]\)】）]*[\]\)】）]', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'(?:^|[\s._\-])(2160p|1080p|720p|480p|4k|8k|hdr10\+?|hdr|dovi|dv|web[- ]?dl|webrip|bluray|bdrip|remux|hdtv|x26[45]|h\.?26[45]|hevc|avc|10bit|60fps|ddp\d?(?:\.\d)?|aac\d?(?:\.\d)?|dts(?:-hd)?|atmos|flac|truehd)(?=$|[\s._\-])', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'[._]+'), ' ')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();
  final titleNorm = ep.title.trim();
  if (titleNorm.isNotEmpty && raw.toLowerCase().startsWith(titleNorm.toLowerCase())) {
    raw = raw.substring(titleNorm.length).replaceFirst(RegExp(r'^[\s\-·:：]+'), '');
  }
  raw = raw.replaceFirst(RegExp(r'^(?:S\d{1,3}\s*E\d{1,4}|E[Pp]?\.?\s*\d{1,4}|第\s*\d{1,4}\s*集)[\s\-·:：]*', caseSensitive: false), '').trim();
  if (ep.episode != null && ep.episode! > 0) {
    if (raw.isEmpty || RegExp(r'^\d+$').hasMatch(raw)) return '第 ${ep.episode} 集';
    return '${ep.episode}. $raw';
  }
  return raw.isNotEmpty ? raw : (ep.title.isNotEmpty ? ep.title : '未命名');
}

Color _tvBadgeBg(String kind) {
  switch (kind) {
    case 'res':
      return const Color(0x3D00B574);
    case 'hdr':
      return const Color(0x38F59E0B);
    case 'audio':
      return const Color(0x3D8B5CF6);
    case 'codec':
      return const Color(0x3038BDF8);
    default:
      return Colors.white.withValues(alpha: 0.14);
  }
}

Color _tvBadgeFg(String kind) {
  switch (kind) {
    case 'res':
      return const Color(0xFF5EF2B6);
    case 'hdr':
      return const Color(0xFFFCD34D);
    case 'audio':
      return const Color(0xFFD8B4FE);
    case 'codec':
      return const Color(0xFF7DD3FC);
    default:
      return Colors.white;
  }
}

const _kBrandGreen = Color(0xFF00B574);
const _kPillGreen = Color(0xFF008B56);
const _kPillFocus = Color(0xFF00C67B);
const _kEaseTv = Cubic(0.32, 0.72, 0, 1);

bool _activate(KeyEvent e) =>
    e is KeyDownEvent &&
    (e.logicalKey == LogicalKeyboardKey.select ||
        e.logicalKey == LogicalKeyboardKey.enter ||
        e.logicalKey == LogicalKeyboardKey.numpadEnter ||
        e.logicalKey == LogicalKeyboardKey.space ||
        e.logicalKey == LogicalKeyboardKey.gameButtonA);

// Android 物理返回键（goBack）由系统 popRoute 原生驱动；若 onKeyEvent 再拦 goBack 调用 maybePop 会导致连退两页直回首页
bool _backKey(KeyEvent e) =>
    e is KeyDownEvent &&
    (e.logicalKey == LogicalKeyboardKey.escape || e.logicalKey == LogicalKeyboardKey.backspace);

/// 平滑纵向揭示：仅在焦点项超出安全上下边界时滚动最近竖向 Scrollable 的最小必要距离（替代默认 Duration.zero 瞬跳）
void _smoothVerticalReveal(BuildContext ctx) {
  final st = Scrollable.maybeOf(ctx, axis: Axis.vertical);
  final itemRO = ctx.findRenderObject();
  final vpRO = st?.context.findRenderObject();
  if (st == null || itemRO is! RenderBox || vpRO is! RenderBox) return;
  if (!itemRO.attached || !vpRO.attached || !itemRO.hasSize || !vpRO.hasSize || vpRO.size.height <= 0) return;
  final vpTop = vpRO.localToGlobal(Offset.zero).dy;
  final vpBottom = vpTop + vpRO.size.height;
  final itemTop = itemRO.localToGlobal(Offset.zero).dy;
  final itemBottom = itemTop + itemRO.size.height;
  final pos = st.position;
  double? target;
  if (itemTop < vpTop + 20) {
    target = pos.pixels - (vpTop + 20 - itemTop);
  } else if (itemBottom > vpBottom - 32) {
    target = pos.pixels + (itemBottom - (vpBottom - 32));
  }
  if (target == null) return;
  final clamped = target.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
  if ((clamped - pos.pixels).abs() > 1.5) {
    pos.animateTo(clamped, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
  }
}

void _smoothHorizontalReveal(BuildContext ctx) {
  final st = Scrollable.maybeOf(ctx, axis: Axis.horizontal);
  final itemRO = ctx.findRenderObject();
  final vpRO = st?.context.findRenderObject();
  if (st == null || itemRO is! RenderBox || vpRO is! RenderBox) return;
  if (!itemRO.attached || !vpRO.attached || !itemRO.hasSize || !vpRO.hasSize) return;
  final vpLeft = vpRO.localToGlobal(Offset.zero).dx;
  final vpRight = vpLeft + vpRO.size.width;
  final itemLeft = itemRO.localToGlobal(Offset.zero).dx;
  final itemRight = itemLeft + itemRO.size.width;
  final pos = st.position;
  double? target;
  if (itemLeft < vpLeft + 16) {
    target = pos.pixels - (vpLeft + 16 - itemLeft);
  } else if (itemRight > vpRight - 16) {
    target = pos.pixels + (itemRight - (vpRight - 16));
  }
  if (target == null) return;
  final clamped = target.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
  if ((clamped - pos.pixels).abs() > 1.5) {
    pos.animateTo(clamped, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
  }
}

void _detailFocusRequest(FocusNode node, {ScrollPositionAlignmentPolicy? alignmentPolicy, double? alignment, Duration? duration, Curve? curve}) {
  node.requestFocus();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final ctx = node.context;
    if (ctx == null || !ctx.mounted || !node.hasFocus) return;
    _smoothVerticalReveal(ctx);
  });
}

/// TV 详情页通用焦点容器：白色描边/柔光高亮、OK 确认、聚焦平滑横向跟随、事件不重复消费
class _TvFocusRing extends StatefulWidget {
  final Widget Function(BuildContext context, bool focused) builder;
  final VoidCallback onTap;
  final bool autofocus;
  final double borderRadius;
  const _TvFocusRing({
    required this.builder,
    required this.onTap,
    this.autofocus = false,
    this.borderRadius = 12,
  });

  @override
  State<_TvFocusRing> createState() => _TvFocusRingState();
}

class _TvFocusRingState extends State<_TvFocusRing> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) {
        if (!mounted) return;
        setState(() => _focused = f);
        if (f) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _smoothHorizontalReveal(context);
          });
        }
      },
      onKeyEvent: (node, e) {
        if (_activate(e)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: Builder(
          builder: (context) {
            final isCuvee = Theme.of(context).colorScheme.primary == VidColors.cuveeAccent;
            return AnimatedScale(
              scale: _focused ? (isCuvee ? 1.04 : 1.0) : 1.0,
              duration: const Duration(milliseconds: 180),
              curve: _kEaseTv,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: _kEaseTv,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(widget.borderRadius),
                  boxShadow: _focused
                      ? (isCuvee
                          ? [
                              BoxShadow(color: VidColors.cuveeAccent.withValues(alpha: 0.52), blurRadius: 20, spreadRadius: 1.2),
                              BoxShadow(color: Colors.white.withValues(alpha: 0.42), blurRadius: 5),
                            ]
                          : [BoxShadow(color: _kBrandGreen.withValues(alpha: 0.38), blurRadius: 18, spreadRadius: 1)])
                      : null,
                ),
                child: widget.builder(context, _focused),
              ),
            );
          },
        ),
      ),
    );
  }
}

class TvDetailScreen extends StatefulWidget {
  final VidNestAppState state;
  final LibraryItem item;
  final bool useHero;

  const TvDetailScreen({super.key, required this.state, required this.item, this.useHero = true});

  @override
  State<TvDetailScreen> createState() => _TvDetailScreenState();
}

class _TvDetailScreenState extends State<TvDetailScreen> {
  int? _season;
  int _rangeIdx = 0;
  bool _rangeInitialized = false;
  bool _spoilerRevealed = false;
  int? _relatedSig;
  List<LibraryItem> _relatedCache = const [];
  final ScrollController _vScroll = ScrollController();
  final ScrollController _epScroll = ScrollController();

  VidNestAppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    unawaited(state.enrichItemDetail(widget.item));
  }

  @override
  void didUpdateWidget(covariant TvDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      unawaited(state.enrichItemDetail(widget.item));
    }
  }

  @override
  void dispose() {
    _vScroll.dispose();
    _epScroll.dispose();
    super.dispose();
  }

  List<LibraryItem> _siblingEpisodes(LibraryItem live) => state.siblingEpisodes(live);

  List<LibraryItem> _relatedItems(LibraryItem live, List<LibraryItem> eps) {
    if (eps.isNotEmpty) return const [];
    final sig = Object.hash(live.id, state.librarySig);
    if (_relatedSig == sig) return _relatedCache;
    _relatedSig = sig;
    final lib = (live.libraryName ?? '').trim();
    final genres = (live.genres ?? []).toSet();
    final out = <LibraryItem>[];
    final seen = <String>{live.id};
    for (final e in state.dedupedLibrary) {
      if (e.kind == 'episode' || seen.contains(e.id) || e.sourceId != live.sourceId) continue;
      final sameLib = lib.isNotEmpty && (e.libraryName ?? '').trim() == lib;
      final sharedGenre = genres.isNotEmpty && (e.genres ?? []).any(genres.contains);
      if (sameLib || sharedGenre) {
        seen.add(e.id);
        out.add(e);
        if (out.length >= 14) break;
      }
    }
    _relatedCache = out;
    return out;
  }

  String _fmtSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
    return '${(bytes / (1 << 20)).toStringAsFixed(0)} MB';
  }

  String? _episodeThumbUrl(LibraryItem ep) {
    if (!ep.sourceId.startsWith('server:')) return (ep.backdrop ?? '').isNotEmpty ? ep.backdrop : ep.poster;
    final id = ep.sourceId.substring('server:'.length);
    MediaServer? ms;
    for (final m in state.cfg.mediaServers) {
      if (m.id == id) { ms = m; break; }
    }
    if (ms != null && ms.kind != ServerKind.plex && ep.path.isNotEmpty) {
      final base = MediaServerUrls.base(ms);
      // 单集自身的 Primary 图在 Emby/Jellyfin 中即 16:9 单集缩略图（不同于 item.poster 的剧集竖版海报）
      return '$base/Items/${Uri.encodeComponent(ep.path)}/Images/Primary?api_key=${Uri.encodeQueryComponent(ms.token ?? '')}&maxWidth=960&quality=92';
    }
    if ((ep.backdrop ?? '').isNotEmpty) return ep.backdrop;
    return ep.poster;
  }

  Future<void> _openPlayer(LibraryItem target) async {
    final resolved = await state.resolvePlayableItem(target);
    if (resolved == null || !mounted) return;
    state.saveNow();
    await Navigator.of(context).push(
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, __, ___) => PlayerScreen(state: state, item: resolved, tvMode: true),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut), child: child),
      ),
    );
    if (mounted) setState(() {});
  }

  void _scrollEpisodesBy(double delta) {
    if (!_epScroll.hasClients) return;
    final pos = _epScroll.position;
    final target = (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
    _epScroll.animateTo(target, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  Future<void> _openSeasonPicker(List<int> seasons) async {
    if (seasons.isEmpty) return;
    final curSeason = _season ?? seasons.first;
    final picked = await showDialog<int>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      builder: (ctx) {
        // 根节点用 FocusScope（而非抢焦点的普通 Focus），避免外层吞掉焦点导致遥控器方向键无法移动
        return Dialog(
          alignment: Alignment.center,
          backgroundColor: Colors.transparent,
          elevation: 0,
          child: FocusScope(
            autofocus: true,
            onKeyEvent: (_, e) {
              if (_backKey(e)) {
                Navigator.of(ctx).pop();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(requestFocusCallback: _detailFocusRequest),
              child: Container(
                width: 320,
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E2128),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 36, offset: const Offset(0, 14))],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('选择季', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 14),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 340),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final s in seasons) ...[
                              _TvFocusRing(
                                autofocus: s == curSeason,
                                onTap: () => Navigator.of(ctx).pop(s),
                                borderRadius: 10,
                                builder: (_, focused) {
                                  final active = s == curSeason;
                                  return Container(
                                    height: 42,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: active ? (focused ? _kPillFocus : _kPillGreen) : (focused ? const Color(0x3DFFFFFF) : const Color(0xFF2C3038)),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: focused ? Colors.white : Colors.transparent, width: focused ? 1.8 : 1),
                                    ),
                                    child: Text(seasonLabelOf(s), style: TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: active || focused ? FontWeight.w700 : FontWeight.w500)),
                                  );
                                },
                              ),
                              const SizedBox(height: 8),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    if (picked != null && mounted) {
      setState(() {
        _season = picked;
        _rangeIdx = 0;
        _rangeInitialized = false;
      });
      if (_epScroll.hasClients) _epScroll.jumpTo(0);
    }
  }

  Future<void> _openAllEpisodes(LibraryItem live, int season, List<LibraryItem> seasonEps) async {
    await Navigator.of(context).push(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 160),
        pageBuilder: (_, __, ___) => _TvEpisodeGridPage(
          state: state,
          title: '${live.title} ${seasonLabelOf(season)}',
          episodes: seasonEps,
          currentId: live.id,
          thumbUrlOf: _episodeThumbUrl,
          onPlay: (ep) async {
            Navigator.of(context).pop();
            await _openPlayer(ep);
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  List<LibraryItem> _dedupSeasonEps(List<LibraryItem> raw, String preferredId) {
    int rank(LibraryItem it) => (it.mediaInfo?.height ?? 0) * 1000000000000 + it.size;
    final byEp = <int, int>{};
    final out = <LibraryItem>[];
    for (final ep in raw) {
      final no = ep.episode;
      if (no == null || no <= 0) {
        out.add(ep);
        continue;
      }
      final prevIdx = byEp[no];
      if (prevIdx == null) {
        byEp[no] = out.length;
        out.add(ep);
      } else {
        final prev = out[prevIdx];
        if (ep.id == preferredId || (prev.id != preferredId && rank(ep) > rank(prev))) {
          out[prevIdx] = ep;
        }
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final live = state.itemById(widget.item.id) ?? widget.item;
        final pb = state.cfg.playback[live.id];
        final eps = _siblingEpisodes(live);
        final related = _relatedItems(live, eps);
        final bySeason = <int, List<LibraryItem>>{};
        for (final e in eps) {
          bySeason.putIfAbsent(e.season ?? 1, () => []).add(e);
        }
        final seasons = bySeason.keys.toList()..sort((a, b) => seasonSortWeight(a).compareTo(seasonSortWeight(b)));
        int seasonSel = _season ?? live.season ?? (seasons.isNotEmpty ? seasons.first : 1);
        if (seasons.isNotEmpty && !seasons.contains(seasonSel)) seasonSel = seasons.first;
        final seasonEps = _dedupSeasonEps(bySeason[seasonSel] ?? const <LibraryItem>[], live.id);

        // 按每 10 集分段（1-10 / 11-20 … 末段标签用实际集号如 11-16），默认定位当前集所在段
        final ranges = <List<LibraryItem>>[];
        for (var i = 0; i < seasonEps.length; i += 10) {
          final end = i + 10 < seasonEps.length ? i + 10 : seasonEps.length;
          ranges.add(seasonEps.sublist(i, end));
        }
        if (!_rangeInitialized) {
          _rangeInitialized = true;
          for (var i = 0; i < ranges.length; i++) {
            if (ranges[i].any((e) => e.id == live.id)) { _rangeIdx = i; break; }
          }
        }
        if (_rangeIdx >= ranges.length) _rangeIdx = ranges.isEmpty ? 0 : ranges.length - 1;
        final visibleEps = ranges.isEmpty ? const <LibraryItem>[] : ranges[_rangeIdx];

        String sourceLabel = '文件源';
        if (live.sourceId.startsWith('server:')) {
          final sid = live.sourceId.substring('server:'.length);
          for (final m in state.cfg.mediaServers) {
            if (m.id == sid) {
              sourceLabel = m.serverName?.isNotEmpty == true ? m.serverName! : (m.name.isNotEmpty ? m.name : '影视服务器');
              break;
            }
          }
          if (sourceLabel == '文件源') sourceLabel = '影视服务器';
        }

        final bgUrl = (live.backdrop ?? '').isNotEmpty ? live.backdrop! : (live.poster ?? '');
        final sizeText = _fmtSize(live.size);
        final mi = live.mediaInfo;
        final bitrateText = formatBitrate(mi?.bitrate);
        final summaryBits = <String>[
          if (seasons.isNotEmpty) '共${seasons.length}季',
          if (eps.isNotEmpty) '共${eps.length}集',
          if (sizeText.isNotEmpty) sizeText,
          if (bitrateText.isNotEmpty) bitrateText,
          if (live.libraryName?.isNotEmpty == true) live.libraryName!,
        ];

        final specBadges = mediaSpecBadgesOf(
          name: live.name,
          path: live.path,
          resolution: mi?.resolution,
          videoRange: mi?.videoRange,
          audioCodec: mi?.audioCodec,
          audioChannels: mi?.audioChannels,
          videoCodec: mi?.videoCodec,
          bitDepth: mi?.bitDepth,
        );
        final hideSpoiler = state.cfg.preferences.hideSpoiler && !_spoilerRevealed;
        final isCuvee = state.cfg.preferences.theme == 'cuvee';
        final detailBg = isCuvee ? VidColors.cuveeBg : const Color(0xFF0B0D12);
        final accentPrimary = isCuvee ? const Color(0xFF2364AA) : _kPillGreen;
        final accentSecondary = isCuvee ? VidColors.cuveeAccent : _kBrandGreen;
        final accentFocus = isCuvee ? VidColors.cuveeAccentBright : _kPillFocus;
        final castMembers = (live.castMembers != null && live.castMembers!.isNotEmpty)
            ? live.castMembers!.take(16).toList()
            : (live.cast ?? const <String>[]).where((c) => c.trim().isNotEmpty).take(16).map((c) => CastMember(name: c)).toList();
        return Scaffold(
          backgroundColor: detailBg,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // 对齐 VidHub TV 详情页：清晰剧照铺满右上区域，用左向 + 底向渐变柔化融入深底（去掉全屏 BackdropFilter 模糊，画质更清且 TV GPU 帧率大幅提升）
              if (bgUrl.isNotEmpty)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: MediaQuery.sizeOf(context).height * 0.72,
                  child: VinCachedImage(
                    url: bgUrl,
                    fit: BoxFit.cover,
                    alignment: const Alignment(0.15, -0.22),
                    cacheWidth: 1280,
                    filterQuality: FilterQuality.medium,
                    highPriority: true,
                    placeholder: const SizedBox.shrink(),
                  ),
                ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        detailBg.withValues(alpha: 0.94),
                        detailBg.withValues(alpha: 0.72),
                        detailBg.withValues(alpha: 0.28),
                        detailBg.withValues(alpha: 0.14),
                      ],
                      stops: const [0, 0.36, 0.68, 1],
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        detailBg.withValues(alpha: 0.32),
                        detailBg.withValues(alpha: 0.16),
                        detailBg.withValues(alpha: 0.82),
                        detailBg,
                      ],
                      stops: const [0, 0.25, 0.56, 0.74],
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: FocusTraversalGroup(
                  policy: OrderedTraversalPolicy(requestFocusCallback: _detailFocusRequest),
                  child: SingleChildScrollView(
                    controller: _vScroll,
                    padding: const EdgeInsets.fromLTRB(34, 20, 34, 36),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _TvFocusRing(
                          onTap: () => Navigator.of(context).maybePop(),
                          borderRadius: 99,
                          builder: (_, focused) => Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: focused ? Colors.white.withValues(alpha: 0.24) : (isCuvee ? const Color(0x88131C2B) : Colors.black.withValues(alpha: 0.42)),
                              border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: isCuvee ? 0.22 : 0.16), width: focused ? 2 : 1),
                            ),
                            child: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 26),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 6,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(live.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800, height: 1.15)),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      if (live.rating != null && live.rating! > 0)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(color: const Color(0x2EFBBF24), borderRadius: BorderRadius.circular(5)),
                                          child: Text('★ ${live.rating!.toStringAsFixed(1)}', style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 13, fontWeight: FontWeight.w700)),
                                        ),
                                      if (live.year != null) Text('${live.year}', style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 13.5, fontWeight: FontWeight.w500)),
                                      Text(live.kind == 'episode' ? '剧集' : '电影', style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 13.5)),
                                      if (live.season != null && live.episode != null)
                                        Text(
                                          live.season == 0 ? '特别篇 E${live.episode}' : 'S${live.season} E${live.episode}',
                                          style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 13.5),
                                        ),
                                      for (final b in specBadges)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: _tvBadgeBg(b.kind),
                                            borderRadius: BorderRadius.circular(4),
                                            border: Border.all(color: _tvBadgeFg(b.kind).withValues(alpha: 0.38), width: 0.8),
                                          ),
                                          child: Text(b.label, style: TextStyle(color: _tvBadgeFg(b.kind), fontSize: 11, fontWeight: FontWeight.w700)),
                                        ),
                                      Text(sourceLabel, style: TextStyle(color: accentFocus, fontSize: 13.5, fontWeight: FontWeight.w600)),
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // 紧凑胶囊播放键（固定内容宽，不再 Expanded 撑满整屏）
                                      _TvFocusRing(
                                        autofocus: true,
                                        onTap: () => _openPlayer(live),
                                        borderRadius: 23,
                                        builder: (_, focused) => Container(
                                          height: 46,
                                          constraints: const BoxConstraints(minWidth: 176),
                                          padding: const EdgeInsets.symmetric(horizontal: 26),
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: focused
                                                  ? [accentFocus, accentSecondary]
                                                  : [accentPrimary, accentSecondary],
                                            ),
                                            borderRadius: BorderRadius.circular(23),
                                            border: Border.all(color: focused ? Colors.white : Colors.transparent, width: focused ? 2 : 0),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 24),
                                              const SizedBox(width: 6),
                                              Text(
                                                pb != null && pb.positionMs > 5000 && !pb.played
                                                    ? '继续播放 ${formatClockShort(pb.positionMs)}'
                                                    : '播放',
                                                style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      _TvCircleAction(
                                        icon: (pb?.favorite ?? false) ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                        active: pb?.favorite ?? false,
                                        onTap: () => state.toggleFavorite(live.id),
                                      ),
                                      const SizedBox(width: 8),
                                      _TvCircleAction(
                                        icon: (pb?.played ?? false) ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded,
                                        active: pb?.played ?? false,
                                        onTap: () => state.markPlayed(live.id, !(pb?.played ?? false)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 32),
                            Expanded(
                              flex: 5,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (summaryBits.isNotEmpty)
                                    Text(summaryBits.join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(color: Color(0xD9FFFFFF), fontSize: 13, fontWeight: FontWeight.w500, height: 1.4)),
                                  const SizedBox(height: 10),
                                  if (hideSpoiler && (live.overview ?? '').trim().isNotEmpty)
                                    _TvFocusRing(
                                      onTap: () => setState(() => _spoilerRevealed = true),
                                      borderRadius: 8,
                                      builder: (_, focused) => Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: focused ? Colors.white.withValues(alpha: 0.2) : Colors.white.withValues(alpha: 0.08),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.14)),
                                        ),
                                        child: const Text('已隐藏剧透 · 按 OK 展开简介', style: TextStyle(color: Color(0xD9FFFFFF), fontSize: 13)),
                                      ),
                                    )
                                  else
                                    Text(
                                      (live.overview ?? '').trim().isNotEmpty ? live.overview!.trim() : '暂无简介',
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13.5, height: 1.55),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        if (eps.isNotEmpty) ...[
                          Row(
                            children: [
                              _TvFocusRing(
                                onTap: () => _openSeasonPicker(seasons),
                                borderRadius: 8,
                                builder: (_, focused) => Container(
                                  height: 32,
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  decoration: BoxDecoration(
                                    color: focused ? const Color(0x59FFFFFF) : Colors.white.withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: focused ? Colors.white : Colors.transparent),
                                  ),
                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                    Text(seasonLabelOf(seasonSel), style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
                                    const SizedBox(width: 4),
                                    const Icon(Icons.arrow_drop_down_rounded, color: Colors.white, size: 18),
                                  ]),
                                ),
                              ),
                              const Spacer(),
                              _TvCircleAction(icon: Icons.chevron_left_rounded, size: 34, onTap: () => _scrollEpisodesBy(-420)),
                              const SizedBox(width: 8),
                              _TvCircleAction(icon: Icons.chevron_right_rounded, size: 34, onTap: () => _scrollEpisodesBy(420)),
                              const SizedBox(width: 14),
                              _TvFocusRing(
                                onTap: () => _openAllEpisodes(live, seasonSel, seasonEps),
                                borderRadius: 8,
                                builder: (_, focused) => Container(
                                  height: 32,
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: focused ? const Color(0x59FFFFFF) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: focused ? Colors.white : Colors.transparent),
                                  ),
                                  child: const Text('查看全部', style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 148,
                            child: ListView.separated(
                              controller: _epScroll,
                              scrollDirection: Axis.horizontal,
                              clipBehavior: Clip.none,
                              itemCount: visibleEps.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 14),
                              itemBuilder: (context, i) {
                                final ep = visibleEps[i];
                                final epPb = state.cfg.playback[ep.id];
                                return SizedBox(
                                  width: 210,
                                  child: _EpisodeCardBody(
                                    ep: ep,
                                    current: ep.id == live.id,
                                    progress: epPb != null && epPb.durationMs > 0 ? (epPb.positionMs / epPb.durationMs).clamp(0.0, 1.0) : 0.0,
                                    thumbUrl: _episodeThumbUrl(ep),
                                    onTap: () => _openPlayer(ep),
                                  ),
                                );
                              },
                            ),
                          ),
                          if (ranges.length > 1) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              height: 34,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                clipBehavior: Clip.none,
                                itemCount: ranges.length,
                                separatorBuilder: (_, __) => const SizedBox(width: 8),
                                itemBuilder: (_, i) => _TvFocusRing(
                                  onTap: () {
                                    setState(() => _rangeIdx = i);
                                    if (_epScroll.hasClients) _epScroll.jumpTo(0);
                                  },
                                  borderRadius: 8,
                                  builder: (_, focused) {
                                    final active = i == _rangeIdx;
                                    final first = ranges[i].first.episode ?? (i * 10 + 1);
                                    final last = ranges[i].last.episode ?? (i * 10 + ranges[i].length);
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: active
                                            ? (focused ? _kPillFocus : _kPillGreen)
                                            : (focused ? const Color(0x3DFFFFFF) : Colors.white.withValues(alpha: 0.11)),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: focused ? Colors.white : Colors.white.withValues(alpha: active ? 0.2 : 0.08),
                                          width: focused ? 1.6 : 1,
                                        ),
                                      ),
                                      child: Center(
                                        widthFactor: 1,
                                        child: Text(
                                          '$first-$last',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 12.5,
                                            fontWeight: active || focused ? FontWeight.w700 : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ],
                        ] else if (related.isNotEmpty) ...[
                          const Text('相关影片', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 196,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              clipBehavior: Clip.none,
                              itemCount: related.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 14),
                              itemBuilder: (_, i) {
                                final r = related[i];
                                final img = (r.poster ?? '').isNotEmpty ? r.poster! : (r.backdrop ?? '');
                                return SizedBox(
                                  width: 120,
                                  child: _TvFocusRing(
                                    onTap: () async {
                                      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TvDetailScreen(state: state, item: r)));
                                    },
                                    builder: (_, focused) => Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF1D222B),
                                              borderRadius: BorderRadius.circular(10),
                                              border: Border.all(color: focused ? Colors.white : Colors.transparent, width: focused ? 2.5 : 1),
                                            ),
                                            clipBehavior: Clip.antiAlias,
                                            child: img.isNotEmpty
                                                ? VinCachedImage(url: img, fit: BoxFit.cover, cacheWidth: 256, placeholder: const ColoredBox(color: Color(0xFF1D222B)), errorBuilder: (_, __, ___) => const Icon(Icons.movie_outlined, color: Color(0x66FFFFFF)))
                                                : const Icon(Icons.movie_outlined, color: Color(0x66FFFFFF)),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: focused ? Colors.white : const Color(0xD9FFFFFF), fontSize: 12, fontWeight: FontWeight.w600)),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                        if (castMembers.isNotEmpty) ...[
                          const SizedBox(height: 22),
                          const Text('演职人员', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 124,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              clipBehavior: Clip.none,
                              itemCount: castMembers.length,
                              separatorBuilder: (_, __) => const SizedBox(width: 12),
                              itemBuilder: (_, i) {
                                final c = castMembers[i];
                                return SizedBox(
                                  width: 86,
                                  child: _TvFocusRing(
                                    onTap: () {},
                                    borderRadius: 12,
                                    builder: (_, focused) => Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: focused ? Colors.white.withValues(alpha: 0.16) : Colors.transparent,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 1.6),
                                      ),
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Container(
                                            width: 60,
                                            height: 60,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: _kPillGreen.withValues(alpha: 0.55),
                                              border: Border.all(color: Colors.white.withValues(alpha: focused ? 0.8 : 0.16), width: 1.2),
                                            ),
                                            clipBehavior: Clip.antiAlias,
                                            child: (c.image ?? '').isNotEmpty
                                                ? VinCachedImage(
                                                    url: c.image!,
                                                    fit: BoxFit.cover,
                                                    alignment: const Alignment(0, -0.4),
                                                    cacheWidth: 160,
                                                    placeholder: Center(
                                                      child: Text(c.name.substring(0, 1),
                                                          style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                                                    ),
                                                  )
                                                : Center(
                                                    child: Text(c.name.substring(0, 1),
                                                        style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                                                  ),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                                          if ((c.role ?? '').isNotEmpty)
                                            Text(c.role!, maxLines: 1, overflow: TextOverflow.ellipsis,
                                                style: TextStyle(color: Colors.white.withValues(alpha: 0.58), fontSize: 10.5)),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                        const SizedBox(height: 22),
                        const Text('影片详情', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 10),
                        // 信息卡也可聚焦：确保遥控器 Down 一定能滚到页面底部查看全部信息
                        _TvFocusRing(
                          onTap: () {},
                          borderRadius: 12,
                          builder: (_, focused) => Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: focused ? const Color(0xFF2B303B) : const Color(0x991B1E26),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.07), width: focused ? 1.8 : 1),
                            ),
                            child: Wrap(
                              spacing: 28,
                              runSpacing: 10,
                              children: [
                                if ((live.genres ?? []).isNotEmpty) _InfoPair('类型', live.genres!.join(' / ')),
                                _InfoPair('来源', sourceLabel),
                                if (mi?.width != null && mi?.height != null)
                                  _InfoPair('分辨率', '${mi!.width} × ${mi.height}${mi.resolution != null ? '（${mi.resolution}）' : ''}'),
                                if ((mi?.videoCodec ?? '').isNotEmpty || (mi?.videoRange ?? '').isNotEmpty)
                                  _InfoPair(
                                    '视频',
                                    [
                                      if ((mi?.videoCodec ?? '').isNotEmpty) mi!.videoCodec!,
                                      if ((mi?.videoRange ?? '').isNotEmpty) mi!.videoRange!,
                                      if (mi?.bitDepth != null) '${mi!.bitDepth}bit',
                                    ].join(' · '),
                                  ),
                                if ((mi?.audioCodec ?? '').isNotEmpty || (mi?.audioChannels ?? '').isNotEmpty)
                                  _InfoPair(
                                    '音频',
                                    [
                                      if ((mi?.audioCodec ?? '').isNotEmpty) mi!.audioCodec!,
                                      if ((mi?.audioChannels ?? '').isNotEmpty) mi!.audioChannels!,
                                    ].join(' · '),
                                  ),
                                if (bitrateText.isNotEmpty) _InfoPair('码率', bitrateText),
                                if ((mi?.container ?? '').isNotEmpty) _InfoPair('封装', mi!.container!),
                                if (sizeText.isNotEmpty) _InfoPair('大小', sizeText),
                                if (live.libraryName?.isNotEmpty == true) _InfoPair('媒体库', live.libraryName!),
                                _InfoPair('文件名', live.name.isNotEmpty ? live.name : live.title),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

String formatClockShort(int ms) {
  final s = (ms / 1000).round();
  final m = s ~/ 60;
  final sec = s % 60;
  return '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
}

class _InfoPair extends StatelessWidget {
  final String label;
  final String value;
  const _InfoPair(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text('$label  ', style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 12.5)),
        Flexible(child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12.5))),
      ]),
    );
  }
}

class _TvCircleAction extends StatelessWidget {
  final IconData icon;
  final bool active;
  final double size;
  final VoidCallback onTap;
  const _TvCircleAction({required this.icon, this.active = false, this.size = 44, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return _TvFocusRing(
      onTap: onTap,
      borderRadius: 99,
      builder: (_, focused) => AnimatedScale(
        scale: focused ? 1.10 : 1.0,
        duration: const Duration(milliseconds: 200),
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: _kEaseTv,
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: focused ? Colors.white.withValues(alpha: 0.30) : (active ? _kBrandGreen.withValues(alpha: 0.28) : Colors.black.withValues(alpha: 0.42)),
            border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.2), width: focused ? 2.2 : 1.2),
            boxShadow: focused
                ? [
                    BoxShadow(color: _kPillFocus.withValues(alpha: 0.52), blurRadius: 16, spreadRadius: 0.8),
                    BoxShadow(color: Colors.white.withValues(alpha: 0.28), blurRadius: 6),
                  ]
                : null,
          ),
          child: Icon(icon, color: active || focused ? Colors.white : Colors.white.withValues(alpha: 0.88), size: size * 0.5),
        ),
      ),
    );
  }
}

/// 16:9 单集卡：缩略图（无图时 VidHub 式深灰块 + 右下评分角标）+ 底部集号标题 + 播放进度条；焦点描边不放大不裁切
class _EpisodeCardBody extends StatefulWidget {
  final LibraryItem ep;
  final bool current;
  final double progress;
  final String? thumbUrl;
  final VoidCallback onTap;
  final bool autofocus;
  const _EpisodeCardBody({required this.ep, required this.current, required this.progress, required this.thumbUrl, required this.onTap, this.autofocus = false});

  @override
  State<_EpisodeCardBody> createState() => _EpisodeCardBodyState();
}

class _EpisodeCardBodyState extends State<_EpisodeCardBody> {
  @override
  Widget build(BuildContext context) {
    final ep = widget.ep;
    final caption = _cleanEpisodeCaption(ep);
    return _TvFocusRing(
      autofocus: widget.autofocus,
      onTap: widget.onTap,
      borderRadius: 10,
      builder: (_, focused) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary == VidColors.cuveeAccent ? VidColors.cuveeCard : const Color(0xFF2A2C31),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: focused
                            ? Colors.white
                            : (widget.current
                                ? (Theme.of(context).colorScheme.primary == VidColors.cuveeAccent ? VidColors.cuveeAccentBright : _kPillFocus)
                                : Colors.transparent),
                        width: focused ? 2.6 : 2,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: widget.thumbUrl != null && widget.thumbUrl!.isNotEmpty
                        ? VinCachedImage(url: widget.thumbUrl!, fit: BoxFit.cover, cacheWidth: 480, placeholder: const SizedBox.shrink())
                        : const SizedBox.shrink(),
                  ),
                  if (ep.rating != null && ep.rating! > 0)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xC0181A1F),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(ep.rating!.toStringAsFixed(1), style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700, height: 1.1)),
                      ),
                    ),
                  if (widget.progress > 0)
                    Positioned(
                      left: 6,
                      right: 6,
                      bottom: 3,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: widget.progress,
                          minHeight: 3,
                          backgroundColor: Colors.white.withValues(alpha: 0.22),
                          valueColor: AlwaysStoppedAnimation(
                            Theme.of(context).colorScheme.primary == VidColors.cuveeAccent ? VidColors.cuveeAccentBright : _kPillFocus,
                          ),
                        ),
                      ),
                    ),
                  if (widget.current)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary == VidColors.cuveeAccent ? const Color(0xFF2364AA) : _kPillGreen,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Text('当前', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: focused || widget.current ? Colors.white : const Color(0xD9FFFFFF), fontSize: 12.5, fontWeight: focused ? FontWeight.w700 : FontWeight.w500),
            ),
          ],
        );
      },
    );
  }
}

/// 「查看全部」四列剧集网格页（参考 VidHub 第一序列详情网格示例）
class _TvEpisodeGridPage extends StatelessWidget {
  final VidNestAppState state;
  final String title;
  final List<LibraryItem> episodes;
  final String currentId;
  final String? Function(LibraryItem) thumbUrlOf;
  final Future<void> Function(LibraryItem) onPlay;

  const _TvEpisodeGridPage({
    required this.state,
    required this.title,
    required this.episodes,
    required this.currentId,
    required this.thumbUrlOf,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final initialIdx = episodes.indexWhere((e) => e.id == currentId);
    final focusIdx = initialIdx >= 0 ? initialIdx : 0;
    return Scaffold(
      backgroundColor: const Color(0xFF070809),
      body: SafeArea(
        child: FocusScope(
          autofocus: true,
          onKeyEvent: (_, e) {
            if (_backKey(e)) {
              Navigator.of(context).maybePop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(requestFocusCallback: _detailFocusRequest),
            child: Stack(
              children: [
                Positioned.fill(
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(34, 72, 34, 28),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 4,
                      crossAxisSpacing: 18,
                      mainAxisSpacing: 14,
                      childAspectRatio: 1.5,
                    ),
                    itemCount: episodes.length,
                    itemBuilder: (context, i) {
                      final ep = episodes[i];
                      final epPb = state.cfg.playback[ep.id];
                      final prog = epPb != null && epPb.durationMs > 0 ? (epPb.positionMs / epPb.durationMs).clamp(0.0, 1.0) : 0.0;
                      return _EpisodeCardBody(
                        ep: ep,
                        current: ep.id == currentId,
                        progress: prog,
                        thumbUrl: thumbUrlOf(ep),
                        autofocus: i == focusIdx,
                        onTap: () => onPlay(ep),
                      );
                    },
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
                  ),
                ),
                Positioned(
                  top: 8,
                  left: 24,
                  child: _TvCircleAction(icon: Icons.chevron_left_rounded, size: 36, onTap: () => Navigator.of(context).maybePop()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
