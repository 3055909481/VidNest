import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';
import 'package:vidnest_mobile/main.dart';

VidNestAppState _state() => VidNestAppState(storage: AppStorage(MemoryStore()));

Future<void> _fresh(WidgetTester tester, Size size) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(VidNestApp(state: _state()));
  await tester.pumpAndSettle();
}

void main() {
  // 覆盖小屏手机（360 宽）、主流手机（412）、平板/横屏与宽屏：任何页面都不应 RenderFlex overflow
  for (final size in const [Size(360, 740), Size(412, 915), Size(800, 600), Size(1280, 800)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('多尺寸布局无溢出 $label', (WidgetTester tester) async {
      await _fresh(tester, size);
      expect(tester.takeException(), isNull, reason: '首页 @ $label');

      for (final tab in ['发现', '文件源', '服务器', '设置']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$tab @ $label');
      }

      await tester.tap(find.text('媒体库').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加影视服务器'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '添加服务器·类型选择 @ $label');
      await tester.tap(find.text('Emby'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '添加 Emby·表单 @ $label');
    });
  }

  testWidgets('首页分类行：按真实 genres 展示且多尺寸不溢出', (WidgetTester tester) async {
    for (final size in const [Size(360, 800), Size(412, 915), Size(900, 700)]) {
      await _fresh(tester, size);
      final st = tester.widget<VidNestApp>(find.byType(VidNestApp)).state;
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
      expect(tester.takeException(), isNull, reason: '带分类数据首页 @ $size');
      expect(find.text('华语电影'), findsWidgets);
      for (var k = 0; k < 5 && find.text('国产剧').evaluate().isEmpty; k++) {
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -400));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull, reason: '滚动分类行 @ $size');
      expect(find.text('国产剧'), findsWidgets);
    }
  });
}
