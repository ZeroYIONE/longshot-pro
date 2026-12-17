// 长截图 App 的最小冒烟测试：验证首页能正常渲染、四个入口标题存在。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:longshot_pro/main.dart';

void main() {
  testWidgets('首页渲染与入口标题', (WidgetTester tester) async {
    await tester.pumpWidget(const LongShotApp());

    // 标题
    expect(find.text('长截图'), findsOneWidget);
    expect(find.text('把长内容拼成一张图'), findsOneWidget);

    // 双端共有的入口
    expect(find.text('相册选图拼接'), findsOneWidget);

    // 平台相关入口至少存在一个（Android 手动/自动，iOS 录屏）
    final platformEntries = [
      find.text('录屏抽帧'),
      find.text('手动拖动截图'),
      find.text('自动滚动截图'),
    ];
    expect(platformEntries.any((f) => f.evaluate().isNotEmpty), isTrue);
  });
}
