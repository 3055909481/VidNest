import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vidnest_core/vidnest_core.dart';

void main() {
  testWidgets('TV 登录页：默认聚焦生成二维码，方向键可移动并确认/取消，焦点自动恢复', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((req) async {
      if (req.url.path == '/api/auth/device/code') {
        return http.Response(
          jsonEncode({
            'device_code': 'dc',
            'user_code': 'ABCD-EFGH',
            'verification_uri': 'http://192.168.1.10:8080/pair',
            'verification_uri_complete': 'http://192.168.1.10:8080/pair?code=ABCD-EFGH',
            'expires_in': 300,
            'interval': 2,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (req.url.path == '/api/auth/device/token') {
        return http.Response(jsonEncode({'error': 'authorization_pending'}), 400,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('{}', 200, headers: {'content-type': 'application/json'});
    });
    final storage = AppStorage(MemoryStore());
    await storage.setServerUrl('http://192.168.1.10:8080');
    final state = VidNestAppState(
      storage: storage,
      isTv: true,
      api: VidNestApi(baseUrl: 'http://192.168.1.10:8080', client: client),
      servers: _NoopServers(),
      storageGateway: _NoopStorage(),
    );
    await tester.pumpWidget(MaterialApp(home: LoginPage(state: state, autoPreparePairOnEntry: false)));
    await tester.pumpAndSettle();

    expect(find.text('生成配对二维码'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'login-primary');

    // D-pad 上键应能离开主按钮，移动到上方控件（不再卡在输入框/无焦点）
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('login-primary'));

    // 回到底部主按钮
    for (var i = 0; i < 6 && FocusManager.instance.primaryFocus?.debugLabel != 'login-primary'; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'login-primary');

    // 遥控器确认键生成二维码，焦点自动移到「重新生成」
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'pair-regen');

    // 右方向键移到「取消」，确认键缩回生成初始态并恢复主按钮焦点
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('pair-regen'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.text('生成配对二维码'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'login-primary');
  });


  testWidgets('输入框聚焦时按方向键可离开到下方按钮并用确认键触发', (WidgetTester tester) async {
    var tapped = false;
    final ctrl = TextEditingController(text: 'http://192.168.1.10:8080');
    addTearDown(ctrl.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [
              VinField(label: '地址', controller: ctrl),
              const SizedBox(height: 20),
              VinPrimaryButton(label: '确认操作', onTap: () => tapped = true),
            ],
          ),
        ),
      ),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(tapped, true, reason: '输入框不应吞掉方向键，焦点应能移动到下方按钮并被确认键触发');
  });

  testWidgets('分段控件各选项可用遥控器左右移动并用确认键切换', (WidgetTester tester) async {
    var mode = 'login';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (ctx, setState) => VinSegmented<String>(
            options: const [VinSegmentedOption('login', '登录'), VinSegmentedOption('pair', '扫码配对')],
            value: mode,
            onChanged: (v) => setState(() => mode = v),
          ),
        ),
      ),
    ));
    // Tab / 方向键遍历到分段选项，再向右选第二个
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(mode, 'pair');
  });
}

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
