import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wordchain/core/widgets/chunky.dart';

/// The tournament pages' icons, drawn from the canvas' inline SVG paths. Each is a
/// plain stroke/fill recipe over token colours (`svgHex`), never a hex value.
abstract final class TournamentIcons {
  static Widget _stroke(
    Color color,
    String body, {
    required double size,
    double width = 2.6,
    String viewBox = '0 0 24 24',
    bool joins = true,
  }) => SvgPicture.string(
    '<svg viewBox="$viewBox" fill="none" stroke="${svgHex(color)}" '
    'stroke-width="$width" stroke-linecap="round"'
    '${joins ? ' stroke-linejoin="round"' : ''}>$body</svg>',
    width: size,
    height: size,
  );

  /// «‹» pointing to the start side of the header.
  static Widget back(Color c) =>
      _stroke(c, '<path d="M9 5l7 7-7 7"/>', size: 20, width: 3);

  static Widget info(Color c, {double size = 20}) => _stroke(
    c,
    '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.1"/>',
    size: size,
    width: 2.8,
    joins: false,
  );

  static Widget check(Color c, {double size = 18, double width = 4}) => _stroke(
    c,
    '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
    size: size,
    width: width,
  );

  static Widget clock(Color c, {double size = 11}) => _stroke(
    c,
    '<circle cx="6" cy="6.5" r="4.5"/><path d="M6 4v2.6l1.6 1"/>',
    size: size,
    width: 2,
    viewBox: '0 0 12 12',
    joins: false,
  );

  /// The CTA's disc arrow, pointing to the start side.
  static Widget chevronStart(Color c) =>
      _stroke(c, '<path d="M15 5l-7 7 7 7"/>', size: 15, width: 3.2);

  static Widget people(Color c, {double size = 20}) => _stroke(
    c,
    '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c0-3.6 2.9-6 6.5-6s6.5 2.4 6.5 6"/>'
    '<circle cx="17" cy="9" r="2.6"/><path d="M17.5 14.2c2.4.4 4 2.4 4 5"/>',
    size: size,
    joins: false,
  );

  static Widget hourglass(Color c, {double size = 20}) => _stroke(
    c,
    '<path d="M6 3h12M6 21h12M7 3c0 5 5 6 5 9s-5 4-5 9M17 3c0 5-5 6-5 9s5 4 5 9"/>',
    size: size,
  );

  static Widget shieldCheck(Color c) => _stroke(
    c,
    '<path d="M12 3l7 3v5c0 5-3 8-7 10-4-2-7-5-7-10V6z"/><path d="M9 12l2.2 2.2L15.5 10"/>',
    size: 20,
  );

  static Widget bell(Color c) => _stroke(
    c,
    '<path d="M6 10a6 6 0 0 1 12 0c0 5 2 6.5 2 6.5H4S6 15 6 10z"/><path d="M10 20a2.2 2.2 0 0 0 4 0"/>',
    size: 20,
    width: 2.8,
  );

  static Widget lock(Color c) => _stroke(
    c,
    '<rect x="5" y="11" width="14" height="10" rx="3"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>',
    size: 14,
    width: 2.8,
  );

  static Widget phone(Color c, {double size = 15}) => _stroke(
    c,
    '<rect x="6" y="2.5" width="12" height="19" rx="3"/><path d="M11 18.5h2"/>',
    size: size,
    joins: false,
  );

  /// The disc's «play» triangle of «شروع بازی».
  static Widget play(Color fill, Color outline) => SvgPicture.string(
    '<svg viewBox="0 0 20 22"><path d="M16 3L4 11l12 8z" fill="${svgHex(fill)}" '
    'stroke="${svgHex(outline)}" stroke-width="2.6" stroke-linejoin="round"/></svg>',
    width: 13,
    height: 14,
  );

