import 'package:flutter_test/flutter_test.dart';
import 'package:wordchain/features/game/bloc/game_bloc.dart';
import 'package:wordchain/features/game/view/game_screen.dart';

import '../../helpers/z_test_app.dart';

void main() {
  testWidgets('tournament walkover win: title, message and a working back button', (
    t,
  ) async {
    var back = 0;
    await t.pumpWidget(
      zTestApp(
        ZGameErrorView(
          error: const GameError(
            'حریفت سر وقت نیومد و بازی رو بردی. جدول تورنمنت رو ببین.',
            title: 'بازی رو بردی!',
            positive: true,
          ),
          onBack: () => back++,
        ),
        reduceMotion: true,
      ),
    );
    expect(find.text('بازی رو بردی!'), findsOneWidget);
    expect(
      find.text('حریفت سر وقت نیومد و بازی رو بردی. جدول تورنمنت رو ببین.'),
      findsOneWidget,
    );
    await t.tap(find.text('بازگشت'));
    expect(back, 1);
  });

  testWidgets('untitled error gets the generic heading', (t) async {
    await t.pumpWidget(
      zTestApp(
        ZGameErrorView(error: const GameError('وصل نشد'), onBack: () {}),
        reduceMotion: true,
      ),
    );
    expect(find.text('یه مشکلی پیش اومد'), findsOneWidget);
    expect(find.text('وصل نشد'), findsOneWidget);
  });
}
