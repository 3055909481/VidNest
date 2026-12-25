import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';
import 'package:vidnest_mobile/main.dart';

MediaServer _ms(String id, String name, {bool privacy = false, bool enabled = true}) => MediaServer(
      id: id, name: name, kind: ServerKind.emby, host: 'demo-$id.example.com', port: 443, scheme: 'https',
      token: 't', syncEnabled: true, enabled: enabled, privacy: privacy, addedAt: 1,
    );

Future<VidNestAppState> _pumpServers(WidgetTester tester, {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final state = VidNestAppState(storage: AppStorage(MemoryStore()));
  await state.init();
  state.cfg.mediaServers.addAll([
    _ms('m0', '宸澄隐私甲', privacy: true), // 放在前两台，确保首屏可见，便于测试隐藏隐私开关
    _ms('m1', 'OkEmby隐私乙', privacy: true),
    _ms('m2', '这只猫emby'),
    _ms('m3', '予初（公益服）', enabled: false),
    _ms('m4', 'nayo'),
    _ms('m5', '合欢片库'),
    _ms('m6', 'Aetrix'),
    _ms('m7', '有趣的灵魂'),
  ]);
  await state.updatePreferences((p) => p.sourceFilter = 'server:m2');
  await tester.pumpWidget(VidNestApp(state: state));
  await tester.pumpAndSettle();
  await tester.tap(find.text('服务器').last);
  await tester.pumpAndSettle();
  return state;
}

void main() {
  testWidgets('手机服务器页为 VidHub 双列紧凑网格且顶栏与 ··· 七项菜单齐备可用', (WidgetTester tester) async {
    final state = await _pumpServers(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('影视服务器'), findsWidgets);

    // 一屏首屏可见卡片明显多于原来的单列大卡（应不少于 6 张），无 RenderFlex 溢出
    final grid = find.byType(GridView);
    expect(grid, findsOneWidget);
    expect(find.byType(GridView).evaluate().isNotEmpty, true);
    final visibleTitles = ['宸澄隐私甲', 'OkEmby隐私乙', '这只猫emby', '予初（公益服）', 'nayo', '合欢片库'].where((t) => find.text(t).evaluate().isNotEmpty).length;
    expect(visibleTitles, greaterThanOrEqualTo(6), reason: '双列紧凑布局首屏应至少显示 6 台服务器卡片');

    // 首页隐藏标识（予初 enabled=false）显示在卡片类型旁
    expect(find.textContaining('首页隐藏'), findsWidgets);

    // 右上角 ··· 打开七项菜单
    await tester.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await tester.pumpAndSettle();
    for (final label in ['编辑', '排序', '获取云端影视服务器', '刷新详情数据', '显示 - 详细', '隐藏观看时间', '隐藏隐私服务器']) {
      expect(find.text(label), findsOneWidget, reason: '菜单应包含 $label');
    }

    // 点击「隐藏隐私服务器」开关：隐私卡片 m0 / m1 被隐藏
    await tester.tap(find.text('隐藏隐私服务器'));
    await tester.pumpAndSettle();
    // 菜单弹层仍保持打开（开关不自动关闭菜单），再次点「隐藏隐私服务器」关闭开关前先验证 prefs
    expect(state.cfg.preferences.srvHidePrivacy, true);
    // 直接点击遮罩外部关闭弹窗菜单
    await tester.tapAt(const Offset(10, 500));
    await tester.pumpAndSettle();
    expect(find.text('宸澄隐私甲'), findsNothing);
    expect(find.text('OkEmby隐私乙'), findsNothing);
    // 非隐私的其他服务器仍正常显示
    expect(find.text('这只猫emby'), findsWidgets);

    // 重新打开菜单验证简洁模式切换：菜单项文字变为「显示 - 简洁」
    await state.updatePreferences((p) => p.srvHidePrivacy = false);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示 - 详细'));
    await tester.pumpAndSettle();
    expect(state.cfg.preferences.srvViewDetail, false);
    expect(find.text('显示 - 简洁'), findsOneWidget);
    await tester.tapAt(const Offset(10, 500));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机服务器左上角 + 弹出类型添加菜单，卡片点击弹出完整操作菜单', (WidgetTester tester) async {
    await _pumpServers(tester);
    await tester.tap(find.byIcon(Icons.add_rounded).first);
    await tester.pumpAndSettle();
    for (final label in ['Emby', 'Jellyfin', 'Plex', '飞牛私有云', '极空间影视', '绿联云影视', 'KinoFlow']) {
      expect(find.text(label).evaluate().isNotEmpty, true, reason: '类型菜单应包含 ' + label);
    }
    await tester.tapAt(const Offset(8, 700));
    await tester.pumpAndSettle();

    // 点击一张非编辑态卡片弹出底部操作菜单
    await tester.tap(find.text('这只猫emby').first);
    await tester.pumpAndSettle();
    expect(find.text('设为当前启用来源'), findsOneWidget);
    expect(find.text('取消隐私服务器标记'), findsNothing);
    expect(find.text('标记为隐私服务器'), findsOneWidget);
    expect(find.text('编辑配置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
