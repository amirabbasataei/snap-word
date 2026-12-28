import 'dart:async';
import 'dart:math' as math;

import 'package:wordchain/core/services/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart' show svgHex;

/// Layout and editing rules of the in-game Persian keyboard.
///
/// Rows are listed **right to left** (the first key of a row is the rightmost
/// one — the keyboard forces RTL, so the order is the same in every locale).
/// The three letter rows are the standard Persian layout (Gboard's) with
/// backspace at the end of the third row; the bottom row carries the keys
/// Gboard hides (آ and the hamza forms) around the half-space, with send under
/// the right thumb. Together that is every letter the game accepts
/// (`DictionaryService.hasValidChars`) plus the half-space.
abstract final class ZKeyboardLayout {
  /// ZWNJ (U+200C) — legal *inside* a word, e.g. «می‌روم».
  static const zwnj = '‌';

  /// Takes the half-space's place while a message is written (a word never
  /// contains one).
  static const space = ' ';

  static const rows = <List<String>>[
    ['ج', 'ح', 'خ', 'ه', 'ع', 'غ', 'ف', 'ق', 'ث', 'ص', 'ض'],
    ['گ', 'ک', 'م', 'ن', 'ت', 'ا', 'ل', 'ب', 'ی', 'س', 'ش'],
    // Ten letters; backspace is the eleventh key (the rightmost).
    ['چ', 'و', 'پ', 'د', 'ذ', 'ر', 'ز', 'ژ', 'ط', 'ظ'],
  ];

  /// Bottom row, right to left: send, [bottomRight], half-space, [bottomLeft].
  static const bottomRight = ['آ', 'ؤ'];
  static const bottomLeft = ['ء', 'أ', 'ئ'];

  /// Every character the keyboard can type.
  static Set<String> get allKeys => {
    for (final row in rows) ...row,
    ...bottomRight,
    ...bottomLeft,
    zwnj,
  };
}

/// Pure text-editing operations behind the keys, so they can be unit-tested
/// and shared with anything else that drives a [TextEditingController].
abstract final class ZKeyboardEditing {
  /// Types [s] at the caret (replacing a selection). A half-space or a space is
  /// ignored at the start and right after another one — neither can ever be
  /// part of a valid word, and the server drops them from a message.
  static void insert(TextEditingController c, String s) {
    final text = c.text;
    final sel = c.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    const gaps = [ZKeyboardLayout.zwnj, ZKeyboardLayout.space];
    if (gaps.contains(s)) {
      final before = text.substring(0, start);
      if (before.isEmpty || gaps.any(before.endsWith)) return;
    }
    c.value = TextEditingValue(
      text: text.replaceRange(start, end, s),
      selection: TextSelection.collapsed(offset: start + s.length),
    );
  }

  /// Deletes the selection, or the character before the caret.
  static void backspace(TextEditingController c) {
    final text = c.text;
    final sel = c.selection;
    if (!sel.isValid) {
      if (text.isEmpty) return;
      final kept = text.characters.skipLast(1).toString();
      c.value = TextEditingValue(
        text: kept,
        selection: TextSelection.collapsed(offset: kept.length),
      );
      return;
    }
    if (!sel.isCollapsed) {
      c.value = TextEditingValue(
        text: text.replaceRange(sel.start, sel.end, ''),
        selection: TextSelection.collapsed(offset: sel.start),
      );
      return;
    }
    if (sel.start == 0) return;
    final before =
        text.substring(0, sel.start).characters.skipLast(1).toString();
    c.value = TextEditingValue(
      text: before + text.substring(sel.start),
      selection: TextSelection.collapsed(offset: before.length),
    );
  }
}

/// The game's own keyboard: Persian letters, the hamza forms, the half-space,
/// a backspace and a send key — no digits, no punctuation, and a space bar only
/// in place of the half-space while a message is written ([spaceKey]). The
/// system keyboard is never shown while it is up (the word field is
/// `TextInputType.none`), so it always has the same height and the chain above
/// it never jumps when the turn passes to the opponent (the keys just dim).
///
/// Built for fast thumbs first: flat keys with a thin outline (only send keeps
/// the game's solid depth edge), and **no dead strips**: every point of a row,
/// the gaps and the tray's side margins included, belongs to a key. A touched
/// key darkens, and a letter also shows in a bubble above the finger. The hamza
/// forms are tinted indigo, the half-space is on `wash`, backspace tinted coral
/// and send solid teal; every colour comes from [ZColors] / [ZScene], so light
/// and dark are the same widget.
class ZPersianKeyboard extends StatelessWidget {
  /// The word field this keyboard types into.
  final TextEditingController controller;

