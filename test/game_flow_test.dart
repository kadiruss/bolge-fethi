import 'dart:async';

import 'package:bolge_fethi/core/geo/cell_grid.dart';
import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/core/run/run_tracker.dart';
import 'package:bolge_fethi/data/local_game_repository.dart';
import 'package:bolge_fethi/services/location_service.dart';
import 'package:bolge_fethi/state/game_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeLocation extends LocationService {
  FakeLocation(this.start);
  final LatLng start;
  final samples = StreamController<GpsSample>();

  @override
  Future<LocationAccess> ensurePermission() async => LocationAccess.granted;
  @override
  Future<LatLng?> currentPosition() async => start;
  @override
  Stream<GpsSample> runStream() => samples.stream;
}

void main() {
  const start = LatLng(40.9900, 29.0270);

  test('koşu: rakip hücresi ele geçirilir, kayıt ve sıralama güncellenir', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = LocalGameRepository(prefs: prefs);
    final loc = FakeLocation(start);
    final game = GameController(repo: repo, location: loc, prefs: prefs);

    await game.init();
    expect(game.needsProfile, isTrue);
    await game.createProfile('Test Fatih', freeColors.first);
    await game.locate();

    // Rotanın üzerindeki bir hücreyi bota ait yap.
    final rivalCell = CellGrid.cellAt(
      LatLng(start.latitude + 200 / 111320, start.longitude),
    );
    await repo.claimCells(LocalGameRepository.bots.first, [rivalCell]);
    await Future<void>.delayed(Duration.zero);
    expect(game.cells[rivalCell.id]?.ownerId, 'bot-1');

    final events = <CaptureEvent>[];
    final sub = game.captureEvents.listen(events.add);

    expect(await game.startRun(), isTrue);
    final t0 = DateTime.now();
    for (var i = 0; i <= 10; i++) {
      // 40 m / 20 sn = 7.2 km/s, toplam 400 m kuzeye
      loc.samples.add(
        GpsSample(
          LatLng(start.latitude + i * 40 / 111320, start.longitude),
          t0.add(Duration(seconds: 20 * i)),
        ),
      );
    }
    await Future<void>.delayed(Duration.zero);

    expect(game.cells[rivalCell.id]?.ownerId, game.uid);
    expect(game.runCapturedCells, greaterThanOrEqualTo(1));
    // 400 m kuzey ≈ 10 hücre (bir kısmı rastgele bot bölgesine denk gelebilir).
    expect(game.runNewCells + game.runCapturedCells, greaterThanOrEqualTo(9));
    expect(
      events.map((e) => e.fromName),
      contains(LocalGameRepository.bots.first.name),
    );

    final summary = await game.stopRun();
    expect(summary, isNotNull);
    expect(summary!.distanceMeters, closeTo(400, 5));
    expect(game.isRunning, isFalse);

    final week = isoWeekKey(DateTime.now());
    expect(game.player!.weeklyScore(week), summary.totalCells);
    expect(game.player!.totalCells, greaterThanOrEqualTo(summary.totalCells));

    final board = await game.leaderboard();
    expect(board.any((p) => p.uid == game.uid), isTrue);
    expect((await game.runHistory()).length, 1);

    // Uygulama yeniden açılınca veriler korunur.
    final repo2 = LocalGameRepository(prefs: prefs);
    final game2 = GameController(repo: repo2, location: loc, prefs: prefs);
    await game2.init();
    expect(game2.player!.name, 'Test Fatih');
    expect((await game2.runHistory()).length, 1);

    await sub.cancel();
    game.dispose();
    game2.dispose();
  });

  test('demo Pro etkinleştirme renkleri açar', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = LocalGameRepository(prefs: prefs);
    final game = GameController(
      repo: repo,
      location: FakeLocation(start),
      prefs: prefs,
    );
    await game.init();
    await game.createProfile('Pro Fatih', freeColors.first);
    expect(game.availableColors.length, freeColors.length);
    await repo.verifyProPurchase(productId: 'demo', purchaseToken: 'demo');
    game.applyProStatus(true);
    expect(game.availableColors.length, freeColors.length + proColors.length);
    game.dispose();
  });
}
