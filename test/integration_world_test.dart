import 'dart:io';

import 'package:bolge_fethi/app.dart';
import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/data/local_game_repository.dart';
import 'package:bolge_fethi/state/world_controller.dart';
import 'package:bolge_fethi/ui/screens/map_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_smoke_test.dart' show NoAds, settle;
import 'game_flow_test.dart' show FakeLocation;

/// Sahte parça YOK: gerçek LocalGameRepository + gerçek WorldController +
/// gerçek arayüz. Birleştirme sonrası uçtan uca doğrulama.
void main() {
  testWidgets('uçtan uca: yapılar → yanına git → kuşat → ele geçir → altın', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tmp = Directory.systemTemp.createTempSync('bf_int');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tmp.path,
        );
    final prefs = await SharedPreferences.getInstance();
    // Sıralama ekranı gerçek saatin haftasını gösterir: test saatini bu
    // haftanın çarşambası öğlene sabitle (hafta sınırını aşmasın).
    final real = DateTime.now();
    var now = DateTime(
      real.year,
      real.month,
      real.day - (real.weekday - 3),
      12,
    );
    final repo = LocalGameRepository(prefs: prefs, clock: () => now);
    const start = LatLng(40.9900, 29.0270);

    await tester.pumpWidget(
      BolgeFethiApp(repo: repo, ads: NoAds(), location: FakeLocation(start)),
    );
    await settle(tester);

    // Profil
    await tester.enterText(find.byType(TextField), 'Entegre Fatih');
    await tester.pump();
    await tester.tap(find.text('Fethe başla'));
    await settle(tester, times: 6);

    final world = Provider.of<WorldController>(
      tester.element(find.byType(MapScreen)),
      listen: false,
    );
    expect(world.me?.name, 'Entegre Fatih');

    // Demo simge yapıları üretildi ve haritada işaretleri çizildi.
    expect(world.landmarks.length, greaterThanOrEqualTo(8));
    expect(find.byType(LandmarkMarker), findsWidgets);
    final target = world.landmarks.firstWhere((l) => l.ownerUid == null);

    // İşaretine dokun → detay sayfası.
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is LandmarkMarker && w.landmark.id == target.id,
      ),
      warnIfMissed: false,
    );
    await settle(tester);
    expect(find.text(target.name), findsWidgets);

    // Uzaktayız: demo butonuyla yanına git.
    expect(world.isInRange(target), isFalse);
    await tester.tap(find.text('Demo: yapının yanına git'));
    await settle(tester);
    expect(world.isInRange(world.landmarkById(target.id)!), isTrue);
    await tester.tap(find.text('Ele geçir'));
    await settle(tester);
    expect(world.siegeLandmarkId, target.id);

    // 2 dk (sahipsiz) kuşatma: saati ve ping'leri ilerlet.
    var sawCaptured = false;
    void track() =>
        sawCaptured |= world.siegeStatus?.state == SiegeState.captured;
    world.addListener(track);
    for (var i = 0; i < 5 && world.siegeLandmarkId != null; i++) {
      now = now.add(const Duration(seconds: 30));
      await tester.runAsync(world.pingNow);
      await settle(tester);
    }
    world.removeListener(track);
    expect(sawCaptured, isTrue);
    expect(world.landmarkById(target.id)!.ownerUid, world.uid);
    expect(find.textContaining('artık senin'), findsOneWidget);

    // 3 saat sonra gelir topla.
    now = now.add(const Duration(hours: 3));
    final before = world.me!.coins;
    final collected = (await tester.runAsync(world.collectIncome))!;
    await settle(tester);
    expect(collected, greaterThan(0));
    expect(world.me!.coins, before + collected);

    // Sıralama: haftalık sekmede puanımla varım; klan sekmesi açılır.
    await tester.tap(find.byTooltip('Sıralama'));
    await settle(tester);
    expect(find.textContaining('Entegre Fatih (sen)'), findsOneWidget);
    expect(find.textContaining('puan'), findsWidgets);
    await tester.tap(find.text('Tüm zamanlar'));
    await settle(tester);
    expect(find.textContaining('Entegre Fatih (sen)'), findsOneWidget);
    await tester.tap(find.text('Klanlar'));
    await settle(tester);
    expect(find.text('Üyelerin bu haftaki toplam puanı'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}
