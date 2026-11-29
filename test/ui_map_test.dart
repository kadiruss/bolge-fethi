import 'dart:io';

import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/ui/screens/map_screen.dart';
import 'package:bolge_fethi/ui/widgets/landmark_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_smoke_test.dart' show settle;
import 'ui_fakes.dart';

void main() {
  testWidgets('harita: simge yapı işaretçileri, bölgeler, mesajlar, kuşatma', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmp = Directory.systemTemp.createTempSync('bf_ui_map');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => tmp.path,
    );
    final now = DateTime.now();
    final world = FakeWorldController();
    world.landmarks = [
      testLandmark(
        ownerUid: 'rival',
        ownerName: 'Rüzgar Koşucu',
        ownerFlag: const FlagSpec(pattern: 'cross', emblem: 'wolf'),
        tower: Tower(
          builderUid: 'rival',
          builtAt: now.subtract(const Duration(hours: 6, minutes: 10)),
          cost: 200,
        ),
        siege: Siege(attackerUid: 'x', startedAt: now, lastTickAt: now),
      ),
      testLandmark(
        id: 'cur_ayasofya',
        name: 'Efsane Yapı',
        tier: LandmarkTier.legendary,
        northMeters: 80,
      ),
    ];
    final game = testGame(isPro: true);
    await pumpHost(
      tester,
      world: world,
      game: game,
      scaffold: false,
      child: const MapScreen(),
    );
    await settle(tester);

    expect(find.byType(LandmarkMarker), findsNWidgets(2));
    expect(find.text('🏰 L7'), findsOneWidget);
    expect(find.text('⚔️'), findsOneWidget);
    expect(find.text('🪙 0'), findsOneWidget);
    expect(world.calls, contains('regions'));
    expect(world.visibleRegions, isNotEmpty);
    // GameController konumu → WorldController.updatePosition
    expect(world.position, testCenter);

    // Dünya mesajları SnackBar olur.
    world.emit('⚔️ Galata Kulesi saldırı altında!');
    await settle(tester, times: 1);
    expect(find.text('⚔️ Galata Kulesi saldırı altında!'), findsOneWidget);

    // İşaretçiye dokun → detay sayfası.
    await tester.tap(find.byType(LandmarkMarker).first);
    await settle(tester, times: 2);
    expect(find.byType(LandmarkSheet), findsOneWidget);
    expect(find.text('2 kişi · 35 dk gerekiyor'), findsOneWidget);
    await tester.tap(find.text('Ele geçir'));
    await settle(tester, times: 2);
    expect(world.calls, contains('startSiege:osm_node_1'));
    expect(find.byType(LandmarkSheet), findsNothing);
    expect(find.text('Ele geçiriliyor…'), findsOneWidget);

    // Ele geçirildi → kutlama.
    world.setSiege(
      'osm_node_1',
      const SiegeStatus(
        state: SiegeState.captured,
        progressSec: 300,
        requiredSec: 300,
      ),
    );
    // Önceki bildirim kapanırken yenisi sıraya girer.
    await settle(tester, times: 3);
    expect(find.textContaining('Galata Kulesi artık senin!'), findsOneWidget);

    await teardown(tester);
  });
}
