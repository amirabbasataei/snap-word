import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:wordchain/core/di/injection.dart';
import 'package:wordchain/core/router/current_route.dart';
import 'package:wordchain/core/services/user_socket_service.dart';
import 'package:wordchain/core/utils/tab_refresh.dart';
import 'package:wordchain/core/widgets/insufficient_coins_dialog.dart';
import 'package:wordchain/core/widgets/z_toast.dart';
import 'package:wordchain/features/auth/cubit/auth_cubit.dart';
import 'package:wordchain/features/auth/view/auth_gate.dart';
import 'package:wordchain/features/party/cubit/party_create_cubit.dart';
import 'package:wordchain/features/party/cubit/party_list_cubit.dart';
import 'package:wordchain/features/party/data/party_protocol.dart';
import 'package:wordchain/features/party/data/party_repository.dart';
import 'package:wordchain/features/party/party_routes.dart';
import 'package:wordchain/features/party/view/party_code_dialog.dart';
import 'package:wordchain/features/party/view/party_create_sheet.dart';
import 'package:wordchain/features/party/view/party_list_screen.dart';

/// Opens the room behind [ref]: its waiting room, or the game it is playing.
void openPartyRoom(GoRouter router, PartyRoomRef ref) {
  if (ref.status == PartyStatus.waiting) {
    router.push(PartyRoutes.waiting(ref.roomId));
  } else {
    router.push(PartyRoutes.game, extra: PartyGameArgs(ref.roomId));
  }
}

/// The «اتاق» tab. Kept alive by the shell: it reloads on a tab tap, when the
/// list changes on the server, when the account changes and when the player
/// comes back from a room.
class PartyTabPage extends StatefulWidget {
  const PartyTabPage({super.key});

  @override
  State<PartyTabPage> createState() => _PartyTabPageState();
}

class _PartyTabPageState extends State<PartyTabPage> {
  late final PartyListCubit _cubit;
  late final GoRouter _router = GoRouter.of(context);
  StreamSubscription<String?>? _account;
  bool _listening = false;
  bool _wasHere = true;

  static String? _userId(AuthState s) =>
      s is AuthAuthenticated ? s.userId : null;

  @override
  void initState() {
    super.initState();
    final auth = getIt<AuthCubit>();
    _cubit = PartyListCubit(
      repository: getIt<PartyRepository>(),
      isSignedIn: () => auth.state is AuthAuthenticated,
      userSocket: getIt<UserSocketService>(),
    )..load();
    var user = _userId(auth.state);
    _account = auth.stream.map(_userId).listen((next) {
      if (next == user) return;
      user = next;
      _cubit.load(silent: true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listening) return;
    _listening = true;
    _router.routerDelegate.addListener(_onRoute);
  }

  void _onRoute() {
    final here = currentRoutePath(_router) == PartyRoutes.list;
    if (here && !_wasHere) _cubit.load(silent: true);
    _wasHere = here;
  }

  @override
  void dispose() {
    _router.routerDelegate.removeListener(_onRoute);
    _account?.cancel();
    _cubit.close();
    super.dispose();
  }

  Future<bool> _signedUp() =>
      ensureAccount(context, returnTo: PartyRoutes.list);

  Future<void> _quickJoin() async {
    if (!await _signedUp() || !mounted) return;
    _opened(await _cubit.quickJoin());
  }

  Future<void> _join(String roomId) async {
    if (!await _signedUp() || !mounted) return;
    final fee =
        _cubit.state.rooms.where((r) => r.id == roomId).firstOrNull?.fee;
    _opened(await _cubit.join(roomId), fee: fee);
  }

  /// Opens a joined room, or says why there is none.
  void _opened(PartyRoomRef? ref, {int? fee}) {
    if (!mounted) return;
    if (ref != null) return openPartyRoom(_router, ref);
    final code = _cubit.state.errorCode;
    final message = _cubit.state.errorMessage;
    if (code == null) return; // a join was already under way
    if (code == 'insufficient_coins') {
      showInsufficientCoinsDialog(context, cost: fee);
      return;
    }
    ZToast.show(
      context,
      message ?? '',
      kind: code == 'no_open_room' ? ZToastKind.info : ZToastKind.error,
    );
    // Nothing to join: offer to make one.
    if (code == 'no_open_room') unawaited(_create());
  }

  Future<void> _joinByCode() async {
    if (!await _signedUp() || !mounted) return;
    PartyRoomRef? ref;
    var needsCoins = false;
    await showPartyCodeDialog(
      context,
      onSubmit: (code) async {
        ref = await _cubit.joinByCode(code);
        if (ref != null) return null;
        if (_cubit.state.errorCode == 'insufficient_coins') {
          needsCoins = true;
          return null;
        }
        return _cubit.state.errorMessage;
      },
    );
    if (!mounted) return;
    if (needsCoins) {
      await showInsufficientCoinsDialog(context);
    } else if (ref case final room?) {
      openPartyRoom(_router, room);
    }
  }

  Future<void> _create() async {
    if (!await _signedUp() || !mounted) return;
    final repository = getIt<PartyRepository>();
    final config = _cubit.state.config ?? repository.lastConfig;
    final settings = await showPartyCreateSheet(context, config: config);
    if (settings == null || !mounted) return;
    final create = PartyCreateCubit(repository: repository, config: config);
    final ref = await create.create(settings);
    final code = create.state.errorCode;
    final message = create.state.errorMessage;
    await create.close();
    if (!mounted) return;
    if (ref != null) return openPartyRoom(_router, ref);
    if (code == 'insufficient_coins') {
      await showInsufficientCoinsDialog(context, cost: settings.fee);
      return;
    }
    ZToast.show(context, message ?? '', kind: ZToastKind.error);
    // Switched off meanwhile, or already sitting somewhere: show it.
    await _cubit.load(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    return TabRefreshListener(
      index: MainTab.rooms,
      onRefresh: (_) => _cubit.load(silent: true),
      child: BlocBuilder<PartyListCubit, PartyListState>(
        bloc: _cubit,
        builder: (context, state) {
          final mine = state.myRoom;
          return PartyListView(
            status: state.status,
            rooms: state.rooms,
            message: state.errorMessage,
            onQuickJoin: _quickJoin,
            onCreate: _create,
            onJoinCode: _joinByCode,
            onJoin: _join,
            onRetry: _cubit.load,
            onResume: mine == null ? null : () => openPartyRoom(_router, mine),
          );
        },
      ),
    );
  }
}
