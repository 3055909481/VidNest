// 影片详情页：大图氛围头图 + VidHub 风格媒体规格徽章 + 演职人员 + 简介 + 播放 / 收藏 / 已看
import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'catalog.dart';
import 'image_cache.dart';
import 'media_utils.dart';
import 'models.dart';
import 'player_screen.dart';
import 'theme.dart';
import 'tv_detail_screen.dart';
import 'widgets.dart';

class DetailScreen extends StatefulWidget {
  final VidNestAppState state;
  final LibraryItem item;
  final bool tvMode;
  final bool useHero;

  const DetailScreen({super.key, required this.state, required this.item, this.tvMode = false, this.useHero = true});

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  VidNestAppState get state => widget.state;
  LibraryItem get item => widget.item;
  bool get tvMode => widget.tvMode;
  bool get useHero => widget.useHero;

  @override
  void initState() {
    super.initState();
    if (!tvMode) unawaited(state.enrichItemDetail(item));
  }

  @override
  void didUpdateWidget(covariant DetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!tvMode && oldWidget.item.id != widget.item.id) {
      unawaited(state.enrichItemDetail(widget.item));
    }
  }

  Future<void> _openPlayer(BuildContext context, LibraryItem target) async {
    final resolved = await state.resolvePlayableItem(target);
    if (resolved == null || !context.mounted) return;
    await Navigator.of(context).push(
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 260),
        pageBuilder: (_, __, ___) => PlayerScreen(state: state, item: resolved, tvMode: tvMode),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  Color _badgeBg(String kind) {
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

  Color _badgeFg(String kind) {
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

  @override
  Widget build(BuildContext context) {
    if (tvMode) return TvDetailScreen(state: state, item: item, useHero: useHero);
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final live = state.itemById(item.id) ?? item;
        final pb = state.cfg.playback[live.id];
        final p = VidPalette.of(context);
        final backdrop = (live.backdrop ?? '').isNotEmpty ? live.backdrop! : (live.poster ?? '');
        String sourceLabel = '文件源';
        if (live.sourceId.startsWith('server:')) {
          final sid = live.sourceId.substring('server:'.length);
          final ms = state.cfg.mediaServers.where((m) => m.id == sid);
          sourceLabel = ms.isEmpty ? '影视服务器' : serverSpecOf(ms.first.kind).label;
        } else {
          final fs = state.cfg.fileSources.where((s) => s.id == live.sourceId);
          if (fs.isNotEmpty) sourceLabel = fs.first.name;
        }
        final mi = live.mediaInfo;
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
        final bitrateText = formatBitrate(mi?.bitrate);
        final castMembers = (live.castMembers != null && live.castMembers!.isNotEmpty)
            ? live.castMembers!
            : (live.cast ?? const <String>[]).where((c) => c.trim().isNotEmpty).map((c) => CastMember(name: c)).toList();
        final maxW = tvMode ? 1100.0 : 720.0;

        return Scaffold(
          backgroundColor: p.bg,
          body: Stack(
            children: [
              // 头图背景
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: tvMode ? 560 : 440,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (backdrop.isNotEmpty)
                      useHero
                          ? Hero(tag: 'poster-${live.id}-grid', child: VinCachedImage(url: backdrop, fit: BoxFit.cover, cacheWidth: 1080, highPriority: true, placeholder: ColoredBox(color: p.card)))
                          : VinCachedImage(url: backdrop, fit: BoxFit.cover, cacheWidth: 1080, highPriority: true, placeholder: ColoredBox(color: p.card))
                    else
                      ColoredBox(color: p.card),
                    BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 0, sigmaY: 0),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.18),
                              Colors.black.withValues(alpha: 0.42),
                              p.bg,
                            ],
                            stops: const [0, 0.55, 1],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SafeArea(
                child: SingleChildScrollView(
                  padding: EdgeInsets.only(bottom: tvMode ? 40 : 28),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxW),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                            child: _FocusableCircle(
                              tvMode: tvMode,
                              autofocus: false,
                              onTap: () => Navigator.of(context).maybePop(),
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.black.withValues(alpha: 0.42),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
                                ),
                                child: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 30),
                              ),
                            ),
                          ),
                          SizedBox(height: tvMode ? 250 : 168),
                          Padding(
                            padding: EdgeInsets.symmetric(horizontal: tvMode ? 32 : 20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  live.title,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: tvMode ? 40 : 28,
                                    fontWeight: FontWeight.w800,
                                    height: 1.16,
                                    letterSpacing: -0.6,
                                    shadows: const [Shadow(color: Color(0x99000000), blurRadius: 18, offset: Offset(0, 2))],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (live.year != null) VinMetaTag('${live.year}', color: Colors.white),
                                    VinMetaTag(live.kind == 'episode' ? '剧集' : '电影', color: Colors.white),
                                    if (live.season != null && live.episode != null)
                                      VinMetaTag(
                                        live.season == 0 ? '特别篇 E${live.episode}' : 'S${live.season} E${live.episode}',
                                        color: Colors.white,
                                      ),
                                    if (live.rating != null && live.rating! > 0)
                                      VinMetaTag('★ ${live.rating!.toStringAsFixed(1)}', color: VidColors.gold),
                                    if (live.size > 0) VinMetaTag(_fmtSize(live.size), color: Colors.white70),
                                    VinMetaTag(sourceLabel, color: VidColors.accentBright),
                                  ],
                                ),
                                if (specBadges.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      for (final b in specBadges)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: _badgeBg(b.kind),
                                            borderRadius: BorderRadius.circular(5),
                                            border: Border.all(color: _badgeFg(b.kind).withValues(alpha: 0.35), width: 0.8),
                                          ),
                                          child: Text(
                                            b.label,
                                            style: TextStyle(color: _badgeFg(b.kind), fontSize: 11, fontWeight: FontWeight.w700),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                                const SizedBox(height: 20),
                                if (p.cuvee && !tvMode)
                                  Row(
                                    children: [
                                      _RoundAction(
                                        tvMode: tvMode,
                                        icon: (pb?.favorite ?? false) ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                        active: pb?.favorite ?? false,
                                        tooltip: '收藏',
                                        onTap: () {
                                          final nextFav = !(pb?.favorite ?? false);
                                          state.toggleFavorite(live.id);
                                          _showCuveeHud(context, nextFav ? Icons.favorite_rounded : Icons.favorite_border_rounded, nextFav ? '已加入收藏' : '已从收藏中移除');
                                        },
                                      ),
                                      const SizedBox(width: 10),
                                      _RoundAction(
                                        tvMode: tvMode,
                                        icon: (pb?.played ?? false) ? Icons.visibility_rounded : Icons.visibility_outlined,
                                        active: pb?.played ?? false,
                                        tooltip: (pb?.played ?? false) ? '标记为未看' : '标记为已看',
                                        onTap: () {
                                          final nextPlayed = !(pb?.played ?? false);
                                          state.markPlayed(live.id, nextPlayed);
                                          _showCuveeHud(context, nextPlayed ? Icons.visibility_rounded : Icons.visibility_off_outlined, nextPlayed ? '标记为已观看' : '标记为未观看');
                                        },
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: _Focusable(
                                          tvMode: tvMode,
                                          autofocus: true,
                                          onTap: () async {
                                            state.saveNow();
                                            await _openPlayer(context, live);
                                          },
                                          child: Container(
                                            height: 52,
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF22334D),
                                              borderRadius: BorderRadius.circular(99),
                                              border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.9),
                                              boxShadow: [
                                                BoxShadow(color: VidColors.cuveeAccent.withValues(alpha: 0.24), blurRadius: 18, offset: const Offset(0, 6)),
                                              ],
                                            ),
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                const Icon(Icons.play_arrow_rounded, color: VidColors.cuveeAccentBright, size: 28),
                                                if (pb != null && pb.positionMs > 5000 && !pb.played) ...[
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    formatClock(pb.positionMs),
                                                    style: const TextStyle(color: VidColors.cuveeAccentBright, fontSize: 14.5, fontWeight: FontWeight.w700),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  )
                                else
                                  Row(
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: _Focusable(
                                          tvMode: tvMode,
                                          autofocus: true,
                                          onTap: () async {
                                            state.saveNow();
                                            await _openPlayer(context, live);
                                          },
                                          child: Container(
                                            height: tvMode ? 56 : 52,
                                            decoration: BoxDecoration(
                                              gradient: VidGradients.accent,
                                              borderRadius: BorderRadius.circular(16),
                                              boxShadow: [
                                                BoxShadow(color: VidColors.accent.withValues(alpha: 0.32), blurRadius: 20, offset: const Offset(0, 8)),
                                              ],
                                            ),
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 28),
                                                const SizedBox(width: 4),
                                                Text(
                                                  pb != null && pb.positionMs > 5000 && !pb.played
                                                      ? '继续播放 · ${formatClock(pb.positionMs)}'
                                                      : '播放',
                                                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      _RoundAction(
                                        tvMode: tvMode,
                                        icon: (pb?.favorite ?? false) ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                        active: pb?.favorite ?? false,
                                        tooltip: '收藏',
                                        onTap: () => state.toggleFavorite(live.id),
                                      ),
                                      const SizedBox(width: 8),
                                      _RoundAction(
                                        tvMode: tvMode,
                                        icon: (pb?.played ?? false) ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded,
                                        active: pb?.played ?? false,
                                        tooltip: (pb?.played ?? false) ? '标记为未看' : '标记为已看',
                                        onTap: () => state.markPlayed(live.id, !(pb?.played ?? false)),
                                      ),
                                    ],
                                  ),
                                if (pb != null && pb.progress > 0 && !pb.played) ...[
                                  const SizedBox(height: 12),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(99),
                                    child: LinearProgressIndicator(
                                      value: pb.progress,
                                      minHeight: 4,
                                      backgroundColor: Colors.white.withValues(alpha: 0.14),
                                      valueColor: AlwaysStoppedAnimation(p.accent),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text('已观看 ${(pb.progress * 100).round()}% · ${formatClock(pb.positionMs)} / ${formatClock(pb.durationMs)}',
                                      style: TextStyle(color: p.muted, fontSize: 11.5)),
                                ],
                                const SizedBox(height: 22),
                                if ((live.overview ?? '').trim().isNotEmpty) ...[
                                  Text('简介', style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 8),
                                  if (state.cfg.preferences.hideSpoiler)
                                    _SpoilerOverview(text: live.overview!, tvMode: tvMode, color: p.muted)
                                  else
                                    Text(
                                      live.overview!,
                                      style: TextStyle(color: p.muted, fontSize: tvMode ? 14.5 : 13.5, height: 1.75),
                                    ),
                                  const SizedBox(height: 20),
                                ],
                                if (castMembers.isNotEmpty) ...[
                                  Text('演职人员', style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 10),
                                  SizedBox(
                                    height: 112,
                                    child: ListView.separated(
                                      scrollDirection: Axis.horizontal,
                                      itemCount: castMembers.length,
                                      separatorBuilder: (_, __) => const SizedBox(width: 12),
                                      itemBuilder: (_, i) {
                                        final c = castMembers[i];
                                        return SizedBox(
                                          width: 72,
                                          child: Column(
                                            children: [
                                              Container(
                                                width: 62,
                                                height: 62,
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color: p.card,
                                                  border: Border.all(color: p.stroke, width: 0.8),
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
                                                              style: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w700)),
                                                        ),
                                                      )
                                                    : Center(
                                                        child: Text(c.name.substring(0, 1),
                                                            style: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w700)),
                                                      ),
                                              ),
                                              const SizedBox(height: 6),
                                              Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(color: p.text, fontSize: 11.5, fontWeight: FontWeight.w600)),
                                              if ((c.role ?? '').isNotEmpty)
                                                Text(c.role!, maxLines: 1, overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(color: p.muted, fontSize: 10.5)),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                ],
                                Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: p.card,
                                    borderRadius: BorderRadius.circular(VidRadius.lg),
                                    border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
                                  ),
                                  child: Column(
                                    children: [
                                      if ((live.genres ?? []).isNotEmpty)
                                        _infoRow(context, '类型', live.genres!.join(' / ')),
                                      _infoRow(context, '来源', sourceLabel),
                                      if (mi?.width != null && mi?.height != null)
                                        _infoRow(context, '分辨率', '${mi!.width} × ${mi.height}${mi.resolution != null ? '（${mi.resolution}）' : ''}'),
                                      if ((mi?.videoCodec ?? '').isNotEmpty || (mi?.videoRange ?? '').isNotEmpty)
                                        _infoRow(
                                          context,
                                          '视频',
                                          [
                                            if ((mi?.videoCodec ?? '').isNotEmpty) mi!.videoCodec!,
                                            if ((mi?.videoRange ?? '').isNotEmpty) mi!.videoRange!,
                                            if (mi?.bitDepth != null) '${mi!.bitDepth}bit',
                                          ].join(' · '),
                                        ),
                                      if ((mi?.audioCodec ?? '').isNotEmpty || (mi?.audioChannels ?? '').isNotEmpty)
                                        _infoRow(
                                          context,
                                          '音频',
                                          [
                                            if ((mi?.audioCodec ?? '').isNotEmpty) mi!.audioCodec!,
                                            if ((mi?.audioChannels ?? '').isNotEmpty) mi!.audioChannels!,
                                          ].join(' · '),
                                        ),
                                      if (bitrateText.isNotEmpty) _infoRow(context, '码率', bitrateText),
                                      if ((mi?.container ?? '').isNotEmpty) _infoRow(context, '封装', mi!.container!),
                                      if (live.size > 0) _infoRow(context, '大小', _fmtSize(live.size)),
                                      _infoRow(context, '文件名', live.name),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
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

  Widget _infoRow(BuildContext context, String k, String v) {
    final p = VidPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 64, child: Text(k, style: TextStyle(color: p.muted, fontSize: 12.5))),
          Expanded(child: Text(v, style: TextStyle(color: p.text, fontSize: 12.5, height: 1.5))),
        ],
      ),
    );
  }

  String _fmtSize(int bytes) {
    if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
    if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(0)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
}

class _RoundAction extends StatelessWidget {
  final bool tvMode;
  final IconData icon;
  final bool active;
  final String tooltip;
  final VoidCallback onTap;
  const _RoundAction({required this.tvMode, required this.icon, required this.active, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final activeFg = p.cuvee ? VidColors.cuveeAccentBright : VidColors.accentBright;
    return _Focusable(
      tvMode: tvMode,
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active ? p.accent.withValues(alpha: 0.22) : (p.cuvee ? const Color(0xFF182436) : p.card),
            border: Border.all(color: active ? p.accent.withValues(alpha: 0.72) : p.stroke, width: 0.9),
          ),
          child: Icon(icon, color: active ? activeFg : p.text, size: 23),
        ),
      ),
    );
  }
}

OverlayEntry? _cuveeHudEntry;
Timer? _cuveeHudTimer;

/// Cuvee 风格屏幕中央毛玻璃 HUD 状态提示（收藏 / 已观看）
void _showCuveeHud(BuildContext context, IconData icon, String label) {
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return;
  _cuveeHudTimer?.cancel();
  _cuveeHudEntry?.remove();
  final entry = OverlayEntry(
    builder: (_) => IgnorePointer(
      child: Material(
        type: MaterialType.transparency,
        child: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.88, end: 1.0),
            duration: const Duration(milliseconds: 220),
            curve: const Cubic(0.22, 1.0, 0.36, 1.0),
            builder: (_, v, child) => Opacity(
              opacity: ((v - 0.88) / 0.12).clamp(0.0, 1.0),
              child: Transform.scale(scale: v, child: child),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                  decoration: BoxDecoration(
                    color: const Color(0xD6182436),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.9),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, color: Colors.white, size: 30),
                      const SizedBox(height: 8),
                      Text(label, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600, decoration: TextDecoration.none)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  _cuveeHudEntry = entry;
  overlay.insert(entry);
  _cuveeHudTimer = Timer(const Duration(milliseconds: 1200), () {
    if (entry.mounted) entry.remove();
    if (identical(_cuveeHudEntry, entry)) _cuveeHudEntry = null;
  });
}

class _FocusableCircle extends StatelessWidget {
  final bool tvMode;
  final bool autofocus;
  final VoidCallback onTap;
  final Widget child;
  const _FocusableCircle({required this.tvMode, this.autofocus = false, required this.onTap, required this.child});

  @override
  Widget build(BuildContext context) => _Focusable(tvMode: tvMode, autofocus: autofocus, onTap: onTap, child: child);
}

/// TV 焦点放大 + 键盘确认（手机端直接透传）
class _Focusable extends StatefulWidget {
  final bool tvMode;
  final bool autofocus;
  final VoidCallback onTap;
  final Widget child;
  const _Focusable({required this.tvMode, this.autofocus = false, required this.onTap, required this.child});

  @override
  State<_Focusable> createState() => _FocusableState();
}

class _FocusableState extends State<_Focusable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.tvMode) return GestureDetector(onTap: widget.onTap, child: widget.child);
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (node, e) {
        if (e is KeyDownEvent &&
            (e.logicalKey == LogicalKeyboardKey.select || e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _focused ? 1.06 : 1.0,
          duration: const Duration(milliseconds: 130),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              boxShadow: _focused ? [BoxShadow(color: VidColors.accent.withValues(alpha: 0.5), blurRadius: 16)] : null,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// 隐藏剧透简介块：设置中开启「隐藏剧透」时默认折叠剧透内容，按 OK / 点击后展开
class _SpoilerOverview extends StatefulWidget {
  final String text;
  final bool tvMode;
  final Color color;
  const _SpoilerOverview({required this.text, required this.tvMode, required this.color});

  @override
  State<_SpoilerOverview> createState() => _SpoilerOverviewState();
}

class _SpoilerOverviewState extends State<_SpoilerOverview> {
  bool _shown = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    if (_shown) {
      return Text(widget.text, style: TextStyle(color: widget.color, fontSize: widget.tvMode ? 14.5 : 13.5, height: 1.75));
    }
    return Focus(
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (node, e) {
        if (e is KeyDownEvent &&
            (e.logicalKey == LogicalKeyboardKey.select || e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.gameButtonA)) {
          setState(() => _shown = true);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: () => setState(() => _shown = true),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: _focused ? const Color(0x33FFFFFF) : const Color(0x1AFFFFFF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _focused ? Colors.white : Colors.transparent),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.visibility_off_outlined, size: 17, color: widget.color),
              const SizedBox(width: 8),
              Text(widget.tvMode ? '剧情简介含剧透，按 OK 查看' : '剧情简介含剧透，点击展开',
                  style: TextStyle(color: widget.color, fontSize: widget.tvMode ? 14 : 13)),
            ],
          ),
        ),
      ),
    );
  }
}
