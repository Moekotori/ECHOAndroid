import 'dart:convert';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';

/// 样例耳机目录：几十个品牌、按类别生成的测量曲线，查询语义与原生目录一致。
///
/// OPRA 第一次读取返回「刷新失败、使用缓存」，点重试后恢复在线，两种状态都能看到。
final class SampleHeadphoneCatalog implements HeadphoneCatalog {
  SampleHeadphoneCatalog();

  bool _opraOnline = false;

  @override
  Future<HeadphoneCatalogResult> search(
    HeadphoneCatalogSource source, {
    String query = '',
    String? brandId,
    bool refresh = false,
  }) async {
    final opra = source == HeadphoneCatalogSource.opra;
    await Future<void>.delayed(
      Duration(milliseconds: opra ? (refresh ? 900 : 650) : 160),
    );
    if (opra && refresh) _opraOnline = true;
    final products = _products(source);
    final brands = <String, int>{};
    for (final p in products) {
      brands[p.brand] = (brands[p.brand] ?? 0) + 1;
    }
    final tokens = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    bool matches(HeadphoneProduct p) {
      final key = '${p.brand} ${p.name}'.toLowerCase();
      final compact = key.replaceAll(RegExp(r'[\s\-_.]'), '');
      return tokens.every((t) => key.contains(t) || compact.contains(t));
    }

    final found = brandId != null
        ? products.where((p) => p.brand == brandId && matches(p)).toList()
        : tokens.isEmpty
        ? <HeadphoneProduct>[]
        : products.where(matches).take(16).toList();
    return HeadphoneCatalogResult(
      brands: [
        for (final MapEntry(:key, :value) in brands.entries)
          (id: key, name: key, productCount: value),
      ],
      products: found,
      cacheFallback: opra && !_opraOnline,
    );
  }

  final _cache = <HeadphoneCatalogSource, List<HeadphoneProduct>>{};

  List<HeadphoneProduct> _products(HeadphoneCatalogSource source) =>
      _cache[source] ??= [
        for (final MapEntry(key: brand, value: models) in _brands.entries)
          if (source == HeadphoneCatalogSource.autoEq ||
              !_opraSkips.contains(brand))
            for (final (i, (name, kind)) in models.indexed)
              if (source == HeadphoneCatalogSource.autoEq || i % 4 != 3)
                _product(source, brand, name, kind),
      ];

  HeadphoneProduct _product(
    HeadphoneCatalogSource source,
    String brand,
    String name,
    String kind,
  ) {
    final r = _Rng('${source.id}$brand$name');
    final authors = _authors[source]![kind]!;
    final count = 1 + (r.next() * math.min(3, authors.length)).floor();
    return HeadphoneProduct(
      id: '${source.id}:$brand:$name',
      name: name,
      brand: brand,
      subtype: kind,
      presets: [
        for (final (j, author) in authors.take(count).indexed)
          _preset(source, brand, name, kind, author, j),
      ],
    );
  }

  HeadphonePreset _preset(
    HeadphoneCatalogSource source,
    String brand,
    String name,
    String kind,
    String author,
    int j,
  ) {
    final bands = _bands(_Rng('${source.id}$brand$name$author'), kind);
    final boost = bands.fold<double>(
      0,
      (m, b) => math.max(m, (b['gainDb']! as double)),
    );
    final preamp = -((boost + .4) * 10).roundToDouble() / 10;
    final target = kind == 'over-ear' ? 'Harman OE 2018' : 'Harman IE 2019';
    final id = '${source.id}:${'$brand$name$author'.hashCode.toUnsigned(32)}';
    return HeadphonePreset(
      source: source,
      id: id,
      model: '$brand $name',
      author: author,
      details: source == HeadphoneCatalogSource.opra && j == 1
          ? '$target · 低音 +2 dB'
          : target,
      preampDb: preamp,
      filterCount: bands.length,
      configuration: jsonEncode({'preampDb': preamp, 'bands': bands}),
    );
  }