  /// False dims the keys and ignores touches (the opponent's turn).
  final bool enabled;

  final VoidCallback onSend;

  /// True turns the half-space key into a space key (writing a message).
  final bool spaceKey;

  const ZPersianKeyboard({
    super.key,
    required this.controller,
    required this.enabled,
    required this.onSend,
    this.spaceKey = false,
  });

  /// Key face height by screen height (the 4 rows are what the chain pays for).
  static double keyHeightFor(double screenHeight) =>
      screenHeight < 600 ? 40.0 : (screenHeight < 700 ? 44.0 : 48.0);

  /// Visible gap between two faces; half of it belongs to each key's hit area.
  static const _gap = 3.0;
  static const _rowGap = 6.0;

  /// Tray margin beside the outer keys and above the first row. Both belong to
  /// the hit area of the keys next to them.
  static const _edge = 2.5;
  static const _top = 8.0;

  /// Room under the last row, on top of the system inset: rounded screens cut
  /// the corners of the outer keys (send, «ئ») otherwise.
  static const _bottom = 14.0;

  /// Depth edge of the send key.
  static const _depth = 3.0;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final zs = context.zs;
    final media = MediaQuery.of(context);
    // Short phones (iPhone SE class) get lower keys so the chain keeps room.
    final keyHeight = ZPersianKeyboard.keyHeightFor(media.size.height);
    final gapLabel = spaceKey ? 'فاصله' : 'نیم‌فاصله';

