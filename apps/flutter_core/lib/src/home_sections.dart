// 首页分类行与选片：
// 1. 优先按「媒体库」分行（Emby/Jellyfin Views / Plex 分区，即 VidHub 首页的 动画电影 / 华语电影 / 国产剧 等）；
// 2. 只有一个/没有媒体库时，用服务器标签（Emby Tags / Plex Label，过滤画质/字幕等技术标签）分行；
// 3. 仍不足时回退到条目自带的真实 genres 聚合，最后才回退「电影 / 电视剧」。
// 剧集按剧（showId / 剧名）去重，一部剧在分类行与全量页只出现一张卡。
import 'models.dart';

class GenreRow {
  final String name;
  final List<LibraryItem> items;

  /// 分类来源：`library`（媒体库）/ `tag`（标签）/ `genre`（类型）
  final String source;
  const GenreRow(this.name, this.items, {this.source = 'genre'});
}

final _wsRe = RegExp(r'\s+');

String _normTitle(String? raw) => (raw ?? '').trim().toLowerCase().replaceAll(_wsRe, ' ');

/// 浏览用去重键：同一部剧（含跨服务器/多季）按归一化剧名合并为一卡；同片同年电影合并为一卡
String browseKeyOf(LibraryItem it) {
  final t = _normTitle(it.title);
  if (it.kind == 'episode') {
    if (t.isNotEmpty) return 'show:$t';
    final show = (it.showId ?? '').trim();
    if (show.isNotEmpty) return 'show:$show';
  }
  if (t.isNotEmpty) return 'movie:$t|${it.year ?? ''}';
  return 'item:${it.id}';
}

int _cmpQuality(LibraryItem a, LibraryItem b) {
  final pa = (a.poster ?? '').isNotEmpty ? 1 : 0;
  final pb = (b.poster ?? '').isNotEmpty ? 1 : 0;
  if (pa != pb) return pb.compareTo(pa);
  final ra = a.rating ?? 0, rb = b.rating ?? 0;
  if (ra != rb) return rb.compareTo(ra);
  // 同剧优先保留第一集（季 / 集更小）
  if (a.kind == 'episode' && b.kind == 'episode') {
    final sa = (a.season ?? 1) * 1000 + (a.episode ?? 0);
    final sb = (b.season ?? 1) * 1000 + (b.episode ?? 0);
    if (sa != sb) return sa.compareTo(sb);
  }
  return b.addedAt.compareTo(a.addedAt);
}

bool _prefer(LibraryItem a, LibraryItem b) => _cmpQuality(a, b) < 0;

/// 浏览列表去重（剧集一剧一卡）并按质量排序
List<LibraryItem> dedupeBrowseItems(Iterable<LibraryItem> items, {int? limit}) {
  final map = <String, LibraryItem>{};
  for (final it in items) {
    final k = browseKeyOf(it);
    final cur = map[k];
    if (cur == null || _prefer(it, cur)) map[k] = it;
  }
  final out = map.values.toList()..sort(_cmpQuality);
  return limit != null && out.length > limit ? out.sublist(0, limit) : out;
}

final _priorityGenre = RegExp(r'电影|电视剧|剧集|动画|动漫|纪录|纪实|综艺|少儿|儿童|体育|演唱|短剧|学习|演出|戏曲|教育');

/// 技术性标签（画质 / 字幕 / 音轨等），不作为首页分类行
final _technicalTag = RegExp(
  r'^(4k|8k|2160[pi]?|1080[pi]?|720[pi]?|480[pi]?|hdr|hdr10\+?|dv|dolby(\s?vision)?|atmos|dts(-hd)?|truehd|hevc|avc|x264|x265|h\.?264|h\.?265|remux|bluray|blu-?ray|web-?dl|webrip|hdtv|中字|双语|中英|国粤|双音轨|原盘|高清|超清|蓝光|杜比|特效字幕|内封|外挂|国配|台配|粤语|国语|英语|日语|韩语|合集)$',
  caseSensitive: false,
);

int _genreRank(String name) {
  if (RegExp(r'电影|电视剧|剧集').hasMatch(name)) return 0;
  if (_priorityGenre.hasMatch(name)) return 1;
  return 2;
}