  static List<Map<String, Object>> _bands(_Rng r, String kind) {
    double rr(double a, double b) => a + (b - a) * r.next();
    final raw = <(String, double, double, double)>[
      if (kind == 'over-ear') ...[
        ('low_shelf', 105, rr(2.5, 7), .7),
        ('peak_dip', rr(25, 45), rr(-2, 3), rr(.8, 1.6)),
        ('peak_dip', rr(160, 320), rr(-3.5, -.8), rr(.6, 1.2)),
        ('peak_dip', rr(900, 1500), rr(-2, 2), rr(1, 2.5)),
        ('peak_dip', rr(2200, 3400), rr(-3, 3), rr(1.5, 3)),
        ('peak_dip', rr(4200, 6200), rr(-6.5, -1.5), rr(2, 4.5)),
        ('peak_dip', rr(7000, 9500), rr(-4, 4), rr(2, 5)),
        ('peak_dip', rr(11000, 14000), rr(-3, 3), rr(1.5, 3)),
        ('high_shelf', 10000, rr(-3, 3), .7),
      ] else if (kind == 'in-ear') ...[
        ('low_shelf', 105, rr(-2, 5), .7),
        ('peak_dip', rr(150, 400), rr(-3, 0), rr(.6, 1.2)),
        ('peak_dip', rr(1200, 2000), rr(-2, 2), rr(1, 2)),
        ('peak_dip', rr(2400, 3600), rr(1, 5), rr(1, 2.5)),
        ('peak_dip', rr(5000, 7000), rr(-5, 2), rr(2, 4)),
        ('peak_dip', rr(8000, 10500), rr(-6, 3), rr(2.5, 5)),
        ('high_shelf', 10000, rr(-3, 2), .7),
        ('peak_dip', rr(15000, 17000), rr(-3, 3), rr(1, 2)),
      ] else ...[
        ('low_shelf', 105, rr(5, 9), .7),
        ('peak_dip', rr(200, 400), rr(-2, 0), rr(.7, 1.2)),
        ('peak_dip', rr(2000, 3200), rr(-1, 4), rr(1, 2)),
        ('peak_dip', rr(5000, 7000), rr(-5, 1), rr(2, 4)),
        ('high_shelf', 10000, rr(-1, 4), .7),
      ],
    ];
    double round(double v, int digits) {
      final p = math.pow(10, digits);
      return (v * p).roundToDouble() / p;
    }

    return [
      for (final (type, f, g, q) in raw)
        {
          'type': type,
          'frequencyHz': f.roundToDouble(),
          'gainDb': round(g, 1),
          'q': round(q, 2),
        },
    ];
  }

  static const _opraSkips = {'KZ', 'Dan Clark Audio', 'FiiO', '7Hz', 'Koss'};

  static const _authors = {
    HeadphoneCatalogSource.autoEq: {
      'over-ear': ['oratory1990', 'crinacle · GRAS', 'Rtings', 'Innerfidelity'],
      'in-ear': ['crinacle · 711', 'oratory1990', 'Super Review'],
      'earbud': ['crinacle · 711', 'Rtings'],
    },
    HeadphoneCatalogSource.opra: {
      'over-ear': ['oratory1990', 'Hyperphoenix', 'Rtings'],
      'in-ear': ['crinacle', 'Hyperphoenix'],
      'earbud': ['Rtings'],
    },
  };

