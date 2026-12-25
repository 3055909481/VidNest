import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';

void main() {
  test('discoverLanServers 无服务端应答时按超时时间有界返回、空列表不抛异常且并发可重复调用', () async {
    final sw = Stopwatch()..start();
    final results = await Future.wait([
      discoverLanServers(udpPort: 45991, timeout: const Duration(milliseconds: 300), targets: [InternetAddress('127.0.0.1')]),
      discoverLanServers(udpPort: 45991, timeout: const Duration(milliseconds: 300), targets: [InternetAddress('127.0.0.1')]),
    ]);
    sw.stop();
    expect(results.every((r) => r is List), isTrue);
    expect(sw.elapsedMilliseconds, lessThan(3000), reason: '扫描在超时后及时收尾关闭 socket，不会无限卡住');
  });

  testWidgets('TV 指定IP端口：输入框使用通用 text 键盘类型，OK/Enter 各触发一次软键盘请求', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final st = VidNestAppState(storage: AppStorage(MemoryStore()), isTv: true);
    await st.init();
    var keyboardCalls = 0;
    await tester.pumpWidget(MaterialApp(
      home: LoginPage(state: st, autoPreparePairOnEntry: false, keyboardShower: () async { keyboardCalls++; }),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('指定IP端口').first);
    await tester.pumpAndSettle();

    final tf = tester.widget<TextField>(find.byType(TextField).first);
    expect(tf.keyboardType, TextInputType.text, reason: '电视端 URL 专用键盘在部分输入法下不弹，应使用通用 text 键盘');

    tf.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(keyboardCalls, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(keyboardCalls, 2, reason: 'Enter 键也应触发一次（且仅一次）键盘请求');
    expect(st, isNotNull);
  });

  testWidgets('TV 局域网发现：即使底层扫描 Promise 永远不完成，7 秒硬超时后界面也自动解除忙碌可重试', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final st = VidNestAppState(storage: AppStorage(MemoryStore()), isTv: true);
    await st.init();
    final neverDone = Completer<List<LanServer>>().future;
    await tester.pumpWidget(MaterialApp(
      home: LoginPage(
        state: st,
        autoPreparePairOnEntry: false,
        discoveryFn: () => neverDone,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('局域网发现').first);
    await tester.pump(); // 不用 pumpAndSettle（忙碌动画 infinite 会把假时钟直接推过超时阈值）
    expect(find.text('正在搜索局域网…'), findsOneWidget, reason: '开始搜索后按钮显示忙碌中');

    // 假时钟推进 8 秒（超过 7 秒硬超时），Promise 虽未完成，UI 也必须自动复位且不会异常
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    expect(find.text('正在搜索局域网…'), findsNothing, reason: '超时后 busy 状态必须复位，不能永久卡死在搜索中');
    expect(find.text('重新搜索局域网'), findsOneWidget, reason: '超时后按钮恢复为可点击重新搜索');
  });
}
