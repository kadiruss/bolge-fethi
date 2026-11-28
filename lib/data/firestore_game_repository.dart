import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../core/geo/cell_grid.dart';
import '../core/models/models.dart';
import 'game_repository.dart';

/// Firebase tabanlı çok oyunculu uygulama.
///
/// Şema:
/// - `users/{uid}`: profil. İstemci yalnızca name/color yazabilir;
///   puanlar ve isPro Cloud Functions tarafından güncellenir.
/// - `cells/{row:col}`: hücre sahibi + `region` (görünür alan sorgusu için).
/// - `users/{uid}/runs/{runId}`: koşu geçmişi.
class FirestoreGameRepository implements GameRepository {
  FirestoreGameRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    FirebaseFunctions? functions,
  }) : _db = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance,
       _functions = functions ?? FirebaseFunctions.instance;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  final FirebaseFunctions _functions;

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

  @override
  Future<void> claimCells(Player player, List<CellId> cells) async {
    final now = DateTime.now();
    // Firestore toplu yazma sınırı 500.
    for (var i = 0; i < cells.length; i += 400) {
      final batch = _db.batch();
      for (final c in cells.skip(i).take(400)) {
        batch.set(
          _cells.doc(c.id),
          CellOwnership(
            cellId: c.id,
            ownerId: player.uid,
            ownerName: player.name,
            color: player.color,
            capturedAt: now,
          ).toMap(c.region),
        );
      }
      await batch.commit();
    }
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
        .where('weekKey', isEqualTo: weekKey)
        .orderBy('weeklyCells', descending: true)
        .limit(limit)
        .get();
    return [for (final d in snap.docs) Player.fromMap(d.id, d.data())];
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
}
