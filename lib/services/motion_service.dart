import 'dart:async';

import 'package:activity_recognition_flutter/activity_recognition_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/run/run_tracker.dart';

/// Araç tespiti için telefonun hareket algılaması ve adım sayacı (DESIGN §13).
///
/// İzin verilmezse veya cihaz desteklemiyorsa sessizce boş akış döner;
/// o durumda yalnızca ortalama hız kontrolü çalışır.
class MotionService {
  bool _granted = false;

  Future<bool> ensurePermission() async {
    try {
      final status = await Permission.activityRecognition.request();
      _granted = status.isGranted;
    } catch (e) {
      debugPrint('Hareket izni alınamadı: $e');
      _granted = false;
    }
    return _granted;
  }

  Stream<MotionHint> motions() {
    if (!_granted) return const Stream.empty();
    try {
      return ActivityRecognition()
          // Koşu zaten konum ön plan servisiyle çalışıyor; ikinci servis gereksiz.
          .activityStream(runForegroundService: false)
          .map((e) => MotionHint(_kind(e.type), e.confidence, e.timeStamp))
          .handleError((Object e) => debugPrint('Hareket algılama: $e'));
    } catch (e) {
      debugPrint('Hareket algılama başlatılamadı: $e');
      return const Stream.empty();
    }
  }

  /// (önyüklemeden beri toplam adım, zaman)
  Stream<(int, DateTime)> steps() {
    if (!_granted) return const Stream.empty();
    try {
      return Pedometer.stepCountStream
          .map((s) => (s.steps, s.timeStamp))
          .handleError((Object e) => debugPrint('Adım sayacı: $e'));
    } catch (e) {
      debugPrint('Adım sayacı başlatılamadı: $e');
      return const Stream.empty();
    }
  }

  static MotionKind _kind(ActivityType t) => switch (t) {
    ActivityType.IN_VEHICLE => MotionKind.inVehicle,
    ActivityType.ON_BICYCLE => MotionKind.onBicycle,
    ActivityType.ON_FOOT ||
    ActivityType.WALKING ||
    ActivityType.RUNNING => MotionKind.onFoot,
    ActivityType.STILL => MotionKind.still,
    _ => MotionKind.unknown,
  };
}
