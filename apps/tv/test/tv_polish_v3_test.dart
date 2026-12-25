import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';
import 'package:vidnest_tv/main.dart';

Future<VidNestAppState> _pumpTv(WidgetTester tester, {MemoryStore? store, bool seedItems = true}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final state = VidNestAppState(storage: AppStorage(store ?? MemoryStore()), isTv: true);
  await state.init();
  await tester.pumpWidget(VidNestTvApp(state: state));
  await tester.pumpAndSettle();
  if (seedItems) {
    for (var i = 0; i < 60; i++) {
      state.cfg.libraryIndex.add(LibraryItem(
        id: 'v3-it-$i',
        sourceId: 'server:ms-ok',
        path: '/v$i.mkv',
        name: 'v$i.mkv',
        title: '测试影片$i',
        kind: 'movie',
        rating: 8.5,
        year: 2024,
        addedAt: 60 - i,
        genres: [['动作', '喜剧', '剧情'][i % 3]],
      ));
    }
    state.notifyListeners();
    await tester.pumpAndSettle();
  }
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

void main() {
  testWidgets('进软件初始焦点在内容首行而非全屏 Scope；遥控器可逐行到达主 tab 与首页/收藏及媒体库/文件源', (WidgetTester tester) async {
    final state = await _pumpTv(tester);

    // 1) 初始焦点是具体子卡片而非 FocusScopeNode，滚动位置在最顶端（不会一下跳到很下面）
    final pf0 = FocusManager.instance.primaryFocus;
    expect(pf0, isNotNull);
    expect(pf0, isNot(isA<FocusScopeNode>()));
    expect(_inLabel(pf0, 'TvContentScope'), isTrue);
    final verticalPos = tester.state<ScrollableState>(find.descendant(
      of: find.byType(CustomScrollView).first,
      matching: find.byType(Scrollable),
    ).first).position.pixels;
    expect(verticalPos, lessThan(5));

    // 2) 顶栏四主 tab 左右键依次可达：媒体库 → 发现 → 文件源 → 影视服务器
    final order = ['媒体库', '发现', '文件源', '影视服务器'];
    _innerFocus(tester, find.text('媒体库').first).requestFocus();
    await tester.pumpAndSettle();
    for (var i = 1; i < order.length; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, _innerFocus(tester, find.text(order[i]).first),
          reason: '右移第 $i 步应聚焦「${order[i]}」');
    }

    // 3) 媒体库按 Down 可到首页/收藏，首页/收藏按 Down 可到内容区，内容按 Up 回顶可回顶栏
    _innerFocus(tester, find.text('媒体库').first).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, anyOf(
      _innerFocus(tester, find.text('首页').first),
      _innerFocus(tester, find.text('收藏').first),
    ));

    // 选择「收藏」按 OK 切换并持久化 homeFav，再切回首页
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    _innerFocus(tester, find.text('收藏').first).requestFocus();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_inLabel(FocusManager.instance.primaryFocus, 'TvContentScope'), isTrue, reason: '子页签按 Down 应进入内容区');
    expect(state.storage.tvHomeFav, isTrue, reason: '切换收藏视图后写入本地偏好');
  });

  testWidgets('切换来源为 OkEmby 后退出重进仍保持 OkEmby（存设备本地不依赖云同步）', (WidgetTester tester) async {
    final mem = MemoryStore();
    final state = await _pumpTv(tester, store: mem, seedItems: false);
    state.cfg.mediaServers.add(MediaServer(
      id: 'ms-ok', name: 'OkEmby', serverName: 'OkEmby', kind: ServerKind.emby,
      host: '192.168.1.50', port: 8096, scheme: 'http', addedAt: 1, enabled: true,
    ));
    state.notifyListeners();
    await state.saveNow();
    await tester.pumpAndSettle();

    // 打开顶栏来源胶囊选择 OkEmby
    await tester.tap(find.text('全部来源').first);
    await tester.pumpAndSettle();
    expect(find.text('OkEmby'), findsOneWidget);
    await tester.tap(find.text('OkEmby').last);
    await tester.pumpAndSettle();
    expect(find.text('OkEmby'), findsOneWidget, reason: '切换后顶栏来源胶囊显示 OkEmby');
    expect(mem.getString('vidnest_tv_source_filter'), 'server:ms-ok');

    // 模拟退出重进：销毁组件树和旧 state，用同一份持久化存储重建全新 AppState + UI
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    state.dispose();

    final restarted = VidNestAppState(storage: AppStorage(mem), isTv: true);
    await restarted.init();
    await tester.pumpWidget(VidNestTvApp(state: restarted));
    await tester.pumpAndSettle();
    expect(find.text('OkEmby'), findsOneWidget, reason: '重进后顶栏来源仍为 OkEmby 而非全部来源');
    expect(find.text('全部来源'), findsNothing);
  });

  testWidgets('海报聚焦不再放大裁顶：无 AnimatedScale 且聚焦卡片完整落在行视口内', (WidgetTester tester) async {
    await _pumpTv(tester);

    // 滚到第一行海报附近让卡片完整可见，再聚焦一张卡片
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -380));
    await tester.pumpAndSettle();

    final cardFinder = find.byType(TvPosterCard).first;
    expect(cardFinder, findsOneWidget);
    final cards = find.descendant(of: find.byType(CustomScrollView).first, matching: find.byType(TvPosterCard));
    final target = cards.evaluate().isNotEmpty ? cards.first : cardFinder;
    _innerFocus(tester, target).requestFocus();
    await tester.pumpAndSettle();

    // 卡片子树内不再存在 AnimatedScale
    expect(find.descendant(of: target, matching: find.byType(AnimatedScale)), findsNothing);

    final cardRect = tester.getRect(target);
    final hScrollFinder = find.ancestor(of: target, matching: find.byType(Scrollable)).first;
    final hListRect = tester.getRect(hScrollFinder);
    expect(cardRect.top, greaterThanOrEqualTo(hListRect.top - 0.5), reason: '聚焦卡片顶部不得被行视口裁切');
    expect(cardRect.bottom, lessThanOrEqualTo(hListRect.bottom + 0.5), reason: '聚焦卡片底部不得超出行槽位');
  });

  testWidgets('方向键下滚采用平滑过渡动画而非 Duration.zero 瞬时跳变', (WidgetTester tester) async {
    await _pumpTv(tester, seedItems: true);

    // 找到靠下的一张横向海报卡，先用方向键移动触发跨行下移滚动
    final cards = find.descendant(of: find.byType(CustomScrollView).first, matching: find.byType(TvPosterCard));
    // 直接聚焦较下方可见卡后逐次按 Down，捕获一次发生位移的变化过程
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
    }
    // 主动把一个下方卡片聚焦并通过遥控器 Down 触发跨行滚动
    final targetNode = _innerFocus(tester, cards.at(cards.evaluate().length - 1));
    targetNode.requestFocus();
    await tester.pumpAndSettle();

    final scrollPos = tester.state<ScrollableState>(find.descendant(
      of: find.byType(CustomScrollView).first,
      matching: find.byType(Scrollable),
    ).first).position;
    final startY = scrollPos.pixels;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(); // 焦点切换帧（默认策略若 Duration.zero 会在这里直接跳到位）
    await tester.pump(const Duration(milliseconds: 40));
    final midY = scrollPos.pixels;
    await tester.pumpAndSettle();
    final endY = scrollPos.pixels;

    expect((endY - startY).abs(), greaterThan(5), reason: '本次方向键操作应产生纵向滚动位移（start=$startY end=$endY）');
    if (endY > startY) {
      expect(midY, greaterThan(startY), reason: '中途帧已开始移动');
      expect(midY, lessThan(endY - 1), reason: '中途帧尚未到终点（起点 $startY，中途 $midY，终点 $endY），证明是平滑过渡而非瞬跳');
    } else {
      expect(midY, greaterThan(endY + 1), reason: '向上滚动中途帧也应在过渡中');
    }
  });
}
