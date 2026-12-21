// 添加存储 / 网盘：两步流程（类型选择 → 配置表单），与影视服务器流程同一套视觉
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'catalog.dart';
import 'models.dart';
import 'storage_form.dart';
import 'theme.dart';
import 'widgets.dart';

class AddStoragePage extends StatefulWidget {
  final VidNestAppState state;
  final void Function(FileSource source, int scanned, bool scannedOk)? onDone;
  const AddStoragePage({super.key, required this.state, this.onDone});

  @override
  State<AddStoragePage> createState() => _AddStoragePageState();
}

class _PickItem {
  final String group;
  final String brandText;
  final int brandColor;
  final String title;
  final String subtitle;
  final SourceKind kind;
  final String? provider;
  const _PickItem(this.group, this.brandText, this.brandColor, this.title, this.subtitle, this.kind, {this.provider});
}

class _AddStoragePageState extends State<AddStoragePage> {
  bool _pick = true;
  KindSpec _spec = kindSpecOf(SourceKind.webdav);
  final Map<String, String> _values = {};
  final Map<String, TextEditingController> _ctl = {};
  bool _busy = false;
  bool _testing = false;
  bool _guide = false;
  String? _error;
  String? _ok;

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  List<_PickItem> get _pickItems {
    final items = <_PickItem>[];
    final local = kindSpecOf(SourceKind.local);
    items.add(_PickItem('本地存储', folderBrand.text, folderBrand.color, '本地目录', local.summary, SourceKind.local));
    final smb = kindSpecOf(SourceKind.smb);
    final webdav = kindSpecOf(SourceKind.webdav);
    items.add(_PickItem('网络存储', folderBrand.text, folderBrand.color, 'SMB / NAS', smb.summary, SourceKind.smb));
    items.add(_PickItem('网络存储', folderBrand.text, folderBrand.color, 'WebDAV / AList', webdav.summary, SourceKind.webdav));
    final alist = kindSpecOf(SourceKind.alist);
    items.add(_PickItem('云盘存储', cloudBrands['alist']!.text, cloudBrands['alist']!.color, 'AList / OpenList 网盘', alist.summary, SourceKind.alist));
    for (final p in cloudProviders) {
      final b = cloudBrands[p.value] ?? cloudBrands['other']!;
      items.add(_PickItem('云盘存储', b.text, b.color, p.label, '添加网盘 · 扫码 / 授权即可', SourceKind.cloud, provider: p.value));
    }
    return items;
  }

  void _choose(KindSpec spec, {String? provider}) {
    for (final c in _ctl.values) {
      c.dispose();
    }
    _ctl.clear();
    _values
      ..clear()
      ..addAll(storageDefaults(spec))
      ..['sync'] = 'true';
    if (provider != null) {
      _values['provider'] = provider;
      final label = cloudProviders.firstWhere((p) => p.value == provider, orElse: () => const FieldOption('', '网盘')).label;
      _values['name'] = '我的$label';
    }
    setState(() {
      _spec = spec;
      _pick = false;
      _guide = false;
      _error = null;
      _ok = null;
    });
  }

  TextEditingController _controller(FieldSpec f) {
    final key = _ctlKey(f);
    return _ctl.putIfAbsent(key, () => TextEditingController(text: _values[f.key] ?? f.defaultValue ?? ''));
  }

  String _ctlKey(FieldSpec f) {
    final cond = f.when.map((c) => '${c.key}:${c.equals}').join('|');
    return '${f.key}#$cond';
  }

  void _set(String key, String value) {
    _values[key] = value;
    setState(() => _error = null);
  }

  FileSource _buildDraft(String id) {
    final name = (_values['name'] ?? '').trim();
    return buildFileSource(_spec, {..._values, 'name': name}, id: id);
  }

  String _friendly(Object e) {
    var s = '$e';
    if (s.startsWith('Exception: ')) s = s.substring('Exception: '.length);
    return s;
  }

