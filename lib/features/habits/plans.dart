import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:uuid/uuid.dart';

typedef Json = Map<String, dynamic>;
typedef _Two = ffi.Int32 Function(ffi.Int32, ffi.Int32);
typedef _Four = ffi.Int32 Function(ffi.Int32, ffi.Int32, ffi.Int32, ffi.Int32);
typedef _Three = ffi.Int32 Function(ffi.Int32, ffi.Int32, ffi.Int32);
final _native = Platform.isAndroid
    ? ffi.DynamicLibrary.open('libtasklens_image.so')
    : null;
final _due = _native?.lookupFunction<_Four, int Function(int, int, int, int)>(
  'tl_due',
);
final _streak = _native?.lookupFunction<_Two, int Function(int, int)>(
  'tl_streak',
);
final _focus = _native?.lookupFunction<_Three, int Function(int, int, int)>(
  'tl_focus',
);
final _badges = _native?.lookupFunction<_Two, int Function(int, int)>(
  'tl_badges',
);
const awards = [
  '🌱 初次尝试',
  '🔥 7 天',
  '⭐ 21 天',
  '🏆 30 天',
  '💎 100 天',
  '👑 365 天',
];
int badges(int best, int total) =>
    _badges?.call(best, total) ??
    (total == 0
        ? 0
        : (1 << (1 + [7, 21, 30, 100, 365].where((v) => v <= best).length)) -
              1);
int focusTime(int seconds, int work, int rest) =>
    _focus?.call(seconds, work, rest) ??
    seconds ~/ (work + rest) * work + math.min(seconds % (work + rest), work);
int dayOf(DateTime t) =>
    DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/ 86400000;
int get today => dayOf(DateTime.now());
DateTime civil(int d) =>
    DateTime.fromMillisecondsSinceEpoch(d * 86400000, isUtc: true);
String stamp(int d) => civil(d).toIso8601String().substring(0, 10);
int monday(int d) => d - civil(d).weekday + 1;
String number(num v) =>
    v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
String clockText(int sec) => [
  sec ~/ 3600,
  sec ~/ 60 % 60,
  sec % 60,
].map((v) => v.toString().padLeft(2, '0')).join(':');
const types = ['点一次即完成', '按数量累计', '计时', '手动记录数值'];
const palette = [
  0xff7242cf,
  0xff1565c0,
  0xff00796b,
  0xffbf5318,
  0xffb63371,
  0xff455a64,
];
const presets = [
  ['📚', '学习', 2, 60, '分钟'],
  ['🏋️', '健身', 2, 60, '分钟'],
  ['🏃', '跑步', 3, 3, '公里'],
  ['💧', '喝水', 1, 8, '杯'],
  ['📖', '阅读', 2, 30, '分钟'],
  ['🌅', '早起', 0, 1, '次'],
  ['💻', '编程', 2, 60, '分钟'],
  ['📝', '刷题', 1, 10, '道'],
];
List<Json> defaults() => [
  for (final (i, p) in presets.indexed)
    {
      'id': 'base$i',
      'icon': p[0],
      'name': p[1],
      'type': p[2],
      'goal': p[3],
      'unit': p[4],
      'color': i % 6,
    },
];

class Plan {
  Plan(this.data);
  final Json data;
  String get id => data['id'] as String;
  String get name => data['name'] as String;
  String get icon => data['icon'] as String? ?? '🎯';
  String? get task => data['task'] as String?;
  bool get photos => data['photos'] == true;
  Json get pictures =>
      data.putIfAbsent('pictures', () => <String, dynamic>{}) as Json;
  List<String> photosOn(int d) => (pictures['$d'] as List<dynamic>? ?? [])
      .cast<String>()
      .where((name) => RegExp(r'^[a-zA-Z0-9-]+$').hasMatch(name))
      .toList();
  void addPictures(int d, List<String> names) {
    pictures['$d'] = [...photosOn(d), ...names];
  }

  void removePicture(int d, String name) {
    final remaining = photosOn(d)..remove(name);
    if (remaining.isEmpty) {
      pictures.remove('$d');
    } else {
      pictures['$d'] = remaining;
    }
  }

