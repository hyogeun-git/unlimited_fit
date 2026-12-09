import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:unlimited_fit/screens/login_screen.dart';

void main() {
  testWidgets('로그인 화면이 뜨는지 확인', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
    expect(find.text('SIGN IN'), findsOneWidget);
    expect(find.text('COACH'), findsOneWidget);
    expect(find.text('ATHLETE'), findsOneWidget);
  });
}
