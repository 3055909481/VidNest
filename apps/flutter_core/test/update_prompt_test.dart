import 'dart:convert';
import 'dart:ffi' show Abi;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vidnest_core/vidnest_core.dart';

class _RecordingUpdateController extends AppUpdateController {
  _RecordingUpdateController({super.isTv});
  int confirmCalls = 0;

  @override
  Future<void> downloadAndInstall() async {
    confirmCalls++;
    phase = UpdatePhase.downloading;
    notifyListeners();
  }
}

_RecordingUpdateController _available({required bool tv}) {
  final c = _RecordingUpdateController(isTv: tv);
  c.currentVersion = '1.27.21';
  c.currentVersionCode = 1027021;
  c.latestVersion = '1.27.23';
  c.asset = const UpdateAsset(url: 'https://example.invalid/v1.27.23.apk', size: 52428800, package: 'com.vidnest.vidnest_tv', versionCode: 1027023);
  c.total = 52428800;
  c.phase = UpdatePhase.available;
  return c;
}

String _manifestJson() {
  final key = platformKeyForAbi(Abi.current(), isTv: true);
  return jsonEncode({
    'schema': 1,
    'tag': 'v9.9.9',
    'version': '9.9.9',
    'notes': '测试更新',
    'min_supported_version': '1.20.0',
    'partial': false,
    'platforms': {
      key: {
        'kind': 'apk',
        'url': 'https://example.invalid/releases/download/v9.9.9/vidnest-tv-v9.9.9-release.apk',
        'size': 1024,
        'sha256': 'aa' * 32,
        'package': 'com.vidnest.vidnest_tv',
        'version_code': 9090099,
        'signer_sha256': 'bb' * 32,
      },
    },
  });
}

void main() {
  test('autoCheck：Android TV 发现新版本只进入 available 等待确认，不再自动下载安装', () async {
    final c = AppUpdateController(isTv: true);
    c.currentVersion = '1.27.21';
    c.currentVersionCode = 1027021;
    var manifestHits = 0;
    var apkHits = 0;
    final client = MockClient((req) async {
      if (req.url.path.endsWith('update-manifest.json')) {
        manifestHits++;
        return http.Response.bytes(utf8.encode(_manifestJson()), 200, headers: {'content-type': 'application/json'});
      }
      apkHits++;
      return http.Response('should not download', 500);
    });
    await http.runWithClient(() async {
      await c.autoCheck();
    }, () => client);

    expect(manifestHits, greaterThanOrEqualTo(1));
    expect(apkHits, 0, reason: '未确认前不得自动发起 APK 下载');
    expect(c.phase, UpdatePhase.available);
    expect(c.promptVisible, isTrue);
    expect(c.showLayer, isFalse, reason: 'available 由确认弹窗呈现，不再显示底部进度卡片');
    expect(c.isTv, isTrue);
    c.dispose();
  });

  testWidgets('TV 更新确认弹窗：默认聚焦确认更新，左右切换、上下/Tab 不逃逸，返回键取消', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final c = _available(tv: true);
    var underlyingTaps = 0;
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => VinUpdateLayer(controller: c, child: child!),
      home: Scaffold(body: Center(child: ElevatedButton(onPressed: () => underlyingTaps++, child: const Text('底层按钮')))),
    ));
    await tester.pumpAndSettle();

    expect(find.text('发现新版本 v1.27.23'), findsOneWidget);
    expect(find.textContaining('当前版本 v1.27.21'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('确认更新'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'update-confirm');

    // 左右切换两个按钮
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'update-cancel');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'update-confirm');

    // 上下方向键与 Tab 都不能把焦点移出弹窗
    for (final k in [LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown]) {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'update-confirm', reason: '按 $k 后焦点必须仍在弹窗内');
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'update-cancel', reason: 'Tab 只在弹窗两个按钮间切换');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'update-confirm');

    // 底层页面被遮罩拦截，点击不会触发
    await tester.tap(find.text('底层按钮'), warnIfMissed: false);
    await tester.pump();
    expect(underlyingTaps, 0);

    // 左移到取消，按 OK：关闭弹窗且不触发更新
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(c.phase, UpdatePhase.idle);
    expect(c.confirmCalls, 0);
    expect(find.text('发现新版本 v1.27.23'), findsNothing);

    // 弹窗关闭后底层恢复正常点击
    await tester.tap(find.text('底层按钮'));
    await tester.pumpAndSettle();
    expect(underlyingTaps, 1);

    // 再次出现确认弹窗，焦点自动回到确认更新，按 OK 触发确认下载
    c.phase = UpdatePhase.available;
    c.notifyListeners();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'update-confirm');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(c.confirmCalls, 1, reason: '按 OK 触发确认更新');
    expect(c.phase, UpdatePhase.downloading);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  testWidgets('更新确认弹窗与退出弹窗同风格：紧凑深色居中卡片 + 祖母绿确认按钮', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final c = _available(tv: true);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => VinUpdateLayer(controller: c, child: child!),
      home: const Scaffold(body: Center(child: Text('首页'))),
    ));
    await tester.pumpAndSettle();

    final cardFinder = find.ancestor(of: find.text('发现新版本 v1.27.23'), matching: find.byType(Container)).first;
    final cardRect = tester.getRect(cardFinder);
    expect(cardRect.width, closeTo(360, 2));
    expect(cardRect.height, lessThan(230), reason: '更新确认卡片应为紧凑高度而非大块面板');
    expect(cardRect.center.dx, closeTo(480, 6));
    expect(cardRect.center.dy, closeTo(270, 6));

    final confirmContainer = tester.widget<AnimatedContainer>(
      find.ancestor(of: find.text('确认更新'), matching: find.byType(AnimatedContainer)).first,
    );
    final deco = confirmContainer.decoration as BoxDecoration;
    expect(deco.color, anyOf(const Color(0xFF00B574), const Color(0xFF00C67B)),
        reason: '主按钮使用与退出确认一致的祖母绿，而非旧青色或白底');

    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  testWidgets('手机更新确认弹窗：取消关闭不更新，确认更新才进入下载', (WidgetTester tester) async {
    final c = _available(tv: false);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => VinUpdateLayer(controller: c, child: child!),
      home: const Scaffold(body: Center(child: Text('首页内容'))),
    ));
    await tester.pumpAndSettle();

    expect(find.text('发现新版本 v1.27.23'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(c.phase, UpdatePhase.idle);
    expect(c.confirmCalls, 0);
    expect(find.text('发现新版本 v1.27.23'), findsNothing);

    c.phase = UpdatePhase.available;
    c.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认更新'));
    await tester.pumpAndSettle();
    expect(c.confirmCalls, 1);
    expect(c.phase, UpdatePhase.downloading);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });
}
