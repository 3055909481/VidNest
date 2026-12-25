import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:vidnest_core/vidnest_core.dart';

class _NoopServers implements MediaServerGateway {
  @override
  Future<LibraryImport> importLibrary(MediaServer ms) async => LibraryImport(server: ms, items: const []);
  @override
  Future<StreamTicket> streamTicket(MediaServer ms, LibraryItem item) async => StreamTicket(url: '', headers: const {});
  @override
  Future<ServerProbeInfo> test(MediaServer ms) async =>
      const ServerProbeInfo(protocol: 'emby', product: 'Emby', version: '', serverName: '', folders: 0, protocolInfo: '');
}

class _NoopStorage implements StorageGateway {
  @override
  Future<int> test(FileSource source) async => 0;
  @override
  Future<List<LibraryItem>> scan(FileSource source) async => const [];
  @override
  Future<StreamTicket> streamTicket(FileSource source, LibraryItem item) async => StreamTicket(url: '', headers: const {});
}

VidNestAppState _makeState(MockClient client) => VidNestAppState(
      storage: AppStorage(MemoryStore()),
      isTv: true,
      api: VidNestApi(client: client),
      servers: _NoopServers(),
      storageGateway: _NoopStorage(),
    );

Future<http.Response> deviceHandler(http.BaseRequest req, {void Function(Uri uri)? onCode}) async {
      if (req.url.path == '/api/auth/device/code') {
        onCode?.call(Uri.parse(req.url.toString()));
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'device_code': 'dc-1',
            'user_code': 'ABCD-EFGH',
            'verification_uri': '${req.url.scheme}://${req.url.host}:${req.url.port}/pair',
            'verification_uri_complete': '${req.url.scheme}://${req.url.host}:${req.url.port}/pair?code=ABCD-EFGH',
            'expires_in': 300,
            'interval': 2,
          })),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (req.url.path == '/api/auth/device/token') {
        return http.Response.bytes(utf8.encode(jsonEncode({'error': 'authorization_pending'})), 400,
            headers: {'content-type': 'application/json'});
      }
  return http.Response('{}', 200, headers: {'content-type': 'application/json'});
}

MockClient _deviceServer({void Function(Uri uri)? onCode}) =>
    MockClient((req) => deviceHandler(req, onCode: onCode));

void _tvViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  test('默认 IP 与端口保持原值（不硬编码个人私有域名，默认端口不改）', () {
    expect(VidNestAppState.defaultServerBase, 'http://127.0.0.1:8080');
    final src = File('lib/src/login_page.dart').readAsStringSync();
    expect(src.contains('flztv.bond'), isFalse);
  });

  testWidgets('TV 三个标签彼此分离：扫码配对页不放 IP 输入框，指定IP端口页才显示地址输入和测试连接', (WidgetTester tester) async {
    _tvViewport(tester);
    var keyboardCalls = 0;
    var healthCalls = 0;
    final client = MockClient((req) async {
      if (req.url.path == '/api/health') healthCalls++;
      return deviceHandler(req);
    });
    final state = _makeState(client);
    await tester.pumpWidget(MaterialApp(
      home: LoginPage(
        state: state,
        autoPreparePairOnEntry: false,
        keyboardShower: () async { keyboardCalls++; },
        discoveryFn: () async => const [],
      ),
    ));
    await tester.pumpAndSettle();

    // 默认在「扫码配对」标签：没有 IP 输入框，三个标签都在
    expect(find.text('扫码配对'), findsWidgets);
    expect(find.text('局域网发现'), findsOneWidget);
    expect(find.text('指定IP端口'), findsOneWidget);
    expect(find.byType(TextField), findsNothing, reason: '扫码配对标签不应再堆放 IP/端口输入框');
    expect(find.text('测试连接'), findsNothing, reason: '测试连接只应在指定IP端口标签内');

    // 切到「指定IP端口」标签
    await tester.tap(find.text('指定IP端口'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);

    // 输入框按 OK 弹出软键盘并全选文本
    final tf = tester.widget<TextField>(find.byType(TextField));
    tf.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(keyboardCalls, 1, reason: '在地址框按遥控器 OK 键必须请求弹出软键盘');

    // 输入框向下依次移到「测试连接」大按钮与「保存地址并去扫码配对」
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'login-test');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(healthCalls, 1, reason: '测试连接按钮可用遥控器 OK 键直接触发并发起健康检查请求');
  });

  testWidgets('局域网发现标签：自动搜索列出服务端，点选后自动跳回扫码标签生成二维码', (WidgetTester tester) async {
    _tvViewport(tester);
    final requested = <Uri>[];
    final state = _makeState(_deviceServer(onCode: requested.add));
    var searchCalls = 0;
    await tester.pumpWidget(MaterialApp(
      home: LoginPage(
        state: state,
        autoPreparePairOnEntry: false,
        keyboardShower: () async {},
        discoveryFn: () async {
          searchCalls++;
          return const [
            LanServer(name: '书房 NAS', url: 'http://192.168.1.20:8096', address: '192.168.1.20', port: 8096),
            LanServer(name: '客厅盒子服务', url: 'http://192.168.1.30:8080', address: '192.168.1.30', port: 8080),
          ];
        },
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('局域网发现'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();

    expect(searchCalls, greaterThanOrEqualTo(1), reason: '切到局域网发现标签自动搜索');
    expect(find.text('书房 NAS'), findsOneWidget);
    expect(find.text('客厅盒子服务'), findsOneWidget);

    await tester.tap(find.text('书房 NAS'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(requested, isNotEmpty);
    expect(requested.first.host, '192.168.1.20');
    expect(requested.first.port, 8096);
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    expect(find.byType(TextField), findsNothing, reason: '选完局域网服务端回到扫码标签后依然不需要输入框');
  });

  testWidgets('默认 127.0.0.1 回环地址进入扫码配对时自动局域网搜索并用真实局域网地址出码', (WidgetTester tester) async {
    _tvViewport(tester);
    final requested = <Uri>[];
    final state = _makeState(_deviceServer(onCode: requested.add));
    await tester.pumpWidget(MaterialApp(
      home: LoginPage(
        state: state,
        keyboardShower: () async {},
        discoveryFn: () async => const [
          LanServer(name: '客厅 NAS', url: 'http://192.168.1.50:8080', address: '192.168.1.50', port: 8080),
        ],
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }

    expect(requested, isNotEmpty);
    expect(requested.first.host, '192.168.1.50');
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });
}
