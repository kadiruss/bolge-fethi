import 'package:bolge_fethi/core/geo/cell_grid.dart';
import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/core/run/run_tracker.dart';
import 'package:bolge_fethi/data/game_repository.dart';
import 'package:bolge_fethi/data/local_game_repository.dart';
import 'package:bolge_fethi/state/game_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'game_flow_test.dart' show FakeLocation;

/// Çevrimiçi depo gibi davranır: hücreyi istemci yazamaz, yalnızca rota gider.
class RecordingRepo extends LocalGameRepository {
  RecordingRepo({super.prefs});

  final sent = <(String, List<PathPoint>)>[];
  var directClaims = 0;
  var allowDirect = false;

  @override
  Future<void> claimCells(Player player, List<CellId> cells) {
    if (!allowDirect) directClaims++;
    return super.claimCells(player, cells);
  }

  @override
  Future<RunPathResult> submitRunPath(
    Player player,
    String runId,
    List<PathPoint> points,
  ) {
    sent.add((runId, List.of(points)));
    allowDirect = true; // yerel uygulama içeride claimCells kullanır
    return super
        .submitRunPath(player, runId, points)
        .whenComplete(() => allowDirect = false);
  }
}

void main() {
  const start = LatLng(40.9900, 29.0270);
  LatLng north(double m) =>
      LatLng(start.latitude + m / 111320, start.longitude);

  test(
    'koşu: hücre yazılmaz, rota gönderilir; gizli bölge ve araç boşluk olur',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = RecordingRepo(prefs: prefs);
      final loc = FakeLocation(start);
      final game = GameController(repo: repo, location: loc, prefs: prefs);
      await game.init();
      await game.createProfile('Rota Fatih', 0xFF1E88E5);
      // Ev gizli bölgesi: 300-500 m arası (250 m yarıçap, merkez 400 m).
      game.privacyZone = PrivacyZone(north(400), radiusMeters: 100);

      expect(await game.startRun(), isTrue);
      final t0 = DateTime.now();
      var i = 0;
      void at(double meters, int sec) => loc.samples.add(
        GpsSample(north(meters), t0.add(Duration(seconds: sec))),
      );
      // 0-250 m yürüyüş (15 m / 10 sn)
      for (; i <= 16; i++) {
        at(i * 15.0, i * 10);
      }
      // gizli bölge (300-500 m)
      for (var m = 300.0; m <= 500; m += 15) {
        at(m, i++ * 10);
      }
      // bölgeden çıkış: 520 m
      at(520, i++ * 10);
      at(535, i++ * 10);
      await Future<void>.delayed(Duration.zero);

      final summary = await game.stopRun();
      expect(summary, isNotNull);
      expect(
        repo.directClaims,
        0,
        reason: 'kontrolcü hücreyi doğrudan yazmamalı',
      );
      final all = [for (final c in repo.sent) ...c.$2];
      expect(repo.sent.map((c) => c.$1).toSet(), {summary!.id});

      // Gizli bölgedeki hiçbir nokta sunucuya gitmedi.
      for (final p in all) {
        expect(
          CellGrid.haversineMeters(p.position, north(400)),
          greaterThan(100),
          reason: 'gizli bölge noktası gönderildi: ${p.position}',
        );
      }
      // Bölge sonrası ilk nokta boşluk işaretli.
      final firstAfter = all.firstWhere(
        (p) => p.position.latitude > north(500).latitude,
      );
      expect(firstAfter.gap, isTrue);
      expect(all.where((p) => p.gap).length, 1);
      game.dispose();
    },
  );

  test('araç soğumasındaki noktalar gönderilmez', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = RecordingRepo(prefs: prefs);
    final loc = FakeLocation(start);
    final game = GameController(repo: repo, location: loc, prefs: prefs);
    await game.init();
    await game.createProfile('Araba Fatih', 0xFF1E88E5);
    expect(await game.startRun(), isTrue);
    final t0 = DateTime.now();
    // 3 yürüme noktası, sonra 72 km/s
    for (var i = 0; i < 3; i++) {
      loc.samples.add(
        GpsSample(north(i * 15.0), t0.add(Duration(seconds: i * 10))),
      );
    }
    for (var i = 1; i <= 5; i++) {
      loc.samples.add(
        GpsSample(
          north(30 + i * 200.0),
          t0.add(Duration(seconds: 20 + i * 10)),
        ),
      );
    }
    await Future<void>.delayed(Duration.zero);
    expect(
      game.vehicleCooldownRemaining(t0.add(const Duration(seconds: 80))),
      greaterThan(const Duration(minutes: 8)),
    );
    await game.stopRun();
    final all = [for (final c in repo.sent) ...c.$2];
    // 3 yürüyüş noktası + en fazla 1 geçiş parçası: araca binilen ilk 10 sn,
    // önceki yürüyüşle ortalandığı için (27,6 km/s) sayılır; ardından araç
    // tespit edilir ve 10 dk hiçbir nokta gönderilmez (sunucu da aynı kural).
    expect(all.length, lessThanOrEqualTo(4));
    expect(
      all.every((p) => p.position.latitude <= north(230).latitude + 1e-9),
      isTrue,
      reason: 'araç tespitinden sonra nokta gönderilmemeli',
    );
    game.dispose();
  });
}
