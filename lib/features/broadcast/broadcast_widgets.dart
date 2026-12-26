import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/colors.dart';
import '../../design/glass.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/sheet_button.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';

/// 一组行放进同一张平面卡片，行间细线从 [inset] 处画起（对齐行内文字）。
class BroadcastGroup extends StatelessWidget {
  const BroadcastGroup({super.key, required this.children, this.inset = 16});

  final List<Widget> children;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GlassCard(
        radius: 20,
        clip: true,
        child: AnimatedSize(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.emphasized,
          alignment: Alignment.topCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: EdgeInsets.only(left: inset),
                    child: Container(height: .5, color: c.hair),
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 发现区的分类格：每组一个小标题（可无），四格一行，每格是平面卡片上居中的名字。
class BroadcastCategoryGrid extends StatelessWidget {
  const BroadcastCategoryGrid({super.key, required this.groups});

  /// 每组的标题（为空时不显示）与格子：名字和点按动作。
  final List<(String?, List<(String, VoidCallback)>)> groups;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (g, (title, cells)) in groups.indexed) ...[
            if (g > 0) const SizedBox(height: 8),
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: c.fg3,
                  ),
                ),
              ),
            for (var i = 0; i < cells.length; i += 4)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    for (var j = i; j < i + 4; j++) ...[
                      if (j > i) const SizedBox(width: 8),
                      Expanded(
                        child: j < cells.length
                            ? _CategoryTile(
                                label: cells[j].$1,
                                onTap: cells[j].$2,
                              )
                            : const SizedBox(),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .95,
    onTap: onTap,
    semanticLabel: label,
    child: GlassCard(
      radius: 14,
      height: 46,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: EchoColors.of(context).fg,
        ),
      ),
    ),
  );
}

class BroadcastFeedback extends StatelessWidget {
  const BroadcastFeedback(this.text, {super.key, this.onRetry, this.icon});

  final String text;
  final VoidCallback? onRetry;

  /// 整页为空时给一枚图标；列表中间的提示不需要。
  final IconData? icon;

  @override
  Widget build(BuildContext context) => EchoEmptyState(
    icon: icon,
    title: text,
    dense: icon == null,
    action: onRetry == null ? null : context.l10n.retry,
    onAction: onRetry,
  );
}

/// Recognize pasted links locally, before saving a search or calling a
/// directory. Plain station names and frequencies such as FM 98.1 stay queries.
bool isBroadcastLink(String value) {
  final term = value.trim();
  if (term.contains('://') || term.startsWith('//')) return true;
  if (RegExp(r'^(https?:|feed:|www\.)', caseSensitive: false).hasMatch(term)) {
    return true;
  }
  return RegExp(r'^[^\s/:?#]+:\d{1,5}(?:[/?#]|$)').hasMatch(term) ||
      RegExp(r'^[^\s./?#]+(?:\.[^\s./?#]+)+[/?#]').hasMatch(term);
}

class BroadcastLinkAction extends StatelessWidget {
  const BroadcastLinkAction({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: BroadcastGroup(
      children: [
        Material(
          type: MaterialType.transparency,
          child: ListTile(
            leading: const Icon(Icons.link_rounded),
            title: Text(label),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: onTap,
          ),
        ),
      ],
    ),
  );
}

Future<bool?> showBroadcastInput(
  BuildContext context, {
  required String title,
  required String addressLabel,
  required String submitLabel,
  required String errorMessage,
  required Future<void> Function(String name, String address) submit,
  bool includeName = false,
  String initialAddress = '',
  String Function(Object error)? describeError,
  String? Function(String address)? checkAddress,
}) => showEchoSheet<bool>(
  context,
  builder: (_) => _BroadcastInput(
    title: title,
    addressLabel: addressLabel,
    submitLabel: submitLabel,
    errorMessage: errorMessage,
    submit: submit,
    includeName: includeName,
    initialAddress: initialAddress,
    describeError: describeError,
    checkAddress: checkAddress,
  ),
);

class _BroadcastInput extends StatefulWidget {
  const _BroadcastInput({
    required this.title,
    required this.addressLabel,
    required this.submitLabel,
    required this.errorMessage,
    required this.submit,
    required this.includeName,
    required this.initialAddress,
    this.describeError,
    this.checkAddress,
  });

  final String title, addressLabel, submitLabel, errorMessage;
  final Future<void> Function(String, String) submit;
  final bool includeName;
  final String initialAddress;

  /// 把失败原因翻成给用户的话；缺省用 [errorMessage]。
  final String Function(Object error)? describeError;

  /// 替换缺省的 http(s) 地址检查，返回错误文案或 null。
  final String? Function(String address)? checkAddress;

  @override
  State<_BroadcastInput> createState() => _BroadcastInputState();
}

class _BroadcastInputState extends State<_BroadcastInput> {
  final _name = TextEditingController();
  late final _address = TextEditingController(text: widget.initialAddress);
  final _nameFocus = FocusNode();
  final _addressFocus = FocusNode();
  bool _nameError = false;
  bool _saving = false;
  String? _error;

  void _invalid(String message, {bool name = false}) {
    setState(() {
      _error = message;
      _nameError = name;
    });
    (name ? _nameFocus : _addressFocus).requestFocus();
  }

