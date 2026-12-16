import 'package:material_ui/material_ui.dart';

import '../features/player/player_options.dart';

/// 样例投送列表：与互联中心的样例设备对应，覆盖已连接、待配对、只读和离线。
const sampleCastTargets = [
  CastTarget(
    id: 'local',
    name: '这台手机',
    detail: 'USB DAC · 独占',
    output: 'USB DAC',
    icon: Icons.smartphone_rounded,
  ),
  CastTarget(
    id: 'study',
    name: '书房 PC',
    detail: 'Echo Link · 8 ms',
    output: 'WASAPI 独占 · Topping E70',
    icon: Icons.desktop_windows_outlined,
  ),
  CastTarget(
    id: 'studio',
    name: 'STUDIO-WS',
    detail: '新设备 · 投送前需要配对',
    icon: Icons.desktop_windows_outlined,
    needsPairing: true,
  ),
  CastTarget(
    id: 'pad',
    name: '小米平板',
    detail: '只读曲库，不能接收投送',
    icon: Icons.tablet_android_rounded,
    available: false,
  ),
  CastTarget(
    id: 'mac',
    name: '客厅 MacBook',
    detail: '离线 · 昨天 23:14',
    icon: Icons.laptop_rounded,
    available: false,
  ),
];
