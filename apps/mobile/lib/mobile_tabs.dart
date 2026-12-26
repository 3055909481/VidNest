part of 'main.dart';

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
                    crossAxisCount: widget.state.cfg.preferences.isLandscapePoster ? (cols >= 4 ? 3 : 2) : cols,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: 12,
                    childAspectRatio: widget.state.cfg.preferences.isLandscapePoster ? 1.18 : 0.56,
                  ),
                  itemCount: results.length,
                  itemBuilder: (context, i) {
                    final it = results[i];
                    return PosterCard(
                      item: it,
                      heroTag: 'poster-${it.id}-grid',
                      landscape: widget.state.cfg.preferences.isLandscapePoster,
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

