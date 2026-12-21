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
}
