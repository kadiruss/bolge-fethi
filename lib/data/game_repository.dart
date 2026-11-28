import '../core/geo/cell_grid.dart';
import '../core/models/models.dart';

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

  /// Hücreleri [player] adına fetheder.
  Future<void> claimCells(Player player, List<CellId> cells);

  Future<void> saveRun(String uid, RunSummary run);

  Future<List<RunSummary>> loadRuns(String uid, {int limit = 50});

  /// Haftalık sıralama (en çok hücre fetheden üstte).
  Future<List<Player>> weeklyLeaderboard(String weekKey, {int limit = 100});

  /// Pro aboneliği satın alma doğrulaması. Sunucu doğrularsa true döner.
  Future<bool> verifyProPurchase({
    required String productId,
    required String purchaseToken,
  });
}
