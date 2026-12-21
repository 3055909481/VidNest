// 应用状态与接口联调（假网关 + MockClient，不访问网络）
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vidnest_core/vidnest_core.dart';

class FakeServerGateway implements MediaServerGateway {
  int importCalls = 0;
  @override
  Future<ServerProbeInfo> test(MediaServer ms) async =>
      const ServerProbeInfo(protocol: 'emby', product: 'Emby Server', version: '4.8', serverName: '客厅', folders: 2, protocolInfo: 'Emby Server 4.8');

  @override
  Future<LibraryImport> importLibrary(MediaServer ms) async {
    importCalls++;
    final items = [
      LibraryItem(id: 'server:${ms.id}:1', sourceId: 'server:${ms.id}', path: '1', name: 'A.mkv', title: '影片 A', year: 2024),
      LibraryItem(id: 'server:${ms.id}:2', sourceId: 'server:${ms.id}', path: '2', name: 'B.mkv', title: '影片 B'),
    ];
    return LibraryImport(server: ms.copyWith(token: 'access-1', userId: 'u-1', serverName: '客厅 Emby'), items: items);
  }

  @override
  Future<StreamTicket> streamTicket(MediaServer ms, LibraryItem item) async =>
      StreamTicket(url: '${serverBaseUrl(ms)}/Videos/${item.path}/stream?api_key=${ms.token}', headers: {'X-Emby-Token': ms.token ?? ''});
}

class FakeStorageGateway implements StorageGateway {
  @override
  Future<int> test(FileSource source) async => 2;

  @override
  Future<List<LibraryItem>> scan(FileSource source) async => [
        LibraryItem(id: '${source.id}:/Movies/Interstellar.2014.mkv', sourceId: source.id, path: 'http://nas/dav/Movies/Interstellar.2014.mkv', name: 'Interstellar.2014.mkv', title: 'Interstellar', year: 2014),
      ];

  @override
  Future<StreamTicket> streamTicket(FileSource source, LibraryItem item) async =>
      StreamTicket(url: item.path, headers: {'Authorization': 'Basic abc'});
}

void main() {
  test('添加服务器：导入媒体库、写入配置、解析播放地址', () async {
    final store = MemoryStore();
    final storage = AppStorage(store);
    final gateway = FakeServerGateway();
    final state = VidNestAppState(storage: storage, servers: gateway, storageGateway: FakeStorageGateway());
    await state.init();
    expect(state.ready, true);
    expect(state.loggedIn, false);

    final saved = await state.addServer(
      MediaServer(id: '', name: 'Emby · 192.168.1.10', kind: ServerKind.emby, host: '192.168.1.10', port: 8096, scheme: 'http'),
    );
    expect(saved.imported, 2);
    expect(state.cfg.mediaServers.length, 1);
    expect(state.cfg.mediaServers.first.token, 'access-1');
    expect(state.cfg.mediaServers.first.userId, 'u-1');
    expect(state.cfg.libraryIndex.length, 2);
    expect(storage.loadConfig().libraryIndex.length, 2, reason: '添加后应落盘');

    final item = state.cfg.libraryIndex.first;
    final ticket = await state.resolveTicket(item);
    expect(ticket.url, contains('/Videos/1/stream'));
    expect(ticket.headers['X-Emby-Token'], 'access-1');

    // 再次刷新不应重复累积条目
    await state.refreshServer(state.cfg.mediaServers.first);
    expect(state.cfg.libraryIndex.length, 2);

    await state.deleteServer(state.cfg.mediaServers.first.id);
    expect(state.cfg.mediaServers, isEmpty);
    expect(state.cfg.libraryIndex, isEmpty);
    state.dispose();
  });

  test('添加 WebDAV 存储：扫描视频并生成海报墙条目', () async {
    final state = VidNestAppState(storage: AppStorage(MemoryStore()), servers: FakeServerGateway(), storageGateway: FakeStorageGateway());
    await state.init();
    final source = FileSource(id: 'src-1', name: 'NAS', kind: SourceKind.webdav, config: {'url': 'http://nas/dav'});
    final res = await state.addSource(source);
    expect(res.scannedOk, true);
    expect(res.scanned, 1);
    expect(state.cfg.fileSources.length, 1);
    expect(state.cfg.libraryIndex.single.title, 'Interstellar');
    final ticket = await state.resolveTicket(state.cfg.libraryIndex.single);
    expect(ticket.url, contains('/Movies/Interstellar.2014.mkv'));
    expect(ticket.headers['Authorization'], 'Basic abc');

    await state.deleteSource('src-1');
    expect(state.cfg.libraryIndex, isEmpty);
    state.dispose();
  });

  test('播放进度与收藏写入本地配置', () async {
    final storage = AppStorage(MemoryStore());
    final state = VidNestAppState(storage: storage, servers: FakeServerGateway(), storageGateway: FakeStorageGateway());
    await state.init();
    state.updatePlayback('x', 12000, 100000);
    expect(state.cfg.playback['x']!.positionMs, 12000);
    await state.toggleFavorite('x');
    await state.markPlayed('x', true);
    await state.saveNow();
    final persisted = storage.loadConfig();
    expect(persisted.playback['x']!.favorite, true);
    expect(persisted.playback['x']!.played, true);
    state.dispose();
  });

  test('可选登录与跨设备同步（MockClient）', () async {
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.url.path == '/api/auth/login') {
        return http.Response(jsonEncode({
          'access_token': 'acc', 'refresh_token': 'ref',
          'user': {'id': 'u1', 'username': 'alice', 'role': 'member'},
        }), 200, headers: {'content-type': 'application/json'});
      }
      if (req.url.path == '/api/config' && req.method == 'GET') {
        return http.Response(jsonEncode({'items': []}), 200);
      }
      if (req.url.path.startsWith('/api/config/')) {
        final key = req.url.pathSegments.last;
        return http.Response(jsonEncode({'key': key, 'version': 2, 'payload': {}}), 200);
      }
      if (req.url.path == '/api/sync/devices') {
        return http.Response(jsonEncode({'id': 'd', 'name': 'n', 'platform': 'p'}), 200);
      }
      return http.Response('{}', 200);
    });
    final storage = AppStorage(MemoryStore());
    final api = VidNestApi(client: client);
    final state = VidNestAppState(storage: storage, api: api, servers: FakeServerGateway(), storageGateway: FakeStorageGateway());
    await state.init();
    await state.login('alice', 'pass123');
    expect(state.loggedIn, true);
    expect(state.user!.username, 'alice');
    expect(storage.loadTokens()!.access, 'acc');
    expect(api.tokens!.refresh, 'ref');
    expect(calls, contains('POST /api/auth/login'));
    expect(calls.where((c) => c.startsWith('PUT /api/config/')).length, syncKeys.length,
        reason: '云端为空时应把本机配置推送上去');
    expect(state.cfg.versions['media_servers'], 2);
    state.dispose();
  });
}