  static Widget bolt(Color fill, Color outline) => SvgPicture.string(
    '<svg viewBox="0 0 24 24"><path d="M13.5 2L5 13.5h6L9.5 22 19 9.5h-6.5z" '
    'fill="${svgHex(fill)}" stroke="${svgHex(outline)}" stroke-width="2.2" '
    'stroke-linejoin="round"/></svg>',
    width: 25,
    height: 25,
  );

  static Widget shieldStar(
    Color fill,
    Color outline,
    Color star,
  ) => SvgPicture.string(
    '<svg viewBox="0 0 24 24"><path d="M12 2.5l8 3v6c0 5-3.4 8.4-8 10-4.6-1.6-8-5-8-10v-6z" '
    'fill="${svgHex(fill)}" stroke="${svgHex(outline)}" stroke-width="2.2" stroke-linejoin="round"/>'
    '<path d="M12 8l1.5 3.2 3.4.4-2.5 2.3.7 3.4-3.1-1.7-3.1 1.7.7-3.4-2.5-2.3 3.4-.4z" '
    'fill="${svgHex(star)}" stroke="${svgHex(outline)}" stroke-width="1.2" stroke-linejoin="round"/></svg>',
    width: 25,
    height: 25,
  );

  /// The claim button's cup.
  static Widget trophy(Color fill, Color outline) => SvgPicture.string(
    '<svg viewBox="0 0 24 24" stroke="${svgHex(outline)}" stroke-width="2.4" '
    'stroke-linecap="round" stroke-linejoin="round">'
    '<path d="M7 3h10v6a5 5 0 0 1-10 0z" fill="${svgHex(fill)}"/>'
    '<path d="M7 5H3.5v2a3.5 3.5 0 0 0 3.5 3.5M17 5h3.5v2a3.5 3.5 0 0 1-3.5 3.5" fill="none"/>'
    '<path d="M12 14v4M8 21h8M9.5 18h5" fill="none"/></svg>',
    width: 26,
    height: 26,
  );

  /// The little crown over the champion's disc.
  static Widget crown(Color fill, Color outline) => SvgPicture.string(
    '<svg viewBox="0 0 22 16"><path d="M2 14L1 3l5.5 4L11 1l4.5 6L21 3l-1 11z" '
    'fill="${svgHex(fill)}" stroke="${svgHex(outline)}" stroke-width="2" stroke-linejoin="round"/></svg>',
    width: 28,
    height: 20,
  );

  /// The registration card's mini bracket with its cup (116×78).
  static Widget miniBracket({
    required Color outline,
    required Color indigo,
    required Color coral,
    required Color teal,
    required Color amber,
  }) => SvgPicture.string(
    '<svg viewBox="-4 0 128 100">'
    '<g fill="none" stroke="${svgHex(outline)}" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round">'
    '<path d="M16 12H38V26M16 40H38V26M38 26H58"/><path d="M16 60H38V74M16 88H38V74M38 74H58"/><path d="M58 26V74M58 50H80"/></g>'
    '<circle cx="10" cy="12" r="7.5" fill="${svgHex(indigo)}" stroke="${svgHex(outline)}" stroke-width="3"/>'
    '<circle cx="10" cy="40" r="7.5" fill="${svgHex(coral)}" stroke="${svgHex(outline)}" stroke-width="3"/>'
    '<circle cx="10" cy="60" r="7.5" fill="${svgHex(teal)}" stroke="${svgHex(outline)}" stroke-width="3"/>'
    '<circle cx="10" cy="88" r="7.5" fill="${svgHex(amber)}" stroke="${svgHex(outline)}" stroke-width="3"/>'
    '<g transform="translate(78 32) scale(1.9)" stroke="${svgHex(outline)}" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">'
    '<path d="M7 3h10v6a5 5 0 0 1-10 0z" fill="${svgHex(amber)}"/>'
    '<path d="M7 5H3.5v2a3.5 3.5 0 0 0 3.5 3.5M17 5h3.5v2a3.5 3.5 0 0 1-3.5 3.5" fill="none"/>'
    '<path d="M12 14v4M8 21h8M9.5 18h5" fill="none"/></g></svg>',
    width: 116,
    height: 78,
  );
}