  int get color => palette[data['color'] as int? ?? 0];
  int get type => data['type'] as int? ?? 0;
  num get goal => data['goal'] as num? ?? 1;
  String get unit => data['unit'] as String? ?? '次';
  int get start => data['start'] as int;
  int? get deadline => data['deadline'] as int?;
  bool get expired =>
      deadline != null && deadline! <= DateTime.now().millisecondsSinceEpoch;
  int get end => deadline == null
      ? data['end'] as int? ?? 99999
      : dayOf(DateTime.fromMillisecondsSinceEpoch(deadline!));
  bool get archived => data['archived'] != null;
  int get until => math.min(end, data['archived'] as int? ?? 99999);
  int get weekly => data['weekly'] as int? ?? 0;
  Json get logs => data.putIfAbsent('logs', () => <String, dynamic>{}) as Json;
  Json log(int d) => logs['$d'] as Json? ?? {};
  num value(int d) => log(d)['value'] as num? ?? 0;
  bool done(int d) => value(d) + 1e-8 >= (log(d)['goal'] as num? ?? goal);
  List<Json> get pauses =>
      (data['pauses'] as List<dynamic>? ?? []).cast<Json>();
  bool paused(int d) => pauses.any(
    (r) => d >= (r['from'] as int) && d < (r['to'] as int? ?? 99999),
  );
  bool scheduled(int d) {
    if (d < start || d > until || paused(d)) return false;
    final step = data['step'] as int? ?? 1;
    final mask = data['mask'] as int? ?? 127;
    final due = _due;
    return due != null
        ? due(d, start, step, mask) == 1
        : (d - start) % step == 0 &&
              (mask & (1 << (civil(d).weekday - 1))) != 0;
  }

  String dayLabel(int d, int now) {
    if (d > now) return '未到日期';
    if (done(d)) return log(d)['back'] == true ? '补签' : '正常打卡';
    if (!scheduled(d)) return paused(d) ? '已暂停' : '无需打卡';
    if (weekly > 0 && value(d) == 0) return '自由安排';
    return '未完成';
  }

  int weekWins(int d) {
    var n = 0;
    for (var i = monday(d); i <= d; i++) {
      if (done(i)) n++;
    }
    return n;
  }

  bool active(int d) =>
      !archived &&
      !expired &&
      scheduled(d) &&
      (weekly == 0 || done(d) || weekWins(d) < weekly);
  int get running => data['since'] as int? ?? 0;
  int get work => (data['work'] as int? ?? 25) * 60;
  int get rest => (data['rest'] as int? ?? 5) * 60;
  bool get tomato => data['tomato'] == true;
  int elapsed(DateTime now) {
    if (running == 0) return 0;
    final t = DateTime.fromMillisecondsSinceEpoch(running);
    var cutoff = DateTime(t.year, t.month, t.day + 1);
    if (deadline != null && deadline! < cutoff.millisecondsSinceEpoch) {
      cutoff = DateTime.fromMillisecondsSinceEpoch(deadline!);
    }
    return math.max(
      0,
      (now.isBefore(cutoff) ? now : cutoff).difference(t).inSeconds,
    );
  }

  int focused(DateTime now) {
    final sec = elapsed(now);
    final prev = data['phase'] as int? ?? 0;
    return tomato
        ? focusTime(prev + sec, work, rest) - focusTime(prev, work, rest)
        : sec;
  }

  int? timerGoalAtMs() {
    if (type != 2 || running == 0) return null;
    final startedAt = DateTime.fromMillisecondsSinceEpoch(running);
    final startDay = dayOf(startedAt);
    final targetMinutes = (log(startDay)['goal'] as num? ?? goal).toDouble();
    final alreadyMinutes = value(startDay).toDouble();
    if (targetMinutes <= 0 || alreadyMinutes + 1e-8 >= targetMinutes) {
      return null;
    }
    final remainingFocusSec = ((targetMinutes - alreadyMinutes) * 60).ceil();
    if (remainingFocusSec <= 0) return null;

    final int wallSec;
    if (!tomato) {
      wallSec = remainingFocusSec;
    } else {
      if (work <= 0) return null;
      final cycle = work + rest;
      final prev = (data['phase'] as int? ?? 0) % cycle;
      if (prev < work) {
        final curWorkLeft = work - prev;
        if (remainingFocusSec <= curWorkLeft) {
          wallSec = remainingFocusSec;
        } else {
          final rem = remainingFocusSec - curWorkLeft;
          final fullCycles = (rem - 1) ~/ work;
          final tail = rem - fullCycles * work;
          wallSec = curWorkLeft + rest + fullCycles * cycle + tail;
        }
      } else {
        final curRestLeft = cycle - prev;
        final fullCycles = (remainingFocusSec - 1) ~/ work;
        final tail = remainingFocusSec - fullCycles * work;
        wallSec = curRestLeft + fullCycles * cycle + tail;
      }
    }

    final goalMs = running + wallSec * 1000;
    var cutoffMs = DateTime(
      startedAt.year,
      startedAt.month,
      startedAt.day + 1,
    ).millisecondsSinceEpoch;
    if (deadline != null && deadline! < cutoffMs) {
      cutoffMs = deadline!;
    }
    if (goalMs > cutoffMs) return null;
    return goalMs;
  }

