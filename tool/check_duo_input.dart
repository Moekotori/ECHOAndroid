import 'dart:io';

/// Checks one device trace, never infers that an unobserved physical key worked.
/// Usage: `dart run tool/check_duo_input.dart <round.log>`
void main(List<String> args) {
  if (args.length != 1 || !File(args.first).existsSync()) {
    stderr.writeln('Usage: dart run tool/check_duo_input.dart <round.log>');
    exitCode = 64;
    return;
  }
  final report = checkTrace(File(args.first).readAsLinesSync());
  for (final line in report.lines) {
    stdout.writeln(line);
  }
  exitCode = report.code;
}

const _keys = ['up', 'down', 'left', 'right', 'A', 'B', 'X', 'Y', 'L1', 'R1'];
const _paths = ['channel', 'view'];

({int code, List<String> lines}) checkTrace(Iterable<String> lines) {
  final header = RegExp(r'^start round=(\d+) display=(\d+)$');
  final event = RegExp(
    r'^(host|B) #(\d+) (\w+):(down|repeat|up):(\d+) path=(channel|view) ',
  );
  final counts = <String, Map<String, int>>{};
  final pressCounts = <String, int>{};
  final held = <String>{};
  final pending = <int, ({String stamp, int count})>{};
  final errors = <String>[];
  var round = '';
  var ready = false;
  var sent = 0;
  var paired = 0;
  var touch = 'initial';
  for (final raw in lines) {
    final line = raw.replaceFirst(RegExp(r'^\d+ '), '');
    final start = header.firstMatch(line);
    if (start != null) {
      if (round.isNotEmpty) errors.add('日志包含多轮数据');
      round = start[1]!;
      continue;
    }
    if (line.startsWith('B ready=true ') && line.endsWith('round=$round')) {
      ready = true;
      continue;
    }
    if (line.startsWith('touch=')) {
      touch = line.split(' ').first.substring(6);
      continue;
    }
    if (line.startsWith('path=')) {
      // Switching transports is itself a touch; count subsequent tests separately.
      touch = 'initial';
      continue;
    }
    if (line.startsWith('stop sent=')) {
      if (!line.startsWith('stop sent=$sent pending=[]')) errors.add(line);
      continue;
    }
    final m = event.firstMatch(line);
    if (m == null || !_keys.contains(m[3])) {
      if (line.isNotEmpty) errors.add(line);
      continue;
    }
    final seq = int.parse(m[2]!);
    final key = m[3]!;
    final phase = m[4]!;
    final path = m[6]!;
    final stamp = '$path/$key:$phase:${m[5]}';
    final id = '$path/$key';
    if (m[1] == 'host') {
      sent++;
      if (!ready || seq != sent || pending.containsKey(seq)) errors.add(line);
      final count = (pressCounts[id] ?? 0) + (phase == 'down' ? 1 : 0);
      pressCounts[id] = count;
      pending[seq] = (stamp: stamp, count: count);
      if (phase == 'down') {
        if (!held.add(id)) errors.add('重复按下：$line');
        final group = counts.putIfAbsent('$path/$touch', () => {});
        group[key] = (group[key] ?? 0) + 1;
      } else if (phase == 'up' ? !held.remove(id) : !held.contains(id)) {
        errors.add('未配对的松开或长按：$line');
      }
      if (line.contains('via=cancel')) errors.add('生命周期中断：$line');
    } else {
      final effect = switch (phase) {
        'up' => 'up',
        'repeat' when !_keys.take(4).contains(key) => 'ignored',
        'down' when key == 'Y' => 'unbound',
        _ => key,
      };
      final expected = pending.remove(seq);
      if (expected == null ||
          expected.stamp != stamp ||
          !line.endsWith('match=true effect=$effect count=${expected.count}')) {
        errors.add('回执异常：$line');
      } else {
        paired++;
      }
    }
  }
  if (round.isEmpty || !ready) errors.add('缺少本轮启动或下屏就绪记录');
  if (pending.isNotEmpty) errors.add('未回执序号：${pending.keys.join(',')}');
  if (held.isNotEmpty) errors.add('尚未松开：${held.join(',')}');
  final report = ['轮次 $round · 发送 $sent · 已配对 $paired · 异常 ${errors.length}'];
  var complete = false;
  for (final path in _paths) {
    var covered = true;
    for (final scene in ['initial', 'upper', 'lower']) {
      final group = counts['$path/$scene'] ?? {};
      if (group.length != _keys.length) covered = false;
      report.add(
        '$path/$scene  ${_keys.map((k) => '$k:${group[k] ?? 0}').join(' ')}',
      );
    }
    if (covered) complete = true;
  }
  report.addAll(errors.take(12));
  final code = errors.isNotEmpty
      ? 1
      : complete
      ? 0
      : 2;
  report.add(switch (code) {
    0 => '至少一条路径日志配对完整；仍需对照实际按压次数与下屏实见。',
    1 => '日志存在异常，请按序号检查。',
    _ => '证据不足：至少一条路径须覆盖初始、触摸上屏后、触摸下屏后的 10 个键。',
  });
  return (code: code, lines: report);
}
