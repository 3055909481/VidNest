// Emby 服务器图标库（Mobile / Android TV 共用）：
// 内置三套图标源（离歌优先 > 白糖 > Gikerwan），每次启动自动拉取合并并去重（重复项以离歌为准），
// 并支持按 Emby 服务器名称/别名/域名自动匹配图标。
import 'dart:convert';

import 'package:http/http.dart' as http;

class IconPackEntry {
  final String name;
  final String url;
  const IconPackEntry({required this.name, required this.url});

  Map<String, dynamic> toJson() => {'name': name, 'url': url};

  static IconPackEntry? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final name = (raw['name'] ?? '').toString().trim();
    final url = (raw['url'] ?? '').toString().trim();
    if (name.isEmpty || !_isHttpUrl(url)) return null;
    return IconPackEntry(name: name, url: url);
  }
}

class IconPackInfo {
  final String name;
  final String? description;
  final List<IconPackEntry> icons;
  const IconPackInfo({required this.name, this.description, required this.icons});
}

class IconSource {
  final String name;
  final String url;
  const IconSource({required this.name, required this.url});
}

const String _ghfast = 'https://ghfast.top/';
const String _rawGithub = 'https://raw.githubusercontent.com/';

/// 内置三套图标源（按优先级排序：离歌 > 白糖 > Gikerwan，合并去重时重复项以离歌为准）
const List<IconSource> defaultIconSources = [
  IconSource(
    name: '离歌 · Emby 图标库 (@ligeicon)',
    url: '${_ghfast}https://raw.githubusercontent.com/lige47/QuanX-icon-rule/refs/heads/main/lige-emby-icon.json',
  ),
  IconSource(
    name: '白糖 · 圆形图标库 (@baiitang)',
    url: '${_ghfast}https://raw.githubusercontent.com/baiitang/Sakura/main/Fileball/Yuan/tubiao.json',
  ),
  IconSource(
    name: 'Gikerwan · 图标合集 (@Gikerwan)',
    url: '${_ghfast}https://raw.githubusercontent.com/ginibond/ginibond/main/Icons/collection/tubiao.json',
  ),
];

final RegExp _httpUrlRe = RegExp(r'^https?://', caseSensitive: false);
final RegExp _extSuffixRe = RegExp(r'\.(png|jpe?g|webp|gif|svg|ico)$', caseSensitive: false);
final RegExp _embyPrefixRe = RegExp(r'^emby\s*[·•:\-|/]+\s*', caseSensitive: false);
final RegExp _nonWordUnicodeRe = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final RegExp _digitsOnlyRe = RegExp(r'^\d+$');
final RegExp _domainRe = RegExp(r'^[a-z0-9.-]+\.[a-z]{2,}$', caseSensitive: false);
final RegExp _ipv4Re = RegExp(r'^\d+\.\d+\.\d+\.\d+$');

bool _isHttpUrl(String u) => _httpUrlRe.hasMatch(u.trim());

String _canonicalIconUrl(String url) {
  final u = url.trim();
  return u.startsWith('$_ghfast$_rawGithub') ? u.substring(_ghfast.length) : u;
}

/// ghfast 代理 ↔ raw 直连互转；其他地址返回空串
String alternateIconUrl(String url) {
  final u = url.trim();
  if (u.startsWith('$_ghfast$_rawGithub')) return u.substring(_ghfast.length);
  if (u.startsWith(_rawGithub)) return '$_ghfast$u';
  return '';
}

/// 归一化图标/服务器名称用于去重与自动匹配（去扩展名、空白、符号、emoji 等，保留中英文与数字）
String normalizeIconKey(String raw) {
  return raw
      .trim()
      .replaceFirst(_extSuffixRe, '')
      .replaceFirst(_embyPrefixRe, '')
      .toLowerCase()
      .replaceAll(_nonWordUnicodeRe, '');
}

