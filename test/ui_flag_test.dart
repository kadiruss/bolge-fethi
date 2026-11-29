import 'dart:convert';

import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/ui/screens/flag_editor_screen.dart';
import 'package:bolge_fethi/ui/widgets/avatar.dart';
import 'package:bolge_fethi/ui/widgets/flag_widget.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_fakes.dart';

void main() {
  testWidgets('FlagWidget her desen ve amblemi hatasız çizer', (tester) async {
    final patterns = [...FlagSpec.freePatterns, ...FlagSpec.proPatterns];
    final emblems = [...FlagSpec.freeEmblems, ...FlagSpec.proEmblems];
    expect(
      flagEmblemIcons.keys.toSet(),
      emblems.where((e) => e != 'none').toSet(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Wrap(
              children: [
                for (final p in patterns)
                  for (final e in emblems)
                    FlagWidget(
                      FlagSpec(
                        pattern: p,
                        emblem: e,
                        colors: const [0xFFE30A17, 0xFFFFFFFF, 0xFF1E88E5],
                      ),
                      width: 30,
                    ),
                FlagWidget(
                  const FlagSpec(pattern: 'stripes', emblem: 'star'),
                  width: 90,
                  waving: true,
                ),
                const FlagPin(FlagSpec(pattern: 'cross', emblem: 'anchor')),
                // Bilinmeyen desen/amblem düz bayrağa düşer.
                const FlagWidget(FlagSpec(pattern: 'xyz', emblem: 'abc')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(
      find.byType(FlagWidget),
      findsNWidgets(patterns.length * emblems.length + 3),
    );
    await teardown(tester);
  });

  testWidgets('PlayerAvatar: data URI ve baş harf', (tester) async {
    // 1x1 şeffaf PNG.
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
    expect(
      PlayerAvatar.imageFor('data:image/png;base64,$png'),
      isA<MemoryImage>(),
    );
    expect(base64Decode(png), isNotEmpty);
    expect(PlayerAvatar.imageFor('https://x.y/a.jpg'), isA<NetworkImage>());
    expect(PlayerAvatar.imageFor(null), isNull);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: PlayerAvatar(null, name: 'zeynep')),
      ),
    );
    expect(find.text('Z'), findsOneWidget);
    await teardown(tester);
  });

  testWidgets('FlagEditor: desen, renk, amblem seç → saveFlag', (tester) async {
    final world = FakeWorldController();
    await pumpHost(
      tester,
      world: world,
      scaffold: false,
      child: const FlagEditorScreen(),
    );
    expect(find.text('Bayrağın'), findsOneWidget);
    // Pro desenler ücretsiz oyuncuda kilitli.
    expect(find.byIcon(Icons.lock), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('pattern-vertical')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('slot-1')));
    await tester.pump();
    await tester.ensureVisible(
      find.byKey(const ValueKey('color-${0xFFE53935}')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('color-${0xFFE53935}')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('emblem-crescent')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('emblem-crescent')));
    await tester.pump();
    await tester.ensureVisible(find.text('Kaydet'));
    await tester.pump();
    await tester.tap(find.text('Kaydet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(world.calls, contains('saveFlag'));
    expect(world.savedFlag!.pattern, 'vertical');
    expect(world.savedFlag!.emblem, 'crescent');
    expect(world.savedFlag!.colors[1], 0xFFE53935);
    expect(world.savedFlag!.colors[0], 0xFF1E88E5);
    await teardown(tester);
  });

  testWidgets('FlagEditor seçim modu bayrağı döner, Pro desen serbest', (
    tester,
  ) async {
    final world = FakeWorldController();
    FlagSpec? picked;
    await pumpHost(
      tester,
      world: world,
      game: testGame(isPro: true),
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () async => picked = await FlagEditorScreen.pick(
            context,
            initial: const FlagSpec(),
          ),
          child: const Text('aç'),
        ),
      ),
    );
    await tester.tap(find.text('aç'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Klan bayrağı'), findsOneWidget);
    expect(find.byIcon(Icons.lock), findsNothing);
    await tester.tap(find.byKey(const ValueKey('pattern-quarters')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('emblem-eagle')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('emblem-eagle')));
    await tester.pump();
    await tester.ensureVisible(find.text('Bu bayrağı seç'));
    await tester.pump();
    await tester.tap(find.text('Bu bayrağı seç'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(picked?.pattern, 'quarters');
    expect(picked?.emblem, 'eagle');
    expect(world.calls, isNot(contains('saveFlag')));
    await teardown(tester);
  });
}