  Future<void> _test() async {
    final bad = validateStorageForm(_spec, _values);
    if (bad != null) {
      setState(() => _error = bad);
      return;
    }
    if (_spec.kind != SourceKind.webdav && _spec.kind != SourceKind.alist) {
      setState(() {
        _error = null;
        _ok = '配置格式正确（该类型在手机端只保存配置，不直接扫描/播放）';
      });
      return;
    }
    setState(() {
      _testing = true;
      _error = null;
      _ok = null;
    });
    try {
      final items = await widget.state.scanSourcePreview(_buildDraft(widget.state.newSourceId()));
      if (!mounted) return;
      setState(() => _ok = '连接成功：发现 ${items.length} 个视频文件，可直接在首页看到海报');
    } catch (e) {
      if (mounted) setState(() => _error = '连接失败：${_friendly(e)}');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _submit() async {
    final bad = validateStorageForm(_spec, _values);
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
      final draft = _buildDraft(widget.state.newSourceId());
      final res = await widget.state.addSource(draft);
      if (!mounted) return;
      widget.onDone?.call(res.source, res.scanned, res.scannedOk);
      Navigator.of(context).maybePop(res);
    } catch (e) {
      if (mounted) setState(() => _error = _friendly(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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

  Widget _buildPick(BuildContext context) {
    final p = VidPalette.of(context);
    final items = _pickItems;
    final groups = <String, List<_PickItem>>{};
    for (final it in items) {
      groups.putIfAbsent(it.group, () => []).add(it);
    }
    return SingleChildScrollView(
      key: const ValueKey('storage-pick'),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _topBar(context, title: '添加存储', onBack: () => Navigator.of(context).maybePop()),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 14),
            child: Text('选择存储类型。WebDAV / AList 可直接在手机端扫描并播放；网盘类型推荐先挂载到 AList / OpenList。',
                style: TextStyle(color: p.muted, fontSize: 13, height: 1.6)),
          ),
          for (final g in groups.entries) ...[
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8, top: 2),
              child: Text(g.key, style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: 0.2)),
            ),
            VinListCard(
              margin: const EdgeInsets.only(bottom: 16),
              children: [
                for (final it in g.value)
                  VinTypeRow(
                    brandText: it.brandText,
                    brandColor: it.brandColor,
                    title: it.title,
                    subtitle: it.subtitle,
                    onTap: () => _choose(kindSpecOf(it.kind), provider: it.provider),
                  ),
              ],
            ),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text('影视服务器（Emby / Jellyfin / Plex）请在「服务器」页添加。',
                style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.6)),
          ),
        ],
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final p = VidPalette.of(context);
    final spec = _spec;
    final effective = {...storageDefaults(spec), ..._values};
    final shown = visibleFields(spec.fields, effective);
    final brand = spec.kind == SourceKind.cloud
        ? (cloudBrands[_values['provider']] ?? cloudBrands['other']!)
        : (spec.kind == SourceKind.alist
            ? cloudBrands['alist']!
            : (spec.kind == SourceKind.local ? folderBrand : BrandInfo(spec.kind == SourceKind.smb ? 'S' : 'W', spec.kind == SourceKind.smb ? 0xFF2563EB : 0xFF0E9CA5)));
    final titleBase = switch (spec.kind) {
      SourceKind.local => '本地目录',
      SourceKind.smb => 'SMB / NAS',
      SourceKind.webdav => 'WebDAV / AList',
      SourceKind.alist => 'AList 网盘',
      SourceKind.cloud => '添加网盘',
    };
    final canScan = spec.kind == SourceKind.webdav || spec.kind == SourceKind.alist;

