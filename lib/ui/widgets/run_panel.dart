import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/models.dart';
import '../../core/run/run_tracker.dart';
import '../../state/game_controller.dart';

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

String _vehicleReason(VehicleReason? r) => switch (r) {
  VehicleReason.activityRecognition => 'Araçta olduğun algılandı.',
  VehicleReason.noSteps => 'Adım atmadan ilerliyorsun (araç?).',
  _ => 'Ortalama hızın 30 km/s üstünde.',
};

String formatKm(double meters) => '${(meters / 1000).toStringAsFixed(2)} km';

String formatPace(double? minPerKm) {
  if (minPerKm == null || minPerKm.isInfinite || minPerKm > 60) return '–';
  final m = minPerKm.floor();
  final s = ((minPerKm - m) * 60).round().toString().padLeft(2, '0');
  return "$m'$s\"";
}

/// Haritanın altındaki başlat/durdur paneli ve canlı istatistikler.
class RunPanel extends StatelessWidget {
  const RunPanel({
    super.key,
    required this.onStart,
    required this.onStop,
    this.onSimulate,
  });

  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback? onSimulate;

  @override
  Widget build(BuildContext context) {
    final game = context.watch<GameController>();
    final theme = Theme.of(context);
    final tracker = game.tracker;

    return Material(
      elevation: 8,
      color: theme.colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: tracker == null
              ? Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: onStart,
                        icon: const Icon(Icons.directions_run),
                        label: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            'Fethe başla',
                            style: TextStyle(fontSize: 18),
                          ),
                        ),
                      ),
                    ),
                    if (onSimulate != null) ...[
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        tooltip: 'Simülasyon (test)',
                        onPressed: onSimulate,
                        icon: const Icon(Icons.smart_toy_outlined),
                      ),
                    ],
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (game.vehicleCooldownRemaining(DateTime.now()) >
                        Duration.zero)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          '🚗 ${_vehicleReason(tracker.lastVehicleReason)} '
                          '${formatDuration(game.vehicleCooldownRemaining(DateTime.now()))} '
                          'sonra fethe devam.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    if (game.mockDetected)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          '⚠️ Sahte konum algılandı. Konum uygulamasını kapat.',
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    if (game.simulating)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Text('🤖 Simülasyon modu'),
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _Stat('Süre', formatDuration(game.runElapsed)),
                        _Stat('Mesafe', formatKm(tracker.distanceMeters)),
                        _Stat(
                          'Tempo',
                          formatPace(
                            tracker.distanceMeters < 50
                                ? null
                                : game.runElapsed.inSeconds /
                                      60 /
                                      (tracker.distanceMeters / 1000),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _Stat('Yeni hücre', '${game.runNewCells}'),
                        _Stat('Ele geçirilen', '${game.runCapturedCells}'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: onStop,
                        icon: const Icon(Icons.stop),
                        label: const Text('Bitir'),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      children: [
        Text(value, style: t.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
        Text(label, style: t.bodySmall),
      ],
    );
  }
}

/// Koşu bitince gösterilen özet.
class RunSummarySheet extends StatelessWidget {
  const RunSummarySheet({super.key, required this.summary, this.reward});

  final RunSummary summary;

  /// Koşu ödülü (altın). Hata olursa null döner; o zaman hiçbir şey gösterilmez.
  final Future<int?>? reward;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('🏁 Fetih tamamlandı!', style: t.headlineSmall),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _Stat('Mesafe', formatKm(summary.distanceMeters)),
              _Stat('Süre', formatDuration(summary.duration)),
              _Stat('Tempo', formatPace(summary.paceMinPerKm)),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _Stat('Yeni hücre', '${summary.newCells}'),
              _Stat('Ele geçirilen', '${summary.capturedCells}'),
            ],
          ),
          if (reward != null)
            FutureBuilder<int?>(
              future: reward,
              builder: (context, snap) {
                final r = snap.data;
                if (r == null || r <= 0) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    '+$r 🪙',
                    key: const ValueKey('run-reward'),
                    style: t.headlineSmall?.copyWith(
                      color: const Color(0xFFFFA000),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                );
              },
            ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Harika'),
          ),
        ],
      ),
    );
  }
}
