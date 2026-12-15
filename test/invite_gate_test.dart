import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/app/invite_gate.dart';

void main() {
  test('邀请码忽略分隔符和大小写', () {
    expect(normalizeInvite(' abcd-23EF\n'), 'ABCD23EF');
  });

  testWidgets('点击粘贴才读剪贴板，可复制且不自动消耗邀请码', (tester) async {
    var clipboard = 'abcd-efgh-ijkl-mnop-qrst-uvwx';
    var reads = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        reads++;
        return {'text': clipboard};
      }
      if (call.method == 'Clipboard.setData') {
        clipboard =
            (call.arguments as Map<Object?, Object?>)['text']! as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(const InviteGate(child: Text('任务页')));
    await tester.pumpAndSettle();
    expect(reads, 0);
    await tester.tap(find.text('粘贴邀请码'));
    await tester.pumpAndSettle();
    expect(find.text('ABCDEFGHIJKLMNOPQRSTUVWX'), findsOneWidget);
    await tester.tap(find.text('复制邀请码'));
    await tester.pumpAndSettle();
    expect(clipboard, 'ABCDEFGHIJKLMNOPQRSTUVWX');
    expect(find.text('任务页'), findsNothing);
  });

  testWidgets('邀请版配置缺失时不能进入任务页', (tester) async {
    await tester.pumpWidget(const InviteGate(child: Text('任务页')));
    await tester.pumpAndSettle();
    expect(find.text('任务页'), findsNothing);
    expect(find.text('此安装包缺少激活配置，请联系开发者'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'abcd');
    await tester.tap(find.text('激活并进入'));
    await tester.pump();
    expect(find.text('请输入完整的 24 位邀请码'), findsOneWidget);
    expect(find.text('任务页'), findsNothing);
  });
}
