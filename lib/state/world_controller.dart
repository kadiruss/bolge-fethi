import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../core/economy/rules.dart';
import '../core/geo/cell_grid.dart';
import '../core/media/avatar_image.dart';
import '../core/models/models.dart';
import '../core/run/run_tracker.dart';
import '../data/game_repository.dart';
import '../services/location_service.dart';

/// v2 dünya durumu: simge yapılar, altın, kuleler, kuşatma, klan, profil.
///
/// ARAYÜZ SÖZLEŞMESİ: UI yalnızca buradaki public alan ve metotları kullanır.
/// [GameController] hücre/koşu tarafını yönetmeye devam eder.
/// Kurallar: `docs/DESIGN.md`.
class WorldController extends ChangeNotifier {
  WorldController({
    required this.repo,
    required this.location,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final GameRepository repo;
  final LocationService location;

  /// Zaman kaynağı (testlerde sahte saat). Varsayılan [DateTime.now].
  final DateTime Function() clock;

  // ---------------- Durum (UI okur) ----------------

  /// Canlı oyuncu belgesi (altın, klan, bayrak, fotoğraf).
  Player? me;

  /// Görünür bölgelerdeki simge yapılar.
  List<Landmark> landmarks = const [];

  /// Oyuncunun klanı ve üyeleri (klansızsa null / boş).
  Clan? clan;
  List<Player> clanMembers = const [];

  /// Engellenen oyuncular (fotoğrafları gösterilmez).
  Set<String> blocked = const {};

  /// Devam eden kuşatma (yoksa null).
  String? siegeLandmarkId;
  SiegeStatus? siegeStatus;

  /// Son bilinen konum (kuşatma sırasında güncellenir).
  LatLng? position;

  /// Profil fotoğrafı işleniyor/yükleniyor.
  bool uploadingPhoto = false;

  /// Simülasyon / test: null değilse kuşatma pingleri GPS yerine bu
  /// fonksiyonun döndürdüğü konumu kullanır (doğruluk 5 m) ve
  /// `location.runStream()` hiç açılmaz. Demo modunda GPS olmadan kuşatma
  /// denemek için. Bkz. [simulatePositionAt].
  LatLng Function()? positionOverride;

  /// UI'da SnackBar olarak gösterilecek kısa mesajlar.
  Stream<String> get messages => _messages.stream;
  final _messages = StreamController<String>.broadcast();

  // ---------------- İç durum ----------------

  String? _uid;
  StreamSubscription<Player?>? _playerSub;
  StreamSubscription<List<Landmark>>? _landmarksSub;
  Set<String> _visibleRegions = {};
  Set<String>? _watchedRegions;
  String? _clanIdLoaded;

  // Yakındaki yapıları içe aktarma kısıtı
  LatLng? _lastImportPos;
  String? _lastImportTile;
  DateTime? _importFailedAt;
  Future<void>? _importing;

  // Kuşatma
  Timer? _pingTimer;
  StreamSubscription<GpsSample>? _gpsSub;
  GpsSample? _lastSample;
  bool _pinging = false;
  int _tooFarStreak = 0;
  SiegeState? _lastState;

  /// Menzil dışında art arda bu kadar ping → kuşatma durur.
  static const maxOutOfRangePings = 3;

  /// Yeniden içe aktarma için gereken hareket.
  static const importMoveMeters = 2000.0;

  // ---------------- Türetilmiş ----------------

  /// Oturumdaki oyuncunun kimliği.
  String? get uid => me?.uid ?? _uid;

  /// Kuşatma sürüyor mu?
  bool get isSieging => siegeLandmarkId != null;

  /// Görünür yapılardan [id] (yoksa null).
  Landmark? landmarkById(String id) {
    for (final l in landmarks) {
      if (l.id == id) return l;
    }
    return null;
  }

  /// Sahip olduğum yapılar.
  List<Landmark> get myLandmarks {
    final id = uid;
    if (id == null) return const [];
    return [
      for (final l in landmarks)
        if (l.ownerUid == id) l,
    ];
  }

  /// Toplanabilir gelir tahmini (Pro çarpanı dahil).
  int pendingIncome(DateTime now) => GameRules.applyPro(
    myLandmarks.fold(0, (sum, l) => sum + l.pendingIncome(now)),
    isPro: me?.isPro ?? false,
  );

  /// Ayaktaki kulelerim / limit.
  int get myTowerCount {
    final id = uid;
    if (id == null) return 0;
    return landmarks.where((l) => l.tower?.builderUid == id).length;
  }

  int get towerLimit => GameRules.towerLimit(isPro: me?.isPro ?? false);

  /// [l] yarıçapı içinde miyim?
  bool isInRange(Landmark l) {
    final p = position;
    return p != null &&
        CellGrid.haversineMeters(p, l.position) <= l.radiusMeters;
  }

  /// [l] benim ya da klanımın mı?
  bool isFriendly(Landmark l) {
    final id = uid;
    if (id != null && l.ownerUid == id) return true;
    final clanId = me?.clanId;
    return clanId != null && l.ownerClanId == clanId;
  }

  /// Kule kurabilir miyim? Kuramıyorsam Türkçe neden, kurabiliyorsam null.
  String? cannotBuildTowerReason(Landmark l) {
    final p = me;
    if (p == null) return 'Önce profil oluştur.';
    if (l.ownerUid != p.uid) {
      return 'Yalnızca sahip olduğun yapıya kule kurabilirsin.';
    }
    if (l.tower != null) return 'Bu yapıda zaten bir kule var.';
    if (myTowerCount >= towerLimit) {
      return p.isPro
          ? 'Kule limitine ulaştın ($towerLimit).'
          : 'Kule limitine ulaştın ($towerLimit). Pro ile '
                '${GameRules.proTowerLimit} kule kurabilirsin.';
    }
    final cost = GameRules.towerCost(l.tier);
    if (p.coins < cost) return 'Yetersiz altın: $cost altın gerekli.';
    return null;
  }

  /// Fotoğraf gösterilebilir mi (gizlenmemiş + engellenmemiş)?
  /// [url] zaten gizlenmiş fotoğraflar için null olmalıdır
  /// (bkz. [Player.visiblePhotoUrl]).
  String? photoFor(String? uid, String? url) {
    if (url == null || url.isEmpty) return null;
    if (uid != null && blocked.contains(uid)) return null;
    return url;
  }

  // ---------------- Eylemler ----------------

  /// Oturum açıldıktan sonra bir kez çağrılır. Oyuncu belgesinin ilk
  /// değeri gelene kadar (en fazla 2 sn) bekler.
  Future<void> init(String uid) async {
    _uid = uid;
    await _playerSub?.cancel();
    final first = Completer<void>();
    _playerSub = repo
        .watchPlayer(uid)
        .listen(
          (p) {
            _onPlayer(p);
            if (!first.isCompleted) first.complete();
          },
          onError: (Object e) {
            debugPrint('Oyuncu izlenemedi: $e');
            if (!first.isCompleted) first.complete();
          },
        );
    try {
      blocked = await repo.blockedUsers(uid);
    } catch (e) {
      debugPrint('Engellenenler alınamadı: $e');
    }
    await first.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    notifyListeners();
  }

  void _onPlayer(Player? p) {
    me = p;
    final clanId = p?.clanId;
    if (clanId != _clanIdLoaded) unawaited(_loadClan(clanId));
    notifyListeners();
  }

  Future<void> _loadClan(String? clanId) async {
    _clanIdLoaded = clanId;
    if (clanId == null) {
      clan = null;
      clanMembers = const [];
      notifyListeners();
      return;
    }
    try {
      final c = await repo.loadClan(clanId);
      final members = await repo.clanMembers(clanId);
      if (_clanIdLoaded != clanId) return;
      clan = c;
      clanMembers = members;
    } catch (e) {
      debugPrint('Klan yüklenemedi: $e');
    }
    notifyListeners();
  }

  /// Klan bilgisini ve üye listesini yeniden yükler.
  Future<void> refreshClan() => _loadClan(me?.clanId);

  /// Harita hareket edince (GameController ile aynı bölge anahtarları).
  void setVisibleRegions(Set<String> regions) {
    _visibleRegions = {...regions};
    _updateWatch();
  }

  void _updateWatch() {
    final wanted = {..._visibleRegions};
    final pos = position;
    if (pos != null) {
      // Oyuncunun çevresi her zaman izlenir (3×3 bölge).
      final c = CellGrid.cellAt(pos);
      const d = CellGrid.cellsPerRegion;
      for (final dr in [-d, 0, d]) {
        for (final dc in [-d, 0, d]) {
          wanted.add(CellId(c.row + dr, c.col + dc).region);
        }
      }
    }
    final watched = _watchedRegions;
    if (watched != null && setEquals(wanted, watched)) return;
    _watchedRegions = wanted;
    _landmarksSub?.cancel();
    _landmarksSub = null;
    if (wanted.isEmpty) {
      landmarks = const [];
      notifyListeners();
      return;
    }
    _landmarksSub = repo
        .watchLandmarks(wanted.toList())
        .listen(
          (list) {
            landmarks = list;
            notifyListeners();
          },
          onError: (Object e) {
            debugPrint('Simge yapılar alınamadı: $e');
            _say('Simge yapılar yüklenemedi.');
          },
        );
  }

  /// Konum değişince: yakındaki simge yapıları içe aktarmayı tetikler.
  void updatePosition(LatLng p) {
    position = p;
    _updateWatch();
    unawaited(ensureLandmarksNear(p));
    notifyListeners();
  }

  static String _tileKey(LatLng p) =>
      '${(p.latitude / 0.05).floor()}:${(p.longitude / 0.05).floor()}';

  /// [p] çevresindeki yapıların içe aktarılmasını ister. [force] false ise
  /// yalnızca karo değiştiyse veya son içe aktarmadan beri 2 km'den fazla
  /// gidildiyse çağrılır (hata sonrası 1 dk beklenir).
  /// [updatePosition] bunu kendisi çağırır; test/yenile butonu için public.
  Future<void> ensureLandmarksNear(LatLng p, {bool force = false}) async {
    final tile = _tileKey(p);
    if (!force) {
      final pending = _importing;
      if (pending != null) return pending;
      final last = _lastImportPos;
      if (last != null &&
          tile == _lastImportTile &&
          CellGrid.haversineMeters(last, p) <= importMoveMeters) {
        return;
      }
      final failed = _importFailedAt;
      if (failed != null &&
          clock().difference(failed) < const Duration(minutes: 1)) {
        return;
      }
    }
    _lastImportPos = p;
    _lastImportTile = tile;
    final f = () async {
      try {
        await repo.ensureLandmarksNear(p);
        _importFailedAt = null;
      } catch (e) {
        debugPrint('Simge yapılar içe aktarılamadı: $e');
        _lastImportPos = null;
        _lastImportTile = null;
        _importFailedAt = clock();
      }
    }();
    _importing = f;
    try {
      await f;
    } finally {
      if (identical(_importing, f)) _importing = null;
    }
  }

  // ---------------- Kuşatma ----------------

  /// Simülasyon / test: konumu [p]'ye sabitler ([positionOverride]) ve
  /// [updatePosition] çağırır. null verilirse gerçek GPS'e dönülür (devam
  /// eden kuşatmayı etkilemez; yeni kuşatmada geçerli olur).
  void simulatePositionAt(LatLng? p) {
    if (p == null) {
      positionOverride = null;
      notifyListeners();
      return;
    }
    positionOverride = () => p;
    updatePosition(p);
  }

  /// Kuşatmayı başlatır: konum akışı + 30 sn'de bir `siegePing`.
  Future<void> startSiege(String landmarkId) async {
    if (siegeLandmarkId == landmarkId) return;
    if (siegeLandmarkId != null) await stopSiege();
    if (me == null) {
      _say('Önce profil oluştur.');
      return;
    }
    if (positionOverride == null) {
      final access = await location.ensurePermission();
      if (access != LocationAccess.granted) {
        _say('Kuşatma için konum izni gerekli.');
        return;
      }
      _lastSample = null;
      _gpsSub = location.runStream().listen((s) {
        _lastSample = s;
        position = s.position;
        _updateWatch();
        notifyListeners();
      }, onError: (Object e) => debugPrint('GPS hatası: $e'));
    }
    siegeLandmarkId = landmarkId;
    siegeStatus = null;
    _tooFarStreak = 0;
    _lastState = null;
    notifyListeners();
    _pingTimer = Timer.periodic(GameRules.pingInterval, (_) => pingNow());
    await pingNow();
  }

  /// Hemen bir kuşatma pingi gönderir (zamanlayıcı da bunu çağırır).
  /// Kuşatma yoksa veya önceki ping sürüyorsa bir şey yapmaz.
  Future<SiegeStatus?> pingNow() async {
    final id = siegeLandmarkId;
    if (id == null || _pinging) return siegeStatus;
    _pinging = true;
    try {
      LatLng? pos;
      double accuracy;
      final override = positionOverride;
      final sample = _lastSample;
      if (override != null) {
        pos = override();
        accuracy = 5;
        position = pos;
      } else if (sample != null) {
        pos = sample.position;
        accuracy = sample.accuracyMeters;
      } else {
        pos = position ?? await location.currentPosition();
        accuracy = 20;
      }
      if (pos == null) {
        _say('Konum alınamadı.');
        return null;
      }
      final s = await repo.siegePing(id, pos, accuracyMeters: accuracy);
      if (siegeLandmarkId != id) return s; // bu arada durduruldu
      siegeStatus = s;
      await _handleStatus(id, s);
      notifyListeners();
      return s;
    } catch (e) {
      _say(_errorText(e));
      return null;
    } finally {
      _pinging = false;
    }
  }

  Future<void> _handleStatus(String id, SiegeStatus s) async {
    final name = landmarkById(id)?.name ?? 'Yapı';
    final changed = s.state != _lastState;
    _lastState = s.state;
    if (s.state == SiegeState.tooFar) {
      _tooFarStreak++;
    } else {
      _tooFarStreak = 0;
    }
    switch (s.state) {
      case SiegeState.captured:
        // Önce "ele geçirildi" durumunu yayınla: arayüz kutlamayı bundan
        // gösterir (ayrıca mesaj göndermiyoruz, çift bildirim olmasın).
        notifyListeners();
        await stopSiege();
      case SiegeState.tooFar:
        if (_tooFarStreak >= maxOutOfRangePings) {
          _say('Menzilden çıktın, kuşatma durduruldu.');
          await stopSiege();
        } else if (changed) {
          _say('Çok uzaktasın: $name yarıçapının içine gir.');
        }
      case SiegeState.tooFast:
        if (changed) {
          _say(
            '🚗 Araç hızı algılandı: 10 dakika boyunca kuşatma sayılmaz. '
            'Araçtan inip yürüyerek gel.',
          );
        }
      case SiegeState.vehicleCooldown:
        if (changed) {
          _say('🚗 Araç soğuması sürüyor; biraz sonra tekrar dene.');
        }
      case SiegeState.protected:
        _say('$name yeni ele geçirildi, koruma süresi bitmeden kuşatılamaz.');
        await stopSiege();
      case SiegeState.contested:
        if (changed) _say('⚔️ Savunmacı var! Sayaç durdu.');
      case SiegeState.waitingForMembers:
        if (changed) {
          _say(
            'Bu kule için aynı klandan ${s.requiredAttackers} kişi gerekli '
            '(şu an ${s.activeAttackers}).',
          );
        }
      case SiegeState.ownLandmark:
        if (changed) _say('🛡️ $name senin tarafında: savunmadasın.');
      case SiegeState.capturing:
        if (changed) _say('⚔️ $name kuşatılıyor...');
    }
  }

  Future<void> stopSiege() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    await _gpsSub?.cancel();
    _gpsSub = null;
    _lastSample = null;
    siegeLandmarkId = null;
    siegeStatus = null;
    _tooFarStreak = 0;
    _lastState = null;
    notifyListeners();
  }

  // ---------------- Ekonomi ----------------

  Future<void> buildTower(String landmarkId) async {
    final l = landmarkById(landmarkId);
    final reason = l == null
        ? 'Simge yapı bulunamadı.'
        : cannotBuildTowerReason(l);
    if (reason != null || l == null) {
      _say(reason!);
      return;
    }
    final cost = GameRules.towerCost(l.tier);
    final before = me!;
    // İyimser güncelleme
    me = before.copyWith(coins: before.coins - cost);
    _replaceLandmark(
      l.copyWith(
        tower: Tower(builderUid: before.uid, builtAt: clock(), cost: cost),
      ),
    );
    notifyListeners();
    try {
      final coins = await repo.buildTower(landmarkId);
      me = me?.copyWith(coins: coins);
      _say('🗼 ${l.name} üzerine kule kuruldu!');
    } catch (e) {
      me = me?.copyWith(coins: (me?.coins ?? before.coins) + cost);
      final current = landmarkById(landmarkId);
      if (current != null && current.tower?.builderUid == before.uid) {
        _replaceLandmark(current.copyWith(tower: l.tower));
      }
      _say(_errorText(e));
    }
    notifyListeners();
  }

  void _replaceLandmark(Landmark l) {
    landmarks = [for (final x in landmarks) x.id == l.id ? l : x];
  }

  /// Toplanan altını döner.
  Future<int> collectIncome() async {
    try {
      final r = await repo.collectIncome();
      me = me?.copyWith(coins: r.coins);
      final now = clock();
      final id = uid;
      landmarks = [
        for (final l in landmarks)
          l.ownerUid == id ? l.copyWith(incomeSince: now) : l,
      ];
      _say(
        r.collected > 0
            ? '💰 +${r.collected} altın toplandı!'
            : 'Toplanacak gelir yok.',
      );
      notifyListeners();
      return r.collected;
    } catch (e) {
      _say(_errorText(e));
      return 0;
    }
  }

  /// Koşu bitince çağrılır; kazanılan altını döner.
  Future<int> claimRunReward(String runId) async {
    try {
      final r = await repo.claimRunReward(runId);
      me = me?.copyWith(coins: r.coins);
      _say(
        r.reward > 0
            ? '🏃 Koşu ödülü: +${r.reward} altın'
            : 'Bu koşu için altın ödülü yok (günlük sınır '
                  '${GameRules.maxRunRewardPerDay}).',
      );
      notifyListeners();
      return r.reward;
    } catch (e) {
      _say(_errorText(e));
      return 0;
    }
  }

  // ---------------- Klan ----------------

  Future<void> createClan({
    required String name,
    required String tag,
    required FlagSpec flag,
  }) async {
    if (me != null && !me!.isPro) {
      _say('Klan kurmak için Pro gerekli.');
      return;
    }
    try {
      final id = await repo.createClan(name: name, tag: tag, flag: flag);
      me = me?.copyWith(clanId: id, clanTag: tag.trim().toUpperCase());
      await _loadClan(id);
      _say('🛡️ Klan kuruldu: ${clan?.name ?? name}');
    } catch (e) {
      _say(_errorText(e));
    }
    notifyListeners();
  }

  Future<void> joinClan(String inviteCode) async {
    try {
      final id = await repo.joinClan(inviteCode);
      await _loadClan(id);
      me = me?.copyWith(clanId: id, clanTag: clan?.tag ?? me?.clanTag);
      _say('🤝 Klana katıldın: ${clan?.name ?? ''}');
    } catch (e) {
      _say(_errorText(e));
    }
    notifyListeners();
  }

  Future<void> leaveClan() async {
    try {
      await repo.leaveClan();
      me = me?.copyWith(clanId: null, clanTag: null);
      await _loadClan(null);
      _say('Klandan ayrıldın.');
    } catch (e) {
      _say(_errorText(e));
    }
    notifyListeners();
  }

  // ---------------- Profil ----------------

  Future<void> saveFlag(FlagSpec flag) async {
    final before = me;
    final id = uid;
    if (before == null || id == null) {
      _say('Önce profil oluştur.');
      return;
    }
    if (flag.requiresPro && !before.isPro) {
      _say('Bu desen/amblem Pro gerektirir.');
      return;
    }
    me = before.copyWith(flag: flag);
    notifyListeners();
    try {
      await repo.saveFlag(id, flag);
      _say('🚩 Bayrak kaydedildi.');
    } catch (e) {
      me = me?.copyWith(flag: before.flag ?? before.effectiveFlag);
      _say(_errorText(e));
    }
    notifyListeners();
  }

  /// Ham resim baytlarını alır, 512×512 JPEG'e küçültüp yükler.
  /// (Kırpma/küçültme [compute] ile arka planda: [prepareAvatarJpeg].)
  Future<void> uploadPhoto(Uint8List imageBytes) async {
    final id = uid;
    if (id == null) {
      _say('Önce profil oluştur.');
      return;
    }
    uploadingPhoto = true;
    notifyListeners();
    try {
      final jpeg = await compute(prepareAvatarJpeg, imageBytes);
      if (jpeg == null) {
        _say('Fotoğraf okunamadı ya da 512 KB sınırını aşıyor.');
        return;
      }
      final url = await repo.uploadPhoto(id, jpeg);
      me = me?.copyWith(photoUrl: url);
      _say('📸 Profil fotoğrafı güncellendi.');
    } catch (e) {
      _say(_errorText(e));
    } finally {
      uploadingPhoto = false;
      notifyListeners();
    }
  }

  Future<void> reportUser(String uid, String reason) async {
    try {
      await repo.reportUser(uid, reason);
      _say('Şikayetin alındı. Teşekkürler.');
    } catch (e) {
      _say(_errorText(e));
    }
  }

  Future<void> setBlocked(String uid, {required bool blocked}) async {
    final me = this.uid;
    if (me == null) return;
    final before = this.blocked;
    this.blocked = blocked ? {...before, uid} : ({...before}..remove(uid));
    notifyListeners();
    try {
      await repo.setBlocked(me, uid, blocked: blocked);
      _say(blocked ? 'Oyuncu engellendi.' : 'Engel kaldırıldı.');
    } catch (e) {
      this.blocked = before;
      _say(_errorText(e));
      notifyListeners();
    }
  }

  // ---------------- Yardımcılar ----------------

  /// Dışarıdan gelen kısa bildirimi (ör. FCM ön plan mesajı) UI'a iletir.
  void announce(String text) => _say(text);

  void _say(String m) {
    if (!_messages.isClosed) _messages.add(m);
  }

  static String _errorText(Object e) =>
      e is GameException ? e.message : 'İşlem başarısız: $e';

  @override
  void dispose() {
    _pingTimer?.cancel();
    _gpsSub?.cancel();
    _playerSub?.cancel();
    _landmarksSub?.cancel();
    _messages.close();
    super.dispose();
  }
}
