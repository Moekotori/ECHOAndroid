import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'pressable.dart';
import 'sheet_frame.dart';

typedef WheelTime = ({int hour, int minute});

/// 选一个时刻：小时和分钟两只滚轮，分钟按 [minuteStep] 取整。点「完成」才返回。
Future<WheelTime?> showTimeWheelSheet(
  BuildContext context, {
  required String title,
  required WheelTime initial,
  required String confirm,
  String? note,
  int minuteStep = 5,
}) => showEchoSheet<WheelTime>(
  context,
  builder: (context) => _TimeWheelSheet(
    title: title,
    note: note,
    initial: initial,
    confirm: confirm,
    step: minuteStep,
  ),
);

class _TimeWheelSheet extends StatefulWidget {
  const _TimeWheelSheet({
    required this.title,
    required this.note,
    required this.initial,
    required this.confirm,
    required this.step,
  });

  final String title, confirm;
  final String? note;
  final WheelTime initial;
  final int step;

  @override
  State<_TimeWheelSheet> createState() => _TimeWheelSheetState();
}

class _TimeWheelSheetState extends State<_TimeWheelSheet> {
  late int _hour = widget.initial.hour;
  late int _minute = widget.initial.minute ~/ widget.step * widget.step;
  late final _hours = FixedExtentScrollController(initialItem: _hour);
  late final _minutes = FixedExtentScrollController(
    initialItem: _minute ~/ widget.step,
  );

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SheetFrame(
      title: widget.title,
      note: widget.note,
      children: [
        SizedBox(
          height: 5 * _extent,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // 选中带：一条浅色胶囊垫在两只滚轮中间那一行下面。
              Container(
                height: _extent,
                margin: const EdgeInsets.symmetric(horizontal: 24),
                decoration: BoxDecoration(
                  color: c.fg.withValues(alpha: .06),
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _Wheel(
                    controller: _hours,
                    count: 24,
                    label: (i) => i.toString().padLeft(2, '0'),
                    onChanged: (i) => _hour = i,
                  ),
                  Text(
                    ':',
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                      color: c.fg,
                    ),
                  ),
                  _Wheel(
                    controller: _minutes,
                    count: 60 ~/ widget.step,
                    label: (i) => (i * widget.step).toString().padLeft(2, '0'),
                    onChanged: (i) => _minute = i * widget.step,
                  ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Pressable(
            semanticLabel: widget.confirm,
            onTap: () =>
                Navigator.of(context).pop((hour: _hour, minute: _minute)),
            child: Container(
              height: 50,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.fg,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                widget.confirm,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: c.bg,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

const _extent = 46.0;

class _Wheel extends StatelessWidget {
  const _Wheel({
    required this.controller,
    required this.count,
    required this.label,
    required this.onChanged,
  });

  final FixedExtentScrollController controller;
  final int count;
  final String Function(int) label;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return SizedBox(
      width: 84,
      child: ListWheelScrollView.useDelegate(
        controller: controller,
        itemExtent: _extent,
        diameterRatio: 1.6,
        perspective: .004,
        overAndUnderCenterOpacity: .35,
        physics: const FixedExtentScrollPhysics(),
        onSelectedItemChanged: (i) {
          HapticFeedback.selectionClick();
          onChanged(i % count);
        },
        childDelegate: ListWheelChildLoopingListDelegate(
          children: [
            for (var i = 0; i < count; i++)
              Center(
                child: Text(
                  label(i),
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                    color: c.fg,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
