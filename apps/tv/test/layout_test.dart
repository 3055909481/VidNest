import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';
import 'package:vidnest_tv/main.dart';

Future<void> _freshTv(WidgetTester tester, Size size) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(VidNestTvApp(state: VidNestAppState(storage: AppStorage(MemoryStore()))));
  await tester.pumpAndSettle();
}

void main() {
  // 10 尺界面：覆盖 720p / 1080p / 低分辨率盒子（960x540）
  for (final size in const [Size(960, 540), Size(1280, 720), Size(1920, 1080)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('TV 多尺寸布局无溢出 $label', (WidgetTester tester) async {
      await _freshTv(tester, size);
      expect(tester.takeException(), isNull, reason: '首页 @ $label');

      await tester.tap(find.text('影视服务器').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '影视服务器 @ $label');

      await tester.tap(find.byIcon(Icons.settings_outlined).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '设置 @ $label');
    });
  }

  testWidgets('TV 首页分类行：真实 genres 展示且不溢出', (WidgetTester tester) async {
    for (final size in const [Size(960, 540), Size(1280, 720), Size(1920, 1080)]) {
      await _freshTv(tester, size);
      final st = tester.widget<VidNestTvApp>(find.byType(VidNestTvApp)).state;
      st.cfg.mediaServers.add(MediaServer(
        id: 'ms1', name: 'Emby · h', serverName: '🏠 客厅 Emby', kind: ServerKind.emby,
        host: 'h', port: 8096, scheme: 'http', addedAt: 1, enabled: true,
      ));
      st.cfg.libraryIndex.addAll([
        for (var i = 0; i < 3; i++)
          LibraryItem(id: 'mv$i', sourceId: 'server:ms1', path: 'mv$i', name: 'mv$i.mkv',
              title: '华语电影$i', kind: 'movie', genres: ['华语电影', '剧情'], libraryName: '华语电影', libraryOrder: 0, rating: 8.0, addedAt: i + 1),
        for (var i = 1; i <= 3; i++)
          LibraryItem(id: 'ep$i', sourceId: 'server:ms1', path: 'ep$i', name: 'ep$i.mkv',
              title: '庆余年', kind: 'episode', showId: 'server:ms1:tv1', season: 1, episode: i,
              genres: i == 1 ? null : ['国产剧'], libraryName: '国产剧', libraryOrder: 1, rating: 8.5, addedAt: 10 + i),
      ]);
      st.notifyListeners();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'TV 分类行 @ $size');
      expect(find.text('华语电影'), findsWidgets);
      for (var k = 0; k < 5 && find.text('国产剧').evaluate().isEmpty; k++) {
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -360));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull, reason: 'TV 滚动分类行 @ $size');
      expect(find.text('国产剧'), findsWidgets);
    }
  });
}