    return Column(
      key: ValueKey('storage-form-${spec.kind.name}'),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: _topBar(
            context,
            title: '添加 $titleBase',
            onBack: () => setState(() { _pick = true; _error = null; _ok = null; }),
            trailing: GestureDetector(
              onTap: _busy ? null : _submit,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(color: VidColors.accent.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
                child: const Text('添加', style: TextStyle(color: VidColors.accentBright, fontSize: 14, fontWeight: FontWeight.w700)),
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
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.card,
                    borderRadius: BorderRadius.circular(VidRadius.lg),
                    border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
                  ),
                  child: Row(
                    children: [
                      VinBrandIcon(text: brand.text, color: brand.color, size: 46, fontSize: 19),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(titleBase, style: TextStyle(color: p.text, fontSize: 16.5, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 3),
                            Text(spec.summary, style: TextStyle(color: p.muted, fontSize: 12, height: 1.45)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.card,
                    borderRadius: BorderRadius.circular(VidRadius.lg),
                    border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final f in shown) ...[
                        _fieldWidget(context, f),
                        const SizedBox(height: 13),
                      ],
                      Divider(height: 8, thickness: 0.7, color: p.stroke),
                      const SizedBox(height: 8),
                      VinSwitchRow(
                        title: '允许云端同步',
                        subtitle: '开启后登录同账号的设备会自动带上这个存储',
                        value: _values['sync'] != 'false',
                        onChanged: (v) => _set('sync', v ? 'true' : 'false'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                VinExpandable(
                  title: '配置说明',
                  expanded: _guide,
                  onToggle: () => setState(() => _guide = !_guide),
                  child: Text(spec.help, style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.7)),
                ),
                const SizedBox(height: 4),
                _hintBox(context, canScan
                    ? '保存后会在手机端扫描视频文件并汇入首页海报墙，播放时直接连接存储地址。'
                    : (spec.kind == SourceKind.cloud
                        ? '默认无需手填 Cookie。此类型在手机端只保存配置；如需在手机端直接浏览/播放，请改用「AList / OpenList」（先在 AList 后台挂载网盘）。'
                        : '该类型在手机端只保存配置（用于跨设备同步）；浏览与播放请使用 WebDAV / AList 或 Windows 客户端。')),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(color: VidColors.danger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                    child: Text(_error!, style: const TextStyle(color: VidColors.danger, fontSize: 13, height: 1.5)),
                  ),
                ],
                if (_ok != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(color: VidColors.accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                    child: Text(_ok!, style: const TextStyle(color: VidColors.accentBright, fontSize: 13, height: 1.5)),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: VinPrimaryButton(
                        label: '保存并读取媒体库',
                        icon: Icons.play_arrow_rounded,
                        busy: _busy,
                        onTap: _busy || _testing ? null : _submit,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: VinGhostButton(
                        label: _testing ? '连接中…' : '测试连接',
                        onTap: _busy || _testing ? null : _test,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _hintBox(BuildContext context, String text) {
    final p = VidPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(text, style: TextStyle(color: p.muted.withValues(alpha: 0.82), fontSize: 12, height: 1.65)),
    );
  }

  Widget _fieldWidget(BuildContext context, FieldSpec f) {
    final p = VidPalette.of(context);
    if (f.type == FieldType.select) {
      final current = _values[f.key] ?? f.defaultValue ?? (f.options.isNotEmpty ? f.options.first.value : '');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(f.label, style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w500)),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in f.options)
                GestureDetector(
                  onTap: () => _set(f.key, o.value),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                    decoration: BoxDecoration(
                      color: current == o.value
                          ? VidColors.accent.withValues(alpha: p.dark ? 0.22 : 0.16)
                          : p.cardHi,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: current == o.value ? VidColors.accent.withValues(alpha: 0.7) : p.stroke,
                        width: 0.9,
                      ),
                    ),
                    child: Text(
                      o.value == 'client'
                          ? '客户端扫码 / 账号授权（推荐）'
                          : o.value == 'alist'
                              ? '通过 AList / OpenList 挂载（推荐）'
                              : o.value == 'manual'
                                  ? '手动填写凭据（高级，通常无需）'
                                  : o.label,
                      style: TextStyle(
                        color: current == o.value ? VidColors.accentBright : p.text,
                        fontSize: 12.8,
                        fontWeight: current == o.value ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (f.help.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 7),
              child: Text(f.help, style: TextStyle(color: p.muted, fontSize: 12, height: 1.5)),
            ),
        ],
      );
    }
    return VinField(
      label: f.required ? '${f.label} *' : f.label,
      controller: _controller(f),
      placeholder: f.placeholder,
      obscure: f.type == FieldType.password,
      keyboardType: f.type == FieldType.number ? TextInputType.number : TextInputType.text,
      helper: f.help.isEmpty ? null : f.help,
      onChanged: (v) => _set(f.key, v),
    );
  }
}
