// 影视服务器表单纯函数（对齐 Web serverForm.ts）
import 'dart:convert';

import 'catalog.dart';
import 'models.dart';

class ParsedAddress {
  final String host;
  final String scheme;
  final String port;
  final String path;
  const ParsedAddress({required this.host, required this.scheme, required this.port, required this.path});
}

/// 粘贴完整地址时自动拆解协议 / 主机 / 端口 / 反代路径；普通主机名返回 null
ParsedAddress? parseServerAddress(String raw) {
  final v = raw.trim();
  if (v.isEmpty) return null;
  var text = v;
  final hasScheme = RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false).hasMatch(text);
  if (!hasScheme) {
    final hasPort = RegExp(r':\d+(\/|$)').hasMatch(text);
    if (!hasPort && !text.contains('/')) return null;
    text = 'http://$text';
  }
  final uri = Uri.tryParse(text);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return null;
  final scheme = uri.scheme == 'https' ? 'https' : 'http';
  var path = uri.path;
  if (path == '/') path = '';
  path = path.replaceAll(RegExp(r'/+$'), '');
  return ParsedAddress(
    host: uri.host,
    scheme: scheme,
    port: uri.hasPort ? '${uri.port}' : (scheme == 'https' ? '443' : '80'),
    path: path,
  );
}

Map<String, String> initialServerForm(ServerSpec spec) => {
      'port': spec.defaultPort,
      'scheme': spec.defaultScheme,
      'auth': spec.authMode == ServerAuthMode.token ? 'token' : 'password',
      'sync': 'true',
    };

String authChoiceOf(ServerSpec spec, Map<String, String> form) {
  if (spec.authMode == ServerAuthMode.token) return 'token';
  if (spec.authMode == ServerAuthMode.password) return 'password';
  return form['auth'] == 'token' ? 'token' : 'password';
}

Map<String, String> serverFormFrom(MediaServer ms) {
  final spec = serverSpecOf(ms.kind);
  final auth = spec.authMode == ServerAuthMode.password
      ? 'password'
      : spec.authMode == ServerAuthMode.token
          ? 'token'
          : ((ms.token != null && ms.token!.isNotEmpty) ? 'token' : 'password');
  return {
    'name': ms.name,
    'host': ms.host,
    'port': '${ms.port}',
    'scheme': ms.scheme,
    'path': ms.path ?? '',
    'username': ms.username ?? '',
    'password': ms.password ?? '',
    'token': ms.token ?? '',
    'userId': ms.userId ?? '',
    'sync': ms.syncEnabled ? 'true' : 'false',
    'auth': auth,
    if (ms.adapter != null) 'adapter': const JsonEncoder.withIndent('  ').convert(ms.adapter),
  };
}

/// 表单 → 服务器草稿（登录方式之外的凭据自动置空，避免残留旧字段）
MediaServer serverFormDraft(ServerKind kind, Map<String, String> form) {
  final spec = serverSpecOf(kind);
  final rawHost = (form['host'] ?? '').trim();
  final parsed = parseServerAddress(rawHost);
  final hasScheme = RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false).hasMatch(rawHost);
  final hasPort = RegExp(r':\d+(\/|$)').hasMatch(rawHost.replaceFirst(RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false), ''));
  final auth = authChoiceOf(spec, form);
  final token = auth == 'token' ? (form['token'] ?? '').trim() : '';
  final username = auth == 'password' ? (form['username'] ?? '').trim() : '';
  final password = auth == 'password' ? (form['password'] ?? '') : '';
  final host = parsed?.host ??
      rawHost
          .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
          .replaceFirst(RegExp(r':\d+$'), '')
          .replaceAll(RegExp(r'/+$'), '');
  final port = (parsed != null && hasPort)
      ? int.tryParse(parsed.port) ?? int.parse(spec.defaultPort)
      : int.tryParse((form['port'] ?? '').trim()) ??
          (parsed != null ? int.tryParse(parsed.port) : null) ??
          int.parse(spec.defaultPort);
  final scheme = (parsed != null && hasScheme) ? parsed.scheme : (form['scheme'] == 'https' ? 'https' : 'http');
  final path = (form['path'] ?? '').isNotEmpty ? form['path']! : (parsed?.path ?? '');
  final customName = (form['name'] ?? '').trim();
  final hostForName = parsed?.host ?? rawHost;
  return MediaServer(
    id: '',
    name: customName.isNotEmpty ? customName : '${spec.label} · $hostForName',
    kind: kind,
    host: host,
    port: port,
    scheme: scheme,
    path: path,
    username: username,
    password: password,
    token: token,
    userId: (form['userId'] ?? '').trim().isEmpty ? null : (form['userId'] ?? '').trim(),
    authMode: auth,
    syncEnabled: form['sync'] != 'false',
    addedAt: 0,
  );
}

String? validateServerForm(ServerKind kind, Map<String, String> form) {
  final spec = serverSpecOf(kind);
  final draft = serverFormDraft(kind, form);
  if (draft.host.isEmpty) return '请填写服务器地址';
  final rawPort = (form['port'] ?? '').trim();
  if (rawPort.isNotEmpty) {
    final p = int.tryParse(rawPort);
    if (!RegExp(r'^\d+$').hasMatch(rawPort) || p == null || p < 1 || p > 65535) {
      return '端口需为 1–65535 的数字';
    }
  }
  final auth = authChoiceOf(spec, form);
  if (auth == 'token' && (draft.token == null || draft.token!.isEmpty)) {
    return kind == ServerKind.plex ? '请填写 X-Plex-Token' : '请填写 API 密钥 / 令牌';
  }
  if (kind == ServerKind.custom) {
    // 自定义适配器在 Flutter 端仅保存 JSON，需为合法 JSON 对象
    final raw = (form['adapter'] ?? '').trim();
    if (raw.isEmpty) return '请填写适配器 JSON 配置';
    if (!raw.startsWith('{') || !raw.endsWith('}')) return '适配器配置有误：必须是 JSON 对象';
  }
  return null;
}

String connectionPreview(ServerKind kind, Map<String, String> form) {
  final d = serverFormDraft(kind, form);
  if (d.host.isEmpty) return '';
  final path = (d.path ?? '').replaceAll(RegExp(r'^/+|/+$'), '');
  final port = d.port > 0 ? ':${d.port}' : '';
  return '${d.scheme}://${d.host}$port${path.isEmpty ? '' : '/$path'}';
}
