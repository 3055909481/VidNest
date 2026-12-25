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
  final state = VidNestAppState(storage: AppStorage(MemoryStore()), isTv: true);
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

  testWidgets('TV 遥控器上下键在顶栏与内容区双向移动，顶栏主 tab 与子 tab 分行对齐 Windows 不重叠', (WidgetTester tester) async {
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
    // 顶栏内逐行下移动：行1动作 → 行2主导航 → 行3首页/收藏 → 内容区
    FocusNode innerOfText(String text) {
      final f = find.descendant(of: find.text(text).first, matching: find.byType(GestureDetector));
      return Focus.of(tester.element(f.evaluate().isNotEmpty ? f.first : find.text(text).first));
    }

    innerOfText('设置').requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_inTopBar(FocusManager.instance.primaryFocus), isTrue, reason: '行1按下键应先进入主导航行而非直接跳过');
    final mainTabFocused = ['媒体库', '发现', '文件源', '影视服务器'].any((t) => innerOfText(t) == FocusManager.instance.primaryFocus);
    expect(mainTabFocused, isTrue, reason: '行1按下键应聚焦到媒体库/发现/文件源/影视服务器之一');

    // 聚焦到「媒体库」再按一次下，应能到达「首页/收藏」子页签行
    innerOfText('媒体库').requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(innerOfText('首页').hasFocus || innerOfText('收藏').hasFocus, isTrue, reason: '媒体库下按方向键下应到首页/收藏子页签');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_inContent(FocusManager.instance.primaryFocus), isTrue, reason: '子页签行再按方向键下应进入下方内容区');

    // 将焦点精准请求到 Hero 的 TvFocusable（CustomScrollView 中第一个 TvFocusable 即 Hero）
    final heroTvElement = tester.element(find.descendant(of: find.byType(CustomScrollView).first, matching: find.byType(TvFocusable)).first);
    Focus.of(heroTvElement).requestFocus();
    await tester.pumpAndSettle();
    expect(_inContent(FocusManager.instance.primaryFocus), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_inTopBar(FocusManager.instance.primaryFocus), isTrue, reason: 'Hero 上按方向键上应回到顶栏按钮');

    // 顶栏布局：与 Windows 一致——第 2 行主 tab（媒体库/发现/文件源/影视服务器），第 3 行独立「首页/收藏」，互不重叠
    final rTab = tester.getRect(find.text('媒体库').first);
    final subFinder = find.text('首页').evaluate().isNotEmpty ? find.text('首页') : find.text('收藏');
    final rSub = tester.getRect(subFinder.first);
    expect(rSub.top, greaterThanOrEqualTo(rTab.bottom - 1), reason: '首页/收藏位于主 tab 下一行');
    expect(rTab.overlaps(rSub), isFalse, reason: '主 tab 与子 tab 不重叠');
    // 顶部主导航包含「发现」，与 Windows 四个主 tab 一致
    expect(find.text('发现'), findsOneWidget);
  });

  testWidgets('审核回归：重建后作用域方向键处理器不丢失，切到服务器页按上键回顶栏、下键进入可见服务器页焦点', (WidgetTester tester) async {
    final state = await _pumpTv(tester);

    FocusScopeNode? findScopeNode(String label) {
      FocusScopeNode? found;
      void visit(FocusNode n) {
        if (n is FocusScopeNode && n.debugLabel == label) found = n;
        for (final c in n.children) visit(c);
      }
      visit(FocusManager.instance.rootScope);
      return found;
    }

    // 触发父组件重建多次（notifyListeners → AnimatedBuilder 重建 FocusScope），验证 onKeyEvent 没被覆盖为 null
    for (var i = 0; i < 3; i++) {
      await state.updatePreferences((p) => p.rate = 1.0 + i * 0.1);
      await tester.pumpAndSettle();
    }
    final topScope = findScopeNode('TvTopBarScope')!;
    final contentScope = findScopeNode('TvContentScope')!;
    expect(topScope.onKeyEvent, isNotNull, reason: 'FocusScope 重建后顶栏方向键处理不能丢');
    expect(contentScope.onKeyEvent, isNotNull, reason: 'FocusScope 重建后内容区方向键处理不能丢');

    // 切换前记录首页 CustomScrollView 元素（切走后该页在 IndexedStack 中隐藏）
    final homeScroll = tester.element(find.byType(CustomScrollView).first);

    // 切到「影视服务器」页：顶栏按下键应进入当前可见页的焦点，而不是 IndexedStack 里隐藏的首页卡片
    await tester.tap(find.text('影视服务器').first);
    await tester.pumpAndSettle();
    topScope.requestFocus();
    await tester.pumpAndSettle();
    expect(_inTopBar(FocusManager.instance.primaryFocus), isTrue);

    // 非首页顶栏为两行（动作行 + 主 tab 行），最多按 3 次下到达内容区
    for (var i = 0; i < 3 && !_inContent(FocusManager.instance.primaryFocus); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    final focused = FocusManager.instance.primaryFocus;
    expect(_inContent(focused), isTrue, reason: '顶栏按下键应进入服务器页内容区');

    // 断言焦点不在隐藏的首页 CustomScrollView 子树中
    var inHiddenHome = false;
    (focused!.context! as Element).visitAncestorElements((ancestor) {
      if (identical(ancestor, homeScroll)) {
        inHiddenHome = true;
        return false;
      }
      return true;
    });
    expect(inHiddenHome, isFalse, reason: '焦点不能落到被隐藏的首页子树');

    // 再按上键应回到顶栏上次停留的按钮
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_inTopBar(FocusManager.instance.primaryFocus), isTrue);
  });

  testWidgets('审核回归：非首页 tab 物理返回先回媒体库首页，不弹退出确认', (WidgetTester tester) async {
    await _pumpTv(tester);
    await tester.tap(find.text('文件源').first);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('退出 VidRidge TV？'), findsNothing, reason: '子页面返回应先回首页而不是退出确认');
    expect(find.text('媒体库'), findsWidgets);
  });

  testWidgets('审核回归：更新确认弹窗打开时物理返回等同取消，不触发退出确认', (WidgetTester tester) async {
    final state = await _pumpTv(tester);
    state.updater.currentVersion = '1.27.21';
    state.updater.currentVersionCode = 1027021;
    state.updater.latestVersion = '9.9.9';
    state.updater.asset = const UpdateAsset(url: 'https://example.invalid/a.apk', size: 52428800, versionCode: 9090099);
    state.updater.total = 52428800;
    state.updater.phase = UpdatePhase.available;
    state.updater.notifyListeners();
    await tester.pumpAndSettle();

    expect(find.text('发现新版本 v9.9.9'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('确认更新'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'update-confirm', reason: 'TV 弹窗默认聚焦确认更新');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 v9.9.9'), findsNothing, reason: '物理返回应取消更新弹窗');
    expect(find.text('退出 VidRidge TV？'), findsNothing, reason: '取消更新弹窗不能误弹退出确认');
    expect(state.updater.phase, UpdatePhase.idle);
  });
}
