import 'dart:async';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../core/run/run_tracker.dart';

/// Konum izni durumu.
enum LocationAccess { granted, denied, deniedForever, serviceDisabled }

/// GPS erişimi. Koşu sırasında ekran kapalıyken de çalışabilmesi için
/// Android'de ön plan servisi (bildirim) kullanır.
class LocationService {
  Future<LocationAccess> ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return LocationAccess.serviceDisabled;
    }
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) {
      p = await Geolocator.requestPermission();
    }
    return switch (p) {
      LocationPermission.deniedForever => LocationAccess.deniedForever,
      LocationPermission.denied ||
      LocationPermission.unableToDetermine => LocationAccess.denied,
      _ => LocationAccess.granted,
    };
  }

  Future<LatLng?> currentPosition() async {
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      ).timeout(const Duration(seconds: 15));
      return LatLng(p.latitude, p.longitude);
    } catch (_) {
      final last = await Geolocator.getLastKnownPosition();
      return last == null ? null : LatLng(last.latitude, last.longitude);
    }
  }

  /// Koşu boyunca sürekli konum akışı.
  Stream<GpsSample> runStream() =>
      Geolocator.getPositionStream(
        locationSettings: AndroidSettings(
          accuracy: LocationAccuracy.best,
          distanceFilter: 3,
          intervalDuration: const Duration(seconds: 2),
          foregroundNotificationConfig: const ForegroundNotificationConfig(
            notificationTitle: 'Bölge Fethi',
            notificationText: 'Koşun kaydediliyor, bölgeler fethediliyor...',
            notificationChannelName: 'Koşu takibi',
            enableWakeLock: true,
          ),
        ),
      ).map(
        (p) => GpsSample(
          LatLng(p.latitude, p.longitude),
          p.timestamp,
          accuracyMeters: p.accuracy,
          isMocked: p.isMocked,
        ),
      );

  Future<void> openSettings() => Geolocator.openAppSettings();
}

/// Geliştirme ve emülatör testi için sahte yürüyüş üretir (~11 km/s).
/// Gerçek GPS olmadan oyunu denemeyi sağlar.
class SimulatedWalk {
  SimulatedWalk(this.start, {math.Random? random})
    : _random = random ?? math.Random();

  final LatLng start;
  final math.Random _random;

  Stream<GpsSample> stream({Duration interval = const Duration(seconds: 2)}) {
    var lat = start.latitude;
    var lng = start.longitude;
    var heading = _random.nextDouble() * 2 * math.pi;
    final t0 = DateTime.now();
    return Stream.periodic(interval, (tick) {
      // Yön yavaşça değişir: kıvrılan, sokak turu gibi bir rota.
      heading += (_random.nextDouble() - 0.5) * 0.6;
      const metersPerTick = 6.0;
      lat += metersPerTick * math.cos(heading) / 111320;
      lng +=
          metersPerTick *
          math.sin(heading) /
          (111320 * math.cos(lat * math.pi / 180));
      // Zaman, adım sayısından türetilir: hız hesabı saat kaymasından etkilenmez.
      return GpsSample(
        LatLng(lat, lng),
        t0.add(interval * (tick + 1)),
        accuracyMeters: 5,
      );
    });
  }
}
