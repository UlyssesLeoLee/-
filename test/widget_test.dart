import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:echo_front/main.dart';

void main() {
  testWidgets('home screen has accessible audio and MOBA actions', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const EchoFrontApp());
    expect(find.text('共鸣战线'), findsOneWidget);
    expect(find.text('声波探测'), findsOneWidget);
    expect(find.textContaining('开始训练'), findsWidgets);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
