part of 'main.dart';

/// VidHub TV 原版退出确认（参考 Android TV 截图）：屏幕居中紧凑圆角卡片，标题+说明居中，
/// 底部左右并排双按钮（左灰「继续使用」默认聚焦，右绿「退出应用」），而非整高左侧空白面板。
class _ExitConfirmDialog extends StatelessWidget {
  const _ExitConfirmDialog();

  Widget _action({
    required String label,
    required VoidCallback onTap,
    required bool primary,
    bool autofocus = false,
  }) {
    return TvFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.04 : 1.0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: primary
                ? (focused ? kTvBrandBright : kTvBrand)
                : (focused ? const Color(0xFF4D525C) : const Color(0xFF363942)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: focused ? Colors.white.withValues(alpha: 0.9) : Colors.transparent,
              width: focused ? 1.6 : 1,
            ),
            boxShadow: focused
                ? [BoxShadow(color: (primary ? kTvBrand : Colors.black).withValues(alpha: 0.32), blurRadius: 16)]
                : null,
          ),
          child: Text(label,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: primary || focused ? FontWeight.w700 : FontWeight.w600)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      alignment: Alignment.center,
      insetPadding: EdgeInsets.zero,
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: FocusScope(
        autofocus: true,
        onKeyEvent: (node, e) {
          if (_isBackKey(e)) {
            Navigator.of(context).pop(0);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.94, end: 1.0),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          builder: (context, s, ch) => Transform.scale(scale: s, child: ch),
          child: Container(
            width: 356,
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
            decoration: BoxDecoration(
              color: const Color(0xFF20242B),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 42, offset: const Offset(0, 18))],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('退出 VidRidge TV？',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700, height: 1.25)),
                const SizedBox(height: 10),
                Text('确定要退出应用并返回电视桌面吗？',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.74), fontSize: 13.5, height: 1.4)),
                const SizedBox(height: 22),
                Row(children: [
                  Expanded(
                    child: _action(
                        label: '继续使用', onTap: () => Navigator.of(context).pop(0), primary: false, autofocus: true),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: _action(label: '退出应用', onTap: () => Navigator.of(context).pop(1), primary: true),
                  ),
                ]),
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

/// 统一左侧同侧弹窗：所有确认框、来源选择、媒体管理多选均在左侧同侧面板中滑出，不弹居中框
class _TvDialog extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<_TvDialogOption> options;
  final void Function(int)? onPick; // 非空时点按不关闭（多选勾选）
  const _TvDialog({required this.title, this.subtitle, required this.options, this.onPick});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      alignment: Alignment.centerLeft,
      insetPadding: EdgeInsets.zero,
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: FocusScope(
        autofocus: true,
        onKeyEvent: (node, e) {
          if (_isBackKey(e)) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: _TvSidePanelShell(
            title: title,
            subtitle: subtitle,
            onBack: () => Navigator.of(context).pop(),
            backgroundColor: const Color(0xFA232528),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
              itemCount: options.length,
              itemBuilder: (context, i) {
                final opt = options[i];
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: TvFocusable(
                    autofocus: i == 0,
                    onTap: () => onPick != null ? onPick!(i) : Navigator.pop(context, i),
                    builder: (context, focused) {
                      final bg = opt.selected
                          ? (focused ? kTvPillFocus : kTvPill)
                          : (focused ? const Color(0xFF585858) : const Color(0xFF3A3A3A));
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 130),
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 1.2),
                        ),
                        child: Row(
                          children: [
                            Icon(opt.icon, color: opt.danger ? VidColors.danger : Colors.white, size: 19),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Text(opt.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: opt.danger ? const Color(0xFFFF7B73) : Colors.white, fontSize: 15, fontWeight: FontWeight.w500)),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
      ),
    );
  }
}

/// 左侧同侧搜索抽屉：顶部输入 + 推荐观看 / 实时匹配结果列表（与设置面板同侧同宽）
class _TvSearchDialog extends StatefulWidget {
  final List<LibraryItem> items;
  final ValueChanged<LibraryItem> onOpen;
  final bool showRecommend;
  final bool showRatingBadge;
  const _TvSearchDialog({
    required this.items,
    required this.onOpen,
    required this.showRecommend,
    required this.showRatingBadge,
  });