/// 解析图标包 JSON：支持 {name, icons:[{name,url}]}、[{name,url}] 及 { 名称: URL } 映射
IconPackInfo parseIconPack(String text, {String fallbackName = '图标库'}) {
  final dynamic data;
  try {
    data = jsonDecode(text);
  } catch (_) {
    throw const FormatException('图标源不是有效的 JSON');
  }
  final out = <IconPackEntry>[];
  final seen = <String>{};
  void push(dynamic name, dynamic url) {
    final u = url is String ? url.trim() : '';
    if (!_isHttpUrl(u) || !seen.add(u)) return;
    final n = name is String && name.trim().isNotEmpty ? name.trim() : '图标 ${out.length + 1}';
    out.add(IconPackEntry(name: n, url: u));
  }

  if (data is List) {
    for (final e in data) {
      if (e is Map) {
        push(e['name'] ?? e['title'] ?? e['label'], e['url'] ?? e['icon'] ?? e['link']);
      }
    }
  } else if (data is Map) {
    final arr = data['icons'] ?? data['items'] ?? data['data'];
    if (arr is List) {
      for (final e in arr) {
        if (e is Map) {
          push(e['name'] ?? e['title'] ?? e['label'], e['url'] ?? e['icon'] ?? e['link']);
        } else if (e is String) {
          push(null, e);
        }
      }
    } else if (arr == null) {
      data.forEach((k, v) {
        if (v is String) push(k.toString(), v);
      });
    }
  }
  if (out.isEmpty) {
    throw const FormatException('图标源里没有可用图标（需要 name / url 列表）');
  }
  final packName = data is Map && data['name'] is String && (data['name'] as String).trim().isNotEmpty
      ? (data['name'] as String).trim()
      : fallbackName;
  final desc = data is Map && data['description'] is String ? data['description'] as String : null;
  return IconPackInfo(name: packName, description: desc, icons: out);
}

/// 合并多个图标包并按归一化名称与 URL 去重：
/// 按传入顺序保留首次出现的图标，离歌排在首位即可保证重复项以离歌为准。
IconPackInfo mergeIconPacks(List<IconPackInfo> packs, {String mergedName = '合并图标库（离歌优先）'}) {
  final icons = <IconPackEntry>[];
  final seenNames = <String>{};
  final seenUrls = <String>{};
  for (final pack in packs) {
    for (final entry in pack.icons) {
      final url = entry.url.trim();
      if (!_isHttpUrl(url)) continue;
      final canonUrl = _canonicalIconUrl(url).toLowerCase();
      if (seenUrls.contains(canonUrl)) continue;
      final nameKey = normalizeIconKey(entry.name);
      if (nameKey.isNotEmpty && seenNames.contains(nameKey)) continue;
      seenUrls.add(canonUrl);
      if (nameKey.isNotEmpty) seenNames.add(nameKey);
      icons.add(IconPackEntry(name: entry.name.trim(), url: url));
    }
  }
  return IconPackInfo(
    name: mergedName,
    description: '已自动合并去重 · 重复项以离歌为准',
    icons: icons,
  );
}

/// 加载单个图标源：先请求给定地址，失败时自动在 ghfast 代理 / raw 直连间切换重试
Future<IconPackInfo> loadIconPack(
  String sourceUrl, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final url = sourceUrl.trim();
  if (!_isHttpUrl(url)) throw ArgumentError('图标源需要 http(s) 地址');
  final alt = alternateIconUrl(url);
  final candidates = alt.isNotEmpty ? [url, alt] : [url];
  final ownClient = client == null;
  final httpClient = client ?? http.Client();
  try {
    Object? lastErr;
    for (final u in candidates) {
      try {
        final res = await httpClient.get(Uri.parse(u)).timeout(timeout);
        if (res.statusCode >= 200 && res.statusCode < 300 && res.body.trim().isNotEmpty) {
          return parseIconPack(res.body);
        }
        lastErr = 'HTTP ${res.statusCode}';
      } catch (e) {
        lastErr = e;
      }
    }
    throw Exception('加载图标源失败：$lastErr');
  } finally {
    if (ownClient) httpClient.close();
  }
}

