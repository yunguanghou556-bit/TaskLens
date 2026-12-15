import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';

typedef ClockValue = ({int hour, int minute, int second});

Future<ClockValue?> pickClock({
  required BuildContext context,
  required TimeOfDay initialTime,
  int? seconds,
  String title = '选择时间',
}) => showDialog<ClockValue>(
  context: context,
  builder: (_) => _Clock(title, initialTime, seconds),
);

class _Clock extends StatefulWidget {
  const _Clock(this.title, this.time, this.seconds);
  final String title;
  final TimeOfDay time;
  final int? seconds;
  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  late final values = [widget.time.hour, widget.time.minute, ?widget.seconds];
  late final wheels = [
    for (final v in values) FixedExtentScrollController(initialItem: v),
  ];
  @override
  void dispose() {
    for (final c in wheels) {
      c.dispose();
    }
    super.dispose();
  }

  void jump(int h, int m) {
    wheels[0].jumpToItem(h);
    wheels[1].jumpToItem(m);
    if (wheels.length == 3) wheels[2].jumpToItem(0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final height = (MediaQuery.sizeOf(context).height * .28).clamp(
      132.0,
      230.0,
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text('24 小时制 · 上下滑动选择', style: theme.textTheme.bodySmall),
            const SizedBox(height: 18),
            Row(
              children: [
                for (var i = 0; i < values.length; i++)
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          ['时', '分', '秒'][i],
                          style: theme.textTheme.titleMedium,
                        ),
                        SizedBox(
                          height: height,
                          child: CupertinoPicker(
                            scrollController: wheels[i],
                            itemExtent: 44,
                            looping: true,
                            useMagnifier: true,
                            magnification: 1.10,
                            onSelectedItemChanged: (v) =>
                                setState(() => values[i] = v),
                            children: [
                              for (var n = 0; n < (i == 0 ? 24 : 60); n++)
                                Center(
                                  child: Text(
                                    n.toString().padLeft(2, '0'),
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(
                                          color: n == values[i]
                                              ? theme.colorScheme.onSurface
                                              : theme
                                                    .colorScheme
                                                    .onSurfaceVariant
                                                    .withValues(alpha: .48),
                                        ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            if (values.length == 3)
              Wrap(
                spacing: 6,
                children: [
                  ActionChip(
                    label: const Text('23:59:00'),
                    onPressed: () => jump(23, 59),
                  ),
                  ActionChip(
                    label: const Text('00:00:00'),
                    onPressed: () => jump(0, 0),
                  ),
                  ActionChip(
                    label: const Text('当前时间加一分钟'),
                    onPressed: () {
                      final t = DateTime.now().add(const Duration(minutes: 1));
                      jump(t.hour, t.minute);
                    },
                  ),
                ],
              ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, (
                      hour: wheels[0].selectedItem % 24,
                      minute: wheels[1].selectedItem % 60,
                      second: wheels.length == 3
                          ? wheels[2].selectedItem % 60
                          : 0,
                    )),
                    child: const Text('完成'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
