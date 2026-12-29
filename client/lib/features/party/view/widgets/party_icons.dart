import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/features/party/data/party_models.dart';

/// The group rooms' own glyphs (24×24), coloured by the caller. Drawn, not
/// emoji: they look the same on every phone.
abstract final class PartyIcons {
  static Widget _svg(String body, Color color, double size, double stroke) =>
      SvgPicture.string(
        '<svg viewBox="0 0 24 24" fill="none" stroke="${svgHex(color)}" '
        'stroke-width="$stroke" stroke-linecap="round" '
        'stroke-linejoin="round">$body</svg>',
        width: size,
        height: size,
      );

  static Widget rule(
    PartyRuleKind kind,
    Color color, {
    double size = 14,
    double stroke = 3,
  }) => _svg(switch (kind) {
    // Two arrows chasing each other.
    PartyRuleKind.reverse =>
      '<path d="M4 10a8 8 0 0 1 14-4"/><path d="M18 2v5h-5"/>'
          '<path d="M20 14a8 8 0 0 1-14 4"/><path d="M6 22v-5h5"/>',
    // An arc hopping over a dot.
    PartyRuleKind.skip =>
      '<path d="M4 17c0-12 16-12 16 0"/><path d="M15 14l5 4 2-6"/>'
          '<path d="M12 18h.01" stroke-width="5"/>',
    // A target: pick who goes next.
    PartyRuleKind.choose =>
      '<circle cx="12" cy="12" r="8"/><circle cx="12" cy="12" r="2.5"/>'
          '<path d="M12 1v4M12 19v4M1 12h4M19 12h4"/>',
    PartyRuleKind.plus => '<path d="M12 4v16M4 12h16"/>',
  }, color, size, stroke);

  static Widget mode(PartyMode mode, Color color, {double size = 22}) => _svg(
    switch (mode) {
      // A clock counting down.
      PartyMode.race =>
        '<circle cx="12" cy="13" r="8"/><path d="M12 9v4l3 2M9 2h6"/>',
      // A figure crossed out.
      PartyMode.elimination =>
        '<circle cx="12" cy="7" r="4"/><path d="M4 21c0-5 4-7 8-7"/>'
            '<path d="M15 15l6 6M21 15l-6 6"/>',
    },
    color,
    size,
    2.6,
  );

  static Widget clock(Color color, {double size = 14}) => _svg(
    '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    color,
    size,
    3,
  );

  static Widget bolt(Color color, {double size = 20}) =>
      _svg('<path d="M13 2L4 14h7l-1 8 10-13h-7z"/>', color, size, 2.6);

  static Widget plus(Color color, {double size = 18}) =>
      _svg('<path d="M12 5v14M5 12h14"/>', color, size, 3.4);

  static Widget minus(Color color, {double size = 18}) =>
      _svg('<path d="M5 12h14"/>', color, size, 3.4);

  static Widget key(Color color, {double size = 18}) => _svg(
    '<circle cx="8" cy="15" r="4.5"/><path d="M11.5 12L20 3.5M16 8l3 3"/>',
    color,
    size,
    2.6,
  );

  static Widget share(Color color, {double size = 18}) => _svg(
    '<path d="M12 15V3M7 8l5-5 5 5M5 13v7h14v-7"/>',
    color,
    size,
    2.6,
  );

  static Widget invite(Color color, {double size = 18}) => _svg(
    '<circle cx="9" cy="8" r="4"/><path d="M2 21c0-4 3-6 7-6s7 2 7 6"/>'
        '<path d="M19 8v6M16 11h6"/>',
    color,
    size,
    2.6,
  );

  static Widget robot(Color color, {double size = 18}) => _svg(
    '<rect x="4" y="8" width="16" height="12" rx="4"/><path d="M12 8V4"/>'
        '<path d="M9 13.5h.01M15 13.5h.01" stroke-width="3.4"/>',
    color,
    size,
    2.6,
  );

  static Widget flag(Color color, {double size = 18}) => _svg(
    '<path d="M5 22V3"/><path d="M5 4h13l-3 4.5 3 4.5H5"/>',
    color,
    size,
    3,
  );

  static Widget cross(Color color, {double size = 14, double stroke = 4}) =>
      _svg('<path d="M6 6l12 12M18 6L6 18"/>', color, size, stroke);

  static Widget check(Color color, {double size = 14}) =>
      _svg('<path d="M5 12.5l4.5 4.5L19 7"/>', color, size, 4);

  static Widget bubble(Color color, {double size = 24}) => _svg(
    '<path d="M4 5h16v11H10l-5 4v-4H4z"/>'
        '<path d="M9 10.5h.01M12 10.5h.01M15 10.5h.01" stroke-width="3.2"/>',
    color,
    size,
    2.6,
  );

  /// The host's crown, filled.
  static Widget crown(Color fill, Color outline, {double width = 24}) =>
      SvgPicture.string(
        '<svg viewBox="0 0 22 16"><path d="M2 14L1 3l5.5 4L11 1l4.5 6L21 3l-1 11z" '
        'fill="${svgHex(fill)}" stroke="${svgHex(outline)}" stroke-width="2" '
        'stroke-linejoin="round"/></svg>',
        width: width,
        height: width * 16 / 22,
      );
}