  Future<void> _submit() async {
    if (_saving || ModalRoute.isCurrentOf(context) == false) return;
    final address = _address.text.trim();
    final uri = Uri.tryParse(address);
    if (widget.checkAddress case final check?) {
      if (check(address) case final problem?) {
        _invalid(problem);
        return;
      }
    } else if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      _invalid(context.l10n.validBroadcastAddressRequired);
      return;
    }
    if (widget.includeName && _name.text.trim().isEmpty) {
      _invalid(context.l10n.stationNameRequired, name: true);
      return;
    }
    setState(() {
      _saving = true;
      _nameError = false;
      _error = null;
    });
    try {
      await widget.submit(_name.text.trim(), address);
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) {
        if (route.isActive) Navigator.of(context).removeRoute(route, true);
      } else {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = widget.describeError?.call(error) ?? widget.errorMessage;
      });
    }
  }

  void _clearError(String _) {
    if (_error != null) setState(() => _error = null);
  }

  @override
  void dispose() {
    _nameFocus.dispose();
    _addressFocus.dispose();
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return PopScope<bool>(
      canPop: !_saving,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          clipBehavior: Clip.none,
          child: SheetFrame(
            title: widget.title,
            children: [
              if (widget.includeName) ...[
                _InputField(
                  controller: _name,
                  focusNode: _nameFocus,
                  failed: error != null && _nameError,
                  icon: Icons.radio_rounded,
                  hint: context.l10n.stationName,
                  autofocus: true,
                  enabled: !_saving,
                  maxLength: 120,
                  action: TextInputAction.next,
                  onChanged: _clearError,
                ),
                if (_nameError && error != null) _message(error),
                const SizedBox(height: 8),
              ],
              _InputField(
                controller: _address,
                focusNode: _addressFocus,
                icon: Icons.link_rounded,
                hint: widget.addressLabel,
                autofocus: !widget.includeName && widget.initialAddress.isEmpty,
                enabled: !_saving,
                url: true,
                failed: error != null && !_nameError,
                action: TextInputAction.done,
                onChanged: _clearError,
                onSubmitted: (_) => _submit(),
              ),
              if (!_nameError && error != null) _message(error),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    SheetButton(
                      label: context.l10n.cancel,
                      onTap: _saving ? null : () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 8),
                    ListenableBuilder(
                      listenable: _address,
                      builder: (context, _) => SheetButton(
                        label: widget.submitLabel,
                        primary: true,
                        busy: _saving,
                        onTap: _address.text.trim().isEmpty ? null : _submit,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _message(String message) => Semantics(
    liveRegion: true,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(26, 8, 26, 0),
      child: Text(
        message,
        style: TextStyle(
          fontSize: 13,
          height: 18 / 13,
          color: Theme.of(context).colorScheme.error,
        ),
      ),
    ),
  );
}

/// 弹层里的浅底输入框：左侧图标、单行输入、有字时出现的清除钮。
class _InputField extends StatelessWidget {
  const _InputField({
    required this.controller,
    required this.focusNode,
    required this.icon,
    required this.hint,
    required this.enabled,
    required this.action,
    required this.onChanged,
    this.autofocus = false,
    this.url = false,
    this.failed = false,
    this.maxLength,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final IconData icon;
  final String hint;
  final bool enabled, autofocus, url, failed;
  final TextInputAction action;
  final int? maxLength;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final errorInk = Theme.of(context).colorScheme.error;
    return AnimatedContainer(
      duration: Motion.of(context, Motion.fast),
      constraints: const BoxConstraints(minHeight: 50),
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
      decoration: BoxDecoration(
        color: c.isDark ? c.surfaceHigh : c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: failed ? errorInk.withValues(alpha: .7) : c.line,
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 19, color: failed ? errorInk : c.fg3),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: autofocus,
              enabled: enabled,
              maxLength: maxLength,
              minLines: 1,
              maxLines: url ? 3 : 1,
              inputFormatters: url
                  ? [FilteringTextInputFormatter.singleLineFormatter]
                  : null,
              keyboardType: url ? TextInputType.url : TextInputType.text,
              textInputAction: action,
              autocorrect: !url,
              enableSuggestions: !url,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              cursorColor: c.fg,
              style: TextStyle(fontSize: 15, color: enabled ? c.fg : c.fg2),
              decoration: InputDecoration.collapsed(
                hintText: hint,
                hintStyle: TextStyle(fontSize: 15, color: c.fg3),
              ).copyWith(counterText: ''),
            ),
          ),
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final has = enabled && controller.text.isNotEmpty;
              return AnimatedOpacity(
                opacity: has ? 1 : 0,
                duration: Motion.of(context, Motion.fast),
                child: IgnorePointer(
                  ignoring: !has,
                  child: Pressable(
                    scale: .86,
                    onTap: () {
                      controller.clear();
                      focusNode.requestFocus();
                      onChanged('');
                    },
                    semanticLabel: context.l10n.clearText,
                    child: SizedBox.square(
                      dimension: 40,
                      child: Icon(Icons.cancel_rounded, size: 18, color: c.fg3),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
