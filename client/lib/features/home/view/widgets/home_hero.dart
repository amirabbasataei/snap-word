import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/features/home/view/widgets/home_chest.dart';
import 'package:wordchain/features/home/view/widgets/home_daily_ribbon.dart';
import 'package:wordchain/features/home/view/widgets/home_hero_chain.dart';
import 'package:wordchain/features/home/view/widgets/home_league_button.dart';
import 'package:wordchain/features/league/data/home_league.dart';
import 'package:wordchain/features/league/view/widgets/league_parts.dart';

/// The home hero on its 396×352 design canvas: daily ribbon, reward chest and
/// the league button around the swinging word chain. The caller scales the whole
/// canvas to fit the screen.
class HomeHero extends StatelessWidget {
  final List<String> words;
  final bool animate;
  final bool chestReady;
  final bool dailyDot;
  final VoidCallback onDaily;
  final VoidCallback onChest;

  /// The scheduled league night (canvas 21p–21r), or null while none is
  /// on the calendar: the button stays, without its countdown and badge.
  final HomeLeagueModule? league;
  final VoidCallback onLeague;
  final LeagueNow leagueNow;

  const HomeHero({
    super.key,
    required this.words,
    required this.animate,
    required this.chestReady,
    required this.dailyDot,
    required this.onDaily,
    required this.onChest,
    required this.onLeague,
    this.league,
    this.leagueNow = DateTime.now,
  });

  @override
  Widget build(BuildContext context) {
    // Layering follows the canvas DOM order: ribbon, chest, league button, then
    // the chain on top (it ignores pointers, so the ones below stay tappable).
    return SizedBox(
      width: ZGame.heroWidth,
      height: ZGame.heroHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 112,
            top: 62,
            child: HomeDailyRibbon(showDot: dailyDot, onTap: onDaily),
          ),
          Positioned(
            left: 251,
            top: 209,
            child: HomeChest(
              ready: chestReady,
              animate: animate,
              onTap: onChest,
            ),
          ),
          // Canvas 21p: the 96px column sits at left 12 / top 226.
          Positioned(
            left: 12,
            top: 226,
            child: HomeLeagueButton(
              module: league,
              now: leagueNow,
              onTap: onLeague,
            ),
          ),
          Positioned.fill(child: HomeHeroChain(words: words, animate: animate)),
        ],
      ),
    );
  }
}
