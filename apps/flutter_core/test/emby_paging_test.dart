import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vidnest_core/vidnest_core.dart';

http.Response _json(Map<String, dynamic> body) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, dynamic> _episode(int i) => {
      'Id': 'ep$i',
      'Name': '仙逆 - S01E${i + 1} - 第${i + 1}集.mkv',
      'Type': 'Episode',
      'SeriesName': '仙逆',
      'ParentIndexNumber': 1,
      'IndexNumber': i + 1,
    };

http.Client _pagedServer({required int total, required List<int> starts, bool withTotal = true}) {
  return MockClient((req) async {
    final path = req.url.path;
    if (path == '/System/Info/Public') {
      return _json({'ProductName': 'Emby Server', 'Version': '4.8.0'});
    }
    if (path == '/System/Info') return _json({'ServerName': '书房 NAS'});
    if (path == '/System/Configuration') return _json({'ServerName': '书房 NAS'});
    if (path == '/Library/MediaFolders') {
      return _json({
        'Items': [
          {'Id': 'lib1', 'Name': '国漫'}
        ]
      });
    }
    if (path == '/Items') {
      final q = req.url.queryParameters;
      if (q['IncludeItemTypes'] == 'Series') {
        return _json({'Items': [], if (withTotal) 'TotalRecordCount': 0});
      }
      final start = int.tryParse(q['StartIndex'] ?? '0') ?? 0;
      final limit = int.tryParse(q['Limit'] ?? '0') ?? 0;
      starts.add(start);
      final end = (start + limit).clamp(0, total);
      final items = [for (var i = start; i < end; i++) _episode(i)];
      return _json({
        'Items': items,
        if (withTotal) 'TotalRecordCount': total,
      });
    }
    return http.Response('{}', 404);
  });
}

MediaServer _emby() => MediaServer(
      id: 'srv1',
      name: 'Emby · 192.168.1.10',
      kind: ServerKind.emby,
      host: '192.168.1.10',
      port: 8096,
      scheme: 'http',
      token: 'tok',
      userId: 'u1',
    );

void main() {
  test('Emby 导入按 TotalRecordCount 完整分页，不再截断在 1500 条（2300 集全部入库）', () async {
    const total = 2300;
    final starts = <int>[];
    final gateway = HttpMediaServerGateway(client: _pagedServer(total: total, starts: starts), deviceId: 'tv-dev');
    final res = await gateway.importLibrary(_emby());
    expect(res.items.length, total);
    expect(res.items.first.kind, 'episode');
    expect(res.items.last.episode, total);
    expect(starts, [0, 500, 1000, 1500, 2000], reason: '单页 500 条稳定分页完整拉齐 2300 条');
  });

  test('TotalRecordCount 缺失时按页满条件回退翻页，末页不足即停', () async {
    const total = 1200;
    final starts = <int>[];
    final gateway =
        HttpMediaServerGateway(client: _pagedServer(total: total, starts: starts, withTotal: false), deviceId: 'tv-dev');
    final res = await gateway.importLibrary(_emby());
    expect(res.items.length, total);
    expect(starts, [0, 500, 1000]);
  });

  test('单页瞬时 503 退避重试后恢复拉齐；某库持续失败记入 failedFolderNames 供上层保留旧条目', () async {
    var page2Attempts = 0;
    final client = MockClient((req) async {
      final path = req.url.path;
      if (path == '/System/Info/Public') return _json({'ProductName': 'Emby Server', 'Version': '4.8.0'});
      if (path == '/System/Info' || path == '/System/Configuration') return _json({'ServerName': 'Mock'});
      if (path == '/UserViews' || path.startsWith('/UserViews')) {
        return _json({'Items': [
          {'Id': 'good', 'Name': '好库', 'CollectionType': 'movies'},
          {'Id': 'bad', 'Name': '坏库', 'CollectionType': 'movies'},
        ]});
      }
      if (path == '/Items') {
        final pid = req.url.queryParameters['ParentId'];
        if (pid == 'bad') return http.Response('{"error":"busy"}', 503);
        final start = int.tryParse(req.url.queryParameters['StartIndex'] ?? '0') ?? 0;
        if (start == 500) {
          page2Attempts++;
          if (page2Attempts == 1) return http.Response('{"error":"bad gateway"}', 503);
        }
        return _json({'Items': [{'Id': '$pid-$start', 'Type': 'Movie', 'Name': '片$start'}], 'TotalRecordCount': 600});
      }
      return http.Response('{}', 404);
    });
    final ms = MediaServer(id: 's1', name: 'E', kind: ServerKind.emby, host: '127.0.0.1', port: 8096, scheme: 'http', token: 't', userId: 'u1');
    final res = await HttpMediaServerGateway(client: client).importLibrary(ms);
    expect(page2Attempts, 2, reason: '好库第 2 页首次 503 后重试第 2 次成功');
    expect(res.failedFolderNames, ['坏库'], reason: '持续失败的坏库被记录到 failedFolderNames');
    expect(res.errors, isNotEmpty);
    expect(res.items.where((x) => x.libraryName == '好库').length, 600, reason: '好库 600 条完整拉齐不受坏库影响');
  });
}
