import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum HeadphoneCatalogSource {
  autoEq('autoeq', 'AutoEq'),
  opra('opra', 'OPRA');

  const HeadphoneCatalogSource(this.id, this.label);
  final String id, label;
}

typedef HeadphoneBrand = ({String id, String name, int productCount});

@immutable
final class HeadphoneCatalogResult {
  const HeadphoneCatalogResult({
    required this.brands,
    required this.products,
    this.cacheFallback = false,
  });

  final List<HeadphoneBrand> brands;
  final List<HeadphoneProduct> products;

  /// OPRA is showing a cached catalog because the network refresh failed.
  final bool cacheFallback;
}

@immutable
final class HeadphoneProduct {
  const HeadphoneProduct({
    required this.id,
    required this.name,
    required this.brand,
    required this.presets,
    this.subtype,
  });

  final String id, name, brand;
  final String? subtype;
  final List<HeadphonePreset> presets;
}

@immutable
final class HeadphonePreset {
  const HeadphonePreset({
    required this.source,
    required this.id,
    required this.model,
    required this.author,
    required this.preampDb,
    required this.filterCount,
    required this.configuration,
    this.details,
    this.sourceUrl,
  });

  final HeadphoneCatalogSource source;
  final String id, model, author;
  final String? details, sourceUrl;
  final double preampDb;
  final int filterCount;

  /// Opaque native DSP snapshot. Keep it with the selected preset for offline playback.
  final String configuration;
}

abstract interface class HeadphoneCatalog {
  static HeadphoneCatalog? get device =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? const _AndroidHeadphoneCatalog()
      : null;

  /// Empty queries return brands. Pass a brand ID to browse all its products
  /// or use a non-empty query to search by brand and model.
  Future<HeadphoneCatalogResult> search(
    HeadphoneCatalogSource source, {
    String query = '',
    String? brandId,
    bool refresh = false,
  });
}

final class _AndroidHeadphoneCatalog implements HeadphoneCatalog {
  const _AndroidHeadphoneCatalog();

  static const _methods = MethodChannel('app.echo.platform/playback');

  @override
  Future<HeadphoneCatalogResult> search(
    HeadphoneCatalogSource source, {
    String query = '',
    String? brandId,
    bool refresh = false,
  }) async {
    final result = (await _methods.invokeMapMethod<String, Object?>(
      'searchHeadphoneCatalog',
      {
        'source': source.id,
        'query': query,
        'brandId': brandId,
        'refresh': refresh,
      },
    ))!;
    return HeadphoneCatalogResult(
      brands: List.unmodifiable(
        _rows(result, 'brands').map(
          (row) => (
            id: row['id'] as String,
            name: row['name'] as String,
            productCount: row['productCount'] as int,
          ),
        ),
      ),
      products: List.unmodifiable(
        _rows(result, 'products').map(
          (row) => HeadphoneProduct(
            id: row['id'] as String,
            name: row['name'] as String,
            brand: row['brand'] as String,
            subtype: row['subtype'] as String?,
            presets: List.unmodifiable(
              _rows(row, 'presets').map(
                (preset) => HeadphonePreset(
                  source: source,
                  id: preset['id'] as String,
                  model: preset['model'] as String,
                  author: preset['author'] as String,
                  details: preset['details'] as String?,
                  sourceUrl: preset['sourceUrl'] as String?,
                  preampDb: (preset['preampDb'] as num).toDouble(),
                  filterCount: preset['filterCount'] as int,
                  configuration: preset['configuration'] as String,
                ),
              ),
            ),
          ),
        ),
      ),
      cacheFallback: result['cacheFallback'] == true,
    );
  }

  static Iterable<Map<Object?, Object?>> _rows(
    Map<Object?, Object?> data,
    String key,
  ) => (data[key] as List<Object?>).cast<Map<Object?, Object?>>();
}
