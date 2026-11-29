import 'dart:typed_data';

import 'package:latlong2/latlong.dart';

import '../core/geo/cell_grid.dart';
import '../core/models/models.dart';
import '../core/run/run_tracker.dart';

/// Depo işlemlerinin kullanıcıya gösterilebilir (Türkçe) hatası.
class GameException implements Exception {
  const GameException(this.message, {this.code});

  final String message;

  /// Sunucu hata kodu (`failed-precondition` vb.), biliniyorsa.
  final String? code;

  @override
  String toString() => message;
}

/// `submitRunPath` sonucu.
class RunPathResult {
  const RunPathResult({
    this.newCells = 0,
    this.capturedCells = 0,
    this.points = 0,
    this.vehicleCooldownUntil,
  });

  final int newCells;
  final int capturedCells;
  final int points;

  /// Sunucu araç tespit ettiyse soğumanın bitişi.
  final DateTime? vehicleCooldownUntil;
}

/// Oyun verisine erişim. Firestore (çevrimiçi) ve yerel (demo) uygulamaları var.
abstract class GameRepository {
  /// true: gerçek çok oyunculu (Firebase). false: cihazda demo modu.
  bool get isOnline;

  /// Oturum açar ve kullanıcı kimliğini döner.
  Future<String> signIn();

  Future<Player?> loadPlayer(String uid);

  /// Profil (isim, renk) kaydı. Puanlar sunucu tarafında hesaplanır.
  Future<void> savePlayer(Player player);

  /// Verilen bölgelerdeki hücre sahipliklerini canlı izler.
  Stream<Map<String, CellOwnership>> watchRegions(List<String> regions);

  /// Hücreleri [player] adına fetheder. Yalnızca demo (yerel) depo kullanır;
  /// çevrimiçi modda hücreleri sunucu yazar — bkz. [submitRunPath].
  Future<void> claimCells(Player player, List<CellId> cells);

  /// DESIGN §14: koşu rotasının bir parçasını gönderir. Sunucu rotayı doğrular,
  /// geçilen hücreleri kendisi hesaplayıp yazar ve puanı verir.
  Future<RunPathResult> submitRunPath(
    Player player,
    String runId,
    List<PathPoint> points,
  ) => throw UnimplementedError();

  Future<void> saveRun(String uid, RunSummary run);

  Future<List<RunSummary>> loadRuns(String uid, {int limit = 50});

  /// Haftalık PUAN sıralaması (DESIGN §12). Yalnızca o haftanın kayıtları.
  Future<List<Player>> weeklyLeaderboard(String weekKey, {int limit = 100});

  /// Tüm zamanlar puan sıralaması.
  Future<List<Player>> allTimeLeaderboard({int limit = 100}) =>
      throw UnimplementedError();

  /// Klanların haftalık puan sıralaması.
  Future<List<Clan>> clanLeaderboard(String weekKey, {int limit = 100}) =>
      throw UnimplementedError();

  /// Oyuncunun sırası (1'den başlar). [weekKey] null ise tüm zamanlar.
  /// Puanı 0 ise null.
  Future<int?> rankOf(Player p, {String? weekKey}) =>
      throw UnimplementedError();

  /// Pro aboneliği satın alma doğrulaması. Sunucu doğrularsa true döner.
  Future<bool> verifyProPurchase({
    required String productId,
    required String purchaseToken,
  });

  // ---------------------------------------------------------------------
  // v2: ekonomi, simge yapılar, kuleler, klanlar, profil (DESIGN.md §9-10)
  // Varsayılan gövdeler sözleşmeyi belgelemek içindir; uygulamalar ezer.
  // ---------------------------------------------------------------------

  /// Oyuncu belgesini canlı izler (altın, klan, fotoğraf değişince güncellenir).
  Stream<Player?> watchPlayer(String uid) => throw UnimplementedError();

  /// Verilen bölgelerdeki simge yapıları canlı izler.
  Stream<List<Landmark>> watchLandmarks(List<String> regions) =>
      throw UnimplementedError();

  /// Sunucudan [p] çevresindeki ~5 km karonun simge yapılarını içe aktarmasını ister.
  /// (`landmarksInArea`). Karo zaten içe aktarılmışsa hızlı döner.
  Future<void> ensureLandmarksNear(LatLng p) => throw UnimplementedError();

  /// Kuşatma/ele geçirme için 30 sn'de bir çağrılır (`siegePing`).
  Future<SiegeStatus> siegePing(
    String landmarkId,
    LatLng position, {
    required double accuracyMeters,
  }) => throw UnimplementedError();

  /// Sahip olunan yapıya kule kurar. Kalan altını döner (`buildTower`).
  Future<int> buildTower(String landmarkId) => throw UnimplementedError();

  /// Birikmiş geliri toplar (`collectIncome`).
  Future<({int collected, int coins})> collectIncome() =>
      throw UnimplementedError();

  /// Kaydedilmiş koşunun altın ödülünü alır (`claimRunReward`).
  Future<({int reward, int coins})> claimRunReward(String runId) =>
      throw UnimplementedError();

  Future<String> createClan({
    required String name,
    required String tag,
    required FlagSpec flag,
  }) => throw UnimplementedError();

  Future<String> joinClan(String inviteCode) => throw UnimplementedError();

  Future<void> leaveClan() => throw UnimplementedError();

  Future<Clan?> loadClan(String clanId) => throw UnimplementedError();

  Future<List<Player>> clanMembers(String clanId) => throw UnimplementedError();

  /// Bayrağı kaydeder (istemci yazabilir; Pro desenleri sunucu kuralıyla değil
  /// istemcide kontrol edilir).
  Future<void> saveFlag(String uid, FlagSpec flag) =>
      throw UnimplementedError();

  /// 512×512 JPEG yükler; sunucu `photoUrl`'i yazar. İndirme URL'ini döner.
  Future<String> uploadPhoto(String uid, Uint8List jpeg) =>
      throw UnimplementedError();

  Future<void> reportUser(String targetUid, String reason) =>
      throw UnimplementedError();

  Future<void> setBlocked(
    String uid,
    String otherUid, {
    required bool blocked,
  }) => throw UnimplementedError();

  Future<Set<String>> blockedUsers(String uid) => throw UnimplementedError();

  /// FCM bildirim jetonunu kaydeder ("kulen saldırı altında").
  Future<void> saveFcmToken(String uid, String token) =>
      throw UnimplementedError();
}
