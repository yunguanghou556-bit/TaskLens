import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/features/habits/plans.dart';

void main() {
  final morning = DateTime(2026, 12, 15, 9, 0);
  final morningMs = morning.millisecondsSinceEpoch;
  final startDay = dayOf(morning);

  Plan makePlan(Map<String, dynamic> overrides) {
    return Plan({
      'id': 'plan-1',
      'name': '毛概学习',
      'type': 2,
      'goal': 30,
      'unit': '分钟',
      'start': startDay,
      'since': morningMs,
      ...overrides,
    });
  }

  test('non-timer or stopped plan returns null', () {
    expect(makePlan({'type': 0}).timerGoalAtMs(), isNull);
    expect(makePlan({'since': null}).timerGoalAtMs(), isNull);
  });

  test('forward timer schedules exact remaining duration', () {
    expect(makePlan({}).timerGoalAtMs(), morningMs + 1800 * 1000);

    final halfDone = makePlan({
      'logs': {
        '$startDay': {'value': 16.5, 'note': '', 'goal': 30},
      },
    });
    expect(halfDone.timerGoalAtMs(), morningMs + 810 * 1000);
  });

  test('already completed today returns null', () {
    final completed = makePlan({
      'logs': {
        '$startDay': {'value': 30, 'note': '', 'goal': 30},
      },
    });
    expect(completed.timerGoalAtMs(), isNull);
  });

  test('crossing midnight or task deadline returns null', () {
    final lateNight = DateTime(2026, 12, 15, 23, 45).millisecondsSinceEpoch;
    final crossesMidnight = makePlan({'since': lateNight});
    expect(crossesMidnight.timerGoalAtMs(), isNull);

    final tightDeadline = makePlan({'deadline': morningMs + 1000 * 1000});
    expect(tightDeadline.timerGoalAtMs(), isNull);
  });

  test('pomodoro timer accounts for rest intervals', () {
    final singlePomodoro = makePlan({
      'tomato': true,
      'work': 25,
      'rest': 5,
      'goal': 25,
    });
    expect(singlePomodoro.timerGoalAtMs(), morningMs + 1500 * 1000);

    final crossRest = makePlan({
      'tomato': true,
      'work': 25,
      'rest': 5,
      'goal': 30,
    });
    expect(crossRest.timerGoalAtMs(), morningMs + 2100 * 1000);

    final fromMiddleOfRest = makePlan({
      'tomato': true,
      'work': 25,
      'rest': 5,
      'goal': 25,
      'phase': 1600,
    });
    expect(fromMiddleOfRest.timerGoalAtMs(), morningMs + 1700 * 1000);
  });
}
