import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';
import 'package:vidnest_tv/main.dart';

Future<VidNestAppState> _pumpTvWithLibrary(WidgetTester tester, {int count = 80}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final state = VidNestAppState(storage: AppStorage(MemoryStore()), isTv: true);
  await state.init();
  await tester.pumpWidget(VidNestTvApp(state: state));
  await tester.pumpAndSettle();
  for (var i = 0; i < count; i++) {
    state.cfg.libraryIndex.add(LibraryItem(
      id: 'it-$i',
      sourceId: 'server:ms1',
      path: 'p$i.mkv',
      name: 'p$i.mkv',
      title: '测试影片$i',
      kind: 'movie',
      rating: 8.0,
      year: 2024,
      addedAt: count - i,
      genres: ['类型${i % 6}'],
      libraryName: '片库${i % 4}',
    ));
  }
  state.notifyListeners();
  await tester.pumpAndSettle();
  return state;
}

bool _hasAncestorLabel(FocusNode? node, String label) {
  if (node == null) return false;
  if (node.debugLabel == label) return true;
  for (final a in node.ancestors) {
    if (a.debugLabel == label) return true;
  }
  return false;
}

bool _focusWithin(WidgetTester tester, Finder finder) {
  final node = Focus.of(tester.element(finder));
  final pf = FocusManager.instance.primaryFocus;
  return pf != null && (pf == node || pf.ancestors.contains(node));
}

FocusNode _innerFocusNode(WidgetTester tester, Finder focusableOrTextFinder) {
  final inside = find.descendant(of: focusableOrTextFinder, matching: find.byType(GestureDetector));
  final ctx = inside.evaluate().isNotEmpty ? tester.element(inside.first) : tester.element(focusableOrTextFinder);
  return Focus.of(ctx);
}

AnimatedSlide _topBarSlide(WidgetTester tester) {
  return tester.widget<AnimatedSlide>(
    find.ancestor(of: find.text('媒体库').first, matching: find.byType(AnimatedSlide)).first,
  );
}