    _KeySpec letter(String ch, {bool hamza = false}) => _KeySpec(
      flex: 2,
      label: ch,
      preview: ch,
      fill: hamza ? z.tintIndigo : zs.tile,
      onPress: () => ZKeyboardEditing.insert(controller, ch),
      child: _KeyText(ch),
    );

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'کیبورد فارسی',
        child: Container(
          decoration: BoxDecoration(
            color: z.paper,
            border: Border(top: BorderSide(color: zs.outline, width: 3)),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: EdgeInsets.only(bottom: _bottom + media.padding.bottom),
          child: AbsorbPointer(
            absorbing: !enabled,
            child: AnimatedOpacity(
              opacity: enabled ? 1 : .45,
              duration: const Duration(milliseconds: 120),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < ZKeyboardLayout.rows.length; i++)
                    _KeyRow(
                      height: keyHeight,
                      top: i == 0 ? _top : 0,
                      keys: [
                        // Backspace sits above send, under the right thumb
                        // (where Gboard has it).
                        if (i == 2)
                          _KeySpec(
                            flex: 2,
                            label: 'پاک کردن',
                            fill: z.tintCoral,
                            repeat: true,
                            sound: Sound.keyBack,
                            onPress:
                                () => ZKeyboardEditing.backspace(controller),
                            child: _Svg(
                              _backspaceSvg(svgHex(z.ink)),
                              width: 22,
                              height: 18,
                            ),
                          ),
                        for (final ch in ZKeyboardLayout.rows[i]) letter(ch),
                      ],
                    ),
                  _KeyRow(
                    height: keyHeight,
                    keys: [
                      _KeySpec(
                        flex: 5,
                        label: 'بفرست',
                        fill: z.teal,
                        deep: z.tealDeep,
                        commitOnRelease: true,
                        sound: Sound.keySend,
                        onPress: onSend,
                        child: _Svg(
                          _sendSvg(svgHex(z.onTeal)),
                          width: 26,
                          height: 26,
                        ),
                      ),
                      for (final ch in ZKeyboardLayout.bottomRight)
                        letter(ch, hamza: true),
                      _KeySpec(
                        flex: 7,
                        label: gapLabel,
                        fill: z.wash,
                        onPress:
                            () => ZKeyboardEditing.insert(
                              controller,
                              spaceKey
                                  ? ZKeyboardLayout.space
                                  : ZKeyboardLayout.zwnj,
                            ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _Svg(
                                _spaceSvg(svgHex(z.ink), half: !spaceKey),
                                width: 22,
                                height: 9,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                gapLabel,
                                maxLines: 1,
                                style: TextStyle(
                                  color: z.ink,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                  height: 1.1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      for (final ch in ZKeyboardLayout.bottomLeft)
                        letter(ch, hamza: true),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _backspaceSvg(String ink) =>
    '<svg viewBox="0 0 24 24" fill="none" stroke="$ink" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M3 5h12l6 7-6 7H3a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z"/><path d="M7 9l6 6M13 9l-6 6"/></svg>';

String _sendSvg(String ink) =>
    '<svg viewBox="0 0 24 24" fill="none" stroke="$ink" stroke-width="3.4" stroke-linecap="round" stroke-linejoin="round"><path d="M19 12H5M11 6l-6 6 6 6"/></svg>';

/// The «space» bracket; [half] adds a short tick: a *half* space.
String _spaceSvg(String ink, {required bool half}) =>
    '<svg viewBox="0 0 22 9" fill="none" stroke="$ink" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M2 1v5a1 1 0 0 0 1 1h16a1 1 0 0 0 1-1V1"/>${half ? '<path d="M11 1v3"/>' : ''}</svg>';

class _Svg extends StatelessWidget {
  final String data;
  final double width;
  final double height;

  const _Svg(this.data, {required this.width, required this.height});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SvgPicture.string(data, width: width, height: height),
  );
}

class _KeyText extends StatelessWidget {
  final String text;

  const _KeyText(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    // Keeps the wide letters (ص ض س ش) off the outline on narrow phones.
    padding: const EdgeInsets.symmetric(horizontal: 3),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          color: context.z.ink,
          fontWeight: FontWeight.w800,
          fontSize: 22,
          height: 1.1,
        ),
      ),
    ),
  );
}

/// What one key looks like and does; [_KeyRow] gives it its place.
class _KeySpec {
  final int flex;
  final String label;
  final Color fill;

  /// Set → the key keeps the game's solid depth edge in this colour (send).
  final Color? deep;

  /// Set → shown in a bubble above the finger while the key is touched.
  final String? preview;

  /// Keeps firing while held (backspace).
  final bool repeat;

  /// Fires when the finger lifts instead of when it lands (send).
  final bool commitOnRelease;
  final Sound sound;
  final VoidCallback onPress;
  final Widget child;

  const _KeySpec({
    required this.flex,
    required this.label,
    required this.fill,
    required this.onPress,
    required this.child,
    this.deep,
    this.preview,
    this.repeat = false,
    this.commitOnRelease = false,
    this.sound = Sound.key,
  });
}

/// One row: keys share the width by [_KeySpec.flex] (letter = 2, so a row is
/// 22). The hit areas tile the row with nothing between them: each key owns
/// half the gap on every side, the outer keys also the tray's side margin, and
/// [top] is extra touchable room above the faces.
class _KeyRow extends StatelessWidget {
  final double height;
  final double top;
  final List<_KeySpec> keys;

  const _KeyRow({required this.height, required this.keys, this.top = 0});

  @override
  Widget build(BuildContext context) {
    const edge = ZPersianKeyboard._edge;
    const gap = ZPersianKeyboard._gap / 2;
    const rowGap = ZPersianKeyboard._rowGap / 2;
    final flex = keys.fold(0, (sum, k) => sum + k.flex);
    return LayoutBuilder(
      builder: (context, box) {
        final unit = (box.maxWidth - 2 * edge) / flex;
        return Row(
          children: [
            for (final (i, key) in keys.indexed)
              _Key(
                spec: key,
                faceWidth: unit * key.flex - 2 * gap,
                faceHeight: height,
                margin: EdgeInsetsDirectional.only(
                  start: gap + (i == 0 ? edge : 0),
                  end: gap + (i == keys.length - 1 ? edge : 0),
                  top: rowGap + top,
                  bottom: rowGap,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A key. Commits on pointer *down* (like a real keyboard — typing quickly
/// never waits for a lift), except [_KeySpec.commitOnRelease] keys.
class _Key extends StatefulWidget {
  final _KeySpec spec;
  final double faceWidth;
  final double faceHeight;

  /// Touchable room around the face.
  final EdgeInsetsDirectional margin;

  const _Key({
    required this.spec,
    required this.faceWidth,
    required this.faceHeight,
    required this.margin,
  });

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  /// How long a key stays lit after the finger lifts: a quick tap is over in a
  /// frame or two, too short to see which letter it was.
  static const _linger = Duration(milliseconds: 90);

  bool _pressed = false;
  Timer? _repeatTimer;
  Timer? _lingerTimer;

  void _fire() {
    final spec = widget.spec;
    HapticFeedback.selectionClick();
    // Each letter has its own slight pitch, steady from press to press.
    Sfx.play(
      spec.sound,
      rate:
          spec.sound == Sound.key ? KeyPitch.rateFor(spec.label.hashCode) : 1.0,
    );
    spec.onPress();
  }

  // A pointer event can outlive the key: the turn timer or the game ending
  // swaps the screen while a finger is still down. Every entry point checks.
  void _down(PointerDownEvent _) {
    if (!mounted) return;
    _lingerTimer?.cancel();
    setState(() => _pressed = true);
    if (widget.spec.commitOnRelease) return;
    _fire();
    if (widget.spec.repeat) {
      _repeatTimer?.cancel();
      _repeatTimer = Timer(const Duration(milliseconds: 380), () {
        if (!mounted) return;
        _repeatTimer = Timer.periodic(
          const Duration(milliseconds: 70),
          (_) => _fire(),
        );
      });
    }
  }

  void _up(PointerUpEvent _) {
    if (!mounted) return;
    _release();
    if (widget.spec.commitOnRelease) _fire();
  }

  void _release() {
    _repeatTimer?.cancel();
    _repeatTimer = null;
    if (!_pressed || !mounted) return;
    _lingerTimer?.cancel();
    _lingerTimer = Timer(_linger, () {
      if (mounted) setState(() => _pressed = false);
    });
  }

  @override
  void dispose() {
    _repeatTimer?.cancel();
    _lingerTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    final preview = spec.preview;
    return Semantics(
      button: true,
      label: spec.label,
      excludeSemantics: true,
      onTap: spec.onPress,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerUp: _up,
        onPointerCancel: (_) => _release(),
        child: Stack(
          // The bubble stands above the key, over the row before it.
          clipBehavior: Clip.none,
          children: [
            Padding(padding: widget.margin, child: _face(context)),
            if (_pressed && preview != null) _bubble(preview),
          ],
        ),
      ),
    );
  }

  Widget _face(BuildContext context) {
    final z = context.z;
    final outline = context.zs.outline;
    final spec = widget.spec;
    final deep = spec.deep;
    final depth = deep == null ? 0.0 : ZPersianKeyboard._depth;
    return SizedBox(
      width: widget.faceWidth,
      height: widget.faceHeight,
      child: Padding(
        // A key with a depth edge sinks onto it when pressed.
        padding: EdgeInsets.only(
          top: _pressed ? depth : 0,
          bottom: _pressed ? 0 : depth,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color:
                _pressed
                    ? Color.alphaBlend(z.ink.withValues(alpha: .2), spec.fill)
                    : spec.fill,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: outline),
            boxShadow: [
              if (deep != null && !_pressed) ...[
                BoxShadow(color: outline, offset: Offset(0, depth)),
                BoxShadow(color: deep, offset: Offset(0, depth - 1)),
              ],
            ],
          ),
          child: Center(child: spec.child),
        ),
      ),
    );
  }

  Widget _bubble(String text) {
    final margin = widget.margin;
    final width = math.max(widget.faceWidth + 14, 44.0);
    final overhang = (width - widget.faceWidth) / 2;
    // Centred on the face, but never past the edge of the screen.
    final start =
        margin.start > margin.end
            ? math.max(2.0, margin.start - overhang)
            : null;
    final end =
        margin.end > margin.start ? math.max(2.0, margin.end - overhang) : null;
    return PositionedDirectional(
      start: start ?? (end == null ? margin.start - overhang : null),
      end: end,
      bottom: margin.bottom + widget.faceHeight + 4,
      width: width,
      height: 50,
      child: IgnorePointer(child: _KeyBubble(text)),
    );
  }
}

/// The touched letter, large, where the finger does not cover it.
class _KeyBubble extends StatelessWidget {
  final String text;

  const _KeyBubble(this.text);

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.z.inkSurface,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Center(
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          color: context.z.onInkSurface,
          fontWeight: FontWeight.w800,
          fontSize: 30,
          height: 1.1,
        ),
      ),
    ),
  );
}