  void finishTimer(DateTime now) {
    if (running == 0) return;
    final d = dayOf(DateTime.fromMillisecondsSinceEpoch(running));
    final seconds = focused(now);
    data['phase'] =
        ((data['phase'] as int? ?? 0) + elapsed(now)) % (work + rest);
    data.remove('since');
    if (seconds > 0) {
      record(
        d,
        value(d) + seconds / 60,
        log(d)['note'] as String? ?? '',
        auto: true,
      );
    }
  }

  void record(int d, num amount, String note, {bool auto = false}) {
    if (amount == 0 && note.isEmpty) {
      logs.remove('$d');
      return;
    }
    logs['$d'] = {
      'value': amount,
      'note': note,
      'goal': log(d)['goal'] ?? goal,
      'back': log(d)['back'] == true || (!auto && d < today && !done(d)),
      'type': type,
    };
  }

  ({int count, int expected, int streak, int best}) metrics(
    int from,
    int to, {
    int? now,
  }) {
    final current = now ?? today;
    var count = 0, expected = 0, streak = 0, best = 0;
    final last = math.min(math.min(current, to), until);
    for (var d = math.max(start, from); d <= last;) {
      final stop = weekly > 0 ? math.min(last, monday(d) + 6) : d;
      var wins = 0, slots = 0;
      for (var j = d; j <= stop; j++) {
        if (scheduled(j) || done(j)) {
          slots++;
          if (done(j)) wins++;
        }
      }
      if (slots > 0) {
        final open =
            stop == current &&
            (!archived) &&
            (weekly == 0 || civil(stop).weekday < 7);
        final need = weekly == 0
            ? 1
            : math.min(weekly, slots + (open ? 7 - civil(stop).weekday : 0));
        final outcome = wins >= need
            ? 1
            : open
            ? 0
            : -1;
        streak =
            _streak?.call(streak, outcome) ??
            (outcome > 0
                ? streak + 1
                : outcome < 0
                ? 0
                : streak);
        best = math.max(best, streak);
        count += math.min(wins, need);
        expected += open ? math.min(wins, need) : need;
      }
      d = stop + 1;
    }
    return (count: count, expected: expected, streak: streak, best: best);
  }
}

const habitChannel = MethodChannel('tasklens/share');
const bookKey = 'habits.v1';

class Book {
  Book(this.data);
  final Json data;
  List<Json> get rows =>
      (data.putIfAbsent('plans', () => <Json>[]) as List<dynamic>).cast<Json>();
  List<Json> get templates =>
      (data.putIfAbsent('templates', defaults) as List<dynamic>).cast<Json>();
  Iterable<Plan> get plans => rows.map(Plan.new);
  Plan? find(String id) => plans.where((p) => p.id == id).firstOrNull;
  String add(Json config) {
    final id = const Uuid().v4();
    rows.add({...config, 'id': id, 'start': config['start'] ?? today});
    return id;
  }
}

Book decodeBook(String? s) => Book(s == null ? {} : jsonDecode(s) as Json);
final habitsProvider = StreamProvider<Book>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return (db.select(db.appSettings)..where((r) => r.key.equals(bookKey)))
      .watchSingleOrNull()
      .map((row) => decodeBook(row?.value));
});
final dateProvider = StreamProvider<int>((ref) async* {
  yield today;
  if (!Platform.isAndroid) return;
  yield* Stream<int>.periodic(
    const Duration(seconds: 20),
    (_) => today,
  ).distinct();
});
final storeProvider = Provider<HabitStore>(
  (ref) => HabitStore(ref.watch(appDatabaseProvider)),
);

