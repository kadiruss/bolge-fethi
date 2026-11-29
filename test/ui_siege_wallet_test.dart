import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/ui/widgets/run_panel.dart';
import 'package:bolge_fethi/ui/widgets/siege_banner.dart';
import 'package:bolge_fethi/ui/widgets/wallet_chip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_fakes.dart';

Future<void> frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('SiegeBanner durumları ve Vazgeç', (tester) async {
    final world = FakeWorldController()..landmarks = [testLandmark()];
    await pumpHost(tester, world: world, child: const SiegeBanner());
    expect(find.byKey(const ValueKey('siege-banner')), findsNothing);

    world.setSiege(
      'osm_node_1',
      const SiegeStatus(
        state: SiegeState.capturing,
        activeAttackers: 1,
        requiredAttackers: 2,
        progressSec: 60,
        requiredSec: 240,
      ),
    );
    await tester.pump();
    expect(find.text('Galata Kulesi'), findsOneWidget);
    expect(find.text('Ele geçiriliyor…'), findsOneWidget);
    expect(find.textContaining('Saldıranlar 1/2'), findsOneWidget);
    expect(find.textContaining('03:00'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(0.25, 1e-9));

    final expected = {
      SiegeState.contested: '⚔️ Savunmacı var, sayaç durdu',
      SiegeState.waitingForMembers: 'Klan arkadaşlarını bekle',
      SiegeState.tooFar: 'Bölgenin dışındasın',
    };
    for (final e in expected.entries) {
      world.setSiege('osm_node_1', SiegeStatus(state: e.key));
      await tester.pump();
      expect(find.text(e.value), findsOneWidget, reason: e.key.name);
    }

    await tester.tap(find.text('Vazgeç'));
    await tester.pump();
    expect(world.calls, contains('stopSiege'));
    expect(find.byKey(const ValueKey('siege-banner')), findsNothing);
    await teardown(tester);
  });

  testWidgets('WalletChip: bakiye, yapılar ve Topla akışı', (tester) async {
    final now = DateTime.now();
    final world = FakeWorldController(
      me: const Player(
        uid: 'me',
        name: 'Test Fatih',
        color: 0xFF1E88E5,
        coins: 1240,
      ),
    );
    world.landmarks = [
      testLandmark(
        ownerUid: 'me',
        incomeSince: now.subtract(const Duration(hours: 3)),
        tower: Tower(builderUid: 'me', builtAt: now, cost: 200),
      ),
      testLandmark(
        id: 'osm_node_2',
        name: 'Kız Kulesi',
        tier: LandmarkTier.local,
        ownerUid: 'me',
        incomeSince: now.subtract(const Duration(hours: 2)),
      ),
      testLandmark(id: 'osm_node_3', name: 'Rakip Yapı', ownerUid: 'rival'),
    ];
    await pumpHost(
      tester,
      world: world,
      child: Builder(builder: (_) => AppBar(actions: const [WalletChip()])),
    );
    expect(find.text('🪙 1.240'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('wallet-chip')));
    await frames(tester);
    expect(find.text('Kuleler: 1/3'), findsOneWidget);
    expect(find.text('Galata Kulesi'), findsOneWidget);
    expect(find.text('Kız Kulesi'), findsOneWidget);
    expect(find.text('Rakip Yapı'), findsNothing);
    expect(find.text('+60'), findsOneWidget);
    expect(find.text('+10'), findsOneWidget);
    expect(find.text('Topla (+70)'), findsOneWidget);

    await tester.tap(find.text('Topla (+70)'));
    await frames(tester);
    expect(world.calls, contains('collectIncome'));
    expect(find.text('🪙 +70 altın toplandı!'), findsOneWidget);
    expect(find.text('🪙 1.310'), findsWidgets);
    expect(find.text('Topla (+0)'), findsOneWidget);
    await teardown(tester);
  });

  testWidgets('RunSummarySheet koşu ödülünü gösterir, hatayı yutar', (
    tester,
  ) async {
    final summary = RunSummary(
      id: 'r1',
      startedAt: DateTime(2026, 11, 28, 8),
      duration: const Duration(minutes: 25),
      distanceMeters: 4370,
      newCells: 12,
      capturedCells: 3,
      path: const [LatLng(41, 29), LatLng(41.01, 29)],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RunSummarySheet(summary: summary, reward: Future.value(43)),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('+43 🪙'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RunSummarySheet(summary: summary, reward: Future.value(null)),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('run-reward')), findsNothing);
    expect(find.text('🏁 Fetih tamamlandı!'), findsOneWidget);
    await teardown(tester);
  });
}
