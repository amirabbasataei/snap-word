import 'package:flutter/material.dart';
import 'package:wordchain/core/theme/app_game_metrics.dart';
import 'package:wordchain/core/theme/app_scene_tokens.dart';
import 'package:wordchain/core/theme/app_tokens.dart';
import 'package:wordchain/core/widgets/chunky.dart';
import 'package:wordchain/core/widgets/chunky_pressable.dart';
import 'package:wordchain/features/party/data/party_models.dart';
import 'package:wordchain/features/party/view/widgets/party_copy.dart';
import 'package:wordchain/features/party/view/widgets/party_icons.dart';
import 'package:wordchain/features/party/view/widgets/party_parts.dart';
import 'package:wordchain/features/party/view/widgets/party_rule_chips.dart';

/// One open public room: mode, turn time, fee, seats and rules. The whole card
/// joins.
class PartyRoomCard extends StatelessWidget {
  final PartyRoomSummary room;
  final VoidCallback onJoin;

  const PartyRoomCard({super.key, required this.room, required this.onJoin});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final mode = partyModeAccent(context, room.mode);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: ChunkyPressable(
        depth: ZGame.depthMd,
        onTap: onJoin,
        semanticLabel:
            'اتاق ${PartyCopy.mode(room.mode)}، '
            '${PartyCopy.seatsOf(room.taken, room.seats)} نفر، '
            '${room.bots > 0 ? '${PartyCopy.bots(room.bots)}، ' : ''}'
            'ورودی ${room.fee == 0 ? PartyCopy.free : room.fee}، '
            '${PartyCopy.join}',
        builder:
            (context, depth, _) => ChunkyBox(
              fill: z.surface,
              deep: context.zs.tileDeep,
              depth: depth,
              radius: 20,
              highlight: false,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: ExcludeSemantics(
                child: Column(
                  children: [
                    Row(
                      children: [
                        ChunkyBox(
                          fill: mode.fill,
                          depth: 0,
                          radius: 13,
                          width: 42,
                          height: 42,
                          alignment: Alignment.center,
                          child: PartyIcons.mode(room.mode, mode.on),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                PartyCopy.mode(room.mode),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: partyText(16, FontWeight.w900, z.ink),
                              ),
                              Row(
                                children: [
                                  PartyIcons.clock(z.ink60, size: 13),
                                  const SizedBox(width: 4),
                                  Text(
                                    PartyCopy.seconds(room.turnSeconds),
                                    style: partyText(
                                      12,
                                      FontWeight.w800,
                                      z.ink60,
                                    ),
                                  ),
                                  if (room.bots > 0) ...[
                                    const SizedBox(width: 8),
                                    PartyIcons.robot(z.ink60, size: 14),
                                    const SizedBox(width: 3),
                                    Flexible(
                                      child: Text(
                                        PartyCopy.bots(room.bots),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: partyText(
                                          12,
                                          FontWeight.w800,
                                          z.ink60,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        PartyFeePill(fee: room.fee),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _SeatPips(
                          taken: room.taken,
                          bots: room.bots,
                          seats: room.seats,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          PartyCopy.seatsOf(room.taken, room.seats),
                          style: partyText(12.5, FontWeight.w900, z.ink),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final rule in room.rules) ...[
                                    PartyRuleChip(rule: rule, compact: true),
                                    const SizedBox(width: 4),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                        ChunkyBox(
                          fill: z.teal,
                          depth: 0,
                          radius: 12,
                          borderWidth: ZGame.outlineInner,
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Center(
                            widthFactor: 1,
                            child: Text(
                              PartyCopy.join,
                              style: partyText(
                                13,
                                FontWeight.w900,
                                z.onTeal,
                                height: 1,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
      ),
    );
  }
}

class _SeatPips extends StatelessWidget {
  final int taken;
  final int bots;
  final int seats;

  const _SeatPips({
    required this.taken,
    required this.bots,
    required this.seats,
  });

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < seats; i++)
          Container(
            width: 10,
            height: 10,
            margin: const EdgeInsetsDirectional.only(end: 2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color:
                  i < taken
                      ? z.indigo
                      : i < taken + bots
                      ? z.amber
                      : z.wash,
              border: Border.all(color: context.zs.outline, width: 1.5),
            ),
          ),
      ],
    );
  }
}
