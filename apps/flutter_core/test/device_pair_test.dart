import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vidnest_core/vidnest_core.dart';

void main() {
  group('设备码配对 API', () {
    test('requestDeviceCode 解析短码与二维码链接，pollDeviceToken 处理待授权与成功', () async {
      var polls = 0;
      final bodies = <String>[];
      final client = MockClient((req) async {
        bodies.add('${req.method} ${req.url.path}?${req.url.query}');
        if (req.url.path == '/api/auth/device/code') {
          return http.Response(jsonEncode({
            'device_code': 'dev-secret',
            'user_code': 'ABCD-EFGH',
            'verification_uri': 'http://192.168.1.10:8080/pair',
            'verification_uri_complete': 'http://192.168.1.10:8080/pair?code=ABCD-EFGH',
            'expires_in': 300,
            'interval': 2,
          }), 200);
        }
        if (req.url.path == '/api/auth/device/token') {
          polls += 1;
          if (polls == 1) {
            return http.Response(jsonEncode({'error': 'authorization_pending'}), 400);
          }
          return http.Response(jsonEncode({
            'access_token': 'acc',
            'refresh_token': 'ref',
            'user': {'id': 'u1', 'username': 'alice', 'role': 'member'},
          }), 200);
        }
        return http.Response('{}', 404);
      });
      final api = VidNestApi(baseUrl: 'http://192.168.1.10:8080', client: client);
      final ch = await api.requestDeviceCode(deviceName: '客厅电视', platform: 'android-tv', deviceId: 'tv-1');
      expect(ch.deviceCode, 'dev-secret');
      expect(ch.userCode, 'ABCD-EFGH');
      expect(ch.verificationUriComplete, 'http://192.168.1.10:8080/pair?code=ABCD-EFGH');
      expect(ch.expiresIn, 300);
      expect(ch.interval, 2);

      expect(await api.pollDeviceToken(ch.deviceCode), isNull);
      final res = await api.pollDeviceToken(ch.deviceCode);
      expect(res, isNotNull);
      expect(res!.tokens.access, 'acc');
      expect(res.tokens.refresh, 'ref');
      expect(res.user.username, 'alice');
      expect(bodies.where((b) => b.startsWith('GET /api/auth/device/token?device_code=dev-secret')).length, 2);
    });

    test('approveDeviceCode 与 inspectDeviceCode 请求路径与参数正确', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}?${req.url.query} ${req.body}');
        if (req.url.path == '/api/auth/device/inspect') {
          return http.Response.bytes(utf8.encode(jsonEncode({
            'user_code': 'ABCD-EFGH',
            'device_name': '客厅电视',
            'platform': 'android-tv',
            'status': 'pending',
            'expires_in': 290,
          })), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }
        return http.Response.bytes(utf8.encode(jsonEncode({'approved': true, 'device_name': '客厅电视', 'platform': 'android-tv'})),
            200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
      final api = VidNestApi(baseUrl: 'http://nas:8080', client: client)..tokens = AuthTokens(access: 'web-acc', refresh: 'web-ref');
      final info = await api.inspectDeviceCode('ABCD-EFGH');
      expect(info['device_name'], '客厅电视');
      final out = await api.approveDeviceCode('ABCD-EFGH');
      expect(out['approved'], true);
      expect(calls[0], contains('GET /api/auth/device/inspect?user_code=ABCD-EFGH'));
      expect(calls[1], contains('POST /api/auth/device/approve? {"user_code":"ABCD-EFGH","deny":false}'));
    });
  });

  group('扫码配对登录状态', () {
    test('loginWithDeviceCode 保存令牌、注册设备并拉取云端配置', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path == '/api/auth/device/token') {
          return http.Response(jsonEncode({
            'access_token': 'tv-acc',
            'refresh_token': 'tv-ref',
            'user': {'id': 'u1', 'username': 'alice', 'role': 'member'},
          }), 200);
        }
        if (req.url.path == '/api/sync/devices') {
          return http.Response(jsonEncode({'id': 'd', 'name': '客厅电视', 'platform': 'android-tv'}), 200);
        }
        if (req.url.path == '/api/config' && req.method == 'GET') {
          return http.Response(jsonEncode({'items': []}), 200);
        }
        if (req.url.path.startsWith('/api/config/')) {
          return http.Response(jsonEncode({'key': req.url.pathSegments.last, 'version': 1, 'payload': {}}), 200);
        }
        return http.Response('{}', 200);
      });
      final storage = AppStorage(MemoryStore());
      final api = VidNestApi(client: client);
      final state = VidNestAppState(
        storage: storage,
        isTv: true,
        api: api,
        servers: _NoopServers(),
        storageGateway: _NoopStorage(),
      );
      await state.init();
      await state.loginWithDeviceCode('dev-secret', deviceName: '客厅电视');
      expect(state.loggedIn, true);
      expect(state.user!.username, 'alice');
      expect(storage.loadTokens()!.access, 'tv-acc');
      expect(calls, contains('GET /api/auth/device/token'));
      expect(calls, contains('POST /api/sync/devices'));
      expect(calls.where((c) => c.startsWith('PUT /api/config/')).length, syncKeys.length);
      state.dispose();
    });

    test('等待授权时 loginWithDeviceCode 抛 authorization_pending', () async {
      final client = MockClient((req) async => http.Response(jsonEncode({'error': 'authorization_pending'}), 400));
      final api = VidNestApi(client: client);
      // pollDeviceToken 对待授权返回 null，不抛异常
      expect(await api.pollDeviceToken('dev-secret'), isNull);
      final state = VidNestAppState(
        storage: AppStorage(MemoryStore()),
        isTv: true,
        api: api,
        servers: _NoopServers(),
        storageGateway: _NoopStorage(),
      );
      await state.init();
      await expectLater(state.loginWithDeviceCode('dev-secret'), throwsA(isA<ApiException>()));
      expect(state.loggedIn, false);
      state.dispose();
    });
  });

  group('局域网服务器发现', () {
    test('parseLanDiscoveryReply 解析应答并拒绝无关数据', () {
      final s = parseLanDiscoveryReply(utf8.encode(jsonEncode({
        'service': 'vidnest',
        'type': 'discovery_response',
        'name': '书房 NAS',
        'version': 'v1.27.5',
        'http_port': 8098,
        'scheme': 'http',
        'auth_required': true,
      })), '192.168.1.20');
      expect(s, isNotNull);
      expect(s!.name, '书房 NAS');
      expect(s.url, 'http://192.168.1.20:8098');
      expect(s.port, 8098);
      expect(parseLanDiscoveryReply(utf8.encode('not json'), '192.168.1.20'), isNull);
      expect(parseLanDiscoveryReply(utf8.encode(jsonEncode({'service': 'other'})), '192.168.1.20'), isNull);
    });

    test('discoverLanServers 广播探测并解析真实 UDP 应答', () async {
      final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final sub = server.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? dg;
        while ((dg = server.receive()) != null) {
          if (utf8.decode(dg!.data) == lanProbePayload) {
            server.send(
              utf8.encode(jsonEncode({
                'service': 'vidnest',
                'type': 'discovery_response',
                'name': '客厅 VidNest',
                'version': 'v1.27.5',
                'http_port': 8098,
                'scheme': 'http',
                'auth_required': true,
              })),
              dg.address,
              dg.port,
            );
          }
        }
      });
      addTearDown(() async {
        await sub.cancel();
        server.close();
      });
      final list = await discoverLanServers(
        udpPort: server.port,
        timeout: const Duration(milliseconds: 700),
        targets: [InternetAddress.loopbackIPv4],
      );
      expect(list.length, 1);
      expect(list.first.name, '客厅 VidNest');
      expect(list.first.url, 'http://127.0.0.1:8098');
      expect(list.first.version, 'v1.27.5');
    });
  });
}

class _NoopServers implements MediaServerGateway {
  @override
  Future<LibraryImport> importLibrary(MediaServer ms) async => LibraryImport(server: ms, items: const []);
  @override
  Future<StreamTicket> streamTicket(MediaServer ms, LibraryItem item) async => StreamTicket(url: '', headers: const {});
  @override
  Future<ServerProbeInfo> test(MediaServer ms) async => const ServerProbeInfo(
      protocol: 'emby', product: 'Emby', version: '', serverName: '', folders: 0, protocolInfo: '');
}

class _NoopStorage implements StorageGateway {
  @override
  Future<int> test(FileSource source) async => 0;
  @override
  Future<List<LibraryItem>> scan(FileSource source) async => const [];
  @override
  Future<StreamTicket> streamTicket(FileSource source, LibraryItem item) async => StreamTicket(url: '', headers: const {});
}
