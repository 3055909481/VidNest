import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';
import 'package:vidnest_tv/main.dart';

void main() {
  testWidgets('TV 首页空状态：10 尺布局与入口', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = VidNestAppState(storage: AppStorage(MemoryStore()));
    await tester.pumpWidget(VidNestTvApp(state: state));
    await tester.pumpAndSettle();
    expect(find.text('媒体库'), findsWidgets);
    expect(find.text('打造你的家庭影院'), findsOneWidget);
    expect(find.text('添加影视服务器'), findsOneWidget);
    expect(find.text('添加网盘 / NAS'), findsOneWidget);
    expect(find.textContaining('添加 Emby / Jellyfin / Plex 影视服务器'), findsOneWidget);
  });

  testWidgets('TV 切换到影视服务器与设置', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = VidNestAppState(storage: AppStorage(MemoryStore()));
    await tester.pumpWidget(VidNestTvApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('影视服务器').first);
    await tester.pumpAndSettle();
    expect(find.text('还没有影视服务器'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.settings_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('登录以跨设备同步'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('清理媒体库缓存'), 120.0, scrollable: find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)));
    await tester.pumpAndSettle();
    expect(find.text('清理媒体库缓存'), findsOneWidget);
  });
}