/// Hero 轮播候选：按「分类 + 类型」分组各取评分最高，避免同一分类 / 同剧霸屏
List<LibraryItem> pickHeroItems(Iterable<LibraryItem> items, {int limit = 5, List<LibraryItem>? preDeduped}) {
  if (limit <= 0) return const [];
  final src = preDeduped ?? dedupeBrowseItems(items);
  if (src.isEmpty) return const [];
  final withArt = src
      .where((i) => (i.poster ?? '').isNotEmpty || (i.backdrop ?? '').isNotEmpty)
      .toList();
  final pool = withArt.isNotEmpty ? withArt : src;
  final byGroup = <String, LibraryItem>{};
  for (final it in pool) {
    final gs = (it.genres ?? const <String>[])
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty)
        .take(2)
        .join('·');
    final key = '${gs.isEmpty ? '未分类' : gs}|${it.kind == 'episode' ? 'episode' : 'movie'}';
    final cur = byGroup[key];
    if (cur == null || (it.rating ?? 0) > (cur.rating ?? 0)) byGroup[key] = it;
  }
  final picked = byGroup.values.toList()..sort(_cmpQuality);
  final out = picked.take(limit).toList();
  if (out.length < limit) {
    final seen = out.map((e) => e.id).toSet();
    for (final it in pool) {
      if (out.length >= limit) break;
      if (seen.add(it.id)) out.add(it);
    }
  }
  return out;
}

/// 指定分类的全量浏览条目（按来源 媒体库 / 标签 / genres 筛选，剧集一剧一卡，按质量排序）
List<LibraryItem> categoryBrowseItems(Iterable<LibraryItem> items, String category, {String source = 'genre'}) {
  final target = category.trim();
  if (target.isEmpty) return const [];
  switch (source) {
    case 'library':
      return dedupeBrowseItems(items.where((i) => (i.libraryName ?? '').trim() == target));
    case 'tag':
      return dedupeBrowseItems(items.where((i) => (i.tags ?? const <String>[]).any((t) => t.trim() == target)));
    default:
      return genreBrowseItems(items, target);
  }
}

/// 指定 genres 分类的全量浏览条目（剧集一剧一卡，按质量排序）
List<LibraryItem> genreBrowseItems(Iterable<LibraryItem> items, String genre) {
  final target = genre.trim();
  if (target.isEmpty) return const [];
  final reps = <String, LibraryItem>{};
  final genreByKey = <String, Set<String>>{};
  for (final it in items) {
    final k = browseKeyOf(it);
    final cur = reps[k];
    if (cur == null || _prefer(it, cur)) reps[k] = it;
    final set = genreByKey.putIfAbsent(k, () => <String>{});
    for (final g in it.genres ?? const <String>[]) {
      final n = g.trim();
      if (n.isNotEmpty) set.add(n);
    }
  }
  final out = <LibraryItem>[];
  for (final e in genreByKey.entries) {
    if (e.value.contains(target)) out.add(reps[e.key]!);
  }
  out.sort(_cmpQuality);
  return out;
}

