import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';

Future<VidNestAppState> _seedState() async {
  final st = VidNestAppState(storage: AppStorage(MemoryStore()), isTv: true);
  await st.init();
  st.cfg.mediaServers.add(MediaServer(
    id: 'ms1', name: 'OkEmby', kind: ServerKind.emby, host: '192.168.1.20', port: 8096, scheme: 'http', token: 'tk', enabled: true, addedAt: 1,
  ));
  // 第 1 季 12 集 + 第 2 季 2 集，验证季选择、区间胶囊与查看全部
  for (var i = 1; i <= 12; i++) {
    st.cfg.libraryIndex.add(LibraryItem(
      id: 'ep-$i', sourceId: 'server:ms1', path: 'ep$i', name: '第$i集', title: '一人之下',
      kind: 'episode', season: 1, episode: i, showId: 'server:ms1:show1', rating: 9.5, addedAt: i,
      overview: '天师府与全性之间的故事背景设定介绍，用于验证详情页简介排版不超过三行。',
    ));
  }
  for (var i = 1; i <= 2; i++) {
    st.cfg.libraryIndex.add(LibraryItem(
      id: 's2-ep-$i', sourceId: 'server:ms1', path: 's2ep$i', name: '第二季第$i集', title: '一人之下',
      kind: 'episode', season: 2, episode: i, showId: 'server:ms1:show1', rating: 9.4, addedAt: 20 + i,
    ));
  }
  st.cfg.libraryIndex.add(LibraryItem(
    id: 'mv1', sourceId: 'server:ms1', path: 'mv1', name: '电影A', title: '相关电影甲',
    kind: 'movie', genres: ['动画'], libraryName: '动画电影', rating: 8.8, addedAt: 30,
  ));
  st.cfg.libraryIndex.add(LibraryItem(
    id: 'mv2', sourceId: 'server:ms1', path: 'mv2', name: '电影B', title: '相关电影乙',
    kind: 'movie', genres: ['动画'], libraryName: '动画电影', rating: 8.2, addedAt: 31,
  ));
  return st;
}

void _view(WidgetTester tester) {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('TV 详情页：背景模糊、紧凑播放胶囊、首屏即见选集，纯遥控器下键可滚动浏览选集与影片详情', (WidgetTester tester) async {
    _view(tester);
    final st = await _seedState();
    final target = st.cfg.libraryIndex.firstWhere((e) => e.id == 'ep-7');
    await tester.pumpWidget(MaterialApp(home: DetailScreen(state: st, item: target, tvMode: true)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 播放按钮为紧凑胶囊而非整屏宽大横条
    final playBtnRect = tester.getRect(find.ancestor(of: find.text('播放'), matching: find.byType(Container)).first);
    expect(playBtnRect.width, lessThan(320), reason: '播放按钮应为紧凑胶囊，不能铺满整屏（当前宽 ${playBtnRect.width}）');
    expect(playBtnRect.height, lessThan(60));

    // 第一屏无需滚动即可看到「第 1 季」「查看全部」和剧集卡片标题
    expect(find.text('第 1 季'), findsWidgets);
    expect(find.text('查看全部'), findsOneWidget);
    final firstEpTitle = find.text('1. 第1集');
    expect(firstEpTitle, findsOneWidget);
    expect(tester.getRect(firstEpTitle).top, lessThan(540), reason: '选集首屏直接可见，不需要盲按向下才找到');
    // 区间胶囊 1-10 / 11-12 存在
    expect(find.text('1-10'), findsOneWidget);
    expect(find.text('11-12'), findsOneWidget);

    // 默认焦点在播放键；纯按方向键下连续移动，焦点不卡在原地，页面平滑向下滚动并能浏览到影片详情
    final pf0 = FocusManager.instance.primaryFocus;
    expect(pf0, isNotNull);
    final verticalScroll = find.byType(SingleChildScrollView).first;
    final vPos = tester.state<ScrollableState>(
      find.descendant(of: verticalScroll, matching: find.byType(Scrollable)).first,
    ).position;
    var movedNodes = <FocusNode?>{pf0};
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      movedNodes.add(FocusManager.instance.primaryFocus);
      expect(tester.takeException(), isNull);
    }
    expect(movedNodes.length, greaterThan(4), reason: '连续按下键焦点应持续向选集/区间/详情移动而不是卡死在播放键');
    expect(vPos.pixels, greaterThan(50), reason: '遥控器向下浏览应带动详情页向下滚动查看选集和影片详情');
    expect(find.text('影片详情').evaluate(), isNotEmpty);
  });

  testWidgets('TV 详情页：查看全部四列网格、选择季弹窗与区间切换可用，返回键逐层关闭', (WidgetTester tester) async {
    _view(tester);
    final st = await _seedState();
    final target = st.cfg.libraryIndex.firstWhere((e) => e.id == 'ep-7');
    await tester.pumpWidget(MaterialApp(home: DetailScreen(state: st, item: target, tvMode: true)));
    await tester.pumpAndSettle();

    // 区间切换
    await tester.tap(find.text('11-12'));
    await tester.pumpAndSettle();
    expect(find.text('11. 第11集'), findsOneWidget);

    // 选择季弹窗 → 切到第 2 季
    await tester.tap(find.text('第 1 季').first);
    await tester.pumpAndSettle();
    expect(find.text('选择季'), findsOneWidget);
    expect(find.text('第 2 季'), findsOneWidget);
    await tester.tap(find.text('第 2 季').first);
    await tester.pumpAndSettle();
    expect(find.text('选择季'), findsNothing);
    expect(find.text('第 2 季'), findsOneWidget, reason: '季按钮更新为第 2 季');
    expect(find.text('第2季第1集') != null ? find.textContaining('第二季第1集') : find.text('第二季第1集'), findsWidgets);

    // 查看全部进入四列网格页，键盘返回只关网格页不退出详情
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('一人之下 第 2 季'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('一人之下 第 2 季'), findsNothing, reason: '返回键关闭查看全部网格页');
    expect(find.text('查看全部'), findsOneWidget, reason: '仍停留在详情页');
  });

  testWidgets('电影详情页（无剧集）：显示相关影片与影片详情且方向键可向下浏览不溢出', (WidgetTester tester) async {
    _view(tester);
    final st = await _seedState();
    final mv = st.cfg.libraryIndex.firstWhere((e) => e.id == 'mv1');
    await tester.pumpWidget(MaterialApp(home: DetailScreen(state: st, item: mv, tvMode: true)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('相关影片'), findsOneWidget);
    expect(find.text('影片详情'), findsOneWidget);

    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });
}
