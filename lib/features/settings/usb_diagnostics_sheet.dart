import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/sheet_frame.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import 'output_info.dart';

Future<void> showUsbDiagnostics(BuildContext context) =>
    showEchoSheet<void>(context, builder: (_) => const _UsbDiagnosticsSheet());

class _UsbDiagnosticsSheet extends StatefulWidget {
  const _UsbDiagnosticsSheet();

  @override
  State<_UsbDiagnosticsSheet> createState() => _UsbDiagnosticsState();
}

class _UsbDiagnosticsState extends State<_UsbDiagnosticsSheet> {
  Map<String, Object?>? _status;
  bool _reading = false, _failed = false;
  late final Timer _refresh;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
    _refresh = Timer.periodic(const Duration(seconds: 1), (_) => _read());
  }

  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    try {
      final status = await const AndroidAudioSettings().usbDiagnostics();
      if (mounted) {
        setState(() {
          _status = status;
          _failed = false;
        });
      }
    } on Exception {
      if (mounted && !_failed) setState(() => _failed = true);
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _refresh.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final status = _status ?? const {};
    final transfer = status['transfer'] as Map? ?? const {};
    final volume = status['volume'] as Map? ?? const {};
    final theme = Theme.of(context);
    String? values(List<Object?> fields) {
      final entries = fields.nonNulls.toList();
      return entries.isEmpty ? null : entries.join(' / ');
    }

    String? list(String key, [String Function(int)? format]) {
      final entries = (status[key] as List? ?? const []).whereType<int>();
      return entries.isEmpty
          ? null
          : entries.map((n) => format?.call(n) ?? '$n').join(', ');
    }

    Widget group(String title, Map<String, Object?> fields) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          for (final MapEntry(:key, :value) in fields.entries)
            if (value != null && value.toString().isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Text(key)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(value.toString(), textAlign: TextAlign.end),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );

    final device = status['device'];
    final rules = (status['rules'] as List? ?? const []).whereType<Map>();
    return SheetFrame(
      title: l.usbDiagnostics,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .63,
          ),
          // 读取中、失败、未接 DAC 与详情之间淡入淡出，弹层高度一并过渡；
          // 详情定时刷新时键不变，只更新数值。
          child: Swap(
            resize: true,
            alignment: Alignment.topCenter,
            child: _failed
                ? Text(l.usbReadFailed, key: const ValueKey('failed'))
                : _status == null
                ? const Center(
                    key: ValueKey('loading'),
                    child: CircularProgressIndicator(),
                  )
                : device == null
                ? Text(l.usbConnectDac, key: const ValueKey('none'))
                : SingleChildScrollView(
                    key: const ValueKey('detail'),
                    padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        group('$device', {
                          'VID / PID': values(
                            [status['vendorId'], status['productId']]
                                .whereType<int>()
                                .map((n) => n.toRadixString(16).padLeft(4, '0'))
                                .toList(),
                          ),
                          l.usbInterfaces: values([
                            status['audioClass'],
                            status['interfaceCount'],
                            status['streamingInterfaceCount'],
                          ]),
                          l.usbEndpoints: status['endpointSummary'],
                          l.usbFixedRate: list(
                            'supportedRates',
                            formatSampleRate,
                          ),
                          l.usbFixedDepth: list(
                            'supportedDepths',
                            (n) => '$n bit',
                          ),
                          l.usbFixedChannels: list('supportedChannels'),
                          l.usbRequestedRate: switch (status['requestedRate']) {
                            final int hz => formatSampleRate(hz),
                            _ => null,
                          },
                          l.usbTransport: status['transport'],
                          'Bit-Perfect': status['bitPerfect'],
                          l.usbLastError: values([
                            status['descriptorError'],
                            status['requestError'],
                          ]),
                        }),
                        if (volume.isNotEmpty)
                          group(l.usbVolumeMode, {
                            l.usbRequestedEffective: values([
                              volume['requested'],
                              volume['effective'],
                            ]),
                            l.usbHardwareReadback: values([
                              if (volume['hardwareDb'] case final num db)
                                '$db dB',
                              volume['readbackVerified'] == true
                                  ? l.usbVerified
                                  : null,
                            ]),
                            l.usbVolumeStatus: values([
                              volume['reason'],
                              if (volume['handoff'] == true) l.usbVolumeHandoff,
                              if (volume['closed'] == true) l.usbSessionClosed,
                            ]),
                          }),
                        if (transfer.isEmpty)
                          Text(l.usbNoTransferSample)
                        else
                          group(
                            transfer['closed'] == true
                                ? l.usbSessionClosed
                                : l.usbTransfer,
                            {
                              l.usbBufferFrames: values([
                                transfer['queuedFrames'],
                                transfer['minQueuedFrames'],
                                transfer['capacityFrames'],
                              ]),
                              l.currentFormat: values([
                                if (transfer['sampleRateHz'] case final int hz)
                                  formatSampleRate(hz),
                                if (transfer['bytesPerFrame']
                                    case final int bytes)
                                  '$bytes B/frame',
                              ]),
                              l.usbTransferRequests: values([
                                transfer['audioUrbs'],
                                transfer['feedbackUrbs'],
                              ]),
                              l.usbPacketErrors: values([
                                transfer['audioPacketErrors'],
                                transfer['feedbackPacketErrors'],
                              ]),
                              l.usbTransportFailures: values([
                                transfer['submitFailures'],
                                transfer['reapFailures'],
                              ]),
                              l.usbSupplyGaps: values([
                                transfer['supplyGapCount'],
                                transfer['supplyGapFrames'],
                              ]),
                              l.usbInvalidFeedback:
                                  transfer['invalidFeedbackCount'],
                              l.usbLastError: values([
                                transfer['lastErrorSource'],
                                transfer['lastErrorCode'],
                                if (transfer['fatal'] == true) l.usbFatal,
                              ]),
                              l.usbSampleAge: values([
                                if (transfer['ageMs'] case final int ms)
                                  '${ms ~/ 1000} s',
                              ]),
                            },
                          ),
                        if (rules.isNotEmpty)
                          group(l.usbCompatibility, {
                            for (final rule in rules)
                              '${rule['id']}': values([
                                rule['reason'],
                                rule['verification'],
                              ]),
                          }),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}
