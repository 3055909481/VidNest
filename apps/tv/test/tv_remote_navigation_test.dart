import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';
import 'package:vidnest_tv/main.dart';

Future<VidNestAppState> _pumpTv(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final state = VidNestAppState(storage: AppStorage(MemoryStore()));
  await state.init();
  await tester.pumpWidget(VidNestTvApp(state: state));
  await tester.pumpAndSettle();
  for (var i = 0; i < 30; i++) {
    state.cfg.libraryIndex.add(LibraryItem(
      id: 'it-$i', sourceId: 'server:ms1', path: 'p$i.mkv', name: '影片$i.mkv',
      title: '测试影片$i', kind: 'movie', rating: 8.0, year: 2024, addedAt: i, genres: ['剧情'],
    ));
  }
  await state.updatePreferences((p) => p.rate = 1.0);
  await tester.pumpAndSettle();
  return state;
}

bool _inTopBar(FocusNode? node) {
  var cur = node;
  while (cur != null) {
    if (cur.debugLabel == 'TvTopBarScope') return true;
    cur = cur.parent;
  }
  return false;
}

bool _inContent(FocusNode? node) {
  var cur = node;
  while (cur != null) {
    if (cur.debugLabel == 'TvContentScope') return true;
    cur = cur.parent;
  }
  return false;
}

void main() {
  testWidgets('TV 物理返回键：设置页返回关闭设置不退出；首页返回弹退出确认可取消', (WidgetTester tester) async {
    await _pumpTv(tester);

    // 点顶栏「设置」打开左侧同侧设置面板
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    expect(find.text('快进 / 快退间隔'), findsOneWidget, reason: '设置面板已打开');

    // 模拟 Android TV 系统物理返回（handlePopRoute，非键盘 goBack 事件）
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('快进 / 快退间隔'), findsNothing, reason: '物理返回应只关闭设置面板回到原页');
    expect(find.text('设置'), findsWidgets, reason: '应用仍正常在前台未退出');

    // 在首页按物理返回：应弹确认退出弹窗，不直接退出
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('退出 VidRidge TV？'), findsOneWidget, reason: '首页物理返回应弹确认退出框而非直接退出');
    expect(find.text('退出应用'), findsOneWidget);
    expect(find.text('继续使用'), findsOneWidget);

    // 选择「继续使用」取消退出
    await tester.tap(find.text('继续使用'));
    await tester.pumpAndSettle();
    expect(find.text('退出 VidRidge TV？'), findsNothing, reason: '取消后确认框关闭');
    expect(find.text('设置'), findsWidgets);
  });

  testWidgets('TV 遥控器上下键在顶栏与内容区双向移动，且顶栏合并两行不重叠', (WidgetTester tester) async {
    await _pumpTv(tester);

    FocusScopeNode? findScopeNode(String label) {
      FocusScopeNode? found;
      void visit(FocusNode n) {
        if (n is FocusScopeNode && n.debugLabel == label) found = n;
        for (final c in n.children) visit(c);
      }
      visit(FocusManager.instance.rootScope);
      return found;
    }

    final topScope = findScopeNode('TvTopBarScope')!;
    final contentScope = findScopeNode('TvContentScope')!;
    expect(topScope, isNotNull);
    expect(contentScope, isNotNull);

    // 顶栏聚焦「设置」按钮
    void focusSettings(FocusNode n) {
      if (n.context != null && n.context!.findRenderObject() != null) {
        final ro = n.context!.findRenderObject();
        if (ro is RenderBox && ro.size.height < 80) { n.requestFocus(); return; }
      }
      for (final c in n.children) focusSettings(c);
    }
    // 直接请求顶栏 Scope 使其恢复内部子焦点，然后按方向键下进入内容
    topScope.requestFocus();
    await tester.pumpAndSettle();
    expect(_inTopBar(FocusManager.instance.primaryFocus), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_inContent(FocusManager.instance.primaryFocus), isTrue, reason: '顶栏按方向键下应进入下方内容区');

    // 将焦点精准请求到 Hero 的 TvFocusable（CustomScrollView 中第一个 TvFocusable 即 Hero）
    final heroTvElement = tester.element(find.descendant(of: find.byType(CustomScrollView).first, matching: find.byType(TvFocusable)).first);
    Focus.of(heroTvElement).requestFocus();
    await tester.pumpAndSettle();
    expect(_inContent(FocusManager.instance.primaryFocus), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_inTopBar(FocusManager.instance.primaryFocus), isTrue, reason: 'Hero 上按方向键上应回到顶栏按钮');

    // 顶栏布局：主 tab 与子 tab 同行且互不重叠
    final rTab = tester.getRect(find.text('媒体库').first);
    final subFinder = find.text('首页').evaluate().isNotEmpty ? find.text('首页') : find.text('收藏');
    final rSub = tester.getRect(subFinder.first);
    expect((rTab.center.dy - rSub.center.dy).abs(), lessThan(6), reason: '主 tab 与子 tab 同一行');
    expect(rTab.overlaps(rSub), isFalse, reason: '主 tab 与子 tab 不重叠');
  });
}
