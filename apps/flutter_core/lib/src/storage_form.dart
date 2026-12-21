// 存储表单工具（对齐 Web storageCatalog / AddStorageWizard）
import 'catalog.dart';
import 'models.dart';

Map<String, String> storageDefaults(KindSpec spec) {
  final out = <String, String>{};
  for (final f in spec.fields) {
    if (f.defaultValue != null) out[f.key] = f.defaultValue!;
  }
  return out;
}

List<FieldSpec> visibleFields(List<FieldSpec> fields, Map<String, String> values) {
  return fields.where((f) {
    if (f.when.isEmpty) return true;
    return f.when.every((c) {
      final fallback = fields.firstWhere((x) => x.key == c.key, orElse: () => const FieldSpec('', '')).defaultValue ?? '';
      return (values[c.key] ?? fallback) == c.equals;
    });
  }).toList();
}

String? validateStorageForm(KindSpec spec, Map<String, String> values) {
  final effective = {...storageDefaults(spec), ...values};
  for (final f in visibleFields(spec.fields, effective)) {
    if (f.required && (effective[f.key] ?? '').trim().isEmpty) return '请填写「${f.label}」';
  }
  if ((spec.kind == SourceKind.webdav || spec.kind == SourceKind.alist) && (effective['url'] ?? '').isNotEmpty) {
    final url = effective['url']!;
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) return '服务器地址必须以 http:// 或 https:// 开头';
    if (Uri.tryParse(url) == null) return '服务器地址格式不正确';
  }
  if (spec.kind == SourceKind.smb && (effective['host'] ?? '').contains('://')) {
    return '服务器地址只需 IP 或主机名，不要带 smb:// 前缀';
  }
  return null;
}

FileSource buildFileSource(
  KindSpec spec,
  Map<String, String> values, {
  required String id,
  int? now,
  String? existingName,
}) {
  final effective = {...storageDefaults(spec), ...values};
  final config = <String, String>{};
  effective.forEach((k, v) {
    if (k == 'name' || k == 'sync' || v.isEmpty) return;
    config[k] = v;
  });
  final rawName = (values['name'] ?? existingName ?? '').trim();
  final label = spec.label.startsWith('添加') ? spec.label.substring(2) : spec.label;
  return FileSource(
    id: id,
    name: rawName.isNotEmpty ? rawName : label,
    kind: spec.kind,
    enabled: true,
    syncEnabled: values['sync'] != 'false',
    folders: const [],
    config: config,
    createdAt: now ?? DateTime.now().millisecondsSinceEpoch,
  );
}

String sourceKindLabel(FileSource s) {
  if (s.kind == SourceKind.cloud) {
    final p = s.config['provider'] ?? '';
    for (final o in cloudProviders) {
      if (o.value == p) return '网盘直连 · ${o.label}';
    }
    return '网盘直连';
  }
  switch (s.kind) {
    case SourceKind.local:
      return '本地目录';
    case SourceKind.webdav:
      return 'WebDAV / AList';
    case SourceKind.alist:
      return 'AList 网盘';
    case SourceKind.smb:
      return 'SMB / NAS';
    case SourceKind.cloud:
      return '网盘直连';
  }
}

BrandInfo sourceBrand(FileSource s) {
  switch (s.kind) {
    case SourceKind.cloud:
      return cloudBrands[s.config['provider']] ?? cloudBrands['other']!;
    case SourceKind.alist:
      return cloudBrands['alist']!;
    case SourceKind.webdav:
      return BrandInfo('W', 0xFF0E9CA5);
    case SourceKind.smb:
      return BrandInfo('S', 0xFF2563EB);
    case SourceKind.local:
      return folderBrand;
  }
}

String serverKindLabel(MediaServer s) => serverSpecOf(s.kind).label;
