// 首页分类聚合：按服务器/网盘条目自带的真实 genres 生成分类行（对齐 VidHub / Emby 分类视图）。
// 剧集按剧（showId / 剧名）去重，一部剧在分类行与全量页只出现一张卡；条目没有任何 genres 时回退「电影 / 电视剧」。
import 'models.dart';

class GenreRow {
  final String name;
  final List<LibraryItem> items;
  const GenreRow(this.name, this.items);
}

/// 浏览用去重键：同一部剧（多个 Episode）合并为一张卡；电影按自身 id
String browseKeyOf(LibraryItem it) {
  if (it.kind == 'episode') {
    final show = (it.showId ?? '').trim();
    if (show.isNotEmpty) return 'show:$show';
    final t = it.title.trim();
    if (t.isNotEmpty) return 'show:$t';
  }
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

int _genreRank(String name) {
  if (RegExp(r'电影|电视剧|剧集').hasMatch(name)) return 0;
  if (_priorityGenre.hasMatch(name)) return 1;
  return 2;
}

/// Hero 轮播候选：按「分类 + 类型」分组各取评分最高，避免同一分类 / 同剧霸屏
List<LibraryItem> pickHeroItems(Iterable<LibraryItem> items, {int limit = 5}) {
  if (limit <= 0) return const [];
  final src = dedupeBrowseItems(items);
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

/// 指定分类的全量浏览条目（剧集一剧一卡，按质量排序）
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

/// 分类行：按条目真实 genres 聚合，剧集一剧一卡；无任何 genres 时回退「电影 / 电视剧」。
/// 返回的 items 为该分类的全量（已去重、按质量排序），展示层自行截断。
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
