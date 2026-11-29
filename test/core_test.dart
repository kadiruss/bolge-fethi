import 'package:bolge_fethi/core/geo/cell_grid.dart';
import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/core/run/run_tracker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

void main() {
  const kadikoy = LatLng(40.9900, 29.0270);
  final t0 = DateTime(2026, 11, 28, 8);

  /// [meters] kuzeye kaydırılmış nokta.
  LatLng north(LatLng p, double meters) =>
      LatLng(p.latitude + meters / 111320, p.longitude);

  group('CellGrid', () {
    test('aynı konum her zaman aynı hücre', () {
      expect(CellGrid.cellAt(kadikoy), CellGrid.cellAt(kadikoy));
      final c = CellGrid.cellAt(kadikoy);
      expect(CellId.parse(c.id), c);
      expect(CellGrid.cellAt(c.center), c);
    });

    test('negatif koordinatlarda da doğru (batı yarımküre)', () {
      const nyc = LatLng(40.7128, -74.0060);
      final c = CellGrid.cellAt(nyc);
      expect(CellGrid.cellAt(c.center), c);
      expect(c.corners.first.longitude, lessThanOrEqualTo(nyc.longitude));
    });

    test('hücre boyutu Türkiye için ~40-50 m', () {
      final corners = CellGrid.cellAt(kadikoy).corners;
      final h = CellGrid.haversineMeters(corners[0], corners[1]);
      final w = CellGrid.haversineMeters(corners[1], corners[2]);
      expect(h, inInclusiveRange(40, 50));
      expect(w, inInclusiveRange(38, 50));
    });

    test('segment boyunca boşluksuz hücreler', () {
      final cells = CellGrid.cellsAlongSegment(kadikoy, north(kadikoy, 400));
      expect(cells.length, inInclusiveRange(9, 11));
      for (var i = 1; i < cells.length; i++) {
        expect(
          (cells[i].row - cells[i - 1].row).abs() +
              (cells[i].col - cells[i - 1].col).abs(),
          1,
        );
      }
    });

    test('görünür alan bölgeleri', () {
      final regions = CellGrid.regionsInBounds(
        south: 40.98,
        west: 29.01,
        north: 41.00,
        east: 29.04,
      );
      expect(regions, contains(CellGrid.cellAt(kadikoy).region));
      expect(regions.length, lessThan(20));
    });
  });

  group('RunTracker', () {
    test('yürüyüşte mesafe ve hücreler sayılır', () {
      final tr = RunTracker();
      expect(tr.add(GpsSample(kadikoy, t0)), SampleResult.started);
      final entered = <CellId>[];
      // 100 m'yi 60 sn'de (6 km/s)
      final r = tr.add(
        GpsSample(north(kadikoy, 100), t0.add(const Duration(seconds: 60))),
        newlyEntered: entered,
      );
      expect(r, SampleResult.accepted);
      expect(tr.distanceMeters, closeTo(100, 2));
      expect(entered, isNotEmpty);
      expect(tr.visitedCells.length, greaterThanOrEqualTo(3));
    });

    test('araç: hız sayılmaz, 10 dk soğuma, sonra kaldığı yerden devam', () {
      final tr = RunTracker()..add(GpsSample(kadikoy, t0));
      var p = kadikoy;
      final results = <SampleResult>[];
      for (var i = 1; i <= 3; i++) {
        p = north(p, 200); // 200 m / 10 sn = 72 km/s
        results.add(tr.add(GpsSample(p, t0.add(Duration(seconds: 10 * i)))));
      }
      expect(results.first, SampleResult.tooFast);
      expect(results.skip(1), everyElement(SampleResult.vehicleCooldown));
      expect(tr.vehicleSuspected, isTrue);
      expect(tr.lastVehicleReason, VehicleReason.averageSpeed);
      expect(tr.distanceMeters, 0);
      expect(tr.visitedCells.length, 1);

      // Araçtan inip yürüse de 10 dk dolmadan sayılmaz.
      final t1 = t0.add(const Duration(minutes: 5));
      expect(tr.add(GpsSample(north(p, 30), t1)), SampleResult.vehicleCooldown);
      expect(tr.cooldownRemaining(t1).inMinutes, inInclusiveRange(4, 5));

      // Soğuma bitti: son noktadan devam (araç yolu çizilmez).
      p = north(p, 30);
      final t2 = t0.add(const Duration(minutes: 11));
      expect(tr.add(GpsSample(north(p, 30), t2)), SampleResult.accepted);
      expect(tr.vehicleSuspected, isFalse);
      expect(tr.distanceMeters, closeTo(30, 2));
    });

    test(
      'şehir içi araba (~36 km/s, anlık hız hep 50 altı) ortalamadan yakalanır',
      () {
        final tr = RunTracker()..add(GpsSample(kadikoy, t0));
        var p = kadikoy;
        final steps = [60.0, 60.0, 120.0, 120.0, 120.0, 120.0]; // 600 m / 60 sn
        for (var i = 0; i < steps.length; i++) {
          p = north(p, steps[i]);
          tr.add(GpsSample(p, t0.add(Duration(seconds: 10 * (i + 1)))));
        }
        expect(tr.vehicleSuspected, isTrue);
        expect(tr.lastVehicleReason, VehicleReason.averageSpeed);
      },
    );

    test('yoğun trafik (~22 km/s) hızdan geçer ama adım kontrolü yakalar', () {
      final steps = [5.0, 5.0, 120.0, 120.0, 5.0, 120.0]; // 375 m / 60 sn
      RunTracker drive({required bool withPedometer}) {
        final tr = RunTracker()..add(GpsSample(kadikoy, t0));
        var p = kadikoy;
        if (withPedometer) tr.addSteps(500, t0);
        for (var i = 0; i < steps.length; i++) {
          final t = t0.add(Duration(seconds: 10 * (i + 1)));
          if (withPedometer) tr.addSteps(500, t);
          p = north(p, steps[i]);
          tr.add(GpsSample(p, t));
        }
        return tr;
      }

      // Yalnızca hızla ayırt edilemez (DESIGN §13 notu).
      expect(drive(withPedometer: false).vehicleSuspected, isFalse);
      final caught = drive(withPedometer: true);
      expect(caught.vehicleSuspected, isTrue);
      expect(caught.lastVehicleReason, VehicleReason.noSteps);
    });

    test('tek GPS sıçraması (pencere doluyken) yanlış alarm vermez', () {
      final tr = RunTracker()..add(GpsSample(kadikoy, t0));
      var p = kadikoy;
      // 50 sn yürüyüş (~5 km/s)
      for (var i = 1; i <= 5; i++) {
        p = north(p, 14);
        tr.add(GpsSample(p, t0.add(Duration(seconds: 10 * i))));
      }
      // 10 sn'de 40 m sıçrama (anlık 14 km/s değil ama ani) + geri dönüş
      p = north(p, 40);
      final r = tr.add(GpsSample(p, t0.add(const Duration(seconds: 60))));
      expect(r, SampleResult.accepted);
      expect(tr.vehicleSuspected, isFalse);
    });

    test('bisiklet (~25 km/s) serbest', () {
      final tr = RunTracker()..add(GpsSample(kadikoy, t0));
      var p = kadikoy;
      for (var i = 1; i <= 12; i++) {
        p = north(p, 70); // 70 m / 10 sn = 25.2 km/s
        expect(
          tr.add(GpsSample(p, t0.add(Duration(seconds: 10 * i)))),
          SampleResult.accepted,
        );
      }
      expect(tr.distanceMeters, closeTo(840, 5));
    });

    test('hareket algılama IN_VEHICLE (güven ≥ 75) soğuma başlatır', () {
      final tr = RunTracker()..add(GpsSample(kadikoy, t0));
      tr.addMotion(MotionHint(MotionKind.inVehicle, 60, t0));
      expect(tr.inCooldown(t0), isFalse); // düşük güven
      tr.addMotion(MotionHint(MotionKind.inVehicle, 90, t0));
      expect(tr.inCooldown(t0), isTrue);
      expect(tr.lastVehicleReason, VehicleReason.activityRecognition);
      expect(
        tr.add(
          GpsSample(north(kadikoy, 20), t0.add(const Duration(seconds: 20))),
        ),
        SampleResult.vehicleCooldown,
      );
    });

    test('adım yok ama hareket var → araç; bisiklette değil', () {
      RunTracker build({MotionKind? motion}) {
        final tr = RunTracker()..add(GpsSample(kadikoy, t0));
        if (motion != null) tr.addMotion(MotionHint(motion, 90, t0));
        var p = kadikoy;
        for (var i = 0; i <= 6; i++) {
          tr.addSteps(1000, t0.add(Duration(seconds: 10 * i))); // adım artmıyor
          if (i == 0) continue;
          p = north(p, 40); // 40 m / 10 sn = 14.4 km/s (hız sınırının altında)
          tr.add(GpsSample(p, t0.add(Duration(seconds: 10 * i))));
        }
        return tr;
      }

      final car = build();
      expect(car.vehicleSuspected, isTrue);
      expect(car.lastVehicleReason, VehicleReason.noSteps);

      final bike = build(motion: MotionKind.onBicycle);
      expect(bike.vehicleSuspected, isFalse);
    });

    test('adım sayacı yoksa adım kontrolü devre dışı', () {
      final tr = RunTracker()..add(GpsSample(kadikoy, t0));
      var p = kadikoy;
      for (var i = 1; i <= 8; i++) {
        p = north(p, 40);
        tr.add(GpsSample(p, t0.add(Duration(seconds: 10 * i))));
      }
      expect(tr.vehicleSuspected, isFalse);
    });

    test('sahte konum reddedilir', () {
      final tr = RunTracker()..add(GpsSample(kadikoy, t0));
      expect(
        tr.add(
          GpsSample(
            north(kadikoy, 50),
            t0.add(const Duration(seconds: 30)),
            isMocked: true,
          ),
        ),
        SampleResult.mocked,
      );
      expect(tr.distanceMeters, 0);
    });

    test('kötü doğruluk ve titreme yok sayılır', () {
      final tr = RunTracker()..add(GpsSample(kadikoy, t0));
      expect(
        tr.add(
          GpsSample(
            north(kadikoy, 50),
            t0.add(const Duration(seconds: 30)),
            accuracyMeters: 80,
          ),
        ),
        SampleResult.inaccurate,
      );
      expect(
        tr.add(
          GpsSample(north(kadikoy, 1), t0.add(const Duration(seconds: 5))),
        ),
        SampleResult.jitter,
      );
      expect(tr.distanceMeters, 0);
    });

    test('gizli bölgedeki hücreler fethedilmez', () {
      final tr = RunTracker(privacyZones: [const PrivacyZone(kadikoy)]);
      tr.add(GpsSample(kadikoy, t0));
      tr.add(
        GpsSample(north(kadikoy, 150), t0.add(const Duration(seconds: 60))),
      );
      expect(tr.visitedCells, isEmpty);
      tr.add(
        GpsSample(north(kadikoy, 400), t0.add(const Duration(seconds: 180))),
      );
      expect(tr.visitedCells, isNotEmpty);
      for (final c in tr.visitedCells) {
        expect(CellGrid.haversineMeters(kadikoy, c.center), greaterThan(250));
      }
    });
  });

  group('Modeller', () {
    test('ISO hafta anahtarı', () {
      expect(isoWeekKey(DateTime(2026, 11, 28)), '2026-W48');
      expect(isoWeekKey(DateTime(2027, 1, 1)), '2026-W53');
      expect(isoWeekKey(DateTime(2024, 12, 30)), '2025-W01');
    });

    test('eski haftanın puanı sıfır sayılır', () {
      const p = Player(
        uid: 'a',
        name: 'A',
        color: 0,
        weeklyCells: 40,
        weekKey: '2026-W47',
      );
      expect(p.weeklyScore('2026-W48'), 0);
      expect(p.weeklyScore('2026-W47'), 40);
    });

    test('RunSummary harita dönüşümü', () {
      final r = RunSummary(
        id: 'x',
        startedAt: t0,
        duration: const Duration(minutes: 30),
        distanceMeters: 5000,
        newCells: 12,
        capturedCells: 3,
        path: [kadikoy, north(kadikoy, 10)],
      );
      final back = RunSummary.fromMap('x', r.toMap());
      expect(back.path.length, 2);
      expect(back.path.first.latitude, kadikoy.latitude);
      expect(back.totalCells, 15);
      expect(back.paceMinPerKm, closeTo(6, 0.01));
    });
  });
}