/// 按服务器标签聚合（至少 2 个条目的标签才算一类，过滤技术标签）
List<GenreRow> _buildTagRows(List<LibraryItem> all, int maxRows) {
  final byTag = <String, Map<String, LibraryItem>>{};
  for (final it in all) {
    final key = browseKeyOf(it);
    for (final raw in it.tags ?? const <String>[]) {
      final tag = raw.trim();
      if (tag.isEmpty || _technicalTag.hasMatch(tag)) continue;
      final m = byTag.putIfAbsent(tag, () => <String, LibraryItem>{});
      final cur = m[key];
      if (cur == null || _prefer(it, cur)) m[key] = it;
    }
  }
  final rows = byTag.entries
      .where((e) => e.value.length >= 2)
      .map((e) => MapEntry(e.key, e.value.values.toList()..sort(_cmpQuality)))
      .toList()
    ..sort((a, b) {
      final c = b.value.length.compareTo(a.value.length);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  final limited = maxRows > 0 && rows.length > maxRows ? rows.sublist(0, maxRows) : rows;
  return limited.map((e) => GenreRow(e.key, e.value, source: 'tag')).toList();
}

/// 分类行（对齐 VidHub 与服务器媒体库结构）：
/// - 只要条目有 `libraryName`（≥1 个媒体库）：全部按媒体库分行，不混入剧情/动作等 genres 类型行；
/// - 完全没有 `libraryName` 时才兜底：标签 ≥ 2 类按标签分行，否则回退真实 genres /「电影 / 电视剧」。
/// 返回的 items 为该分类全量（已去重、按质量排序），展示层自行截断。
List<GenreRow> buildCategoryRows(Iterable<LibraryItem> source, {int maxRows = 24}) {
  final all = source.toList();
  if (all.isEmpty) return const [];

  final libItems = <String, Map<String, LibraryItem>>{};
  final libOrder = <String, int>{};
  for (final it in all) {
    final lib = (it.libraryName ?? '').trim();
    if (lib.isEmpty) continue;
    final key = browseKeyOf(it);
    final m = libItems.putIfAbsent(lib, () => <String, LibraryItem>{});
    final cur = m[key];
    if (cur == null || _prefer(it, cur)) m[key] = it;
    final ord = it.libraryOrder ?? (1 << 30);
    final prev = libOrder[lib];
    if (prev == null || ord < prev) libOrder[lib] = ord;
  }
  if (libItems.isNotEmpty) {
    // 只要条目带有服务器媒体库归属（libraryName），首页分类全部按媒体库划分（不混入剧情/动作等 genres 类型行），
    // 且不再截断到 12 个库，服务器本来有多少个媒体库就全部列出（最多不超过 maxRows 预算）。
    final rows = libItems.entries.map((e) {
      final list = e.value.values.toList()..sort(_cmpQuality);
      return MapEntry(e.key, list);
    }).toList()
      ..sort((a, b) {
        final oa = libOrder[a.key] ?? (1 << 30), ob = libOrder[b.key] ?? (1 << 30);
        final c = oa.compareTo(ob);
        return c != 0 ? c : b.value.length.compareTo(a.value.length);
      });
    final limited = (maxRows > 0 && rows.length > maxRows) ? rows.sublist(0, maxRows) : rows;
    return [for (final e in limited) GenreRow(e.key, e.value, source: 'library')];
  }
  final tagRows = _buildTagRows(all, maxRows);
  if (tagRows.length >= 2) return tagRows;
  return buildGenreRows(all, maxRows: maxRows);
}

/// 按真实 genres 聚合（媒体库/标签不足时的兜底）；无 genres 时回退「电影 / 电视剧」
List<GenreRow> buildGenreRows(
  Iterable<LibraryItem> source, {
  int maxRows = 16,
  int minItems = 1,
}) {
  final all = source.toList();
  if (all.isEmpty) return const [];

  final reps = <String, LibraryItem>{};
  final genresByKey = <String, Set<String>>{};
  for (final it in all) {
    final k = browseKeyOf(it);
    final cur = reps[k];
    if (cur == null || _prefer(it, cur)) reps[k] = it;
    final set = genresByKey.putIfAbsent(k, () => <String>{});
    for (final g in it.genres ?? const <String>[]) {
      final n = g.trim();
      if (n.isNotEmpty) set.add(n);
    }
  }

  final hasGenre = genresByKey.values.any((s) => s.isNotEmpty);
  if (!hasGenre) {
    final movies = dedupeBrowseItems(all.where((i) => i.kind != 'episode'));
    final shows = dedupeBrowseItems(all.where((i) => i.kind == 'episode'));
    return [
      if (movies.isNotEmpty) GenreRow('电影', movies),
      if (shows.isNotEmpty) GenreRow('电视剧', shows),
    ];
  }

  final byGenre = <String, List<LibraryItem>>{};
  for (final entry in genresByKey.entries) {
    final it = reps[entry.key]!;
    for (final g in entry.value) {
      byGenre.putIfAbsent(g, () => []).add(it);
    }
  }
  final rows = byGenre.entries
      .where((e) => e.value.length >= minItems)
      .map((e) => MapEntry(e.key, e.value..sort(_cmpQuality)))
      .toList();
  rows.sort((a, b) {
    final ra = _genreRank(a.key), rb = _genreRank(b.key);
    if (ra != rb) return ra.compareTo(rb);
    final c = b.value.length.compareTo(a.value.length);
    return c != 0 ? c : a.key.compareTo(b.key);
  });
  final limit = maxRows > 0 && rows.length > maxRows ? rows.sublist(0, maxRows) : rows;
  return limit.map((e) => GenreRow(e.key, e.value)).toList();
}
