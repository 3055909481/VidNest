part of 'main.dart';

// ============================== 设置 ==============================

double _tvPanelWidth(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  return (w * 0.42).clamp(340.0, 430.0).toDouble();
}

// Android TV 物理返回键（goBack）由系统 popRoute / PopScope 统一分发；仅拦截桌面键盘 Escape，防止设置子页与弹窗连退两层
bool _isBackKey(KeyEvent e) => e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape;

/// VidHub 式左侧同侧面板外壳：贴屏幕左缘全高、深灰 #262626 底、居中标题、左滑入场动画
class _TvSidePanelShell extends StatelessWidget {
  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final Widget child;
  final Color backgroundColor;
  const _TvSidePanelShell({
    required this.title,
    required this.child,
    this.subtitle,
    this.onBack,
    this.backgroundColor = const Color(0xFF262626),
  });

  @override
  Widget build(BuildContext context) {
    final panelBg = _tvCuveeTheme ? VidColors.cuveeCard : backgroundColor;
    final panel = Container(
      width: _tvPanelWidth(context),
      height: MediaQuery.sizeOf(context).height,
      decoration: BoxDecoration(
        color: panelBg,
        border: _tvCuveeTheme ? Border(right: BorderSide(color: VidColors.cuveeAccent.withValues(alpha: 0.24), width: 1)) : null,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 44, offset: const Offset(18, 0))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: double.infinity,
                  height: 34,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700, height: 1.2)),
                      if (onBack != null)
                        Positioned(
                          left: 0,
                          child: TvFocusable(
                            onTap: onBack,
                            builder: (context, focused) => Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: focused ? const Color(0x4AFFFFFF) : const Color(0x1AFFFFFF),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: focused ? Colors.white : Colors.transparent),
                              ),
                              child: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 22),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 11.5)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(child: child),
        ],
      ),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: -1, end: 0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, v, ch) => FractionalTranslation(translation: Offset(v, 0), child: ch),
      child: panel,
    );
  }
}

/// TV 同侧设置面板：叠在当前媒体库/来源页上方左侧滑出，分组列表 + 行内展开选项 + 二级页（对齐 VidHub 设置）
class _TvSettingsPanel extends StatefulWidget {
  final VidNestAppState state;
  final VoidCallback onClose;
  final void Function(String) onToast;
  final VoidCallback onMediaManage;
  final VoidCallback onRefresh;
  final Future<void> Function() onSwitchSource;
  const _TvSettingsPanel({
    super.key,
    required this.state,
    required this.onClose,
    required this.onToast,
    required this.onMediaManage,
    required this.onRefresh,
    required this.onSwitchSource,
  });

  @override
  State<_TvSettingsPanel> createState() => _TvSettingsPanelState();
}

class _TvSettingsPanelState extends State<_TvSettingsPanel> {
  String _page = 'root'; // root | account | about
  String? _expanded;
  String _posterCacheLabel = '计算中...';
  final FocusScopeNode _panelScope = FocusScopeNode(debugLabel: 'TvSettingsScope');

  VidNestAppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _restorePanelFocus();
    unawaited(_refreshPosterCacheStats());
  }

  Future<void> _refreshPosterCacheStats() async {
    final st = await VinImageCache.stats();
    if (!mounted) return;
    setState(() {
      _posterCacheLabel = '${VinImageCache.formatBytes(st.bytes)} · ${st.count} 张';
    });
  }

  @override
  void dispose() {
    _panelScope.dispose();
    super.dispose();
  }

  bool _usableNode(FocusNode? node) {
    if (node == null || node is FocusScopeNode || !node.canRequestFocus || node.skipTraversal) return false;
    final ctx = node.context;
    if (ctx == null || !ctx.mounted) return false;
    final ro = ctx.findRenderObject();
    return ro is RenderBox && ro.attached && ro.hasSize && !ro.size.isEmpty;
  }

  FocusNode? _firstLeaf(FocusNode node) {
    for (final c in node.children) {
      final deep = _firstLeaf(c);
      if (deep != null) return deep;
      if (_usableNode(c)) return c;
    }
    return _usableNode(node) ? node : null;
  }

  /// 设置面板打开或内部页/展开项切换导致原焦点节点被卸载后，把焦点收回面板内首个可用设置行
  void _restorePanelFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pf = FocusManager.instance.primaryFocus;
      if (pf != null && pf != _panelScope && pf.ancestors.contains(_panelScope) && _usableNode(pf)) return;
      (_firstLeaf(_panelScope) ?? _panelScope).requestFocus();
    });
  }

  String get _title => switch (_page) {
        'account' => '账号与同步',
        'about' => '关于',
        _ => '设置',
      };

  /// 系统物理返回键入口（与面板键盘返回键共用同一分层逻辑）
  void handleSystemBack() => _back();

  void _back() {
    if (_expanded != null) {
      setState(() => _expanded = null);
      _restorePanelFocus();
    } else if (_page != 'root') {
      setState(() {
        _page = 'root';
        _expanded = null;
      });
      _restorePanelFocus();
    } else {
      widget.onClose();
    }
  }

  Future<void> _apply(ValueChanged<Preferences> mutate) async {
    await state.updatePreferences((p) => mutate(p));
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 9),
        child: Text(title, style: const TextStyle(color: Color(0xFFC8CDD4), fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 0.3)),
      );

  Widget _switchItem(String title, bool current, void Function(Preferences p, bool next) setter, {String? subtitle, String? toastLabel}) {
    return _settingRow(
      title: title,
      subtitle: subtitle,
      value: current ? '已开启' : '已关闭',
      onTap: () async {
        final next = !current;
        await _apply((p) => setter(p, next));
        if (toastLabel != null) widget.onToast(next ? '$toastLabel：已开启' : '$toastLabel：已关闭');
      },
    );
  }

  Widget _optionItem(
    String id,
    String title,
    String currentLabel,
    List<List<String>> opts,
    void Function(String value) onPick, {
    String? subtitle,
    String? currentValue,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _settingRow(
          title: title,
          subtitle: subtitle,
          value: currentLabel,
          arrow: true,
          onTap: () => setState(() => _expanded = _expanded == id ? null : id),
        ),
        if (_expanded == id)
          Container(
            margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(color: const Color(0xFF2E2E2E), borderRadius: BorderRadius.circular(9)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final o in opts)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: TvFocusable(
                      ensureVisibleOnFocus: true,
                      onTap: () {
                        onPick(o[1]);
                        setState(() => _expanded = null);
                        _restorePanelFocus();
                      },
                      builder: (context, focused) {
                        final selected = currentValue != null ? o[1] == currentValue : o[0] == currentLabel;
                        return Container(
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: selected ? kTvPill : (focused ? const Color(0xFF5A5A5A) : Colors.transparent),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: focused ? Colors.white : Colors.transparent),
                          ),
                          alignment: Alignment.centerLeft,
                          child: Text(o[0],
                              style: TextStyle(
                                  color: Colors.white, fontSize: 14, fontWeight: selected || focused ? FontWeight.w600 : FontWeight.w400)),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _settingRow({
    required String title,
    String? subtitle,
    String? value,
    bool arrow = false,
    bool autofocus = false,
    VoidCallback? onTap,
  }) {
    final rowContent = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w500, height: 1.25)),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(subtitle, style: const TextStyle(color: Color(0xFFADADAD), fontSize: 11, height: 1.35)),
              ],
            ],
          ),
        ),
        if (value != null) ...[
          const SizedBox(width: 10),
          Flexible(
            child: Text(value, textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xD9FFFFFF), fontSize: 13.5, fontWeight: FontWeight.w500)),
          ),
        ],
        if (arrow) ...[
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right_rounded, size: 18, color: Color(0x99FFFFFF)),
        ],
      ],
    );
    if (onTap == null) {
      return Opacity(opacity: 0.45, child: _greyBox(child: rowContent, focused: false, tight: subtitle != null));
    }
    return TvFocusable(
      onTap: onTap,
      autofocus: autofocus,
      ensureVisibleOnFocus: true,
      builder: (context, focused) => _greyBox(child: rowContent, focused: focused, tight: subtitle != null),
    );
  }

  Widget _greyBox({required Widget child, required bool focused, required bool tight}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: tight ? 11 : 10),
        decoration: BoxDecoration(
          color: focused ? const Color(0xFF4B525A) : const Color(0xFF32353A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: focused ? kTvBrandBright : Colors.transparent, width: focused ? 1.6 : 1),
          boxShadow: focused ? [BoxShadow(color: kTvBrand.withValues(alpha: 0.18), blurRadius: 14)] : null,
        ),
        child: child,
      ),
    );
  }

  Future<void> _accountActions() async {
    if (!state.loggedIn) {
      await Navigator.of(context).push(_fade(LoginPage(state: state)));
      if (mounted) setState(() {});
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
      widget.onToast(ok ? '已上传本机配置' : '上传失败，请检查服务端');
    } else if (choice == 1) {
      await state.logout();
      widget.onToast('已退出登录，本地配置保留');
    }
    if (mounted) setState(() {});
  }

  Widget _buildAccountPage() {
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _section('账号'),
        _settingRow(
          title: state.loggedIn ? state.user!.username : '登录以跨设备同步',
          subtitle: state.loggedIn ? '已登录 · 点击管理云端同步与退出' : '登录后同步服务器 / 文件源 / 播放进度',
          arrow: true,
          autofocus: true,
          onTap: _accountActions,
        ),
        _settingRow(
          title: '获取云端配置',
          subtitle: '拉取同账号其他设备保存的配置',
          value: state.syncing ? '同步中…' : null,
          arrow: true,
          onTap: () async {
            if (!state.loggedIn) {
              widget.onToast('请先登录账号');
              return;
            }
            final ok = await state.pullCloud();
            widget.onToast(ok ? '已同步云端配置' : '同步失败，请检查服务端地址');
          },
        ),
        if (state.loggedIn)
          _settingRow(
            title: '上传本机配置',
            subtitle: '将当前服务器与偏好上传到云端',
            arrow: true,
            onTap: () async {
              final ok = await state.pushCloud(syncKeys);
              widget.onToast(ok ? '已上传本机配置' : '上传失败，请检查服务端');
            },
          ),
        _section('来源与媒体'),
        _settingRow(title: '切换来源', subtitle: '按文件源或影视服务器筛选媒体库', arrow: true, onTap: () => widget.onSwitchSource()),
        _settingRow(title: '媒体管理', subtitle: '勾选首页显示的分类行', arrow: true, onTap: widget.onMediaManage),
      ],
    );
  }

  Widget _buildAboutPage() {
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 24),
      children: [
        Center(child: Image.asset('assets/brand_play.png', height: 56, errorBuilder: (_, __, ___) => const SizedBox(height: 56))),
        const SizedBox(height: 10),
        const Center(child: Text('VidRidge TV', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800))),
        const SizedBox(height: 4),
        Center(
          child: Text(tvAppVersion == 'dev' ? '开发版 · libmpv 大屏播放内核' : 'v$tvAppVersion · libmpv 大屏播放内核',
              style: const TextStyle(color: VidColors.muted, fontSize: 12)),
        ),
        const SizedBox(height: 12),
        _section('版本与更新'),
        _settingRow(
          title: '检查更新',
          subtitle: '发现新版本会弹出确认，确认后下载并调起安装器',
          arrow: true,
          autofocus: true,
          onTap: () async {
            final found = await state.updater.check(manual: true);
            // 发现新版本时不自动下载：由全局更新确认弹窗接管焦点，用户确认后才下载安装
            if (!found) {
              widget.onToast(state.updater.message.isEmpty ? '已是最新版本' : state.updater.message);
            }
          },
        ),
        _settingRow(title: '当前版本', value: tvAppVersion),
        _settingRow(title: '在线媒体库影片', value: '${state.cfg.libraryIndex.length} 部'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = state.cfg.preferences;
    Widget body;
    if (_page == 'account') {
      body = _buildAccountPage();
    } else if (_page == 'about') {
      body = _buildAboutPage();
    } else {
      body = ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _section('账号'),
          _settingRow(
            title: state.loggedIn ? '账号与云端同步' : '登录以跨设备同步',
            subtitle: state.loggedIn ? '管理云端上传 / 拉取与退出登录' : '登录后同步服务器 / 文件源 / 播放进度',
            value: state.loggedIn ? state.user!.username : null,
            arrow: true,
            autofocus: true,
            onTap: () {
              setState(() => _page = 'account');
              _restorePanelFocus();
            },
          ),
          _section('播放器'),
          _optionItem('seekSec', '快进 / 快退间隔', '${prefs.seekSeconds}秒', [
            ['5秒', '5'],
            ['10秒', '10'],
            ['15秒', '15'],
            ['30秒', '30'],
            ['60秒', '60'],
          ], (v) => _apply((p) => p.seekSeconds = int.parse(v)), currentValue: '${prefs.seekSeconds}'),
          _optionItem('resumeMode', '继续播放', prefs.resumeMode == 'start' ? '从头开始' : '继续播放', [
            ['继续播放（上次进度）', 'resume'],
            ['从头开始播放', 'start'],
          ], (v) => _apply((p) => p.resumeMode = v), currentValue: prefs.resumeMode),
          _optionItem('rate', '默认倍速', prefs.rate == prefs.rate.roundToDouble() ? '${prefs.rate.toStringAsFixed(1)}x' : '${prefs.rate}x', [
            ['0.75x', '0.75'],
            ['1.0x', '1.0'],
            ['1.25x', '1.25'],
            ['1.5x', '1.5'],
            ['2.0x', '2.0'],
          ], (v) => _apply((p) => p.rate = double.parse(v)), currentValue: prefs.rate.toString()),
          _switchItem('始终记住播放速度', prefs.rememberRate, (p, v) => p.rememberRate = v, subtitle: '关闭后每次播放固定使用 1.0 倍速'),
          _switchItem('播放超过 95% 后自动标记为已观看', prefs.autoMarkPlayed, (p, v) => p.autoMarkPlayed = v),
          _section('通用'),
          _optionItem('theme', '主题风格', prefs.theme == 'cuvee' ? 'Cuvee 灵动' : '经典深色', [
            ['经典深色（默认）', 'dark'],
            ['Cuvee 灵动（冰蓝光环与弹性动效）', 'cuvee'],
          ], (v) => _apply((p) => p.theme = v), currentValue: prefs.theme == 'cuvee' ? 'cuvee' : 'dark'),
          _optionItem('backgroundStyle', '封面图样式', switch (prefs.backgroundStyle) {
            'landscape' => '横版（16:9）',
            'portrait' => '竖版（2:3）',
            _ => '跟随主题（Cuvee 横版）',
          }, [
            ['跟随主题（Cuvee 横版 / 经典竖版）', 'auto'],
            ['横版（16:9）', 'landscape'],
            ['竖版（2:3）', 'portrait'],
          ], (v) => _apply((p) => p.backgroundStyle = v), currentValue: ['auto', 'landscape', 'portrait'].contains(prefs.backgroundStyle) ? prefs.backgroundStyle : 'auto'),
          _switchItem('隐藏剧透', prefs.hideSpoiler, (p, v) => p.hideSpoiler = v, subtitle: '开启后详情页简介需按 OK 手动展开'),
          _switchItem('显示评分角标', prefs.showRatingBadge, (p, v) => p.showRatingBadge = v),
          _switchItem('搜索页显示推荐观看', prefs.searchShowRecommend, (p, v) => p.searchShowRecommend = v),
          _switchItem('显示轮播图', prefs.showHeroCarousel, (p, v) => p.showHeroCarousel = v),
          _switchItem('显示分类海报行', prefs.showCategoryRows, (p, v) => p.showCategoryRows = v),
          _optionItem('sortOrder', '媒体排序方式', switch (prefs.sortOrder) {
            'year' => '↓ 发行年份',
            'rating' => '↓ 评分',
            'title' => '名称',
            _ => '↓ 添加日期',
          }, [
            ['↓ 添加日期', 'added'],
            ['↓ 发行年份', 'year'],
            ['↓ 评分', 'rating'],
            ['名称排序', 'title'],
          ], (v) => _apply((p) => p.sortOrder = v), currentValue: prefs.sortOrder),
          _switchItem('左右镜像布局', prefs.mirrorLayout, (p, v) => p.mirrorLayout = v, subtitle: '开启后导航靠右、Logo 在左'),
          _section('播放器界面'),
          _optionItem('remainTime', '进度条右侧时间', prefs.showRemainingTime ? '剩余时间' : '视频总时长', [
            ['视频总时长', '0'],
            ['剩余时间', '1'],
          ], (v) => _apply((p) => p.showRemainingTime = v == '1'), currentValue: prefs.showRemainingTime ? '1' : '0'),
          _optionItem('hideSec', '自动隐藏播放控制面板', '${prefs.controlsHideSec}秒', [
            ['3秒', '3'],
            ['5秒', '5'],
            ['8秒', '8'],
            ['10秒', '10'],
          ], (v) => _apply((p) => p.controlsHideSec = int.parse(v)), currentValue: '${prefs.controlsHideSec}'),
          _section('数据与存储'),
          _settingRow(title: '媒体库条目', value: '${state.cfg.libraryIndex.length} 部', subtitle: '服务器 ${state.cfg.mediaServers.length} 台 · 文件源 ${state.cfg.fileSources.length} 个'),
          _settingRow(
            title: '海报图片缓存',
            subtitle: '点击一键清理本地海报缓存，不影响媒体库与服务器配置',
            value: _posterCacheLabel,
            arrow: true,
            onTap: () async {
              final choice = await showDialog<int>(
                context: context,
                builder: (_) => _TvDialog(
                  title: '清理海报图片缓存？',
                  subtitle: '当前占用 $_posterCacheLabel，清理后下次浏览会重新缓存',
                  options: const [
                    _TvDialogOption(icon: Icons.cleaning_services_outlined, label: '确认清理', danger: true),
                    _TvDialogOption(icon: Icons.close_rounded, label: '取消'),
                  ],
                ),
              );
              if (choice == 0) {
                await VinImageCache.clearAll();
                await _refreshPosterCacheStats();
                widget.onToast('已清理海报图片缓存');
              }
            },
          ),
          _settingRow(
            title: '低内存模式（老旧盒子推荐）',
            subtitle: '开启后海报内存上限降至 32 MB、磁盘上限 40 MB、并发 2 路',
            value: prefs.lowMemoryMode ? '已开启' : '已关闭',
            onTap: () async {
              final next = !prefs.lowMemoryMode;
              await _apply((p) => p.lowMemoryMode = next);
              widget.onToast(next ? '低内存模式：已开启（32MB 内存 / 40MB 磁盘）' : '低内存模式：已关闭（标准模式）');
              Future<void>.delayed(const Duration(milliseconds: 500), () { if (mounted) unawaited(_refreshPosterCacheStats()); });
            },
          ),
          _settingRow(title: '刷新全部影视库', subtitle: '重新扫描服务器与网盘文件源', arrow: true, onTap: widget.onRefresh),
          _settingRow(
            title: '清理媒体库索引',
            subtitle: '保留服务器配置，清空已导入的媒体库列表',
            arrow: true,
            onTap: () async {
              final choice = await showDialog<int>(
                context: context,
                builder: (_) => const _TvDialog(
                  title: '清理媒体库索引？',
                  subtitle: '服务器与网盘配置会保留，重新刷新即可再次读取',
                  options: [
                    _TvDialogOption(icon: Icons.cleaning_services_outlined, label: '确认清理', danger: true),
                    _TvDialogOption(icon: Icons.close_rounded, label: '取消'),
                  ],
                ),
              );
              if (choice == 0) {
                await state.clearCache();
                widget.onToast('已清理媒体库索引');
              }
            },
          ),
          _section('关于'),
          _settingRow(title: '关于 VidRidge TV', subtitle: '版本信息、检查更新与设备信息', arrow: true, onTap: () {
            setState(() => _page = 'about');
            _restorePanelFocus();
          }),
        ],
      );
    }
    // 根节点必须是 FocusScope（而非抢焦点的普通 Focus），让焦点直接落在首行设置项并支持方向键上下移动
    return FocusScope(
      node: _panelScope,
      autofocus: true,
      onKeyEvent: (node, e) {
        if (_isBackKey(e)) {
          _back();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(
          requestFocusCallback: _makeSmoothFocusRequest(topInset: () => 72.0, bottomInset: 28),
        ),
        child: _TvSidePanelShell(
          title: _title,
          onBack: _page == 'root' ? null : _back,
          child: body,
        ),
      ),
    );
  }
}
