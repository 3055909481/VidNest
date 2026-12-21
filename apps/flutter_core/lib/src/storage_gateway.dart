// 网络存储直连：WebDAV（PROPFIND 列目录）与 AList / OpenList（/api/fs/list + /api/fs/get）
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'media_utils.dart';
import 'models.dart';

class StorageException implements Exception {
  final String message;
  const StorageException(this.message);
  @override
  String toString() => message;
}

abstract class StorageGateway {
  Future<int> test(FileSource source);
  Future<List<LibraryItem>> scan(FileSource source);
  Future<StreamTicket> streamTicket(FileSource source, LibraryItem item);
}

String joinUrlPath(String base, String path) {
  final b = base.trim().replaceAll(RegExp(r'/+$'), '');
  final p = path.trim().replaceAll(RegExp(r'^/+'), '');
  return p.isEmpty ? b : '$b/$p';
}

String encodePathSegments(String path) =>
    path.split('/').where((s) => s.isNotEmpty).map(Uri.encodeComponent).join('/');

String webdavHrefToUrl(String base, String href) {
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(href)) return href;
  final baseUri = Uri.parse(base.trim());
  final origin = '${baseUri.scheme}://${baseUri.authority}';
  // 服务器返回的 href 通常是服务器根路径（含 /dav 前缀），以 origin 解析避免重复拼接
  if (href.startsWith('/')) return '$origin$href';
  final b = base.trim().replaceAll(RegExp(r'/+$'), '');
  return '$b/$href';
}

class WebDavEntry {
  final String href;
  final bool isDir;
  const WebDavEntry(this.href, this.isDir);
}

/// 解析 WebDAV PROPFIND 的 multistatus XML（正则实现，避免额外 XML 依赖）
List<WebDavEntry> parsePropfindXml(String xml) {
  final out = <WebDavEntry>[];
  final responseRe = RegExp(r'<[^>]*response\b[^>]*>([\s\S]*?)</[^>]*response\s*>', caseSensitive: false);
  final hrefRe = RegExp(r'<[^>]*href\b[^>]*>([\s\S]*?)</[^>]*href\s*>', caseSensitive: false);
  for (final m in responseRe.allMatches(xml)) {
    final block = m.group(1) ?? '';
    final hrefMatch = hrefRe.firstMatch(block);
    if (hrefMatch == null) continue;
    final href = (hrefMatch.group(1) ?? '').trim();
    if (href.isEmpty) continue;
    final isDir = RegExp(r'<[^>]*collection\b', caseSensitive: false).hasMatch(block);
    out.add(WebDavEntry(href, isDir));
  }
  return out;
}

class HttpStorageGateway implements StorageGateway {
  final http.Client _client;
  HttpStorageGateway({http.Client? client}) : _client = client ?? http.Client();

  Map<String, String> _authHeaders(FileSource s) {
    final user = s.config['username'] ?? '';
    final pass = s.config['password'] ?? '';
    if (user.isEmpty) return {};
    return {'Authorization': 'Basic ${base64Encode(utf8.encode('$user:$pass'))}'};
  }

  @override
  Future<int> test(FileSource source) async {
    if (source.kind == SourceKind.alist) {
      final entries = await _listAlist(source, _startPath(source));
      return entries.length;
    }
    if (source.kind == SourceKind.webdav) {
      final entries = await _propfind(source, _startPath(source));
      return entries.length;
    }
    throw const StorageException('该存储类型仅保存配置，暂不支持在手机端直接扫描');
  }

  @override
  Future<List<LibraryItem>> scan(FileSource source) async {
    if (source.kind == SourceKind.webdav) return _scanWebDav(source);
    if (source.kind == SourceKind.alist) return _scanAlist(source);
    throw const StorageException('该存储类型仅保存配置；可在 Windows 端或通过 AList / WebDAV 扫描');
  }

  @override
  Future<StreamTicket> streamTicket(FileSource source, LibraryItem item) async {
    if (source.kind == SourceKind.webdav) {
      return StreamTicket(url: item.path, headers: _authHeaders(source));
    }
    if (source.kind == SourceKind.alist) {
      final rawUrl = await _alistRawUrl(source, item.path);
      return StreamTicket(url: rawUrl);
    }
    throw const StorageException('该存储暂不支持在手机端直接播放');
  }

