import 'package:flutter/material.dart';

/// A fill/accent pair for one brightness mode. Fill backs a block or chip;
/// accent is used for borders, dots, and text that needs more contrast.
class PaletteTone {
  const PaletteTone({required this.fill, required this.accent});

  final Color fill;
  final Color accent;
}

class PaletteEntry {
  const PaletteEntry({
    required this.key,
    required this.label,
    required this.light,
    required this.dark,
  });

  final String key;
  final String label;
  final PaletteTone light;
  final PaletteTone dark;
}

/// Curated palette. Categories store [PaletteEntry.key], never a raw color —
/// see the note on `Categories.paletteKey` in database.dart.
const Map<String, PaletteEntry> kPalette = {
  'coral': PaletteEntry(
    key: 'coral',
    label: 'Coral',
    light: PaletteTone(fill: Color(0xFFFFE0DB), accent: Color(0xFFE85D45)),
    dark: PaletteTone(fill: Color(0xFF4A2A22), accent: Color(0xFFFF8A70)),
  ),
  'amber': PaletteEntry(
    key: 'amber',
    label: 'Amber',
    light: PaletteTone(fill: Color(0xFFFFF0D1), accent: Color(0xFFE8A93B)),
    dark: PaletteTone(fill: Color(0xFF4A3A18), accent: Color(0xFFFFC868)),
  ),
  'lemon': PaletteEntry(
    key: 'lemon',
    label: 'Lemon',
    light: PaletteTone(fill: Color(0xFFFBF6C9), accent: Color(0xFFD4B916)),
    dark: PaletteTone(fill: Color(0xFF423C12), accent: Color(0xFFE8D24A)),
  ),
  'sage': PaletteEntry(
    key: 'sage',
    label: 'Sage',
    light: PaletteTone(fill: Color(0xFFE3ECDD), accent: Color(0xFF6E9459)),
    dark: PaletteTone(fill: Color(0xFF29331F), accent: Color(0xFF9BC17F)),
  ),
  'mint': PaletteEntry(
    key: 'mint',
    label: 'Mint',
    light: PaletteTone(fill: Color(0xFFDBF2E7), accent: Color(0xFF33A177)),
    dark: PaletteTone(fill: Color(0xFF1E3A2E), accent: Color(0xFF5FCC9E)),
  ),
  'teal': PaletteEntry(
    key: 'teal',
    label: 'Teal',
    light: PaletteTone(fill: Color(0xFFD8EEF0), accent: Color(0xFF2C8C97)),
    dark: PaletteTone(fill: Color(0xFF1B3638), accent: Color(0xFF58C3CE)),
  ),
  'sky': PaletteEntry(
    key: 'sky',
    label: 'Sky',
    light: PaletteTone(fill: Color(0xFFDCEBFA), accent: Color(0xFF3079C6)),
    dark: PaletteTone(fill: Color(0xFF1E2F44), accent: Color(0xFF6FA9EC)),
  ),
  'indigo': PaletteEntry(
    key: 'indigo',
    label: 'Indigo',
    light: PaletteTone(fill: Color(0xFFE1E2F7), accent: Color(0xFF5A5FCB)),
    dark: PaletteTone(fill: Color(0xFF292A4A), accent: Color(0xFF8D91E8)),
  ),
  'violet': PaletteEntry(
    key: 'violet',
    label: 'Violet',
    light: PaletteTone(fill: Color(0xFFEEE0F7), accent: Color(0xFF9350C4)),
    dark: PaletteTone(fill: Color(0xFF38254A), accent: Color(0xFFC08AE8)),
  ),
  'rose': PaletteEntry(
    key: 'rose',
    label: 'Rose',
    light: PaletteTone(fill: Color(0xFFFBDFE9), accent: Color(0xFFD14D80)),
    dark: PaletteTone(fill: Color(0xFF472430), accent: Color(0xFFEF83AC)),
  ),
};

const PaletteTone _neutralLight =
    PaletteTone(fill: Color(0xFFECECEC), accent: Color(0xFF8A8A8A));
const PaletteTone _neutralDark =
    PaletteTone(fill: Color(0xFF2C2C2C), accent: Color(0xFFA0A0A0));

/// Resolves a stored [paletteKey] to a tone for the given brightness. Null or
/// unrecognised keys (unassigned categories) fall back to a neutral tone.
PaletteTone paletteTone(String? paletteKey, Brightness brightness) {
  final entry = paletteKey == null ? null : kPalette[paletteKey];
  if (entry == null) {
    return brightness == Brightness.dark ? _neutralDark : _neutralLight;
  }
  return brightness == Brightness.dark ? entry.dark : entry.light;
}
