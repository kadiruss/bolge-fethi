import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/models.dart';
import '../../state/game_controller.dart';
import '../widgets/run_panel.dart';
import 'pro_screen.dart';

/// Koşu geçmişi. Ücretsiz: son 3 koşu. Pro: tamamı + rota haritası.
class RunHistoryScreen extends StatefulWidget {
  const RunHistoryScreen({super.key});

  static const freeLimit = 3;

  @override
  State<RunHistoryScreen> createState() => _RunHistoryScreenState();
}

class _RunHistoryScreenState extends State<RunHistoryScreen> {
  late Future<List<RunSummary>> _future;

  @override
  void initState() {
    super.initState();
    _future = context.read<GameController>().runHistory();
  }

  @override
  Widget build(BuildContext context) {
    final isPro = context.watch<GameController>().isPro;
    final date = DateFormat('d MMM y, HH:mm');
    return Scaffold(
      appBar: AppBar(title: const Text('Koşu geçmişi')),
      body: FutureBuilder<List<RunSummary>>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text('Yüklenemedi: ${snap.error}'));
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final runs = snap.data!;
          if (runs.isEmpty) {
            return const Center(child: Text('Henüz koşu yok. Haydi fethe!'));
          }
          final visible = isPro
              ? runs
              : runs.take(RunHistoryScreen.freeLimit).toList();
          final total = runs.fold<double>(0, (s, r) => s + r.distanceMeters);
          return ListView(
            children: [
              if (isPro)
                ListTile(
                  title: const Text('Toplam mesafe'),
                  trailing: Text(
                    formatKm(total),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              for (final r in visible)
                ListTile(
                  leading: const Icon(Icons.directions_run),
                  title: Text(date.format(r.startedAt)),
                  subtitle: Text(
                    '${formatKm(r.distanceMeters)} · '
                    '${formatDuration(r.duration)} · ${r.totalCells} hücre',
                  ),
                  trailing: Icon(
                    isPro ? Icons.map_outlined : Icons.lock_outline,
                  ),
                  onTap: () => isPro
                      ? Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => _RouteMapScreen(run: r),
                          ),
                        )
                      : ProScreen.open(context),
                ),
              if (!isPro)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: OutlinedButton.icon(
                    onPressed: () => ProScreen.open(context),
                    icon: const Icon(Icons.lock_open),
                    label: Text(
                      runs.length > RunHistoryScreen.freeLimit
                          ? '${runs.length - RunHistoryScreen.freeLimit} koşu daha ve rota haritaları Pro\'da'
                          : 'Rota haritaları Pro\'da',
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _RouteMapScreen extends StatelessWidget {
  const _RouteMapScreen({required this.run});

  final RunSummary run;

  @override
  Widget build(BuildContext context) {
    final color = Color(context.read<GameController>().player!.color);
    return Scaffold(
      appBar: AppBar(title: Text(formatKm(run.distanceMeters))),
      body: FlutterMap(
        options: MapOptions(
          initialCameraFit: CameraFit.coordinates(
            coordinates: run.path,
            padding: const EdgeInsets.all(40),
          ),
        ),
        children: [
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'com.bolgefethi.bolge_fethi',
          ),
          PolylineLayer(
            polylines: [
              Polyline(points: run.path, strokeWidth: 5, color: color),
            ],
          ),
          const RichAttributionWidget(
            attributions: [TextSourceAttribution('OpenStreetMap katkıcıları')],
          ),
        ],
      ),
    );
  }
}
