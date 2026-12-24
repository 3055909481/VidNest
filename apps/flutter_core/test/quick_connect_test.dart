import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vidnest_core/vidnest_core.dart';

void main() {
  test('Emby/Jellyfin Quick Connect：Initiate → Connect → AuthenticateWithQuickConnect', () async {
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}${req.url.hasQuery ? '?${req.url.query}' : ''}');
      if (req.url.path == '/QuickConnect/Initiate') {
        expect(req.method, 'POST');
        expect(req.headers['X-Emby-Authorization'], contains('MediaBrowser'));
        return http.Response(jsonEncode({'Code': '7K2P9Q', 'Secret': 'qc-secret'}), 200,
            headers: {'content-type': 'application/json'});
      }
      if (req.url.path == '/QuickConnect/Connect') {
        expect(req.url.queryParameters['secret'], 'qc-secret');
        return http.Response(jsonEncode({'Authenticated': true}), 200,
            headers: {'content-type': 'application/json'});
      }
      if (req.url.path == '/Users/AuthenticateWithQuickConnect') {
        expect(jsonDecode(req.body)['Secret'], 'qc-secret');
        return http.Response(jsonEncode({
          'AccessToken': 'emby-tok',
          'User': {'Id': 'emby-u1'},
        }), 200, headers: {'content-type': 'application/json'});
      }
      return http.Response('{}', 404);
    });
    final gateway = HttpMediaServerGateway(client: client, deviceId: 'tv-dev');
    final draft = MediaServer(
        id: '', name: 'Emby · 192.168.1.10', kind: ServerKind.emby, host: '192.168.1.10', port: 8096, scheme: 'http');

    final ch = await gateway.quickConnectInitiate(draft);
    expect(ch.code, '7K2P9Q');
    expect(ch.secret, 'qc-secret');
    expect(await gateway.quickConnectPoll(draft, ch.secret), true);
    final res = await gateway.quickConnectAuthenticate(draft, ch.secret);
    expect(res.token, 'emby-tok');
    expect(res.userId, 'emby-u1');
    expect(calls, [
      'POST /QuickConnect/Initiate',
      'GET /QuickConnect/Connect?secret=qc-secret',
      'POST /Users/AuthenticateWithQuickConnect',
    ]);
  });

  test('Quick Connect 未开启时返回明确错误，待授权时 Poll 返回 false', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/QuickConnect/Initiate') return http.Response('not found', 404);
      if (req.url.path == '/QuickConnect/Connect') {
        return http.Response(jsonEncode({'Authenticated': false}), 200, headers: {'content-type': 'application/json'});
      }
      return http.Response('{}', 404);
    });
    final gateway = HttpMediaServerGateway(client: client);
    final jelly = MediaServer(
        id: '', name: 'Jellyfin', kind: ServerKind.jellyfin, host: 'nas.local', port: 8096, scheme: 'http');
    await expectLater(
      gateway.quickConnectInitiate(jelly),
      throwsA(isA<ServerException>().having((e) => e.message, 'message', contains('未开启 Quick Connect'))),
    );
    expect(await gateway.quickConnectPoll(jelly, 'sec'), false);
  });

  test('AppState 委托 Quick Connect 网关且表单保留 userId', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/QuickConnect/Initiate') {
        return http.Response(jsonEncode({'Code': '123456', 'Secret': 's'}), 200, headers: {'content-type': 'application/json'});
      }
      if (req.url.path == '/QuickConnect/Connect') {
        return http.Response(jsonEncode({'Authenticated': true}), 200, headers: {'content-type': 'application/json'});
      }
      return http.Response(jsonEncode({'AccessToken': 't', 'User': {'Id': 'u'}}), 200, headers: {'content-type': 'application/json'});
    });
    final state = VidNestAppState(
      storage: AppStorage(MemoryStore()),
      servers: HttpMediaServerGateway(client: client),
      storageGateway: _NoopStorage(),
    );
    final draft = MediaServer(id: '', name: 'E', kind: ServerKind.emby, host: 'h', port: 8096, scheme: 'http');
    final ch = await state.quickConnectStart(draft);
    expect(ch.code, '123456');
    expect(await state.quickConnectPoll(draft, ch.secret), true);
    final done = await state.quickConnectFinish(draft, ch.secret);
    expect(done.token, 't');
    expect(done.userId, 'u');
    state.dispose();

    final withUser = serverFormDraft(ServerKind.emby, {
      'host': 'http://192.168.1.10:8096',
      'auth': 'token',
      'token': 'tok',
      'userId': 'u-9',
      'sync': 'true',
    });
    expect(withUser.token, 'tok');
    expect(withUser.userId, 'u-9');
    expect(serverFormFrom(withUser)['userId'], 'u-9');
  });
}

class _NoopStorage implements StorageGateway {
  @override
  Future<int> test(FileSource source) async => 0;
  @override
  Future<List<LibraryItem>> scan(FileSource source) async => const [];
  @override
  Future<StreamTicket> streamTicket(FileSource source, LibraryItem item) async => StreamTicket(url: '', headers: const {});
}
