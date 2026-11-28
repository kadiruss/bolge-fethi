import 'dart:io';

import 'package:bolge_fethi/app.dart';
import 'package:bolge_fethi/data/local_game_repository.dart';
import 'package:bolge_fethi/services/ads_service.dart';
import 'package:bolge_fethi/state/game_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'game_flow_test.dart' show FakeLocation;

/// Hem sahte saati ilerletir hem gerçek async işlerin (SharedPreferences) bitmesine izin verir.
Future<void> settle(WidgetTester tester, {int times = 3}) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }
}

class NoAds extends AdsService {
  @override
  Future<bool> init() async => false;
}

void main() {
  testWidgets('profil oluştur → harita → simülasyon koşusu → özet → ekranlar', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    // Harita karo önbelleği path_provider ister; testte geçici klasör ver.
    final tmp = Directory.systemTemp.createTempSync('bf_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tmp.path,
        );
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      BolgeFethiApp(
        repo: LocalGameRepository(prefs: prefs),
        ads: NoAds(),
        location: FakeLocation(const LatLng(40.99, 29.027)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Fethe başla'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Duman Koşucu');
    await tester.pump();
    await tester.tap(find.text('Fethe başla'));
    await settle(tester);

    // Harita ekranı
    expect(find.text('Duman Koşucu'), findsOneWidget);
    expect(find.textContaining('Demo modu'), findsOneWidget);

    // Simülasyon koşusu
    await tester.tap(find.byTooltip('Simülasyon (test)'));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    expect(find.text('Bitir'), findsOneWidget);
    expect(find.text('Yeni hücre'), findsOneWidget);
    final game = Provider.of<GameController>(
      tester.element(find.text('Bitir')),
      listen: false,
    );
    expect(game.tracker!.distanceMeters, greaterThan(100));
    expect(game.runNewCells, greaterThan(0));
    await tester.tap(find.text('Bitir'));
    await settle(tester);
    expect(find.text('🏁 Fetih tamamlandı!'), findsOneWidget);
    await tester.tap(find.text('Harika'));
    await settle(tester);

    // Sıralama
    await tester.tap(find.byTooltip('Sıralama'));
    await settle(tester);
    expect(find.textContaining('Duman Koşucu (sen)'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);

    // Geçmiş
    await tester.tap(find.byTooltip('Koşu geçmişi'));
    await settle(tester);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    await tester.pageBack();
    await settle(tester);

    // Pro ekranı → demo etkinleştirme
    await tester.tap(find.byType(PopupMenuButton<String>));
    await settle(tester);
    await tester.tap(find.text('⭐ Pro\'ya geç'));
    await settle(tester);
    expect(find.text('Bölge Fethi Pro'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Demo: Pro\'yu ücretsiz dene'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Demo: Pro\'yu ücretsiz dene'));
    await settle(tester);
    expect(find.text('Pro aktif!'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
