import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/features/widgets/time_wheel.dart';

void main() {
  testWidgets('选择时间支持滚动、取消和保留秒数', (tester) async {
    ClockValue? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                for (final withSeconds in [false, true])
                  TextButton(
                    onPressed: () async {
                      selected = await pickClock(
                        context: context,
                        initialTime: const TimeOfDay(hour: 8, minute: 50),
                        seconds: withSeconds ? 42 : null,
                      );
                    },
                    child: Text(withSeconds ? '截止' : '提醒'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('提醒'));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoPicker), findsNWidgets(2));
    expect(find.text('时'), findsOneWidget);
    expect(find.text('分'), findsOneWidget);
    await tester.drag(find.byType(CupertinoPicker).last, const Offset(0, -88));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(selected!.hour, 8);
    expect(selected!.minute, isNot(50));
    await tester.tap(find.text('提醒'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    await tester.tap(find.text('截止'));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoPicker), findsNWidgets(3));
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(selected, (hour: 8, minute: 50, second: 42));
  });
}
