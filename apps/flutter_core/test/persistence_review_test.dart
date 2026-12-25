import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vidnest_core/vidnest_core.dart';

void main() {
  test('配置拆分存储：旧版内嵌 library_index 自动迁移出 SharedPreferences，偏好修改不重写大索引且重载完整', () async {
    final dir = Directory('${Directory.current.path}${Platform.pathSeparator}.test_persist_${DateTime.now().microsecondsSinceEpoch}');
    await dir.create(recursive: true);
    try {
      final mem = MemoryStore();
      final legacyItems = [
        for (var i = 0; i < 120; i++)
          LibraryItem(
            id: 'it-$i',
            sourceId: 'server:ms-ok',
            path: '/v/$i.mkv',
            name: '$i.mkv',
            title: '影片 $i',
            kind: 'movie',
            overview: '很长的剧情简介用于模拟大体积配置 ' * 8,
            genres: ['剧情', '动作'],
            addedAt: i,
          ),
      ];
      final legacyCfg = ClientConfig(
        mediaServers: [
          MediaServer(id: 'ms-ok', name: 'OkEmby', kind: ServerKind.emby, host: '192.168.1.20', port: 8096, scheme: 'http', token: 'emby-token'),
        ],
        libraryIndex: legacyItems,
      )..preferences.seekSeconds = 15;
      await mem.setString(cfgStorageKey, jsonEncode(legacyCfg.toJson()));

      final storage1 = AppStorage(mem, fileDir: dir);
      final loaded1 = await storage1.loadConfigAsync();
      expect(loaded1.libraryIndex.length, 120);
      expect(loaded1.mediaServers.single.name, 'OkEmby');

      // kv 中的 library_index 已被清空，体积大幅缩小；独立大索引文件已生成
      final coreRaw = mem.getString(cfgStorageKey)!;
      expect(jsonDecode(coreRaw)['library_external'], isTrue);
      expect(coreRaw.length, lessThan(8000), reason: 'kv 小配置不应再内嵌 120 条媒体大 JSON');
      final libFile = File('${dir.path}${Platform.pathSeparator}library_index.json');
      expect(await libFile.exists(), isTrue);
      final libModifiedBefore = await libFile.lastModified();

      // 修改偏好（libraryChanged: false）：只更新小配置，重载后偏好与完整媒体库都在
      await storage1.saveConfig(loaded1, libraryChanged: false);
      loaded1.preferences.seekSeconds = 30;
      await storage1.saveConfig(loaded1, libraryChanged: false);
      final libModifiedAfter = await libFile.lastModified();
      expect(libModifiedAfter, libModifiedBefore, reason: '非媒体库变更不应重写 library_index.json');

      final storage2 = AppStorage(mem, fileDir: dir);
      final loaded2 = await storage2.loadConfigAsync();
      expect(loaded2.preferences.seekSeconds, 30);
      expect(loaded2.libraryIndex.length, 120);
      expect(loaded2.libraryIndex.first.overview, contains('很长的剧情简介'));

      // 删除服务器触发 libraryChanged: true：独立大索引同步缩减
      loaded2.libraryIndex.removeWhere((x) => x.sourceId == 'server:ms-ok');
      loaded2.mediaServers.clear();
      await storage2.saveConfig(loaded2, libraryChanged: true);
      final storage3 = AppStorage(mem, fileDir: dir);
      final loaded3 = await storage3.loadConfigAsync();
      expect(loaded3.libraryIndex, isEmpty);
      expect(loaded3.mediaServers, isEmpty);
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  test('令牌原子文件备份：SharedPreferences 丢失令牌时从独立备份文件恢复', () async {
    final dir = Directory('${Directory.current.path}${Platform.pathSeparator}.test_tok_${DateTime.now().microsecondsSinceEpoch}');
    await dir.create(recursive: true);
    try {
      final kv1 = MemoryStore();
      final s1 = AppStorage(kv1, fileDir: dir);
      await s1.saveTokens(AuthTokens(access: 'acc-backup', refresh: 'ref-backup'));
      await s1.setTvSourceFilter('server:ms-ok');

      // 模拟 SharedPreferences 的令牌键丢失（如 apply 异步写未完成进程被杀）
      await kv1.remove(tokenStorageKey);
      final s2 = AppStorage(kv1, fileDir: dir);
      final recovered = await s2.loadTokensAsync();
      expect(recovered, isNotNull);
      expect(recovered!.refresh, 'ref-backup');
      expect(kv1.getString(tokenStorageKey), isNotNull, reason: '恢复后回填 kv');
      expect(s2.tvSourceFilter, 'server:ms-ok');

      // 退出登录会同步删除备份文件，绝不把旧令牌恢复回来
      await s2.saveTokens(null);
      await kv1.remove(tokenStorageKey);
      final s3 = AppStorage(kv1, fileDir: dir);
      expect(await s3.loadTokensAsync(), isNull);
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  test('refresh token 轮换后新令牌写回本地：重启后仍能自动刷新保持登录', () async {
    final mem = MemoryStore();
    final storage = AppStorage(mem);
    await storage.saveTokens(AuthTokens(access: 'old-acc', refresh: 'old-ref'));

    var serverRefreshToken = 'old-ref';
    final client = MockClient((req) async {
      final auth = req.headers['authorization'] ?? '';
      if (req.url.path.endsWith('/api/auth/refresh')) {
        final body = jsonDecode(req.body) as Map;
        if (body['refresh_token'] != serverRefreshToken) {
          return http.Response(jsonEncode({'error': 'invalid_grant'}), 401);
        }
        // 服务端轮换 refresh token，旧 refresh 立即作废
        serverRefreshToken = 'rotated-ref-1';
        return http.Response(jsonEncode({
          'access_token': 'rotated-acc-1',
          'refresh_token': serverRefreshToken,
        }), 200);
      }
      if (req.url.path.endsWith('/api/auth/me')) {
        if (auth != 'Bearer rotated-acc-1') return http.Response(jsonEncode({'error': 'expired'}), 401);
        return http.Response(jsonEncode({'id': 'u1', 'username': 'alice', 'role': 'member'}), 200);
      }
      return http.Response('{}', 404);
    });

    final api1 = VidNestApi(client: client);
    final st1 = VidNestAppState(storage: storage, api: api1);
    await st1.init();
    for (var i = 0; i < 30 && st1.user == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(st1.loggedIn, isTrue, reason: '后台恢复会话成功');
    expect(storage.loadTokens()!.refresh, 'rotated-ref-1', reason: '轮换后的新 refresh token 已持久化');
    expect(storage.loadAuthUser()?.username, 'alice');
    st1.dispose();

    // 模拟重启：用持久化后的新 refresh token 仍能完成刷新（旧版这里会因旧 refresh 已作废而被登出）
    serverRefreshToken = 'rotated-ref-1';
    final st2 = VidNestAppState(storage: storage, api: VidNestApi(client: client));
    await st2.init();
    expect(st2.loggedIn, isTrue, reason: '重启后先以本地缓存账号立即恢复登录态');
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (storage.loadTokens()!.access.isNotEmpty && st2.user?.username == 'alice') break;
    }
    expect(st2.loggedIn, isTrue);
    expect(storage.loadTokens(), isNotNull);
    st2.dispose();
  });

  test('网络临时故障刷新失败绝不清除本地登录令牌；只有服务端硬 401 拒绝 refresh 才清除', () async {
    // 1) 临时网络/5xx 故障
    final mem1 = MemoryStore();
    final storage1 = AppStorage(mem1);
    await storage1.saveTokens(AuthTokens(access: 'acc-1', refresh: 'ref-1'));
    await storage1.saveAuthUser(const AuthUser(id: 'u1', username: 'bob', role: 'member'));
    final flakyClient = MockClient((req) async {
      if (req.url.path.endsWith('/api/auth/me')) {
        return http.Response(jsonEncode({'error': 'expired'}), 401);
      }
      if (req.url.path.endsWith('/api/auth/refresh')) {
        throw http.ClientException('connection reset');
      }
      return http.Response('{}', 404);
    });
    final st1 = VidNestAppState(storage: storage1, api: VidNestApi(client: flakyClient));
    await st1.init();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(st1.api.tokens, isNotNull, reason: '网络异常时内存令牌不能被清空');
    expect(storage1.loadTokens(), isNotNull, reason: '网络异常时本地持久化令牌必须保留');
    expect(st1.loggedIn, isTrue, reason: '网络异常时保留本地登录用户展示');
    st1.dispose();

    // 2) 服务端明确拒绝 refresh token（401 invalid_grant）
    final mem2 = MemoryStore();
    final storage2 = AppStorage(mem2);
    await storage2.saveTokens(AuthTokens(access: 'bad-acc', refresh: 'bad-ref'));
    final hardClient = MockClient((req) async {
      if (req.url.path.endsWith('/api/auth/refresh')) {
        return http.Response(jsonEncode({'error': 'invalid_grant'}), 401);
      }
      return http.Response(jsonEncode({'error': 'unauthorized'}), 401);
    });
    final st2 = VidNestAppState(storage: storage2, api: VidNestApi(client: hardClient));
    await st2.init();
    for (var i = 0; i < 30 && storage2.loadTokens() != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(storage2.loadTokens(), isNull, reason: 'refresh token 被服务端明确作废时才清除登录态');
    expect(st2.loggedIn, isFalse);
    st2.dispose();
  });

  test('审核回归：迁移时媒体库文件写入失败绝不先瘦身 kv（不丢库），恢复可写后补写成功', () async {
    final dir = Directory('${Directory.current.path}${Platform.pathSeparator}.test_migfail_${DateTime.now().microsecondsSinceEpoch}');
    await dir.create(recursive: true);
    try {
      // 用同名目录占住 library_index.json，使原子重命名必然失败
      final blocker = Directory('${dir.path}${Platform.pathSeparator}library_index.json');
      await blocker.create(recursive: true);

      final mem = MemoryStore();
      final legacyCfg = ClientConfig(
        libraryIndex: [
          for (var i = 0; i < 3; i++)
            LibraryItem(id: 'm-$i', sourceId: 'server:ms1', path: '/m$i.mkv', name: '$i.mkv', title: '片$i', kind: 'movie'),
        ],
      );
      await mem.setString(cfgStorageKey, jsonEncode(legacyCfg.toJson()));

      final storage = AppStorage(mem, fileDir: dir);
      final loaded = await storage.loadConfigAsync();
      expect(loaded.libraryIndex.length, 3, reason: '内存仍应读到旧版完整媒体库');
      final kvRaw = mem.getString(cfgStorageKey)!;
      final kvMap = jsonDecode(kvRaw) as Map<String, dynamic>;
      expect((kvMap['library_index'] as List).length, 3, reason: '库文件写入失败时不得清掉 kv 里的旧库');
      expect(kvMap['library_external'], isNot(true), reason: '迁移未完成前不得把 kv 标记为外置空库');

      // 未就绪状态保存偏好：库文件仍写失败时不能把 kv 改成空库
      await storage.saveConfig(loaded, libraryChanged: false);
      final kvMap2 = jsonDecode(mem.getString(cfgStorageKey)!) as Map<String, dynamic>;
      expect((kvMap2['library_index'] as List).length, 3, reason: '库文件从未落盘成功前保存小配置也不得丢失媒体库');

      // 移除阻碍后可写：补写库文件并正常瘦身 kv
      await blocker.delete();
      loaded.preferences.seekSeconds = 12;
      await storage.saveConfig(loaded, libraryChanged: true);
      expect(File('${dir.path}${Platform.pathSeparator}library_index.json').existsSync(), isTrue);
      final reload = AppStorage(mem, fileDir: dir);
      final cfg2 = await reload.loadConfigAsync();
      expect(cfg2.libraryIndex.length, 3);
      expect(cfg2.preferences.seekSeconds, 12);
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  test('审核回归：独立库文件损坏时从旧版内嵌库恢复并重写，不静默丢库', () async {
    final dir = Directory('${Directory.current.path}${Platform.pathSeparator}.test_corrupt_${DateTime.now().microsecondsSinceEpoch}');
    await dir.create(recursive: true);
    try {
      File('${dir.path}${Platform.pathSeparator}library_index.json').writeAsStringSync('{not valid json');
      final mem = MemoryStore();
      final legacyCfg = ClientConfig(
        libraryIndex: [
          for (var i = 0; i < 2; i++)
            LibraryItem(id: 'c-$i', sourceId: 'server:ms1', path: '/c$i.mkv', name: '$i.mkv', title: '恢复$i', kind: 'movie'),
        ],
      );
      await mem.setString(cfgStorageKey, jsonEncode(legacyCfg.toJson()));
      final storage = AppStorage(mem, fileDir: dir);
      final loaded = await storage.loadConfigAsync();
      expect(loaded.libraryIndex.length, 2, reason: '损坏库文件应回退旧版内嵌库恢复');
      final fresh = AppStorage(mem, fileDir: dir);
      expect((await fresh.loadConfigAsync()).libraryIndex.length, 2, reason: '恢复后重写有效库文件，重启不再丢');
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  test('审核回归：云端 409 冲突拉回远端媒体库后必须落盘，不能只停留在内存', () async {
    final mem = MemoryStore();
    final storage = AppStorage(mem);
    var putCount = 0;
    final remoteItem = LibraryItem(id: 'remote-1', sourceId: 'server:ms9', path: '/r.mkv', name: 'r.mkv', title: '远端影片', kind: 'movie').toJson();
    final client = MockClient((req) async {
      if (req.method == 'GET' && req.url.path.endsWith('/api/config')) {
        return http.Response.bytes(utf8.encode(jsonEncode({
          'items': [
            {'key': 'library_index', 'version': 5, 'payload': {'items': [remoteItem]}},
          ],
        })), 200, headers: {'content-type': 'application/json'});
      }
      if (req.method == 'PUT' && req.url.path.endsWith('/api/config/preferences')) {
        putCount++;
        if (putCount == 1) return http.Response(jsonEncode({'error': 'conflict'}), 409);
        return http.Response(jsonEncode({'version': 3}), 200);
      }
      return http.Response('{}', 200);
    });
    final state = VidNestAppState(storage: storage, api: VidNestApi(client: client));
    state.api.tokens = AuthTokens(access: 'a', refresh: 'r');
    state.user = const AuthUser(id: 'u1', username: 'alice', role: 'member');
    final ok = await state.pushCloud(['preferences']);
    expect(ok, isTrue);
    expect(state.cfg.libraryIndex.any((x) => x.id == 'remote-1'), isTrue);
    // 重启后（仅从持久化加载）远端媒体库仍在
    final persisted = storage.loadConfig();
    expect(persisted.libraryIndex.any((x) => x.id == 'remote-1'), isTrue, reason: '冲突合并后的远端媒体库必须写入持久化');
  });
}