  String _startPath(FileSource s) {
    final p = (s.config['path'] ?? '/').trim();
    return p.isEmpty ? '/' : p;
  }

  // ---------- WebDAV ----------
  Future<http.Response> _propfindRaw(FileSource s, String path) async {
    final base = (s.config['url'] ?? '').trim();
    if (base.isEmpty) throw const StorageException('缺少 WebDAV 地址');
    final uri = Uri.parse(joinUrlPath(base, path));
    final req = http.Request('PROPFIND', uri);
    req.headers.addAll({
      ..._authHeaders(s),
      'Depth': '1',
      'Content-Type': 'application/xml; charset=utf-8',
    });
    req.body =
        '<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>';
    try {
      final streamed = await _client.send(req).timeout(const Duration(seconds: 15));
      return await http.Response.fromStream(streamed);
    } catch (e) {
      throw StorageException('连接 WebDAV 失败：$e');
    }
  }

  Future<List<WebDavEntry>> _propfind(FileSource s, String path) async {
    final base = (s.config['url'] ?? '').trim();
    final res = await _propfindRaw(s, path);
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw const StorageException('WebDAV 认证失败：请检查用户名与密码（坚果云需使用应用密码）');
    }
    if (res.statusCode == 404) throw const StorageException('WebDAV 目录不存在（404）：请检查地址与起始路径');
    if (res.statusCode == 405) throw const StorageException('该地址不支持 WebDAV（HTTP 405）：请确认地址以 /dav 之类的 WebDAV 入口结尾');
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StorageException('WebDAV 请求失败：HTTP ${res.statusCode}');
    }
    final entries = parsePropfindXml(utf8.decode(res.bodyBytes));
    final self = Uri.parse(joinUrlPath(base, path)).path.replaceAll(RegExp(r'/+$'), '');
    return entries.where((e) {
      final resolved = Uri.tryParse(webdavHrefToUrl(base, e.href));
      if (resolved == null) return false;
      final p = resolved.path.replaceAll(RegExp(r'/+$'), '');
      return p != self; // 去掉目录自身
    }).toList();
  }

  Future<List<LibraryItem>> _scanWebDav(FileSource s) async {
    final base = (s.config['url'] ?? '').trim();
    final baseUri = Uri.parse(base);
    final start = _startPath(s);
    final queue = <String>[start];
    final visited = <String>{};
    final items = <LibraryItem>[];
    var dirsScanned = 0;
    while (queue.isNotEmpty && dirsScanned < 16) {
      final dirPath = queue.removeAt(0);
      final normDir = (dirPath == '/' ? '' : dirPath).replaceAll(RegExp(r'/+$'), '');
      if (!visited.add(normDir)) continue;
      dirsScanned++;
      final entries = await _propfind(s, normDir.isEmpty ? '/' : normDir);
      for (final e in entries) {
        final resolved = Uri.tryParse(webdavHrefToUrl(base, e.href));
        if (resolved == null) continue;
        final relPath = _relativePath(baseUri.path, resolved.path);
        if (e.isDir) {
          if (queue.length < 32) queue.add(relPath);
          continue;
        }
        final name = Uri.decodeComponent(resolved.pathSegments.isEmpty ? '' : resolved.pathSegments.last);
        if (!isVideoFile(name)) continue;
        final fullUrl = resolved.toString();
        items.add(_fileToItem(s, fullUrl, relPath.isEmpty ? name : relPath, name));
      }
    }
    return items;
  }

  String _relativePath(String basePath, String fullPath) {
    final b = basePath.replaceAll(RegExp(r'/+$'), '');
    var p = fullPath;
    if (b.isNotEmpty && p.startsWith(b)) p = p.substring(b.length);
    return p.replaceAll(RegExp(r'^/+'), '');
  }

  // ---------- AList ----------
  String _alistBase(FileSource s) => (s.config['url'] ?? '').trim().replaceAll(RegExp(r'/+$'), '');

  Future<String> _alistToken(FileSource s, {bool forceLogin = false}) async {
    final saved = (s.config['token'] ?? '').trim();
    if (saved.isNotEmpty && !forceLogin) return saved;
    final user = (s.config['username'] ?? '').trim();
    final pass = s.config['password'] ?? '';
    if (user.isEmpty) {
      if (saved.isNotEmpty) return saved;
      throw const StorageException('请填写 AList 令牌，或管理员账号密码');
    }
    final res = await _postJson('${_alistBase(s)}/api/auth/login', {'username': user, 'password': pass});
    final data = res['data'];
    final token = data is Map ? str(data['token']) : '';
    if (token.isEmpty) throw const StorageException('AList 登录失败：请检查账号密码');
    return token;
  }

  Future<Map<String, dynamic>> _postJson(String url, Map<String, dynamic> body, {String token = ''}) async {
    try {
      final res = await _client
          .post(Uri.parse(url), headers: {
            'Content-Type': 'application/json',
            if (token.isNotEmpty) 'Authorization': token,
          }, body: jsonEncode(body))
          .timeout(const Duration(seconds: 15));
      Map<String, dynamic> j = {};
      try {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is Map) j = Map<String, dynamic>.from(decoded);
      } catch (_) {
        throw StorageException('AList 返回的不是 JSON（HTTP ${res.statusCode}）');
      }
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw const StorageException('AList 认证失败：令牌无效或已过期');
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw StorageException('AList 请求失败：HTTP ${res.statusCode} ${j['message'] ?? ''}');
      }
      final code = j['code'];
      if (code is num && code != 200) {
        throw StorageException('AList 错误：${j['message'] ?? code}');
      }
      return j;
    } on StorageException {
      rethrow;
    } catch (e) {
      throw StorageException('连接 AList 失败：$e');
    }
  }

  Future<List<Map<String, dynamic>>> _listAlist(FileSource s, String path, {String? tokenOverride}) async {
    final token = tokenOverride ?? await _alistToken(s);
    final j = await _postJson('${_alistBase(s)}/api/fs/list', {
      'path': path,
      'password': '',
      'page': 1,
      'per_page': 200,
      'refresh': false,
    }, token: token);
    final data = j['data'];
    if (data is Map && data['content'] is List) {
      return (data['content'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return const [];
  }

  Future<List<LibraryItem>> _scanAlist(FileSource s) async {
    var token = await _alistToken(s);
    final queue = <String>[_startPath(s)];
    final visited = <String>{};
    final items = <LibraryItem>[];
    var dirsScanned = 0;
    while (queue.isNotEmpty && dirsScanned < 16) {
      final dir = queue.removeAt(0);
      if (!visited.add(dir)) continue;
      dirsScanned++;
      List<Map<String, dynamic>> entries;
      try {
        entries = await _listAlist(s, dir, tokenOverride: token);
      } on StorageException catch (e) {
        // 令牌可能过期：用账号密码重登一次
        if (e.message.contains('令牌无效') && (s.config['username'] ?? '').isNotEmpty) {
          token = await _alistToken(s, forceLogin: true);
          entries = await _listAlist(s, dir, tokenOverride: token);
        } else {
          rethrow;
        }
      }
      for (final e in entries) {
        final name = str(e['name']);
        if (name.isEmpty) continue;
        final isDir = asBool(e['is_dir']);
        final full = (dir == '/' ? '' : dir.replaceAll(RegExp(r'/+$'), '')) + '/$name';
        if (isDir) {
          if (queue.length < 32) queue.add(full);
        } else if (isVideoFile(name)) {
          items.add(_fileToItem(s, full, full, name, size: asInt(e['size'])));
        }
      }
    }
    return items;
  }

  Future<String> _alistRawUrl(FileSource s, String path) async {
    final token = await _alistToken(s);
    final j = await _postJson('${_alistBase(s)}/api/fs/get', {'path': path, 'password': ''}, token: token);
    final data = j['data'];
    final raw = data is Map ? str(data['raw_url']) : '';
    if (raw.isEmpty) throw const StorageException('AList 未返回直链（raw_url），请确认该网盘支持直接下载');
    return raw;
  }

  LibraryItem _fileToItem(FileSource s, String pathOrUrl, String namePath, String fileName, {int size = 0}) {
    final parsed = parseVideoName(fileName);
    final id = '${s.id}:$pathOrUrl';
    return LibraryItem(
      id: id,
      sourceId: s.id,
      path: pathOrUrl,
      name: fileName,
      size: size,
      kind: parsed.kind,
      title: parsed.title,
      year: parsed.year,
      season: parsed.kind == 'episode' ? (parsed.season ?? 1) : null,
      episode: parsed.episode,
      showId: parsed.kind == 'episode' ? '${s.id}:${parsed.title}' : null,
      addedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }
}
