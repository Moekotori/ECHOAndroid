enum LegacyLyricsLook {
  typePoster('type_poster'),
  scrapbook('scrapbook'),
  halftone('halftone'),
  pixelMosaic('pixel_mosaic'),
  contours('contours'),
  dither('dither'),
  glyphField('glyph_field'),
  fullCover('full_cover'),
  grooveSpiral('groove_spiral');

  const LegacyLyricsLook(this.id);

  final String id;

  bool get isFullBleed => switch (this) {
    typePoster || scrapbook || grooveSpiral => false,
    _ => true,
  };

  String? get displayFont => switch (this) {
    typePoster => 'EchoPoster',
    scrapbook => 'EchoHand',
    grooveSpiral => 'serif',
    _ => null,
  };

  String? get lyricsFont => displayFont;

  bool get paperLyrics => switch (this) {
    typePoster || scrapbook => true,
    _ => false,
  };
}
