import 'package:material_ui/material_ui.dart';

import '../../design/remembered_scroll.dart';

import '../../design/empty_state.dart';
import '../../design/page_memory.dart';

import '../../design/search_field.dart';
import '../../l10n/localization.dart';
import 'global_search.dart';

/// 没有本机曲库时（iOS、样例）的全局搜索：只列功能和设置。
/// 有曲库时全局搜索直接用曲库搜索页，把这两组放在曲目结果之前。
class GlobalSearchPage extends StatefulWidget {
  const GlobalSearchPage({super.key, required this.sections});
  final GlobalSearchSections sections;

  @override
  State<GlobalSearchPage> createState() => _GlobalSearchPageState();
}

class _GlobalSearchPageState extends State<GlobalSearchPage> {
  final _input = TextEditingController();
  var _query = '';
  late final _memory = PageMemory.maybeOf(context);
  final _position = RememberedScroll();
  bool _restored = false;

  @override
  void initState() {
    super.initState();
    _query = _memory?.read<String>('global-search/query') ?? '';
    _input.text = _query;
    _restored = _query.isNotEmpty;
    _input.addListener(() {
      final value = _input.value;
      // 输入法组字时不搜，免得拼音字母闪出一堆结果。
      if (value.isComposingRangeValid && !value.composing.isCollapsed) return;
      final term = value.text.trim();
      if (term != _query) {
        _memory?.write('global-search/query', term);
        setState(() => _query = term);
      }
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final slivers = widget.sections.slivers(context, _query);
    _position.restore(context, 'global-search/${Uri.encodeComponent(_query)}');
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsetsDirectional.only(end: 16),
          child: EchoSearchField(
            controller: _input,
            hint: l10n.searchSettingsAndActions,
            autofocus: !_restored,
            maxLength: 256,
          ),
        ),
      ),
      body: CustomScrollView(
        controller: _position.controller,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          ...slivers,
          if (_query.isNotEmpty && slivers.isEmpty)
            EchoEmptyState(
              icon: Icons.search_rounded,
              title: l10n.searchNoResultsTitle(_query),
              detail: l10n.searchNoResultsDetail,
            ).sliver(),
        ],
      ),
    );
  }
}
