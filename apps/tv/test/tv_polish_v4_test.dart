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
  for (var i = 0; i < 70; i++) {
    state.cfg.libraryIndex.add(LibraryItem(
      id: 'v4-$i',
      sourceId: 'server:ms-ok',
      path: '/v$i.mkv',
      name: 'v$i.mkv',
      title: '影片$i',
      kind: 'movie',
      rating: 8.0,
      year: 2024,
      addedAt: 70 - i,
      genres: [['动作', '喜剧', '剧情', '悬疑'][i % 4]],
      libraryName: ['华语电影', '动画电影'][i % 2],
    ));
  }
  state.notifyListeners();
  await tester.pumpAndSettle();
  return state;
}

FocusNode _innerFocus(WidgetTester tester, Finder finder) {
  final gd = find.descendant(of: finder, matching: find.byType(GestureDetector));
  return Focus.of(tester.element(gd.evaluate().isNotEmpty ? gd.first : finder));
}

bool _inLabel(FocusNode? node, String label) {
  for (var cur = node; cur != null; cur = cur.parent) {
    if (cur.debugLabel == label) return true;
  }
  return false;
}

Color? _tabPillColor(WidgetTester tester, String label) {
  final c = tester.widget<AnimatedContainer>(
    find.ancestor(of: find.text(label).first, matching: find.byType(AnimatedContainer)).first,
  );
  return (c.decoration as BoxDecoration?)?.color;
}

void main() {
  testWidgets('纯遥控器按键（不调用 requestFocus）：顶栏四主 tab、首页/收藏、媒体库/文件源均可聚焦并打开', (WidgetTester tester) async {
    await _pumpTv(tester);

    // 顶栏为与 Windows 一致的三行布局，首页/收藏位于主 tab 下一行
    final rTab = tester.getRect(find.text('媒体库').first);
    final rSub = tester.getRect(find.text('首页').first);
    expect(rSub.top, greaterThanOrEqualTo(rTab.bottom - 1));

    // 初始在内容首行，按上键进入顶栏
    expect(_inLabel(FocusManager.instance.primaryFocus, 'TvContentScope'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_inLabel(FocusManager.instance.primaryFocus, 'TvTopBarScope'), isTrue, reason: '首屏按上键应进入顶栏');

    // 按方向键移动到「文件源」并 OK 打开：最多按 4 次下进入主 tab 行后，再用左右键切到文件源
    for (var i = 0; i < 4 && !_inLabel(FocusManager.instance.primaryFocus, 'TvTopBarScope'); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
    }
    for (var i = 0; i < 4; i++) {
      final f = FocusManager.instance.primaryFocus;
      final isMainTab = ['媒体库', '发现', '文件源', '影视服务器'].any((t) => f == _innerFocus(tester, find.text(t).first));
      if (isMainTab) break;
      if (_inLabel(f, 'TvContentScope')) break; // 不应直接掉回内容区
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    final mainTabNow = FocusManager.instance.primaryFocus;
    expect(['媒体库', '发现', '文件源', '影视服务器'].any((t) => mainTabNow == _innerFocus(tester, find.text(t).first)), isTrue,
        reason: '顶栏按上/下键应能聚焦到主 tab 行');

    // 左右移动到「文件源」
    for (var i = 0; i < 5 && FocusManager.instance.primaryFocus != _innerFocus(tester, find.text('文件源').first); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    expect(FocusManager.instance.primaryFocus, _innerFocus(tester, find.text('文件源').first), reason: '右移应能聚焦文件源');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    const greenPills = [Color(0xFF008B56), Color(0xFF00A468)];
    expect(greenPills.contains(_tabPillColor(tester, '文件源')), isTrue, reason: 'OK 后「文件源」切换为激活绿胶囊');

    // 物理返回回媒体库首页
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(greenPills.contains(_tabPillColor(tester, '媒体库')), isTrue);

    // 顶栏从「媒体库」按下到子页签行并切换收藏
    // 先用上键进顶栏
    if (!_inLabel(FocusManager.instance.primaryFocus, 'TvTopBarScope')) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
    }
    // 若不在媒体库，左右移回媒体库
    for (var i = 0; i < 5 && FocusManager.instance.primaryFocus != _innerFocus(tester, find.text('媒体库').first); i++) {
      if (_inLabel(FocusManager.instance.primaryFocus, 'TvContentScope')) break;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
    }
    expect(FocusManager.instance.primaryFocus, _innerFocus(tester, find.text('媒体库').first));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, anyOf(
      _innerFocus(tester, find.text('首页').first),
      _innerFocus(tester, find.text('收藏').first),
    ), reason: '媒体库按 Down 能到首页/收藏');
  });

  testWidgets('纯方向键上下浏览海报行：聚焦卡不被行裁切、不压分类标题，顶栏回顶后可再聚焦', (WidgetTester tester) async {
    await _pumpTv(tester);
    final scrollPos = tester.state<ScrollableState>(find.descendant(
      of: find.byType(CustomScrollView).first,
      matching: find.byType(Scrollable),
    ).first).position;

    // 从 Hero 纯按 Down 往下浏览 10 步
    for (var i = 0; i < 10; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();

      // 若当前焦点在海报卡上，校验卡片完整落在行视口内且不压上下分类标题
      final pfCtx = FocusManager.instance.primaryFocus?.context;
      if (pfCtx != null && pfCtx.mounted) {
        TvPosterCard? cardWidget;
        pfCtx.visitAncestorElements((el) {
          if (el.widget is TvPosterCard) {
            cardWidget = el.widget as TvPosterCard;
            return false;
          }
          return true;
        });
        if (cardWidget != null) {
          final cardRect = tester.getRect(find.byWidget(cardWidget!));
          final hList = find.ancestor(of: find.byWidget(cardWidget!), matching: find.byType(Scrollable)).first;
          final hRect = tester.getRect(hList);
          expect(cardRect.top, greaterThanOrEqualTo(hRect.top - 0.5), reason: '聚焦卡顶部不被行裁切（第 $i 步）');
          expect(cardRect.bottom, lessThanOrEqualTo(hRect.bottom + 0.5), reason: '聚焦卡底部不超出行范围（第 $i 步）');
        }
      }
      expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()), reason: '方向键移动焦点不应停在容器 Scope 上');
    }
    expect(scrollPos.pixels, greaterThan(100), reason: '按 Down 10 步后内容已向下滚动');
    expect(tester.widget<AnimatedSlide>(
      find.ancestor(of: find.text('媒体库').first, matching: find.byType(AnimatedSlide)).first,
    ).offset.dy, lessThan(-1), reason: '下滚后顶栏收起不遮海报');

    // 纯按 Up 往回滚：未回顶前焦点绝不跳进顶栏
    for (var i = 0; i < 16 && scrollPos.pixels > 20; i++) {
      final before = scrollPos.pixels;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      if (before > 80) {
        expect(_inLabel(FocusManager.instance.primaryFocus, 'TvTopBarScope'), isFalse,
            reason: '未回顶时按 Up（起始位置 $before）焦点不应跳进顶栏');
      }
    }
    // 已在顶部附近（<=72 顶栏已自动展开）：把 Hero 聚焦或再按 Up 可进入顶栏
    expect(scrollPos.pixels, lessThanOrEqualTo(25), reason: '按 Up 应能滚回顶部');
    if (!_inLabel(FocusManager.instance.primaryFocus, 'TvTopBarScope')) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
    }
    expect(_inLabel(FocusManager.instance.primaryFocus, 'TvTopBarScope'), isTrue, reason: '回顶后顶栏按钮可重新获取焦点');
  });
}