/// 并行拉取全部内置图标源并按源顺序合并去重（离歌排在首位，重复项自动以离歌为准）
Future<IconPackInfo> refreshMergedIconPack({
  List<IconSource> sources = defaultIconSources,
  http.Client? client,
}) async {
  final ownClient = client == null;
  final httpClient = client ?? http.Client();
  try {
    final results = await Future.wait<IconPackInfo?>(
      sources.map((s) async {
        try {
          return await loadIconPack(s.url, client: httpClient);
        } catch (_) {
          return null;
        }
      }),
    );
    final loaded = <IconPackInfo>[
      for (final p in results)
        if (p != null && p.icons.isNotEmpty) p,
    ];
    if (loaded.isEmpty) {
      throw Exception('所有内置图标源均加载失败');
    }
    return mergeIconPacks(loaded);
  } finally {
    if (ownClient) httpClient.close();
  }
}

const Set<String> _genericServerKeys = {
  'emby', 'jellyfin', 'plex', 'server', 'media', 'nas', 'fnos', 'feiniu',
  'http', 'https', 'www', 'com', 'net', 'org', 'cn', 'tv', 'me', 'cc', 'io', 'top', 'xyz', 'vip', 'app', 'live',
  'home', 'local', 'localhost', 'my', 'test', 'demo', 'video', 'movie', 'film', 'cloud',
};

bool _isMeaningfulKey(String key) {
  if (key.isEmpty || _genericServerKeys.contains(key)) return false;
  if (_digitsOnlyRe.hasMatch(key)) return false;
  return key.length >= 2;
}

List<String> _extractCandidateKeys(List<String?> candidates) {
  final keys = <String>[];
  void pushKey(String k) {
    if (_isMeaningfulKey(k) && !keys.contains(k)) keys.add(k);
  }

  for (final raw in candidates) {
    final s = (raw ?? '').trim();
    if (s.isEmpty) continue;
    if (_domainRe.hasMatch(s) && !_ipv4Re.hasMatch(s)) {
      for (final part in s.toLowerCase().split('.')) {
        if (part.isNotEmpty && !_genericServerKeys.contains(part)) {
          pushKey(normalizeIconKey(part));
        }
      }
    }
    final full = normalizeIconKey(s);
    pushKey(full);
    if (full.contains('emby') && full.length > 4) {
      pushKey(full.replaceAll('emby', ''));
    }
  }
  return keys;
}

/// 根据 Emby 服务器名称/别名/域名在合并图标库中自动匹配最合适的图标：
/// 1. 精确归一化匹配优先
/// 2. 服务器名称包含图标名（取最长的图标名）
/// 3. 图标名包含服务器名称（取最短最贴合的图标名）
String? matchServerIcon(List<String?> candidates, List<IconPackEntry> icons) {
  if (icons.isEmpty) return null;
  final candKeys = _extractCandidateKeys(candidates);
  if (candKeys.isEmpty) return null;

  final indexed = <({IconPackEntry entry, String key})>[];
  for (final entry in icons) {
    final key = normalizeIconKey(entry.name);
    if (_isMeaningfulKey(key)) indexed.add((entry: entry, key: key));
  }

  // 1. 精确匹配
  for (final ck in candKeys) {
    for (final item in indexed) {
      if (item.key == ck) return item.entry.url;
    }
  }

  // 2. 服务器名包含图标名（优先最长图标名）
  String? bestContainedUrl;
  var bestContainedLen = 0;
  for (final ck in candKeys) {
    for (final item in indexed) {
      if (item.key.length < 2) continue;
      if (ck.contains(item.key) && item.key.length > bestContainedLen) {
        bestContainedLen = item.key.length;
        bestContainedUrl = item.entry.url;
      }
    }
  }
  if (bestContainedUrl != null) return bestContainedUrl;

  // 3. 图标名包含服务器名（优先最短最贴合的图标名）
  String? bestReverseUrl;
  var bestReverseLen = 1 << 30;
  for (final ck in candKeys) {
    if (ck.length < 2) continue;
    for (final item in indexed) {
      if (item.key.contains(ck) && item.key.length < bestReverseLen) {
        bestReverseLen = item.key.length;
        bestReverseUrl = item.entry.url;
      }
    }
  }
  return bestReverseUrl;
}