  @override
  State<_TvSearchDialog> createState() => _TvSearchDialogState();
}

class _TvSearchDialogState extends State<_TvSearchDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String _query = '';
  late final List<LibraryItem> _recommendCache;

  @override
  void initState() {
    super.initState();
    if (widget.showRecommend) {
      final copy = [...widget.items]..sort((a, b) => (b.rating ?? 0).compareTo(a.rating ?? 0));
      _recommendCache = copy.take(24).toList();
    } else {
      _recommendCache = const [];
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    List<LibraryItem> list;
    String? groupTitle;
    if (q.isNotEmpty) {
      list = widget.items
          .where((it) => it.title.toLowerCase().contains(q) || it.name.toLowerCase().contains(q))
          .take(40)
          .toList();
      groupTitle = '搜索结果（${list.length}）';
    } else if (widget.showRecommend) {
      list = _recommendCache;
      groupTitle = '推荐观看';
    } else {
      list = const [];
    }
    return Dialog(
      alignment: Alignment.centerLeft,
      insetPadding: EdgeInsets.zero,
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: FocusScope(
        autofocus: true,
        onKeyEvent: (node, e) {
          if (_isBackKey(e)) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: _TvSidePanelShell(
            title: '搜索',
            onBack: () => Navigator.of(context).pop(),
            backgroundColor: const Color(0xFA222428),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                  child: TextField(
                    autofocus: true,
                    controller: _ctrl,
                    onChanged: (v) => setState(() => _query = v),
                    onSubmitted: (_) => FocusScope.of(context).nextFocus(),
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(color: Colors.white, fontSize: 14.5),
                    decoration: InputDecoration(
                      hintText: '输入片名关键字…',
                      hintStyle: const TextStyle(color: Color(0x7AFFFFFF), fontSize: 13.5),
                      prefixIcon: const Icon(Icons.search_rounded, color: Color(0xB3FFFFFF), size: 20),
                      filled: true,
                      fillColor: const Color(0x1FFFFFFF),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: kTvBrandBright, width: 1.5)),
                    ),
                  ),
                ),
                if (groupTitle != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: Text(groupTitle, style: const TextStyle(color: Color(0xFFC8CDD4), fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ),
                Expanded(
                  child: q.isEmpty && !widget.showRecommend
                      ? const Center(child: Text('输入关键字即可实时匹配媒体库影片', style: TextStyle(color: VidColors.muted, fontSize: 13.5)))
                      : list.isEmpty
                          ? const Center(child: Text('没有找到匹配的影片', style: TextStyle(color: VidColors.muted, fontSize: 13.5)))
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                              itemCount: list.length,
                              itemBuilder: (context, i) {
                                final it = list[i];
                                final poster = (it.poster ?? '').isNotEmpty ? it.poster! : (it.backdrop ?? '');
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: TvFocusable(
                                    onTap: () => widget.onOpen(it),
                                    builder: (context, focused) => AnimatedContainer(
                                      duration: const Duration(milliseconds: 130),
                                      height: 60,
                                      padding: const EdgeInsets.all(7),
                                      decoration: BoxDecoration(
                                        color: focused ? const Color(0xFF585858) : const Color(0xFF383A3E),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: focused ? Colors.white : Colors.transparent),
                                      ),
                                      child: Row(
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(5),
                                            child: SizedBox(
                                              width: 72, height: 44,
                                              child: poster.isNotEmpty
                                                  ? Image.network(poster, fit: BoxFit.cover, cacheWidth: 160, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF26282C)))
                                                  : const ColoredBox(color: Color(0xFF26282C)),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                                                const SizedBox(height: 3),
                                                Text([
                                                  if (it.year != null) '${it.year}',
                                                  it.kind == 'episode' ? '剧集' : '电影',
                                                  if (it.rating != null && it.rating! > 0) '★ ${it.rating!.toStringAsFixed(1)}',
                                                ].join(' · '), style: const TextStyle(color: Color(0xB0FFFFFF), fontSize: 11.5)),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
      ),
    );
  }
}
