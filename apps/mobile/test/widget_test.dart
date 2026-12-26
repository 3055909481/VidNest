import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';
import 'package:vidnest_mobile/main.dart';

VidNestAppState _state() => VidNestAppState(storage: AppStorage(MemoryStore()));

void main() {
  testWidgets('首页空状态：不登录可用，提供添加服务器与网盘入口', (WidgetTester tester) async {
    await tester.pumpWidget(VidNestApp(state: _state()));
    await tester.pumpAndSettle();
    expect(find.text('媒体库'), findsWidgets);
    expect(find.text('开始打造你的海报墙'), findsOneWidget);
    expect(find.text('添加影视服务器'), findsOneWidget);
    expect(find.text('添加网盘 / NAS'), findsOneWidget);
    expect(find.text('设置'), findsWidgets);
  });

  testWidgets('添加服务器：类型选择 → Emby 精简表单', (WidgetTester tester) async {
    await tester.pumpWidget(VidNestApp(state: _state()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加影视服务器'));
    await tester.pumpAndSettle();
    expect(find.text('添加影视服务器'), findsWidgets);
    expect(find.text('Emby'), findsOneWidget);
    expect(find.text('Jellyfin'), findsOneWidget);
    expect(find.text('NAS 影视中心'), findsOneWidget);
    await tester.tap(find.text('Emby'));
    await tester.pumpAndSettle();
    expect(find.text('添加 Emby'), findsOneWidget);
    expect(find.text('服务器地址'), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
    expect(find.text('API 密钥'), findsNothing);
    expect(find.text('高级设置'), findsOneWidget);
    expect(find.text('保存并读取媒体库'), findsOneWidget);
  });

  testWidgets('底部导航切换到服务器与设置页', (WidgetTester tester) async {
    await tester.pumpWidget(VidNestApp(state: _state()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('服务器').last);
    await tester.pumpAndSettle();
    expect(find.text('添加你的影视服务器'), findsOneWidget);
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    expect(find.text('登录以跨设备同步'), findsOneWidget);
    expect(find.text('服务端地址'), findsOneWidget);
  });
}
