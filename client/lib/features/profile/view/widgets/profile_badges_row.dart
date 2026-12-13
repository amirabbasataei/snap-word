import 'package:flutter/material.dart';
import 'package:shamsi_date/shamsi_date.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/theme/app_typography.dart';
import 'package:wordchain/core/utils/iran_time.dart';
import 'package:wordchain/core/utils/persian_digits.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/chunky_pressable.dart';
import 'package:wordchain/core/widgets/z_dialog.dart';
import 'package:wordchain/features/profile/data/profile_repository.dart';
import 'package:wordchain/features/tournament/data/tournament_models.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_copy.dart';
import 'package:wordchain/features/tournament/view/widgets/tournament_icons.dart';

/// The player's «تورنمنت» badges, under the name at the top of the profile:
/// one medal per tier held (best first), with «×N» once it was won again. A tap
/// lists the tournaments behind them. Not in the canvas; the glyphs are the
/// ones the tournament pages use for the same prizes. Draws nothing for a
/// player with no badge.
class ProfileBadgesRow extends StatelessWidget {
  final List<TournamentBadge> badges;

  const ProfileBadgesRow({super.key, required this.badges});

  @override
  Widget build(BuildContext context) {
    final medals = [
      for (final tier in TournamentPrizeTier.values)
        if (badges.any((b) => b.tier == tier))
          _Medal(
            tier: tier,
            count: badges.where((b) => b.tier == tier).length,
            onTap: () => _showList(context),
          ),
    ];
    if (medals.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        runSpacing: 6,
        children: medals,
      ),
    );
  }

  void _showList(BuildContext context) {
    showZDialog<void>(
      context,
      builder: (context) => _BadgesDialog(badges: badges),
    );
  }
}

Widget _glyph(BuildContext context, TournamentPrizeTier tier) {
  final z = context.z;
  final outline = context.zs.outline;
  return switch (tier) {
    TournamentPrizeTier.champion => TournamentIcons.trophy(z.amber, outline),
    TournamentPrizeTier.finalist => TournamentIcons.shieldStar(
      z.indigo,
      outline,
      z.surface,
    ),
    TournamentPrizeTier.semiFinalist => TournamentIcons.shieldStar(
      z.teal,
      outline,
      z.amber,
    ),
  };
}

class _Medal extends StatelessWidget {
  final TournamentPrizeTier tier;
  final int count;
  final VoidCallback onTap;

  const _Medal({required this.tier, required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final title = tournamentPrizeTitle(tier);
    final times = toPersianDigits(count);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: ChunkyPressable(
        depth: ZGame.depthSm,
        onTap: onTap,
        semanticLabel: 'نشان تورنمنت: $title، $times بار',
        builder:
            (context, depth, pressed) => ChunkyBox(
              fill: z.surface,
              depth: depth,
              radius: 14,
              highlight: false,
              padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 12, 4),
              child: ExcludeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _glyph(context, tier),
                    const SizedBox(width: 6),
                    Text(
                      count > 1 ? '$title ×$times' : title,
                      style: ZTypography.button.copyWith(
                        fontSize: 13,
                        height: 1.5,
                        color: z.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
      ),
    );
  }
}

class _BadgesDialog extends StatelessWidget {
  final List<TournamentBadge> badges;

  const _BadgesDialog({required this.badges});

  static String _date(DateTime t) {
    final iran = t.toUtc().add(iranOffset);
    final j = Jalali.fromDateTime(
      DateTime(iran.year, iran.month, iran.day),
    );
    return '${toPersianDigits(j.day)} ${j.formatter.mN} ${toPersianDigits(j.year)}';
  }

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ZDialogCard(
      semanticLabel: 'نشان‌های تورنمنت',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'نشان‌های تورنمنت',
            textAlign: TextAlign.center,
            style: ZTypography.screenTitle.copyWith(fontSize: 20, color: z.ink),
          ),
          const SizedBox(height: 8),
          for (final badge in badges)
            MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    ExcludeSemantics(child: _glyph(context, badge.tier)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            badge.title,
                            style: ZTypography.button.copyWith(
                              fontSize: 15,
                              height: 1.5,
                              color: z.ink,
                            ),
                          ),
                          Text(
                            [
                              tournamentPrizeTitle(badge.tier),
                              if (badge.earnedAt != null)
                                _date(badge.earnedAt!),
                            ].join(' · '),
                            style: ZTypography.body.copyWith(
                              fontSize: 12.5,
                              height: 1.5,
                              color: z.ink60,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          ZDialogButton.secondary(
            label: 'باشه',
            onTap: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}
