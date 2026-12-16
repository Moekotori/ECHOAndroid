import 'dart:math' as math;

import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../features/connect/dsp/pc_dsp_page.dart';

class SamplePcDspPage extends StatefulWidget {
  const SamplePcDspPage({super.key});

  @override
  State<SamplePcDspPage> createState() => _SamplePcDspPageState();
}

class _SamplePcDspPageState extends State<SamplePcDspPage> {
  static const _frequencies = [
    31,
    63,
    125,
    250,
    500,
    1000,
    2000,
    4000,
    8000,
    16000,
  ];
  static const _gains = [0, 5, 3, -1, -2, 2.5, 3.5, 0, -2.5, 0];

  final _bands = [
    for (var i = 0; i < _frequencies.length; i++)
      <String, Object>{
        'frequencyHz': _frequencies[i],
        'gainDb': _gains[i],
        'enabled': true,
        'q': 1.3,
        'filterType': 'peaking',
      },
  ];
  final _mode = <String, bool>{'bypassed': false};
  final _limiter = <String, Object?>{
    'enabled': true,
    'ceilingDb': -1.0,
    'releaseMs': 80,
  };
  bool _enabled = true;
  double _preamp = -3, _headroom = -1;
  String? _preset = 'studio', _scene;
  final _moduleValues = <String, Object?>{
    'soundEffects.enabled': true,
    'soundEffects.preset': 'vocal',
    'channelBalance.enabled': true,
    'channelBalance.balance': 0.0,
    'stereoField.enabled': false,
    'stereoField.width': 1.15,
    'compressor.enabled': false,
    'compressor.thresholdDb': -18.0,
    'replayGain.enabled': true,
    'replayGain.target': -14.0,
    'src.enabled': true,
    'src.rate': 'family4x',
    'src.fir': true,
    'src.preset': 'hifi',
    'src.filter1x': 'echo-gauss-long',
    'src.filterNx': 'echo-hb',
    'src.backend': 'cpu',
    'src.dither': 'off',
    'src.ditherDepth': '24',
  };

  static const _srcTargets = {
    'compatibility48': 48000,
    'family2x': 88200,
    'family4x': 176400,
    'family8x': 352800,
  };

  Map<String, Object?> _srcReport() {
    final enabled = _moduleValues['src.enabled'] == true;
    final bypassed = _mode['bypassed'] == true;
    final target = enabled ? _srcTargets[_moduleValues['src.rate']] : null;
    final active = bypassed ? null : target;
    final fir =
        _moduleValues['src.fir'] == true &&
        _moduleValues['src.rate'] != 'compatibility48';
    return {
      'status': !enabled
          ? 'off'
          : bypassed
          ? 'bypassed'
          : 'active',
      'capability': bypassed ? 'bypassed' : 'ready',
      'inputHz': 44100,
      'targetHz': target,
      'activeHz': active,
      'deviceHz': active ?? 44100,
      'engine': active == null
          ? null
          : fir
          ? 'fir'
          : 'soxr',
      'activeBackend': active != null && fir
          ? _moduleValues['src.backend']
          : null,
      'latencyMs': active != null && fir ? 5.8 : null,
      'rates': [
        for (final rate in _srcTargets.entries)
          {'id': rate.key, 'targetHz': rate.value},
      ],
      'filters': const [
        {'id': 'echo-gauss-long', 'name': 'ECHO Gauss Long'},
        {'id': 'echo-hb', 'name': 'ECHO Halfband'},
      ],
      'filter1x': _moduleValues['src.filter1x'],
      'filterNx': _moduleValues['src.filterNx'],
      'backend': _moduleValues['src.backend'],
      'presets': const [
        {'id': 'hifi', 'name': 'HiFi'},
        {'id': 'realtime', 'name': 'Realtime Safe'},
      ],
      'activePreset': enabled ? _moduleValues['src.preset'] : null,
      'ditherModes': const [
        {'id': 'off', 'name': 'Off'},
        {'id': 'tpdf', 'name': 'TPDF'},
      ],
      'dither': _moduleValues['src.dither'],
      'ditherDepth': _moduleValues['src.ditherDepth'],
    };
  }

  Map<String, Object?> _module(
    String id,
    String zh,
    String en,
    List<Map<String, Object?>> fields,
  ) => {
    'id': id,
    'zh': zh,
    'en': en,
    'controls':
        [
              {'id': 'enabled', 'type': 'toggle', 'zh': '启用', 'en': 'Enabled'},
              ...fields,
            ]
            .map(
              (field) => {
                ...field,
                'value': _moduleValues['$id.${field['id']}'],
              },
            )
            .toList(),
  };

