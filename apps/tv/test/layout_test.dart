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

      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '设置 @ $label');
    });
  }
}
