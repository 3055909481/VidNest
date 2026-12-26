part of 'main.dart';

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
                    value: prefs.theme == 'auto' ? '跟随系统' : (prefs.theme == 'cuvee' ? 'Cuvee 灵动' : (prefs.theme == 'light' ? '浅色' : '深色')),
                  ),
                ),
                InkWell(
                  onTap: () => _pickPosterStyle(context),
                  child: _SettingRow(
                    icon: Icons.view_carousel_outlined,
                    title: '封面图样式',
                    value: prefs.backgroundStyle == 'landscape'
                        ? '横版（16:9）'
                        : (prefs.backgroundStyle == 'portrait' ? '竖版（2:3）' : '跟随主题（Cuvee 横版）'),
                  ),
                ),
                VinSwitchRow(
                  title: '自动记录播放进度',
                  subtitle: '退出播放器与每 5 秒保存一次，下次继续观看',
                  value: true,
                  onChanged: null,
                ),
              ]),

              _groupLabel(context, '数据与存储'),
              VinListCard(children: [
                _SettingRow(
                  icon: Icons.video_library_outlined,
                  title: '媒体库条目',
                  value: '${state.cfg.libraryIndex.length} 部',
                ),
                const _PosterCacheRow(),
                VinSwitchRow(
                  title: '低内存模式',
                  subtitle: '老旧设备推荐：海报内存上限 32 MB、磁盘上限 40 MB、并发 2 路',
                  value: prefs.lowMemoryMode,
                  onChanged: (v) async {
                    await state.updatePreferences((p) => p.lowMemoryMode = v);
                    if (context.mounted) {
                      showVinToast(context, v ? '已开启低内存模式（32MB 内存 / 40MB 磁盘）' : '已关闭低内存模式');
                    }
                  },
                ),
                _SettingRow(
                  icon: Icons.cleaning_services_outlined,
                  title: '清理媒体库索引',
                  subtitle: '清空已导入的影片列表，不影响服务器和网盘配置',
                  onTap: () async {
                    final ok = await _confirm(context, '清理媒体库索引？', '服务器与网盘配置会保留，重新连接即可再次读取。');
                    if (!ok) return;
                    await state.clearCache();
                    if (context.mounted) showVinToast(context, '已清理媒体库索引');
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
        final opts = [('auto', '跟随系统', Icons.brightness_auto_rounded), ('dark', '深色（经典）', Icons.dark_mode_rounded), ('cuvee', 'Cuvee 灵动', Icons.auto_awesome_rounded), ('light', '浅色', Icons.light_mode_rounded)];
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

  Future<void> _pickPosterStyle(BuildContext context) async {
    final current = ['auto', 'landscape', 'portrait'].contains(state.cfg.preferences.backgroundStyle)
        ? state.cfg.preferences.backgroundStyle
        : 'auto';
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final p = VidPalette.of(ctx);
        final opts = [
          ('auto', '跟随主题（Cuvee 横版 / 经典竖版）', Icons.auto_awesome_rounded),
          ('landscape', '横版（16:9）', Icons.crop_16_9_rounded),
          ('portrait', '竖版（2:3）', Icons.crop_portrait_rounded),
        ];
        return _SheetFrame(
          title: '封面图样式',
          child: Column(
            children: [
              for (final o in opts)
                _SheetRow(
                  icon: current == o.$1 ? Icons.check_circle_rounded : o.$3,
                  iconColor: current == o.$1 ? VidColors.accentBright : p.muted,
                  title: o.$2,
                  onTap: () {
                    state.updatePreferences((pref) => pref.backgroundStyle = o.$1);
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

class _PosterCacheRow extends StatefulWidget {
  const _PosterCacheRow();

  @override
  State<_PosterCacheRow> createState() => _PosterCacheRowState();
}

class _PosterCacheRowState extends State<_PosterCacheRow> {
  String _label = '计算中...';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final st = await VinImageCache.stats();
    if (!mounted) return;
    setState(() => _label = '${VinImageCache.formatBytes(st.bytes)} · ${st.count} 张');
  }

  Future<void> _clear() async {
    final p = VidPalette.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('清理海报图片缓存？', style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w700)),
        content: Text('当前占用 $_label，清理后下次浏览会重新缓存，不影响媒体库与服务器配置。',
            style: TextStyle(color: p.muted, fontSize: 13.5, height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('取消', style: TextStyle(color: p.muted))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认清理', style: TextStyle(color: VidColors.danger, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await VinImageCache.clearAll();
    await _load();
    if (mounted) showVinToast(context, '已清理海报图片缓存');
  }

  @override
  Widget build(BuildContext context) {
    return _SettingRow(
      icon: Icons.photo_library_outlined,
      title: '海报图片缓存',
      subtitle: '点击一键清理本地海报缓存，不影响媒体库',
      value: _label,
      onTap: _clear,
    );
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
