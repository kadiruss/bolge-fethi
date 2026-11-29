import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../data/game_repository.dart';

/// FCM bildirimleri ("⚔️ {yapı} saldırı altında!").
///
/// Demo modunda (Firebase kurulmamış veya depo çevrimdışı) tamamen etkisizdir;
/// hiçbir metodu hata fırlatmaz.
class NotificationService {
  NotificationService({FirebaseMessaging? messaging})
    : _messagingOverride = messaging;

  final FirebaseMessaging? _messagingOverride;
  final _messages = StreamController<String>.broadcast();
  final _subs = <StreamSubscription<dynamic>>[];
  bool _started = false;

  /// Uygulama ön plandayken gelen bildirimlerin metni (SnackBar için).
  Stream<String> get messages => _messages.stream;

  /// İzin ister, jetonu [repo.saveFcmToken] ile kaydeder ve ön plan
  /// mesajlarını dinler. Bir kez çağrılması yeterli. Bildirim etkinse true.
  Future<bool> init(GameRepository repo, String uid) async {
    if (_started) return true;
    if (!repo.isOnline) return false;
    try {
      if (_messagingOverride == null && Firebase.apps.isEmpty) return false;
      final messaging = _messagingOverride ?? FirebaseMessaging.instance;
      final settings = await messaging.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        return false;
      }
      // Sunucu `admin.messaging().send({token})` kullanır: klasik FCM jetonu
      // gerekir (register()/onRegistered ise FID döner).
      // ignore: deprecated_member_use
      final token = await messaging.getToken();
      if (token != null) await repo.saveFcmToken(uid, token);
      _subs.add(
        // ignore: deprecated_member_use
        messaging.onTokenRefresh.listen(
          (t) => repo.saveFcmToken(uid, t).catchError((Object e) {
            debugPrint('FCM jetonu kaydedilemedi: $e');
          }),
        ),
      );
      _subs.add(
        FirebaseMessaging.onMessage.listen((m) {
          final n = m.notification;
          final text = [
            n?.title,
            n?.body,
          ].whereType<String>().where((s) => s.isNotEmpty).join(' — ');
          if (text.isNotEmpty && !_messages.isClosed) _messages.add(text);
        }),
      );
      _started = true;
      return true;
    } catch (e) {
      debugPrint('Bildirimler devre dışı: $e');
      return false;
    }
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _messages.close();
  }
}
