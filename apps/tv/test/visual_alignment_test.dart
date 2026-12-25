import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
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
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    // 点搜索图标：弹出带输入框的搜索框而非跳「发现」页，输入后实时过滤
    await tester.tap(find.byIcon(Icons.search_rounded).first);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '庆余年');
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(GridView).last, matching: find.text('庆余年')), findsOneWidget);
    expect(find.descendant(of: find.byType(GridView).last, matching: find.text('流浪地球')), findsNothing);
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
}
