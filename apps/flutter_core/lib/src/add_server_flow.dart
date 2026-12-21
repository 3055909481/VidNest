// 添加 / 编辑影视服务器：两步流程（类型选择 → 精简表单），移动端与 TV 共用
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'catalog.dart';
import 'models.dart';
import 'server_form.dart';
import 'theme.dart';
import 'widgets.dart';

class AddServerPage extends StatefulWidget {
  final VidNestAppState state;
  final MediaServer? existing;
  final ServerKind? initialKind;
  final void Function(ImportOutcome outcome)? onDone;

  const AddServerPage({super.key, required this.state, this.existing, this.initialKind, this.onDone});

  @override
  State<AddServerPage> createState() => _AddServerPageState();
}

class _AddServerPageState extends State<AddServerPage> {
  bool _pick = true;
  ServerKind _kind = ServerKind.emby;
  final Map<String, String> _form = {};
  final Map<String, TextEditingController> _ctl = {};
  bool _busy = false;
  bool _testing = false;
  String? _error;
  String? _ok;
  bool _advanced = false;
  bool _guide = false;

  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _pick = false;
      _kind = existing.kind;
      _form.addAll(serverFormFrom(existing));
      final sp = serverSpecOf(existing.kind);
      _advanced = existing.kind == ServerKind.custom ||
          (existing.path ?? '').isNotEmpty ||
          existing.scheme != sp.defaultScheme ||
          '${existing.port}' != sp.defaultPort ||
          existing.name.trim().isNotEmpty;
    } else if (widget.initialKind != null) {
      _startForm(widget.initialKind!);
    }
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controller(String key) {
    return _ctl.putIfAbsent(key, () {
      final v = _form[key] ?? '';
      return TextEditingController(text: v);
    });
  }

  void _resetControllers() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    _ctl.clear();
  }

  void _startForm(ServerKind kind) {
    final sp = serverSpecOf(kind);
    _resetControllers();
    _form
      ..clear()
      ..addAll(initialServerForm(sp));
    setState(() {
      _kind = kind;
      _pick = false;
      _error = null;
      _ok = null;
      _advanced = kind == ServerKind.custom;
      _guide = false;
    });
  }

  void _setField(String key, String value) {
    _form[key] = value;
    setState(() => _error = null);
  }

  void _onHostChanged(String v) {
    _form['host'] = v;
    final parsed = parseServerAddress(v);
    if (parsed != null) {
      _form['scheme'] = parsed.scheme;
      _form['port'] = parsed.port;
      if (parsed.path.isNotEmpty) _form['path'] = parsed.path;
      _syncController('port');
      _syncController('path');
    }
    setState(() => _error = null);
  }

  void _syncController(String key) {
    final c = _ctl[key];
    if (c != null && c.text != (_form[key] ?? '')) {
      c.text = _form[key] ?? '';
      c.selection = TextSelection.collapsed(offset: c.text.length);
    }
  }

  MediaServer _buildDraft() {
    final spec = serverSpecOf(_kind);
    final draft = serverFormDraft(_kind, _form);
    final id = widget.existing?.id ?? widget.state.newServerId();
    final addedAt = widget.existing?.addedAt ?? DateTime.now().millisecondsSinceEpoch;
    final name = (draft.name.trim().isEmpty) ? '${spec.label} · ${draft.host}' : draft.name.trim();
    return draft.copyWith(id: id, addedAt: addedAt, name: name);
  }

  Future<void> _submit() async {
    final bad = validateServerForm(_kind, _form);
    if (bad != null) {
      setState(() => _error = bad);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _ok = null;
    });
    try {
      final outcome = await widget.state.addServer(_buildDraft());
      if (!mounted) return;
      widget.onDone?.call(outcome);
      Navigator.of(context).maybePop(outcome);
    } catch (e) {
      if (mounted) setState(() => _error = _friendly(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() async {
    final bad = validateServerForm(_kind, _form);
    if (bad != null) {
      setState(() => _error = bad);
      return;
    }
    setState(() {
      _testing = true;
      _error = null;
      _ok = null;
    });
    try {
      final probe = await widget.state.probeServer(_buildDraft());
      if (!mounted) return;
      setState(() {
        _ok = '连接成功：识别到 ${probe.folders} 个媒体库 · ${probe.protocolInfo}'
            '${probe.serverName.isNotEmpty ? '（${probe.serverName}）' : ''}';
      });
    } catch (e) {
      if (mounted) setState(() => _error = '连接失败：${_friendly(e)}');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  String _friendly(Object e) {
    var s = '$e';
    if (s.startsWith('Exception: ')) s = s.substring('Exception: '.length);
    return s;
  }

  Future<void> _deleteExisting() async {
    final ms = widget.existing;
    if (ms == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF171C26),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('删除服务器', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
        content: Text('删除「${serverDisplayName(ms)}」？该服务器导入的影片也会从首页移除。',
            style: const TextStyle(color: Color(0xFFA7B0BF), fontSize: 14, height: 1.55)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消', style: TextStyle(color: Color(0xFF8E97A6)))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删除', style: TextStyle(color: VidColors.danger, fontWeight: FontWeight.w700))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await widget.state.deleteServer(ms.id);
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return AmbientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: _pick ? _buildPick(context) : _buildForm(context),
          ),
        ),
      ),
    );
  }

  // ---------- 第一步：类型选择 ----------
  Widget _buildPick(BuildContext context) {
    final p = VidPalette.of(context);
    return SingleChildScrollView(
      key: const ValueKey('pick'),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _topBar(context, title: '添加影视服务器', onBack: () => Navigator.of(context).maybePop()),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 16),
            child: Text('选择服务器类型，下一步只需填地址和登录信息；保存后自动读取媒体库并汇入首页海报墙。',
                style: TextStyle(color: p.muted, fontSize: 13, height: 1.6)),
          ),
          for (final entry in serverPickGroups.entries) ...[
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8, top: 2),
              child: Text(entry.key, style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: 0.2)),
            ),
            VinListCard(
              margin: const EdgeInsets.only(bottom: 16),
              children: [
                for (final kind in entry.value)
                  Builder(builder: (context) {
                    final sp = serverSpecOf(kind);
                    return VinTypeRow(
                      brandText: sp.brandText,
                      brandColor: sp.brandColor,
                      title: sp.label,
                      subtitle: sp.summary,
                      onTap: () => _startForm(kind),
                    );
                  }),
              ],
            ),
          ],
          Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('返回服务器列表', style: TextStyle(color: Color(0xFF8E97A6), fontSize: 13.5)),
            ),
          ),
        ],
      ),
    );
  }

  // ---------- 第二步：精简表单 ----------
  Widget _buildForm(BuildContext context) {
    final p = VidPalette.of(context);
    final sp = serverSpecOf(_kind);
    final auth = authChoiceOf(sp, _form);
    final preview = connectionPreview(_kind, _form);
    final scheme = _form['scheme'] == 'https' ? 'https' : 'http';
    return Column(
      key: ValueKey('form-$_kind'),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: _topBar(
            context,
            title: '${_editing ? '编辑' : '添加'} ${sp.label}',
            onBack: () => _editing ? Navigator.of(context).maybePop() : setState(() { _pick = true; _error = null; _ok = null; }),
            trailing: GestureDetector(
              onTap: _busy ? null : _submit,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(color: VidColors.accent.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
                child: Text(_editing ? '保存' : '添加',
                    style: const TextStyle(color: VidColors.accentBright, fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 类型简介
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.card,
                    borderRadius: BorderRadius.circular(VidRadius.lg),
                    border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
                  ),
                  child: Row(
                    children: [
                      VinBrandIcon(text: sp.brandText, color: sp.brandColor, size: 46, fontSize: 19),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(sp.label, style: TextStyle(color: p.text, fontSize: 16.5, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 3),
                            Text(sp.summary, style: TextStyle(color: p.muted, fontSize: 12, height: 1.45)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // 地址卡片
                _card(context, children: [
                  VinField(
                    label: '服务器地址',
                    controller: _controller('host'),
                    placeholder: '粘贴 http(s):// 地址，或填 IP / 域名',
                    keyboardType: TextInputType.url,
                    autofocus: !_editing,
                    onChanged: _onHostChanged,
                    helper: preview.isEmpty ? '支持直接粘贴完整地址，自动识别协议、端口与路径' : '将连接 $preview',
                  ),
                ]),
                const SizedBox(height: 14),

                // 登录卡片
                _card(context, children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 10),
                    child: Text('登录', style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ),
                  if (sp.authMode == ServerAuthMode.either) ...[
                    VinSegmented<String>(
                      options: const [
                        VinSegmentedOption('password', '账号密码'),
                        VinSegmentedOption('token', 'API 密钥'),
                      ],
                      value: auth,
                      onChanged: (v) => _setField('auth', v),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (auth == 'token') ...[
                    VinField(
                      label: _kind == ServerKind.plex ? 'X-Plex-Token' : 'API 密钥',
                      controller: _controller('token'),
                      placeholder: _kind == ServerKind.plex ? '粘贴 Plex 账号的 X-Plex-Token' : '粘贴后台生成的 API 密钥（免账号密码）',
                      obscure: true,
                      onChanged: (v) => _setField('token', v),
                      helper: _kind == ServerKind.plex
                          ? '登录 plex.tv/web 打开任意影片「查看 XML」，URL 里的 X-Plex-Token= 即为令牌。'
                          : 'Emby / Jellyfin 后台 → 高级 → API 密钥，生成后直接粘贴；比账号密码更稳定。',
                    ),
                  ] else ...[
                    VinField(
                      label: '用户名',
                      controller: _controller('username'),
                      placeholder: '${sp.label} 用户名',
                      onChanged: (v) => _setField('username', v),
                    ),
                    const SizedBox(height: 12),
                    VinField(
                      label: '密码',
                      controller: _controller('password'),
                      placeholder: '选填 / 用户密码',
                      obscure: true,
                      onChanged: (v) => _setField('password', v),
                    ),
                  ],
                ]),
                const SizedBox(height: 14),

                // 配置帮助
                VinExpandable(
                  title: '怎么获取地址与登录凭据？',
                  expanded: _guide,
                  onToggle: () => setState(() => _guide = !_guide),
                  child: Text(sp.help, style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.7)),
                ),
                const SizedBox(height: 10),

                // 高级设置
                VinExpandable(
                  title: '高级设置',
                  subtitle: '端口 · 协议 · 反代路径 · 名称 · 同步',
                  expanded: _advanced,
                  onToggle: () => setState(() => _advanced = !_advanced),
                  child: Column(
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: VinField(
                              label: '端口',
                              controller: _controller('port'),
                              placeholder: sp.defaultPort,
                              keyboardType: TextInputType.number,
                              onChanged: (v) => _setField('port', v),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(left: 4, bottom: 7),
                                  child: Text('协议', style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w500)),
                                ),
                                VinSegmented<String>(
                                  options: const [VinSegmentedOption('http', 'HTTP'), VinSegmentedOption('https', 'HTTPS')],
                                  value: scheme,
                                  onChanged: (v) => _setField('scheme', v),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      VinField(
                        label: '反代路径（选填）',
                        controller: _controller('path'),
                        placeholder: '/emby（直连留空）',
                        onChanged: (v) => _setField('path', v),
                      ),
                      const SizedBox(height: 12),
                      VinField(
                        label: '名称（选填）',
                        controller: _controller('name'),
                        placeholder: '例如 客厅 Emby（留空自动命名）',
                        onChanged: (v) => _setField('name', v),
                      ),
                      if (_kind == ServerKind.custom) ...[
                        const SizedBox(height: 12),
                        VinField(
                          label: '适配器配置（JSON）',
                          controller: _controller('adapter'),
                          placeholder: '声明式 HTTP 映射：login / libraries / items / stream / image',
                          onChanged: (v) => _setField('adapter', v),
                          helper: '变量：{{username}} {{password}} {{token}} {{libraryId}} {{itemId}} {{base}}，加 |url 做 URL 编码。',
                        ),
                      ],
                      const SizedBox(height: 6),
                      Divider(height: 20, thickness: 0.7, color: p.stroke),
                      VinSwitchRow(
                        title: '允许云端同步',
                        subtitle: '开启后登录同账号的设备会自动带上这台服务器',
                        value: _form['sync'] != 'false',
                        onChanged: (v) => _setField('sync', v ? 'true' : 'false'),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 12),
                if (_error != null) _message(context, _error!, error: true),
                if (_ok != null) _message(context, _ok!, error: false),
                if (_busy) ...[
                  const SizedBox(height: 12),
                  _busyBanner(context),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: VinPrimaryButton(
                        label: _editing ? '保存并刷新' : '保存并读取媒体库',
                        icon: Icons.play_arrow_rounded,
                        busy: _busy,
                        onTap: _busy || _testing ? null : _submit,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: VinGhostButton(
                        label: _testing ? '测试中…' : '测试连接',
                        onTap: _busy || _testing ? null : _test,
                      ),
                    ),
                  ],
                ),
                if (_editing) ...[
                  const SizedBox(height: 14),
                  Center(
                    child: TextButton.icon(
                      onPressed: _busy ? null : _deleteExisting,
                      icon: const Icon(Icons.delete_outline_rounded, color: VidColors.danger, size: 18),
                      label: const Text('删除这台服务器', style: TextStyle(color: VidColors.danger, fontSize: 13.5)),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text('媒体连接由手机直接访问服务器，不经过 VidNest 中转（跨设备同步仅保存配置）。',
                      style: TextStyle(color: p.muted.withValues(alpha: 0.75), fontSize: 11.5, height: 1.6)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _topBar(BuildContext context, {required String title, required VoidCallback onBack, Widget? trailing}) {
    final p = VidPalette.of(context);
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onBack,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Icon(Icons.chevron_left_rounded, color: p.text, size: 30),
            ),
          ),
          Expanded(
            child: Text(title, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.text, fontSize: 17.5, fontWeight: FontWeight.w700)),
          ),
          SizedBox(width: 72, child: Align(alignment: Alignment.centerRight, child: trailing)),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, {required List<Widget> children, EdgeInsetsGeometry? padding}) {
    final p = VidPalette.of(context);
    return Container(
      width: double.infinity,
      padding: padding ?? const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(VidRadius.lg),
        border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  Widget _message(BuildContext context, String text, {required bool error}) {
    final color = error ? VidColors.danger : VidColors.accentBright;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 13, height: 1.5)),
    );
  }

  Widget _busyBanner(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) {
        final step = widget.state.importStep ?? '正在读取媒体库…';
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: VidColors.accent.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(strokeWidth: 2, color: VidColors.accentBright),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(step, style: const TextStyle(color: VidColors.accentBright, fontSize: 13))),
            ],
          ),
        );
      },
    );
  }
}
