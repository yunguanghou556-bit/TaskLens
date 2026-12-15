import 'package:drift/native.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/features/habits/plans.dart';
import 'package:tasklens/features/habits/report.dart';
import 'package:tasklens/services/vision.dart';

void main() {
  test('日历区分未完成、补签、正常达标和未来日期', () {
    final d = today - 2;
    final p = Plan({'start': d, 'goal': 2});
    p.record(d, 1, '', auto: true);
    expect(p.dayLabel(d, today), '未完成');
    p.record(d, 2, '');
    expect(p.dayLabel(d, today), '补签');
    p.record(d + 1, 2, '', auto: true);
    p.record(d + 1, 2, '备注');
    expect(p.dayLabel(d + 1, today), '正常打卡');
    expect(p.dayLabel(today + 1, today), '未到日期');
  });

  test('多图记录独立于进度，跨日期隔离，关闭拍照不清空历史', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final store = HabitStore(db);
    await store.change((b) {
      final id = b.add({'name': '运动', 'photos': true, 'start': today - 1});
      final p = b.find(id)!;
      p.addPictures(today, ['a', 'b']);
      p.addPictures(today, ['c']);
      p.addPictures(today - 1, ['y']);
      expect(p.done(today), false);
      p.record(today, 1, '完成');
      p.data['photos'] = false;
    });
    final p = (await store.load()).plans.single;
    expect(p.photosOn(today), ['a', 'b', 'c']);
    p.removePicture(today, 'b');
    expect(p.photosOn(today), ['a', 'c']);
    expect(p.done(today), true);
    expect(p.photosOn(today - 1), ['y']);
    p.record(today, 0, '');
    expect(p.photosOn(today), ['a', 'c']);
    expect(p.photos, false);
  });

  test('持久化关联打卡、模板设置与独立计划', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final store = HabitStore(db);
    await store.change((b) {
      b.templates.first['hidden'] = true;
      final id = b.add({'task': 'study', 'name': '复习'});
      b.find(id)!.record(today, 1, '一章');
      b.add({'name': '运动'});
    });
    final b = await store.load();
    expect(b.plans.length, 2);
    expect(b.plans.first.done(today), true);
    expect(b.plans.last.task, isNull);
    expect(b.templates.first['hidden'], true);
  });

  test('暂停跳过，补卡恢复连续，撤销还原', () {
    final d = today - 5;
    final p = Plan({
      'start': d,
      'pauses': [
        {'from': d + 1, 'to': d + 2},
      ],
    });
    for (final i in [0, 2, 4]) {
      p.record(d + i, 1, '');
    }
    expect(p.metrics(d, today).streak, 1);
    p.record(d + 3, 1, '');
    expect(p.log(d + 3)['back'], true);
    expect(p.metrics(d, today).streak, 4);
    p.record(d + 3, 0, '');
    expect(p.metrics(d, today).streak, 1);
  });
  test('每周目标按周重置', () {
    final d = monday(today) - 7;
    final p = Plan({'start': d, 'weekly': 2});
    p.record(d, 1, '');
    p.record(d + 1, 1, '');
    expect(p.active(d + 2), false);
    expect(p.active(d + 7), true);
    expect(p.metrics(d, d + 6).streak, 1);
  });
  test('锁屏计时在本地午夜结算，番茄钟扣除休息时间', () {
    final t = DateTime(2026, 12, 10, 23, 25);
    final p = Plan({
      'start': dayOf(t),
      'type': 2,
      'tomato': true,
      'since': t.millisecondsSinceEpoch,
    });
    p.finishTimer(DateTime(2026, 12, 11, 1));
    expect(p.value(dayOf(t)), 30);
    expect(p.running, 0);
  });
  test('识图重复计划须核对，导出转义公式', () {
    final e = parseTasks(
      '{"tasks":[{"title":"阅读","habit":{"days":21,"time":"20:30","goal":30,"unit":"分钟"}}]}',
      DateTime(2026, 12, 10),
    ).single;
    expect(e.habit!['times'], [1230]);
    expect(e.habit!['type'], 2);
    expect(csvCell('=1+1'), '"\'=1+1"');
  });
}
