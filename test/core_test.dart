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

    test('araç hızı sayılmaz ve uyarı verir', () {
      final tr = RunTracker()..add(GpsSample(kadikoy, t0));
      var p = kadikoy;
      for (var i = 1; i <= 3; i++) {
        p = north(p, 200); // 200 m / 10 sn = 72 km/s
        expect(
          tr.add(GpsSample(p, t0.add(Duration(seconds: 10 * i)))),
          SampleResult.tooFast,
        );
      }
      expect(tr.vehicleSuspected, isTrue);
      expect(tr.distanceMeters, 0);
      expect(tr.visitedCells.length, 1);
      // Yürümeye dönünce kaldığı yerden devam eder (araç yolu çizilmez).
      expect(
        tr.add(GpsSample(north(p, 30), t0.add(const Duration(seconds: 60)))),
        SampleResult.accepted,
      );
      expect(tr.vehicleSuspected, isFalse);
      expect(tr.distanceMeters, closeTo(30, 2));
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
