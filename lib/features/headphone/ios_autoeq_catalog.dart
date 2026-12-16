import 'dart:convert';
import 'dart:io';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// iOS uses the same pinned offline measurements as the Android catalog.
class IosAutoEqCatalog implements HeadphoneCatalog {
  const IosAutoEqCatalog();

  static const _path =
      'third_party/echoandroid/core/data/src/main/assets/autoeq';
  static Future<_AutoEqIndex>? _loading;

  static Future<_AutoEqIndex> _load() => _loading ??= _read();

  static Future<_AutoEqIndex> _read() async {
    try {
      final data = await rootBundle.load('$_path/catalog-v1.tsv.gzip');
      final brands = await rootBundle.loadString('$_path/manufacturers.tsv');
      return await compute(_parse, (
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        brands,
      ));
    } on Exception {
      _loading = null;
      rethrow;
    }
  }

  Future<String?> configuration(String id) async =>
      (await _load()).byId[id]?.preset().configuration;

  @override
  Future<HeadphoneCatalogResult> search(
    HeadphoneCatalogSource source, {
    String query = '',
    String? brandId,
    bool refresh = false,
  }) async {
    if (source != HeadphoneCatalogSource.autoEq) {
      return const HeadphoneCatalogResult(brands: [], products: []);
    }
    final index = await _load();
    final terms = _terms(query).split(' ').where((term) => term.isNotEmpty);
    final matches = index.products.where(
      (product) =>
          (brandId == null || product.brand == brandId) &&
          terms.every(
            (term) =>
                product.search.contains(term) ||
                product.search.replaceAll(' ', '').contains(term),
          ),
    );
    return HeadphoneCatalogResult(
      brands: index.brands,
      products: [
        if (terms.isNotEmpty || brandId != null)
          for (final product in brandId == null ? matches.take(16) : matches)
            product.product(),
      ],
    );
  }
}

String _terms(String value) => value.toLowerCase().replaceAll(
  RegExp(r'[^\p{L}\p{N}]+', unicode: true),
  ' ',
);

class _AutoEqIndex {
  _AutoEqIndex(this.byId, this.products, this.brands);

  final Map<String, _AutoEqRow> byId;
  final List<_AutoEqProduct> products;
  final List<HeadphoneBrand> brands;
}

class _AutoEqProduct {
  _AutoEqProduct(this.brand, this.rows);

  final String brand;
  final List<_AutoEqRow> rows;
  String get name => rows.first.model;
  late final String search = _terms(
    '$name $brand ${rows.map((row) => row.author).join(' ')}',
  );

  HeadphoneProduct product() => HeadphoneProduct(
    id: rows.first.id,
    name: name,
    brand: brand,
    subtype: rows.first.subtype,
    presets: rows.map((row) => row.preset()).toList(growable: false),
  );
}

class _AutoEqRow {
  _AutoEqRow(this.fields, this.revision)
    : model = _decode(fields[3]),
      author = _decode(fields[2]),
      rig = _decode(fields[6]);

  final List<String> fields;
  final String revision, model, author, rig;
  String get id => 'autoeq:${fields[0]}';
  String get subtype => fields[1];

  HeadphonePreset preset() {
    final preamp = double.parse(fields[4]);
    final bands = [
      for (final value in fields[5].split(';')) _decodeBand(value.split(',')),
    ];
    final path = [author, rig, model, '$model ParametricEQ.txt'];
    return HeadphonePreset(
      id: id,
      source: HeadphoneCatalogSource.autoEq,
      model: model,
      author: 'AutoEQ',
      details: '$author · $rig',
      sourceUrl:
          'https://github.com/jaakkopasanen/AutoEq/blob/$revision/results/'
          '${path.map(Uri.encodeComponent).join('/')}',
      preampDb: preamp,
      filterCount: bands.length,
      configuration: jsonEncode({'preampDb': preamp, 'bands': bands}),
    );
  }
}

String _decode(String value) => utf8.decode(base64Decode(value));

Map<String, Object> _decodeBand(List<String> parts) => {
  'type': const {
    'P': 'peak_dip',
    'L': 'low_shelf',
    'H': 'high_shelf',
  }[parts[0]]!,
  'frequencyHz': double.parse(parts[1]),
  'gainDb': double.parse(parts[2]),
  'q': double.parse(parts[3]),
};

_AutoEqIndex _parse((Uint8List, String) source) {
  final aliases = <String, String>{};
  for (final line in const LineSplitter().convert(source.$2)) {
    if (line.isEmpty) continue;
    final names = line.split('\t');
    for (final name in names) {
      aliases[name.toLowerCase()] = names.first;
    }
  }
  final rows = <String, _AutoEqRow>{};
  final groups = <(String, String), _AutoEqProduct>{};
  var revision = '';
  for (final line in const LineSplitter().convert(
    utf8.decode(gzip.decode(source.$1)),
  )) {
    if (line.startsWith('# revision=')) revision = line.substring(11);
    if (line.isEmpty || line.startsWith('#')) continue;
    final row = _AutoEqRow(line.split('\t'), revision);
    rows[row.id] = row;
    var candidate = row.model.toLowerCase();
    while (candidate.contains(' ') && !aliases.containsKey(candidate)) {
      candidate = candidate.substring(0, candidate.lastIndexOf(' '));
    }
    final brand = aliases[candidate] ?? row.model.split(' ').first;
    groups
        .putIfAbsent((row.subtype, row.model), () => _AutoEqProduct(brand, []))
        .rows
        .add(row);
  }
  final products = groups.values.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final counts = <String, int>{};
  for (final product in products) {
    counts.update(product.brand, (count) => count + 1, ifAbsent: () => 1);
  }
  final brands = [
    for (final entry in counts.entries)
      (id: entry.key, name: entry.key, productCount: entry.value),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return _AutoEqIndex(rows, products, brands);
}
