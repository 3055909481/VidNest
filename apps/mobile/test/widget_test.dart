import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vidnest_mobile/main.dart';

void main() {
  testWidgets('Login page renders server/username/password fields', (WidgetTester tester) async {
    await tester.pumpWidget(const VidNestApp());

    expect(find.text('VidNest'), findsOneWidget);
    expect(find.text('服务器地址'), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '登录'), findsOneWidget);
  });
}
