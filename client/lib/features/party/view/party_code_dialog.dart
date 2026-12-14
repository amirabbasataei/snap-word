import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/core/widgets/z_form_dialog.dart';
import 'package:wordchain/core/widgets/z_mascot.dart';
import 'package:wordchain/features/game/data/game_constants.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';

/// Joins a private room by its code. [onSubmit] tries the code and returns why
/// it did not work, or null; the dialog then closes with the code.
Future<String?> showPartyCodeDialog(
  BuildContext context, {
  required Future<String?> Function(String code) onSubmit,
}) => showZDialog<String>(
  context,
  builder:
      (dialogContext) => PartyCodeDialog(
        onSubmit: onSubmit,
        onJoined: (code) => Navigator.of(dialogContext).pop(code),
        onClose: () => Navigator.of(dialogContext).pop(),
      ),
);

class PartyCodeDialog extends StatefulWidget {
  final Future<String?> Function(String code) onSubmit;
  final ValueChanged<String> onJoined;
  final VoidCallback onClose;

  const PartyCodeDialog({
    super.key,
    required this.onSubmit,
    required this.onJoined,
    required this.onClose,
  });

  @override
  State<PartyCodeDialog> createState() => _PartyCodeDialogState();
}

class _PartyCodeDialogState extends State<PartyCodeDialog> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  String get _code => _controller.text.toUpperCase();
  bool get _filled => _code.length == GameConstants.partyCodeLength;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_filled || _busy) return;
    final code = _code;
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onSubmit(code);
    if (!mounted) return;
    if (error == null) {
      widget.onJoined(code);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final bad = _error != null;
    final field = partyText(24, FontWeight.w900, z.ink).copyWith(
      letterSpacing: 4,
    );
    return ZFormDialog(
      mood: bad ? ZMascotMood.surprised : ZMascotMood.idle,
      pillText: PartyCopy.codePill,
      pillAccent: ZDialogAccent.amber,
      title: PartyCopy.codeTitle,
      body: PartyCopy.codeBody,
      panel: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ZDialogField(
            border: bad ? z.coral : null,
            child: TextField(
              controller: _controller,
              autofocus: true,
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: GameConstants.partyCodeLength,
              inputFormatters: [
                // The codes never use 0, O, 1 or I.
                FilteringTextInputFormatter.allow(
                  RegExp('[A-HJ-NP-Za-hj-np-z2-9]'),
                ),
                TextInputFormatter.withFunction(
                  (_, v) => v.copyWith(text: v.text.toUpperCase()),
                ),
              ],
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _submit(),
              cursorColor: z.amber,
              style: field,
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                counterText: '',
                hintText: PartyCopy.codeHint,
                hintTextDirection: TextDirection.rtl,
                hintStyle: partyText(17, FontWeight.w800, z.ink60),
              ),
            ),
          ),
          if (bad) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: partyText(
                13,
                FontWeight.w800,
                context.zs.coralInk,
                height: 1.5,
              ),
            ),
          ],
        ],
      ),
      primaryLabel: _busy ? '...' : PartyCopy.join,
      primaryAccent: ZDialogAccent.teal,
      onPrimary: _filled && !_busy ? _submit : null,
      secondaryLabel: PartyCopy.cancel,
      onSecondary: widget.onClose,
    );
  }
}
