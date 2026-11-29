import 'dart:async';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:latlong2/latlong.dart';

import '../core/geo/cell_grid.dart';
import '../core/models/models.dart';
import '../core/run/run_tracker.dart';
import 'game_repository.dart';

/// Firebase tabanlı çok oyunculu uygulama.
///
/// Şema:
/// - `users/{uid}`: profil. İstemci yalnızca name/color yazabilir;
///   puanlar ve isPro Cloud Functions tarafından güncellenir.
/// - `cells/{row:col}`: hücre sahibi + `region` (görünür alan sorgusu için).
/// - `users/{uid}/runs/{runId}`: koşu geçmişi.
class FirestoreGameRepository extends GameRepository {
  FirestoreGameRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    FirebaseFunctions? functions,
    FirebaseStorage? storage,
  }) : _db = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance,
       _functions = functions ?? FirebaseFunctions.instance,
       _storageOverride = storage;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  final FirebaseFunctions _functions;
  final FirebaseStorage? _storageOverride;

  FirebaseStorage get _storage => _storageOverride ?? FirebaseStorage.instance;

  /// Firestore `whereIn` sınırı.
  static const _whereInLimit = 30;

  @override
  bool get isOnline => true;

  CollectionReference<Map<String, dynamic>> get _users =>
      _db.collection('users');
  CollectionReference<Map<String, dynamic>> get _cells =>
      _db.collection('cells');

  @override
  Future<String> signIn() async {
    final user = _auth.currentUser ?? (await _auth.signInAnonymously()).user!;
    return user.uid;
  }

  @override
  Future<Player?> loadPlayer(String uid) async {
    final doc = await _users.doc(uid).get();
    final data = doc.data();
    return data == null ? null : Player.fromMap(uid, data);
  }

  @override
  Future<void> savePlayer(Player player) => _users.doc(player.uid).set({
    'name': player.name,
    'color': player.color,
  }, SetOptions(merge: true));

  @override
  Stream<Map<String, CellOwnership>> watchRegions(List<String> regions) {
    if (regions.isEmpty) return Stream.value(const {});
    final chunks = <List<String>>[
      for (var i = 0; i < regions.length; i += _whereInLimit)
        regions.sublist(i, (i + _whereInLimit).clamp(0, regions.length)),
    ];
    final perChunk = List<Map<String, CellOwnership>>.filled(chunks.length, {});
    final subs = <StreamSubscription<dynamic>>[];
    late StreamController<Map<String, CellOwnership>> controller;
    controller = StreamController<Map<String, CellOwnership>>(
      onListen: () {
        for (var i = 0; i < chunks.length; i++) {
          subs.add(
            _cells.where('region', whereIn: chunks[i]).snapshots().listen((
              snap,
            ) {
              perChunk[i] = {
                for (final d in snap.docs)
                  d.id: CellOwnership.fromMap(d.id, d.data()),
              };
              controller.add({for (final m in perChunk) ...m});
            }, onError: controller.addError),
          );
        }
      },
      onCancel: () async {
        for (final s in subs) {
          await s.cancel();
        }
      },
    );
    return controller.stream;
  }

  /// Çevrimiçi modda istemci hücre YAZAMAZ (firestore.rules): hücreleri
  /// sunucu [submitRunPath] ile yazar.
  @override
  Future<void> claimCells(Player player, List<CellId> cells) async =>
      throw const GameException(
        'Hücreler sunucuda hesaplanır; submitRunPath kullanın.',
      );

  @override
  Future<RunPathResult> submitRunPath(
    Player player,
    String runId,
    List<PathPoint> points,
  ) async {
    final d = await _call('submitRunPath', {
      'runId': runId,
      'samples': [for (final p in points) p.toMap()],
    });
    final cool = d['vehicleCooldownUntil'];
    return RunPathResult(
      newCells: (d['newCells'] as num?)?.toInt() ?? 0,
      capturedCells: (d['capturedCells'] as num?)?.toInt() ?? 0,
      points: (d['points'] as num?)?.toInt() ?? 0,
      vehicleCooldownUntil: cool is num
          ? DateTime.fromMillisecondsSinceEpoch(cool.toInt())
          : null,
    );
  }

  @override
  Future<void> saveRun(String uid, RunSummary run) =>
      _users.doc(uid).collection('runs').doc(run.id).set(run.toMap());

  @override
  Future<List<RunSummary>> loadRuns(String uid, {int limit = 50}) async {
    final snap = await _users
        .doc(uid)
        .collection('runs')
        .orderBy('startedAt', descending: true)
        .limit(limit)
        .get();
    return [for (final d in snap.docs) RunSummary.fromMap(d.id, d.data())];
  }

  @override
  Future<List<Player>> weeklyLeaderboard(
    String weekKey, {
    int limit = 100,
  }) async {
    final snap = await _users
        .where('scoreWeek', isEqualTo: weekKey)
        .orderBy('weeklyScore', descending: true)
        .limit(limit)
        .get();
    return [for (final d in snap.docs) Player.fromMap(d.id, d.data())];
  }

  @override
  Future<List<Player>> allTimeLeaderboard({int limit = 100}) async {
    final snap = await _users
        .orderBy('score', descending: true)
        .limit(limit)
        .get();
    return [for (final d in snap.docs) Player.fromMap(d.id, d.data())];
  }

  @override
  Future<List<Clan>> clanLeaderboard(String weekKey, {int limit = 100}) async {
    final snap = await _db
        .collection('clans')
        .where('scoreWeek', isEqualTo: weekKey)
        .orderBy('weeklyScore', descending: true)
        .limit(limit)
        .get();
    return [for (final d in snap.docs) Clan.fromMap(d.id, d.data())];
  }

  @override
  Future<int?> rankOf(Player p, {String? weekKey}) async {
    final points = weekKey == null ? p.score : p.weeklyPointsFor(weekKey);
    if (points <= 0) return null;
    // Sıra = benden yüksek puanlı oyuncu sayısı + 1 (sunucu tarafı sayım).
    final query = weekKey == null
        ? _users.where('score', isGreaterThan: points)
        : _users
              .where('scoreWeek', isEqualTo: weekKey)
              .where('weeklyScore', isGreaterThan: points);
    final agg = await query.count().get();
    return (agg.count ?? 0) + 1;
  }

  @override
  Future<bool> verifyProPurchase({
    required String productId,
    required String purchaseToken,
  }) async {
    final result = await _functions
        .httpsCallable('verifyPlaySubscription')
        .call<Map<String, dynamic>>({
          'productId': productId,
          'purchaseToken': purchaseToken,
        });
    return result.data['isPro'] == true;
  }

  // =====================================================================
  // v2 (DESIGN.md §9-10)
  // =====================================================================

  CollectionReference<Map<String, dynamic>> get _landmarks =>
      _db.collection('landmarks');
  CollectionReference<Map<String, dynamic>> get _clans =>
      _db.collection('clans');

  /// Callable çağırır; `FirebaseFunctionsException`'ı Türkçe [GameException]'a
  /// çevirir.
  Future<Map<String, dynamic>> _call(
    String name, [
    Map<String, dynamic> data = const {},
  ]) async {
    try {
      final result = await _functions.httpsCallable(name).call<Object?>(data);
      final d = result.data;
      return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
    } on FirebaseFunctionsException catch (e) {
      throw GameException(
        functionsErrorMessage(e.code, e.message),
        code: e.code,
      );
    }
  }

  /// Sunucu hata kodu + mesajını kullanıcıya gösterilecek Türkçe metne çevirir.
  /// Sunucunun kendi (Türkçe) mesajı iş kuralı hatalarında aynen kullanılır.
  static String functionsErrorMessage(String code, String? message) {
    const businessCodes = {
      'failed-precondition',
      'invalid-argument',
      'resource-exhausted',
      'already-exists',
      'not-found',
      'permission-denied',
      'out-of-range',
      'aborted',
    };
    final m = message?.trim() ?? '';
    final looksGeneric =
        m.isEmpty || m.toUpperCase() == m.replaceAll('-', '_').toUpperCase();
    if (businessCodes.contains(code) && m.isNotEmpty && !looksGeneric) return m;
    return switch (code) {
      'unauthenticated' => 'Oturum açman gerekiyor.',
      'permission-denied' => 'Bu işlem için yetkin yok.',
      'not-found' => 'Kayıt bulunamadı.',
      'already-exists' => 'Bu kayıt zaten var.',
      'invalid-argument' => 'Geçersiz bilgi gönderildi.',
      'failed-precondition' => 'Bu işlem şu an yapılamıyor.',
      'resource-exhausted' => 'Çok sık deneme yaptın, biraz bekle.',
      'unavailable' => 'Sunucuya ulaşılamadı. İnternet bağlantını kontrol et.',
      'deadline-exceeded' => 'Sunucu zamanında yanıt vermedi, tekrar dene.',
      'cancelled' => 'İşlem iptal edildi.',
      _ => 'Sunucu hatası, lütfen tekrar dene.',
    };
  }

  static int _int(Object? v) => (v as num?)?.toInt() ?? 0;

  @override
  Stream<Player?> watchPlayer(String uid) => _users
      .doc(uid)
      .snapshots()
      .map((d) => d.data() == null ? null : Player.fromMap(uid, d.data()!));

  @override
  Stream<List<Landmark>> watchLandmarks(List<String> regions) {
    if (regions.isEmpty) return Stream.value(const []);
    final chunks = <List<String>>[
      for (var i = 0; i < regions.length; i += _whereInLimit)
        regions.sublist(i, (i + _whereInLimit).clamp(0, regions.length)),
    ];
    final perChunk = List<Map<String, Landmark>>.filled(chunks.length, {});
    final subs = <StreamSubscription<dynamic>>[];
    late StreamController<List<Landmark>> controller;
    controller = StreamController<List<Landmark>>(
      onListen: () {
        for (var i = 0; i < chunks.length; i++) {
          subs.add(
            _landmarks.where('region', whereIn: chunks[i]).snapshots().listen((
              snap,
            ) {
              perChunk[i] = {
                for (final d in snap.docs)
                  d.id: Landmark.fromMap(d.id, d.data()),
              };
              controller.add([for (final m in perChunk) ...m.values]);
            }, onError: controller.addError),
          );
        }
      },
      onCancel: () async {
        for (final s in subs) {
          await s.cancel();
        }
      },
    );
    return controller.stream;
  }

  @override
  Future<void> ensureLandmarksNear(LatLng p) async {
    await _call('landmarksInArea', {'lat': p.latitude, 'lng': p.longitude});
  }

  @override
  Future<SiegeStatus> siegePing(
    String landmarkId,
    LatLng position, {
    required double accuracyMeters,
  }) async => SiegeStatus.fromMap(
    await _call('siegePing', {
      'landmarkId': landmarkId,
      'lat': position.latitude,
      'lng': position.longitude,
      'accuracy': accuracyMeters,
    }),
  );

  @override
  Future<int> buildTower(String landmarkId) async =>
      _int((await _call('buildTower', {'landmarkId': landmarkId}))['coins']);

  @override
  Future<({int collected, int coins})> collectIncome() async {
    final d = await _call('collectIncome');
    return (collected: _int(d['collected']), coins: _int(d['coins']));
  }

  @override
  Future<({int reward, int coins})> claimRunReward(String runId) async {
    final d = await _call('claimRunReward', {'runId': runId});
    return (reward: _int(d['reward']), coins: _int(d['coins']));
  }

  @override
  Future<String> createClan({
    required String name,
    required String tag,
    required FlagSpec flag,
  }) async {
    final d = await _call('createClan', {
      'name': name,
      'tag': tag,
      'flag': flag.toMap(),
    });
    return d['clanId'] as String;
  }

  @override
  Future<String> joinClan(String inviteCode) async {
    final d = await _call('joinClan', {'inviteCode': inviteCode});
    return d['clanId'] as String;
  }

  @override
  Future<void> leaveClan() async {
    await _call('leaveClan');
  }

  @override
  Future<Clan?> loadClan(String clanId) async {
    final d = await _clans.doc(clanId).get();
    final data = d.data();
    return data == null ? null : Clan.fromMap(d.id, data);
  }

  @override
  Future<List<Player>> clanMembers(String clanId) async {
    final ids = [
      for (final d
          in (await _clans.doc(clanId).collection('members').get()).docs)
        d.id,
    ];
    final players = <Player>[];
    for (var i = 0; i < ids.length; i += _whereInLimit) {
      final chunk = ids.sublist(i, (i + _whereInLimit).clamp(0, ids.length));
      final snap = await _users
          .where(FieldPath.documentId, whereIn: chunk)
          .get();
      players.addAll([
        for (final d in snap.docs) Player.fromMap(d.id, d.data()),
      ]);
    }
    return players;
  }

  @override
  Future<void> saveFlag(String uid, FlagSpec flag) =>
      _users.doc(uid).set({'flag': flag.toMap()}, SetOptions(merge: true));

  @override
  Future<String> uploadPhoto(String uid, Uint8List jpeg) async {
    final ref = _storage.ref('avatars/$uid.jpg');
    try {
      await ref.putData(jpeg, SettableMetadata(contentType: 'image/jpeg'));
      return await ref.getDownloadURL();
    } on FirebaseException catch (e) {
      throw GameException(switch (e.code) {
        'unauthorized' || 'unauthenticated' =>
          'Fotoğraf yükleme izni yok (en fazla 512 KB JPEG).',
        'retry-limit-exceeded' ||
        'unknown' => 'Fotoğraf yüklenemedi. İnternet bağlantını kontrol et.',
        'quota-exceeded' => 'Depolama kotası doldu, daha sonra dene.',
        _ => 'Fotoğraf yüklenemedi.',
      }, code: e.code);
    }
  }

  @override
  Future<void> reportUser(String targetUid, String reason) async {
    await _call('reportUser', {'targetUid': targetUid, 'reason': reason});
  }

  @override
  Future<void> setBlocked(
    String uid,
    String otherUid, {
    required bool blocked,
  }) {
    final doc = _users.doc(uid).collection('blocked').doc(otherUid);
    return blocked
        ? doc.set({'at': DateTime.now().millisecondsSinceEpoch})
        : doc.delete();
  }

  @override
  Future<Set<String>> blockedUsers(String uid) async {
    final snap = await _users.doc(uid).collection('blocked').get();
    return {for (final d in snap.docs) d.id};
  }

  @override
  Future<void> saveFcmToken(String uid, String token) =>
      _db.collection('userTokens').doc(uid).set({'token': token});
}
