import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';

/// The admin's change list as bullets. Long lists scroll inside [maxHeight]
/// so the dialog or card around it never outgrows the screen.
class ReleaseNotesPanel extends StatelessWidget {
  final List<String> changes;
  final double maxHeight;

  const ReleaseNotesPanel({
    super.key,
    required this.changes,
    this.maxHeight = 190,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Scrollbar(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final line in changes)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          top: 8,
                          end: 8,
                        ),
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: z.teal,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          line,
                          style: ZTypography.body.copyWith(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            height: 1.6,
                            color: z.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