class HabitStore {
  HabitStore(this.db);
  final AppDatabase db;
  Future<Book> load() async => decodeBook(
    (await (db.select(
      db.appSettings,
    )..where((r) => r.key.equals(bookKey))).getSingleOrNull())?.value,
  );
  Future<void> change(
    void Function(Book) edit, {
    bool syncReminders = true,
  }) async {
    await db.transaction(() async {
      final b = await load();
      edit(b);
      await db
          .into(db.appSettings)
          .insertOnConflictUpdate(
            AppSettingRow(
              key: bookKey,
              value: jsonEncode(b.data),
              updatedAtUtcMs: DateTime.now().millisecondsSinceEpoch,
            ),
          );
    });
    if (syncReminders) await sync();
  }

  Future<void> sync() async {
    if (!Platform.isAndroid) return;
    final b = await load();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final payload = <Map<String, dynamic>>[];
    for (final p in b.plans) {
      if (p.archived || p.expired || p.end < today) continue;
      final times = p.data['times'] as List<dynamic>? ?? const [];
      final rawTimerAt = p.timerGoalAtMs();
      final timerAt = rawTimerAt != null && rawTimerAt > nowMs
          ? rawTimerAt
          : null;
      if (times.isEmpty && timerAt == null) continue;
      final startDay = p.running > 0
          ? dayOf(DateTime.fromMillisecondsSinceEpoch(p.running))
          : today;
      final targetGoal = p.log(startDay)['goal'] as num? ?? p.goal;
      payload.add({
        for (final field in [
          'id',
          'name',
          'vibrate',
          'start',
          'step',
          'mask',
          'weekly',
          'pauses',
          'deadline',
        ])
          field: p.data[field],
        'times': times,
        'end': p.end,
        'done': [
          for (var i = monday(today); i <= today; i++)
            if (p.done(i)) i,
        ],
        if (timerAt != null) 'timerAt': timerAt,
        if (timerAt != null) 'goalText': '${number(targetGoal)} ${p.unit}',
      });
    }
    try {
      await habitChannel.invokeMethod<void>('habitSync', jsonEncode(payload));
    } on PlatformException {
      return;
    }
  }

  Future<void> resume() async {
    if (!Platform.isAndroid) return;
    final keys =
        await habitChannel.invokeListMethod<String>('habitPending') ?? [];
    final book = await load();
    if (keys.isEmpty &&
        !book.plans.any(
          (p) =>
              p.running > 0 &&
              (p.expired ||
                  dayOf(DateTime.fromMillisecondsSinceEpoch(p.running)) <
                      today),
        )) {
      return;
    }
    await change((b) {
      for (final p in b.plans) {
        if (p.running > 0 &&
            (p.expired ||
                dayOf(DateTime.fromMillisecondsSinceEpoch(p.running)) <
                    today)) {
          p.finishTimer(DateTime.now());
        }
        for (final k in keys.where((k) => k.startsWith('${p.id}:'))) {
          final day = int.parse(k.split(':').last);
          if (day == today && p.running > 0) {
            p.finishTimer(DateTime.now());
          }
          if (!p.done(day) && p.scheduled(day)) {
            p.record(
              day,
              p.goal,
              p.log(day)['note'] as String? ?? '',
              auto: true,
            );
          }
        }
      }
    });
    await habitChannel.invokeMethod<void>('habitAck', keys);
  }
}

final dailyTotalsProvider = StreamProvider<Map<int, List<num>>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return db
      .customSelect(
        """SELECT CAST(l.key AS INTEGER) AS day,
 habit_totals(json_extract(l.value,'\$.value'),json_extract(l.value,'\$.goal'),json_extract(l.value,'\$.type')=2) AS totals
 FROM app_settings s,json_each(s.value,'\$.plans') p,json_each(p.value,'\$.logs') l
 WHERE s.key='habits.v1' GROUP BY l.key""",
        readsFrom: {db.appSettings},
      )
      .watch()
      .map(
        (rows) => {
          for (final row in rows)
            row.read<int>(
              'day',
            ): (jsonDecode(row.read<String>('totals')) as List<dynamic>)
                .cast<num>(),
        },
      );
});