  static const _brands = <String, List<(String, String)>>{
    '1More': [('Triple Driver', 'in-ear'), ('SonoFlow', 'over-ear')],
    '7Hz': [('Timeless', 'in-ear'), ('Salnotes Zero', 'in-ear')],
    '64 Audio': [('U12t', 'in-ear'), ('Nio', 'in-ear')],
    'AKG': [
      ('K371', 'over-ear'),
      ('K702', 'over-ear'),
      ('K712 Pro', 'over-ear'),
      ('K361', 'over-ear'),
      ('N5005', 'in-ear'),
    ],
    'Apple': [
      ('AirPods Pro 2', 'in-ear'),
      ('AirPods Pro 2 (ANC)', 'in-ear'),
      ('AirPods Max', 'over-ear'),
      ('AirPods 4', 'earbud'),
      ('EarPods', 'earbud'),
    ],
    'Audeze': [
      ('LCD-X', 'over-ear'),
      ('LCD-2 Classic', 'over-ear'),
      ('Maxwell', 'over-ear'),
    ],
    'Audio-Technica': [
      ('ATH-M50x', 'over-ear'),
      ('ATH-R70x', 'over-ear'),
      ('ATH-AD700X', 'over-ear'),
      ('ATH-M40x', 'over-ear'),
      ('ATH-E70', 'in-ear'),
    ],
    'Beyerdynamic': [
      ('DT 770 Pro 80', 'over-ear'),
      ('DT 990 Pro', 'over-ear'),
      ('DT 1990 Pro', 'over-ear'),
      ('Amiron Home', 'over-ear'),
      ('Xelento', 'in-ear'),
    ],
    'Bose': [
      ('QuietComfort Ultra', 'over-ear'),
      ('QuietComfort 45', 'over-ear'),
      ('QC Ultra Earbuds', 'in-ear'),
    ],
    'Dan Clark Audio': [
      ('Stealth', 'over-ear'),
      ('Expanse', 'over-ear'),
      ('Aeon 2 Noire', 'over-ear'),
    ],
    'Etymotic': [('ER2XR', 'in-ear'), ('ER4SR', 'in-ear')],
    'Final': [
      ('E3000', 'in-ear'),
      ('E5000', 'in-ear'),
      ('A4000', 'in-ear'),
      ('Sonorous III', 'over-ear'),
    ],
    'FiiO': [('FH3', 'in-ear'), ('FT3', 'over-ear'), ('FF3', 'earbud')],
    'Focal': [
      ('Clear MG', 'over-ear'),
      ('Utopia', 'over-ear'),
      ('Bathys', 'over-ear'),
      ('Elex', 'over-ear'),
    ],
    'Grado': [('SR80x', 'over-ear'), ('SR325x', 'over-ear')],
    'HiFiMAN': [
      ('Sundara', 'over-ear'),
      ('Arya Stealth', 'over-ear'),
      ('Edition XS', 'over-ear'),
      ('Ananda', 'over-ear'),
      ('HE400se', 'over-ear'),
      ('Susvara', 'over-ear'),
    ],
    'JBL': [('Tour One M2', 'over-ear'), ('Live Pro 2', 'in-ear')],
    'Koss': [('Porta Pro', 'over-ear'), ('KSC75', 'over-ear')],
    'KZ': [
      ('ZSN Pro X', 'in-ear'),
      ('ZEX Pro', 'in-ear'),
      ('EDX Pro', 'in-ear'),
    ],
    'Moondrop': [
      ('Aria', 'in-ear'),
      ('Blessing 3', 'in-ear'),
      ('Chu II', 'in-ear'),
      ('Kato', 'in-ear'),
      ('Variations', 'in-ear'),
      ('May', 'in-ear'),
    ],
    'Philips': [('Fidelio X2HR', 'over-ear'), ('SHP9500', 'over-ear')],
    'Samsung': [
      ('Galaxy Buds3 Pro', 'in-ear'),
      ('Galaxy Buds2 Pro', 'in-ear'),
      ('Galaxy Buds FE', 'in-ear'),
    ],
    'Sennheiser': [
      ('HD 600', 'over-ear'),
      ('HD 650', 'over-ear'),
      ('HD 660S2', 'over-ear'),
      ('HD 800 S', 'over-ear'),
      ('HD 560S', 'over-ear'),
      ('HD 490 Pro', 'over-ear'),
      ('IE 200', 'in-ear'),
      ('IE 600', 'in-ear'),
      ('IE 900', 'in-ear'),
      ('Momentum 4', 'over-ear'),
      ('Momentum True Wireless 4', 'in-ear'),
      ('HD 25', 'over-ear'),
      ('HD 280 Pro', 'over-ear'),
      ('MX 375', 'earbud'),
    ],
    'Shure': [
      ('SRH840A', 'over-ear'),
      ('SE215', 'in-ear'),
      ('SE846', 'in-ear'),
      ('Aonic 50', 'over-ear'),
    ],
    'Sony': [
      ('WH-1000XM5', 'over-ear'),
      ('WH-1000XM4', 'over-ear'),
      ('WF-1000XM5', 'in-ear'),
      ('MDR-7506', 'over-ear'),
      ('MDR-Z1R', 'over-ear'),
      ('IER-Z1R', 'in-ear'),
      ('MDR-MV1', 'over-ear'),
    ],
    'Stax': [('SR-L300', 'over-ear'), ('SR-009S', 'over-ear')],
    'Truthear': [
      ('Hexa', 'in-ear'),
      ('Zero:Red', 'in-ear'),
      ('Nova', 'in-ear'),
    ],
    'Ultrasone': [('Signature Pro', 'over-ear')],
    'Xiaomi': [('Buds 5 Pro', 'in-ear')],
    '索尼 Sony China': [('MDR-EX255AP', 'in-ear')],
  };
}

/// 按字符串播种的可复现随机数，样例曲线每次打开都一样。
final class _Rng {
  _Rng(String seed) {
    var h = 0x811c9dc5;
    for (final unit in seed.codeUnits) {
      h = ((h ^ unit) * 0x01000193) & 0xffffffff;
    }
    _state = h;
  }

  late int _state;

  double next() {
    _state = (_state * 1103515245 + 12345) & 0x7fffffff;
    return _state / 0x7fffffff;
  }
}
