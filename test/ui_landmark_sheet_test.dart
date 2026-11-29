import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/ui/widgets/landmark_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'ui_fakes.dart';

bool enabled(WidgetTester tester, String text) {
  final b = tester.widget<ButtonStyleButton>(
    find
        .ancestor(
          of: find.text(text),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        )
        .first,
  );
  return b.enabled;
}

Future<FakeWorldController> pumpSheet(
  WidgetTester tester,
  Landmark l, {
  Player? me,
}) async {
  final world = FakeWorldController(me: me)
    ..position = testCenter
    ..landmarks = [l];
  await pumpHost(
    tester,
    world: world,
    child: LandmarkSheet(landmarkId: l.id),
  );
  return world;
}

void main() {
  testWidgets('sahipsiz, menzilde → Ele geçir aktif ve kuşatma başlar', (
    tester,
  ) async {
    final world = await pumpSheet(tester, testLandmark());
    expect(find.text('Galata Kulesi'), findsOneWidget);
    expect(find.text('Tarihi'), findsOneWidget);
    expect(find.textContaining('20 🪙/saat'), findsOneWidget);
    expect(find.text('Sahipsiz'), findsOneWidget);
    expect(find.text('1 kişi · 2 dk gerekiyor'), findsOneWidget);
    expect(find.text('Aynı klandan olmalı'), findsNothing);
    expect(enabled(tester, 'Ele geçir'), isTrue);
    await tester.tap(find.text('Ele geçir'));
    await tester.pump();
    expect(world.calls, contains('startSiege:osm_node_1'));
    expect(world.siegeLandmarkId, 'osm_node_1');
    await teardown(tester);
  });

  testWidgets('menzil dışında mesafe gösterir, buton pasif', (tester) async {
    await pumpSheet(tester, testLandmark(northMeters: 420));
    expect(find.text('Yaklaş: 320 m'), findsOneWidget);
    expect(enabled(tester, 'Yaklaş: 320 m'), isFalse);
    await teardown(tester);
  });

  testWidgets('kendi kuleli yapım: seviye ve sonraki seviye', (tester) async {
    final now = DateTime.now();
    await pumpSheet(
      tester,
      testLandmark(
        ownerUid: 'me',
        ownerName: 'Test Fatih',
        incomeSince: now.subtract(const Duration(hours: 2)),
        tower: Tower(
          builderUid: 'me',
          builtAt: now.subtract(const Duration(hours: 2, minutes: 30)),
          cost: 200,
        ),
      ),
    );
    expect(find.text('Test Fatih (sen)'), findsOneWidget);
    expect(find.text('Biriken gelir: 40 🪙'), findsOneWidget);
    expect(find.text('🏰 Kule L3'), findsOneWidget);
    expect(find.text('Sonraki seviye: 30 dk'), findsOneWidget);
    expect(
      find.text('Rakiplerin ele geçirmesi için: 1 kişi · 15 dk'),
      findsOneWidget,
    );
    expect(find.text('Ele geçir'), findsNothing);
    // Kendi yapımda şikayet menüsü yok.
    expect(find.byTooltip('Diğer'), findsNothing);
    await teardown(tester);
  });

  testWidgets('kulesiz yapım: yetersiz altınla pasif, sonra kule kurulur', (
    tester,
  ) async {
    final world = await pumpSheet(
      tester,
      testLandmark(ownerUid: 'me', ownerName: 'Test Fatih'),
    );
    expect(find.text('Kule kur (200 🪙)'), findsOneWidget);
    expect(enabled(tester, 'Kule kur (200 🪙)'), isFalse);
    expect(find.text('Yetersiz altın: 200 🪙 gerekli.'), findsOneWidget);

    world.me = world.me!.copyWith(coins: 500);
    world.notifyListeners();
    await tester.pump();
    expect(enabled(tester, 'Kule kur (200 🪙)'), isTrue);
    await tester.tap(find.text('Kule kur (200 🪙)'));
    await tester.pump();
    await tester.pump();
    expect(world.calls, contains('buildTower:osm_node_1'));
    expect(find.text('🏰 Kule L1'), findsOneWidget);
    expect(world.me!.coins, 300);
    await teardown(tester);
  });

  testWidgets('rakip L7 kule: 2 kişi + aynı klan notu; şikayet/engelle', (
    tester,
  ) async {
    final now = DateTime.now();
    final world = await pumpSheet(
      tester,
      testLandmark(
        ownerUid: 'rival',
        ownerName: 'Rüzgar Koşucu',
        ownerClanTag: 'RZG',
        ownerClanId: 'c9',
        ownerFlag: const FlagSpec(pattern: 'diagonal', emblem: 'wolf'),
        tower: Tower(
          builderUid: 'rival',
          builtAt: now.subtract(const Duration(hours: 6, minutes: 30)),
          cost: 200,
        ),
      ),
    );
    expect(find.text('🏰 Kule L7'), findsOneWidget);
    expect(find.text('2 kişi · 35 dk gerekiyor'), findsOneWidget);
    expect(find.text('Aynı klandan olmalı'), findsOneWidget);
    expect(find.textContaining('[RZG]'), findsOneWidget);
    expect(enabled(tester, 'Ele geçir'), isTrue);

    await tester.tap(find.byTooltip('Diğer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Şikayet et'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Hile / sahte konum'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(world.calls, contains('report:rival:Hile / sahte konum'));

    await tester.tap(find.byTooltip('Diğer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Engelle'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(world.blocked, contains('rival'));
    await teardown(tester);
  });

  testWidgets('koruma altındaki yapı: geri sayım, buton pasif', (tester) async {
    final now = DateTime.now();
    await pumpSheet(
      tester,
      testLandmark(
        ownerUid: 'rival',
        ownerName: 'Rüzgar Koşucu',
        protectedUntil: now.add(const Duration(minutes: 10, seconds: 30)),
      ),
    );
    expect(find.textContaining('Koruma altında: 10:'), findsOneWidget);
    expect(find.text('1 kişi · 3 dk gerekiyor'), findsOneWidget);
    expect(enabled(tester, 'Koruma bitince saldırabilirsin'), isFalse);
    await teardown(tester);
  });

  testWidgets('klan arkadaşının yapısı dost sayılır', (tester) async {
    await pumpSheet(
      tester,
      testLandmark(ownerUid: 'friend', ownerName: 'Dost', ownerClanId: 'c1'),
      me: const Player(
        uid: 'me',
        name: 'Test Fatih',
        color: 0xFF1E88E5,
        clanId: 'c1',
        clanTag: 'ABC',
      ),
    );
    expect(find.text('Klan arkadaşının yapısı'), findsOneWidget);
    expect(find.text('Ele geçir'), findsNothing);
    await teardown(tester);
  });
}