void main() {
  testWidgets('退出确认改为 VidHub 同款居中紧凑卡片，左右切按钮、返回取消不退出', (WidgetTester tester) async {
    await _pumpTvWithLibrary(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('退出 VidRidge TV？'), findsOneWidget);
    expect(find.text('继续使用'), findsOneWidget);
    expect(find.text('退出应用'), findsOneWidget);

    final cardFinder = find.ancestor(of: find.text('退出 VidRidge TV？'), matching: find.byType(Container)).first;
    final cardRect = tester.getRect(cardFinder);
    expect(cardRect.width, lessThan(390), reason: '退出卡片应为紧凑宽度而非整高侧面板');
    expect(cardRect.height, lessThan(210), reason: '退出卡片高度应自适应内容而非铺满全屏');
    expect(cardRect.center.dx, closeTo(480, 8), reason: '退出卡片应水平居中');
    expect(cardRect.center.dy, closeTo(270, 8), reason: '退出卡片应垂直居中');

    // 默认聚焦安全的「继续使用」，左右键可切到绿色「退出应用」
    expect(_focusWithin(tester, find.text('继续使用')), isTrue, reason: '默认聚焦继续使用');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_focusWithin(tester, find.text('退出应用')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(_focusWithin(tester, find.text('继续使用')), isTrue);

    // 键盘返回键只关闭确认框，不退出应用
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('退出 VidRidge TV？'), findsNothing);
    expect(find.text('媒体库'), findsWidgets);
  });

  testWidgets('下滚顶栏收起不遮海报、中途按上键不抢焦点到按钮，回顶后顶栏按钮可重新聚焦', (WidgetTester tester) async {
    await _pumpTvWithLibrary(tester);
    expect(_topBarSlide(tester).offset, Offset.zero, reason: '初始在顶部顶栏应展开');

    // 主页 tab 未聚焦态透明底，选中态绿胶囊（不是一块块灰底）
    final fileTabDeco = tester.widget<AnimatedContainer>(
      find.ancestor(of: find.text('文件源').first, matching: find.byType(AnimatedContainer)).first,
    ).decoration as BoxDecoration;
    expect(fileTabDeco.color, Colors.transparent, reason: '未选中 tab 背景必须透明而非灰色块');
    final homeTabDeco = tester.widget<AnimatedContainer>(
      find.ancestor(of: find.text('媒体库').first, matching: find.byType(AnimatedContainer)).first,
    ).decoration as BoxDecoration;
    expect(homeTabDeco.color, const Color(0xFF008B56));

    // 向下滚动离开顶部：顶栏向上收起并淡出
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(_topBarSlide(tester).offset.dy, lessThan(-1), reason: '下滚后顶栏应滑出屏幕隐藏，不再遮挡海报');

    // 聚焦可见区域靠下的卡片内部 Focus 节点，连续按上键：回顶之前焦点绝不跳到顶栏按钮
    final firstRowFocusables = find.descendant(
      of: find.byType(CustomScrollView).first,
      matching: find.byType(TvFocusable),
    );
    final visibleCount = firstRowFocusables.evaluate().length;
    _innerFocusNode(tester, firstRowFocusables.at(visibleCount - 2)).requestFocus();
    await tester.pumpAndSettle();

    final scrollState = tester.state<ScrollableState>(find.descendant(
      of: find.byType(CustomScrollView).first,
      matching: find.byType(Scrollable),
    ).first);
    var nonTopSteps = 0;
    for (var i = 0; i < 8; i++) {
      final wasNotTop = scrollState.position.pixels > 80;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      if (wasNotTop) {
        nonTopSteps++;
        expect(_hasAncestorLabel(FocusManager.instance.primaryFocus, 'TvTopBarScope'), isFalse,
            reason: '按上键前未在顶部（pixels=${i}），焦点不应跳到顶栏按钮');
        if (scrollState.position.pixels > 80) {
          expect(_topBarSlide(tester).offset.dy, lessThan(-1),
              reason: '尚未回顶时按上键不应弹出顶栏遮挡海报（当前位置 ${scrollState.position.pixels}）');
        }
      }
    }
    expect(nonTopSteps, greaterThanOrEqualTo(2), reason: '测试应覆盖多次未回顶状态下的上键滚动');

    // 滚回顶部附近：顶栏自动唤回，媒体库/文件源按钮重新可获得焦点
    scrollState.position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(_topBarSlide(tester).offset, Offset.zero, reason: '回到顶部后顶栏应重新展开');

    // 在 Hero 上按上键进入顶栏作用域；文件源按钮也能正常获取焦点
    _innerFocusNode(tester, firstRowFocusables.first).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_hasAncestorLabel(FocusManager.instance.primaryFocus, 'TvTopBarScope'), isTrue,
        reason: '回顶后从 Hero 按上键应能进入顶栏按钮');

    final fileTabFocus = _innerFocusNode(tester, find.text('文件源').first);
    fileTabFocus.requestFocus();
    await tester.pumpAndSettle();
    expect(fileTabFocus.hasFocus, isTrue, reason: '下滚再回顶后「文件源」按钮仍能正常获取焦点');
  });

  testWidgets('大 Hero 未回顶时按上键先平滑滚回顶部且不抢焦点，再次按上键进顶栏', (WidgetTester tester) async {
    await _pumpTvWithLibrary(tester);
    final heroFinder = find.descendant(
      of: find.byType(CustomScrollView).first,
      matching: find.byType(TvFocusable),
    ).first;
    _innerFocusNode(tester, heroFinder).requestFocus();
    await tester.pumpAndSettle();

    // 把列表往下滚一点（Hero 仍在部分可视，但未回顶）
    final scrollState = tester.state<ScrollableState>(find.descendant(
      of: find.byType(CustomScrollView).first,
      matching: find.byType(Scrollable),
    ).first);
    scrollState.position.jumpTo(120);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(scrollState.position.pixels, lessThanOrEqualTo(1), reason: 'Hero 上按上键应先把内容滚回顶部');
    expect(_hasAncestorLabel(FocusManager.instance.primaryFocus, 'TvContentScope'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_hasAncestorLabel(FocusManager.instance.primaryFocus, 'TvTopBarScope'), isTrue,
        reason: '回到顶部后再按上键才进入顶栏');
  });

  testWidgets('设置面板打开即有行焦点，遥控器上下键可在设置行间移动，返回关闭设置', (WidgetTester tester) async {
    await _pumpTvWithLibrary(tester);

    await tester.tap(find.byIcon(Icons.settings_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('快进 / 快退间隔'), findsOneWidget);

    final pf0 = FocusManager.instance.primaryFocus;
    expect(_hasAncestorLabel(pf0, 'TvSettingsScope'), isTrue, reason: '打开设置后焦点必须落在设置面板内部');
    expect(pf0!.debugLabel, isNot('TvSettingsScope'), reason: '焦点应落在具体设置行而非容器作用域自身');

    // 连续向下移动，焦点节点持续前进且不逃离设置面板
    var prev = pf0;
    var movedCount = 0;
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final cur = FocusManager.instance.primaryFocus;
      expect(_hasAncestorLabel(cur, 'TvSettingsScope'), isTrue, reason: '设置内按方向键下第 ${i + 1} 次焦点不得逃逸到背景页');
      expect(cur, isNot(prev), reason: '设置内按方向键下应移动到下一行');
      if (cur != prev) movedCount++;
      prev = cur!;
    }
    expect(movedCount, 5);

    // 键盘返回键关闭设置（而非退出应用）
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('快进 / 快退间隔'), findsNothing);
    expect(find.text('媒体库'), findsWidgets);
  });

  testWidgets('审核回归：设置子页物理返回先回设置根页，再返回才关面板，不误弹退出确认', (WidgetTester tester) async {
    await _pumpTvWithLibrary(tester);

    await tester.tap(find.byIcon(Icons.settings_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('快进 / 快退间隔'), findsOneWidget);

    // 进入「账号与同步」子页（根页首行，无需滚动）
    await tester.tap(find.text('登录以跨设备同步'));
    await tester.pumpAndSettle();
    expect(find.text('获取云端配置'), findsOneWidget);
    expect(find.text('快进 / 快退间隔'), findsNothing);

    // 第一次物理返回：只从子页回设置根页，面板保持打开
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('快进 / 快退间隔'), findsOneWidget, reason: '子页物理返回应回到设置根页');
    expect(find.text('获取云端配置'), findsNothing);
    expect(find.text('退出 VidRidge TV？'), findsNothing);

    // 第二次物理返回：关闭设置面板，不退出应用
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('快进 / 快退间隔'), findsNothing);
    expect(find.text('退出 VidRidge TV？'), findsNothing);
    expect(find.text('媒体库'), findsWidgets);

    // 第三次物理返回：才弹退出确认
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('退出 VidRidge TV？'), findsOneWidget);
  });

  testWidgets('审核回归：页面未回顶时焦点在横向海报行近顶部按上键，不误展顶栏也不把焦点送进顶栏', (WidgetTester tester) async {
    await _pumpTvWithLibrary(tester, count: 140);
    final scrollFinder = find.descendant(
      of: find.byType(CustomScrollView).first,
      matching: find.byType(Scrollable),
    ).first;
    final scrollState = tester.state<ScrollableState>(scrollFinder);

    FocusNode? target;
    // 分段滚动查找一张贴近屏幕顶部（110~165dp）且位于横向海报行内的可聚焦卡片
    ScrollableState? horizontalScroll;
    for (var off = 420.0; off <= 1500 && target == null; off += 60) {
      scrollState.position.jumpTo(off);
      await tester.pumpAndSettle();
      for (final e in find.byType(TvFocusable).evaluate()) {
        final box = e.renderObject;
        if (box is! RenderBox || !box.hasSize) continue;
        final top = box.localToGlobal(Offset.zero).dy;
        if (top < 110 || top > 165) continue;
        ScrollableState? hs;
        e.visitAncestorElements((a) {
          if (a is StatefulElement && a.state is ScrollableState) {
            final st = a.state as ScrollableState;
            if (st.axisDirection == AxisDirection.right || st.axisDirection == AxisDirection.left) {
              hs = st;
              return false;
            }
          }
          return true;
        });
        if (hs == null) continue;
        final n = _innerFocusNode(tester, find.byWidget(e.widget));
        if (n.canRequestFocus && !n.skipTraversal) {
          target = n;
          horizontalScroll = hs;
          break;
        }
      }
    }
    expect(target, isNotNull, reason: '测试场景应在滚动后找到位于屏幕顶部附近的横向海报卡片');
    expect(horizontalScroll!.position.pixels, 0, reason: '横向海报行自身仍在起始位置（模拟被误判为 atTop 的场景）');
    expect(_topBarSlide(tester).offset.dy, lessThan(-1), reason: '下滚后顶栏应已收起');

    target!.requestFocus();
    await tester.pumpAndSettle();
    final before = scrollState.position.pixels;
    expect(before, greaterThan(180));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    // 修复前：横向 Scrollable.pixels=0 被误判为 atTop → 误展顶栏并吞掉上键
    expect(_topBarSlide(tester).offset.dy, lessThan(-1), reason: '页面未回顶时按上键不得误唤出顶栏');
    expect(_hasAncestorLabel(FocusManager.instance.primaryFocus, 'TvTopBarScope'), isFalse,
        reason: '页面未回顶时不能把焦点抢进顶栏');
  });
}
