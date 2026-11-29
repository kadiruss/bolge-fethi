import 'package:bolge_fethi/ui/screens/clan_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_fakes.dart';

Future<void> frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('Pro değilse Klan kur → Pro ekranı', (tester) async {
    final world = FakeWorldController();
    await pumpHost(
      tester,
      world: world,
      scaffold: false,
      child: const ClanScreen(),
    );
    expect(find.text('Klan kur (Pro)'), findsOneWidget);
    await tester.tap(find.text('Klan kur (Pro)'));
    await frames(tester);
    expect(find.text('Bölge Fethi Pro'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Klan kurma'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Klan kurma'), findsOneWidget);
    expect(world.calls.where((c) => c.startsWith('createClan')), isEmpty);
    await teardown(tester);
  });

  testWidgets('Pro: klan kur (ad, etiket, bayrak seçimi)', (tester) async {
    final world = FakeWorldController();
    await pumpHost(
      tester,
      world: world,
      game: testGame(isPro: true),
      scaffold: false,
      child: const ClanScreen(),
    );
    await tester.tap(find.text('Klan kur'));
    await frames(tester);
    expect(find.text('Klanı kur'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('clan-name')),
      'Boğaz Kartalları',
    );
    await tester.enterText(find.byKey(const ValueKey('clan-tag')), 'bgz');
    await tester.pump();
    expect(find.text('BGZ'), findsOneWidget);

    await tester.tap(find.text('Bayrağı düzenle'));
    await frames(tester);
    expect(find.text('Klan bayrağı'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pattern-chevron')));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Bu bayrağı seç'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();
    await tester.tap(find.text('Bu bayrağı seç'));
    await frames(tester);

    await tester.tap(find.text('Klanı kur'));
    await frames(tester);
    expect(world.calls, contains('createClan:Boğaz Kartalları:BGZ'));
    expect(world.clan!.flag.pattern, 'chevron');
    // Klan ekranı klan görünümüne geçti.
    expect(find.text('Boğaz Kartalları [BGZ]'), findsOneWidget);
    expect(find.text('NEW001'), findsOneWidget);
    expect(find.text('Test Fatih (sen)'), findsOneWidget);
    await teardown(tester);
  });

  testWidgets('davet koduyla katıl, kodu kopyala, klandan ayrıl', (
    tester,
  ) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final world = FakeWorldController();
    await pumpHost(
      tester,
      world: world,
      scaffold: false,
      child: const ClanScreen(),
    );
    final field = find.byKey(const ValueKey('invite-code'));

    // Kısa kod: buton pasif.
    await tester.enterText(field, 'abc');
    await tester.pump();
    await tester.tap(find.text('Katıl'));
    await tester.pump();
    expect(world.calls, isEmpty);

    // Yanlış kod: hata mesajı.
    await tester.enterText(field, 'zzz999');
    await tester.pump();
    await tester.tap(find.text('Katıl'));
    await frames(tester);
    expect(world.calls, contains('joinClan:ZZZ999'));
    expect(find.textContaining('Davet kodu geçersiz.'), findsOneWidget);
    expect(world.clan, isNull);

    // Doğru kod (küçük harfle yazılsa da büyütülür).
    await tester.enterText(field, 'abc123');
    await tester.pump();
    await tester.tap(find.text('Katıl'));
    await frames(tester);
    expect(world.calls, contains('joinClan:ABC123'));
    expect(find.text('Boğaz Kartalları [BGZ]'), findsOneWidget);
    expect(find.text('Kaptan'), findsOneWidget);
    expect(find.text('Lider'), findsOneWidget);
    expect(find.byIcon(Icons.emoji_events), findsOneWidget);
    expect(find.text('2/30 üye'), findsOneWidget);

    await tester.tap(find.byTooltip('Kodu kopyala'));
    await frames(tester);
    expect(clipboard, 'ABC123');
    expect(find.text('Davet kodu kopyalandı'), findsOneWidget);
    // Bildirim butonu örtmesin.
    await tester.pump(const Duration(seconds: 5));
    await frames(tester);

    await tester.ensureVisible(find.text('Klandan ayrıl'));
    await tester.pump();
    await tester.tap(find.text('Klandan ayrıl'));
    await frames(tester);
    expect(find.text('Klandan ayrıl?'), findsOneWidget);
    await tester.tap(find.text('Ayrıl'));
    await frames(tester);
    expect(world.calls, contains('leaveClan'));
    expect(world.clan, isNull);
    expect(find.text('Davet koduyla katıl'), findsOneWidget);
    await teardown(tester);
  });
}
