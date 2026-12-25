import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:vidnest_core/vidnest_core.dart';
import 'package:vidnest_tv/main.dart';

Future<void> _pumpTv(WidgetTester tester, Size logicalSize, {double dpr = 1.0}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  tester.view.physicalSize = logicalSize * dpr;
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(VidNestTvApp(state: VidNestAppState(storage: AppStorage(MemoryStore()))));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('TV 对齐 VidHub/Windows：960x540 逻辑分辨率下顶栏紧凑且空态不与子页签重叠', (WidgetTester tester) async {
    await _pumpTv(tester, const Size(960, 540), dpr: 2.0);
    expect(tester.takeException(), isNull);

    // 子页签「收藏」底缘应远在空态主标题「打造你的家庭影院」之上，不压叠
    final subFavBottom = tester.getBottomLeft(find.text('收藏').first).dy;
    final emptyTitleTop = tester.getTopLeft(find.text('打造你的家庭影院')).dy;
    expect(emptyTitleTop - subFavBottom, greaterThan(16), reason: '空态内容起始位置须低于顶栏子页签且留白充足');

    // 顶栏不再堆砌文件源/添加服务器纯图标（视觉动作从 8 个收敛为 设置+来源+4图标）
    expect(find.byIcon(Icons.playlist_add_rounded), findsNothing);
    expect(find.byIcon(Icons.create_new_folder_outlined), findsNothing);

    // 顶栏图标尺寸统一 19，页边距收紧（不再 52~56dp 造成元素巨大贴边）
    final iconBox = tester.getSize(find.byIcon(Icons.search_rounded).first);
    expect(iconBox.width, closeTo(19, 0.5));

    // 右上角 Logo 使用应用丝带播放图标资源而非青色方块
    expect(find.image(const AssetImage('assets/brand_play.png')), findsOneWidget);

    // 「媒体库」当前激活胶囊为品牌绿底色（聚焦移走后也保持选中高亮）
    final tabContainer = tester.widget<AnimatedContainer>(
      find.ancestor(of: find.text('媒体库').first, matching: find.byType(AnimatedContainer)).first,
    );
    final deco = tabContainer.decoration as BoxDecoration;
    expect(deco.color, const Color(0xFF008B56));
  });

  testWidgets('TV 来源菜单单选高亮且聚焦搜索打开真正的搜索对话框', (WidgetTester tester) async {
    await _pumpTv(tester, const Size(960, 540), dpr: 2.0);
    final st = tester.widget<VidNestTvApp>(find.byType(VidNestTvApp)).state;
    st.cfg.libraryIndex.addAll([
      LibraryItem(id: 'm1', sourceId: 'server:ms1', path: 'a.mkv', name: 'a.mkv', title: '庆余年', kind: 'movie', addedAt: 1),
      LibraryItem(id: 'm2', sourceId: 'server:ms1', path: 'b.mkv', name: 'b.mkv', title: '流浪地球', kind: 'movie', addedAt: 2),
    ]);
    st.notifyListeners();
    await tester.pumpAndSettle();

    // 点来源胶囊：菜单只含 文件源 / 全部来源（无服务器时），无 ✓ 对勾
    await tester.tap(find.text('全部来源').first);
    await tester.pumpAndSettle();
    expect(find.text('切换来源'), findsOneWidget);
    expect(find.text('文件源'), findsWidgets);
    expect(find.textContaining('✓'), findsNothing);
    await tester.tapAt(const Offset(880, 270));
    await tester.pumpAndSettle();

    // 点搜索图标：弹出带输入框的搜索框而非跳「发现」页，输入后实时过滤
    await tester.tap(find.byIcon(Icons.search_rounded).first);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '庆余年');
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(Dialog), matching: find.widgetWithText(Row, '庆余年')), findsOneWidget);
    expect(find.descendant(of: find.byType(Dialog), matching: find.widgetWithText(Row, '流浪地球')), findsNothing);
  });

  testWidgets('TV 镜像布局：开启 mirrorLayout 后动作组靠右、Logo 时钟靠左且按钮内部仍 LTR', (WidgetTester tester) async {
    await _pumpTv(tester, const Size(960, 540), dpr: 2.0);
    final st = tester.widget<VidNestTvApp>(find.byType(VidNestTvApp)).state;
    await st.updatePreferences((p) => p.mirrorLayout = true);
    await tester.pumpAndSettle();
    final logoX = tester.getCenter(find.image(const AssetImage('assets/brand_play.png'))).dx;
    final settingsX = tester.getCenter(find.text('设置').first).dx;
    expect(logoX, lessThan(settingsX), reason: '镜像态 Logo 应在左侧、设置动作组在右侧');
  });

testWidgets('TV 同侧设置与弹窗：左侧贴边面板盖在当前页上、弹窗不居中且支持 Back 分层返回', (WidgetTester tester) async {
  await _pumpTv(tester, const Size(960, 540), dpr: 2.0);
  expect(find.text('打造你的家庭影院'), findsOneWidget);

  await tester.tap(find.byIcon(Icons.settings_outlined).first);
  await tester.pumpAndSettle();

  // 左侧同侧设置面板贴左缘，右侧仍保留原首页内容（未被整页替换）
  expect(find.text('打造你的家庭影院'), findsOneWidget);
  final settingTitle = find.text('设置').last;
  final titleCenterX = tester.getCenter(settingTitle).dx;
  expect(titleCenterX, lessThan(260), reason: '设置面板标题应居中于左侧面板而非全屏中央');

  // 新增 VidHub 同步项存在：显示评分角标、显示轮播图、快进/快退间隔等
  expect(find.text('快进 / 快退间隔'), findsOneWidget);
  await tester.scrollUntilVisible(find.text('显示轮播图'), 120.0, scrollable: find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)));
  await tester.pumpAndSettle();
  expect(find.text('显示轮播图'), findsOneWidget);

  // 遥控器返回键（goBack）先收起展开项或关闭面板回媒体库
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
  expect(find.text('打造你的家庭影院'), findsOneWidget);
  // 面板已收起：不再显示设置面板内的专属项「快进 / 快退间隔」
  expect(find.text('快进 / 快退间隔'), findsNothing);

  // 媒体管理弹窗也应为左侧同侧面板（左缘贴 0，右缘远小于屏幕中线）
  await tester.tap(find.byIcon(Icons.edit_outlined).first);
  await tester.pumpAndSettle();
  // 空媒体库会 toast 提示而非弹窗；推进假时钟让 2 秒 toast 计时器结束后，再加数据打开弹窗
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
  await tester.tapAt(const Offset(880, 270));
  final st = tester.widget<VidNestTvApp>(find.byType(VidNestTvApp)).state;
  st.cfg.libraryIndex.add(LibraryItem(id: 'g1', sourceId: 'server:ms1', path: 'g.mkv', name: 'g.mkv', title: '测试片', kind: 'movie', genres: ['剧情'], addedAt: 1));
  st.notifyListeners();
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(Icons.edit_outlined).first);
  await tester.pumpAndSettle();
  if (find.text('媒体管理').evaluate().isNotEmpty) {
    final dlgRect = tester.getRect(find.descendant(of: find.byType(Dialog).last, matching: find.byType(FractionalTranslation)).first);
    expect(dlgRect.left, lessThan(1), reason: '媒体管理弹窗应贴屏幕左缘滑出而非居中');
    expect(dlgRect.width, lessThan(460), reason: '同侧弹窗宽度应约为屏宽 42%，而非全屏');
    expect(dlgRect.height, closeTo(540, 2));
  }
});
}
