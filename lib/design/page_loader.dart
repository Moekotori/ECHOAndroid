import 'package:material_ui/material_ui.dart';

/// A lazy list builds its footer inside the cache area. Start the read after
/// layout, once per cursor, and leave retries to the error UI.
class PageLoader extends StatefulWidget {
  const PageLoader({super.key, required this.load});

  final VoidCallback load;

  @override
  State<PageLoader> createState() => _PageLoaderState();
}

class _PageLoaderState extends State<PageLoader> {
  bool _scheduled = false;

  @override
  Widget build(BuildContext context) {
    if (!_scheduled && TickerMode.valuesOf(context).enabled) {
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!TickerMode.valuesOf(context).enabled) {
          _scheduled = false;
          return;
        }
        widget.load();
      });
    }
    return const Padding(
      padding: EdgeInsets.all(16),
      child: Center(
        child: SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    );
  }
}

/// SliverToBoxAdapter builds even far off screen. Only mount the trigger
/// when this boundary actually comes into the viewport's cache.
class SliverPageLoader extends StatelessWidget {
  const SliverPageLoader({super.key, required this.load});

  final VoidCallback load;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) => SliverToBoxAdapter(
      child:
          constraints.remainingCacheExtent > 0 && constraints.scrollOffset < 52
          ? PageLoader(load: load)
          : const SizedBox(height: 52),
    ),
  );
}
