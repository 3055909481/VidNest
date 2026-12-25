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
    expect(starts, [0, 1000, 2000]);
  });

  test('TotalRecordCount 缺失时按页满条件回退翻页，末页不足即停', () async {
    const total = 1200;
    final starts = <int>[];
    final gateway =
        HttpMediaServerGateway(client: _pagedServer(total: total, starts: starts, withTotal: false), deviceId: 'tv-dev');
    final res = await gateway.importLibrary(_emby());
    expect(res.items.length, total);
    expect(starts, [0, 1000]);
  });
}
