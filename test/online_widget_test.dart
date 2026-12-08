import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:echo_front/online/online_battle.dart';

void main() {
  testWidgets('online lobby exposes room, name and role fields', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: OnlineBattleScreen()));
    expect(find.text('联机大厅 · 双线3v3'), findsOneWidget);
    expect(find.text('房间号'), findsOneWidget);
    expect(find.text('玩家昵称'), findsOneWidget);
    expect(find.text('加入 / 重连'), findsOneWidget);
    expect(find.text('快速匹配 3v3（凑齐六人再开始）'), findsOneWidget);
    expect(find.text('单人练习 3v3（五名服务器AI补位）'), findsOneWidget);
    expect(find.text('新手语音引导（共五课）'), findsOneWidget);
  });
}