  Future<LinkDspState> _read({
    Future<void>? abort,
  }) async => LinkDspState.fromJson({
    'target': 'preview',
    'output': {'name': 'USB DAC · 96 kHz', 'route': 'local'},
    'mode': _mode,
    'equalizer': {'enabled': _enabled, 'bands': _bands, 'preampDb': _preamp},
    'responseDb': List.generate(121, (i) {
      final hz = 20 * math.pow(1000, i / 120);
      return _bands.where((b) => b['enabled'] == true).fold(0.0, (sum, band) {
        final octaves = math.log(hz / (band['frequencyHz'] as num)) / math.ln2;
        final q = band['q'] as num;
        return sum +
            (band['gainDb'] as num) * math.exp(-math.pow(octaves * q, 2));
      });
    }),
    'headroomDb': _headroom,
    'limiter': _limiter,
    'presets': [
      {'id': 'studio', 'name': 'Studio'},
      {'id': 'flat', 'name': 'Flat'},
    ],
    'scenes': const [
      {'id': 'night', 'name': 'Night listening'},
    ],
    'activePreset': _preset,
    'activeScene': _scene,
    'pcmSrc': _srcReport(),
    'modules': [
      _module('soundEffects', '音效处理', 'Sound effects', [
        {
          'id': 'preset',
          'type': 'choice',
          'zh': '音效',
          'en': 'Effect',
          'options': [
            {'id': 'vocal', 'zh': '清晰人声', 'en': 'Clear vocals'},
            {'id': 'bass', 'zh': '深沉低音', 'en': 'Deep bass'},
            {'id': 'hall', 'zh': '音乐厅', 'en': 'Concert hall'},
          ],
        },
      ]),
      _module('channelBalance', '声道平衡', 'Channel balance', [
        {
          'id': 'balance',
          'type': 'number',
          'zh': '左右平衡',
          'en': 'Balance',
          'range': {'min': -1, 'max': 1, 'step': .01, 'unit': '%'},
        },
      ]),
      _module('compressor', '压缩器', 'Compressor', [
        {
          'id': 'thresholdDb',
          'type': 'number',
          'zh': '阈值',
          'en': 'Threshold',
          'range': {'min': -72, 'max': 0, 'step': .1, 'unit': 'dB'},
        },
      ]),
      _module('stereoField', '立体声场', 'Stereo field', [
        {
          'id': 'width',
          'type': 'number',
          'zh': '声场宽度',
          'en': 'Width',
          'range': {'min': 0, 'max': 2, 'step': .01, 'unit': '%'},
        },
      ]),
      _module('replayGain', '音量均衡', 'ReplayGain', [
        {
          'id': 'target',
          'type': 'number',
          'zh': '目标响度',
          'en': 'Target loudness',
          'range': {'min': -24, 'max': -11, 'step': .1, 'unit': 'LUFS'},
        },
      ]),
      _module('src', 'PCM 升频', 'PCM upsampling', const [
        {'id': 'fir', 'type': 'toggle', 'zh': 'FIR 滤波', 'en': 'FIR filter'},
        {'id': 'rate', 'type': 'choice', 'zh': '采样率', 'en': 'Sample rate'},
      ]),
    ],
  });

  Future<LinkDspState> _edit(
    String target,
    LinkDspChange change, {
    Future<void>? abort,
  }) async {
    final value = change.value;
    switch (change.action) {
      case LinkDspAction.bypass:
        _mode['bypassed'] = value as bool;
      case LinkDspAction.equalizer:
        _enabled = value as bool;
      case LinkDspAction.preset:
        _preset = value as String;
        for (var i = 0; i < _bands.length; i++) {
          _bands[i]['gainDb'] = _preset == 'flat' ? 0 : _gains[i];
        }
      case LinkDspAction.listeningScene:
        _scene = value as String;
        _headroom = -6;
      case LinkDspAction.preamp:
        _preamp = value as double;
      case LinkDspAction.headroom:
        _headroom = value as double;
      case LinkDspAction.limiter:
        _limiter['enabled'] = value;
      case LinkDspAction.limiterCeiling:
        _limiter['ceilingDb'] = value;
      case LinkDspAction.limiterRelease:
        _limiter['releaseMs'] = value;
      case LinkDspAction.moduleSetting:
        _moduleValues['${change.module}.${change.field}'] = value;
        if (change.module == 'soundEffects' && change.field == 'preset') {
          _moduleValues['soundEffects.enabled'] = true;
        }
        if (change.module == 'src') {
          if (change.field == 'mode') {
            _moduleValues['src.enabled'] = value != 'off';
            if (value != 'off') _moduleValues['src.rate'] = value;
            _moduleValues['src.preset'] = null;
          } else if (change.field == 'preset') {
            _moduleValues['src.enabled'] = true;
            _moduleValues['src.rate'] = 'family4x';
            _moduleValues['src.fir'] = true;
            _moduleValues['src.backend'] = 'cpu';
            _moduleValues['src.filter1x'] = value == 'hifi'
                ? 'echo-gauss-long'
                : 'echo-hb';
            _moduleValues['src.filterNx'] = 'echo-hb';
          }
        }
      case LinkDspAction.bandGain:
      case LinkDspAction.bandFrequency:
      case LinkDspAction.bandQ:
      case LinkDspAction.bandEnabled:
      case LinkDspAction.bandFilter:
        final band = _bands[change.band!];
        final key = switch (change.action) {
          LinkDspAction.bandGain => 'gainDb',
          LinkDspAction.bandFrequency => 'frequencyHz',
          LinkDspAction.bandQ => 'q',
          LinkDspAction.bandEnabled => 'enabled',
          _ => 'filterType',
        };
        band[key] = value!;
        _preset = null;
    }
    return _read();
  }

  @override
  Widget build(BuildContext context) =>
      PcDspPage.sample(deviceName: 'ECHO Studio', read: _read, edit: _edit);
}
