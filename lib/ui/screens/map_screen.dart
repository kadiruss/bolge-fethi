import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/geo/cell_grid.dart';
import '../../core/models/models.dart';
import '../../services/location_service.dart';
import '../../state/game_controller.dart';
import '../widgets/banner_ad_slot.dart';
import '../widgets/run_panel.dart';
import 'leaderboard_screen.dart';
import 'pro_screen.dart';
import 'run_history_screen.dart';
import 'settings_screen.dart';

/// Ana ekran: bölge haritası + koşu paneli.
class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  static const _istanbul = LatLng(41.0082, 28.9784);
  final _map = MapController();
  StreamSubscription<CaptureEvent>? _events;
  bool _follow = true;

  @override
  void initState() {
    super.initState();
    final game = context.read<GameController>();
    _events = game.captureEvents.listen(_showCapture);
    WidgetsBinding.instance.addPostFrameCallback((_) => _locate());
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  Future<void> _locate() async {
    final game = context.read<GameController>();
    final pos = await game.locate();
    if (!mounted) return;
    if (pos != null) {
      _follow = true;
      _map.move(pos, 17);
    } else {
      _showLocationProblem(game.locationAccess);
    }
  }

  void _showLocationProblem(LocationAccess? access) {
    final msg = switch (access) {
      LocationAccess.serviceDisabled =>
        'Konum servisi kapalı. Lütfen GPS\'i aç.',
      LocationAccess.deniedForever =>
        'Konum izni kalıcı olarak reddedildi. Ayarlardan izin ver.',
      _ => 'Bölge fethetmek için konum izni gerekli.',
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        action: access == LocationAccess.deniedForever
            ? SnackBarAction(
                label: 'Ayarlar',
                onPressed: () =>
                    context.read<GameController>().location.openSettings(),
              )
            : null,
      ),
    );
  }

  void _showCapture(CaptureEvent e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          content: Text('⚔️ ${e.fromName} bölgesinden ${e.count} hücre aldın!'),
        ),
      );
  }

  void _onCamera(MapCamera camera) {
    final b = camera.visibleBounds;
    context.read<GameController>().setVisibleBounds(
      b.south,
      b.west,
      b.north,
      b.east,
    );
  }

  Future<void> _start({required bool simulate}) async {
    final game = context.read<GameController>();
    final ok = await game.startRun(simulate: simulate);
    if (!mounted) return;
    if (!ok) {
      _showLocationProblem(game.locationAccess);
      return;
    }
    _follow = true;
  }

  Future<void> _stop() async {
    final summary = await context.read<GameController>().stopRun();
    if (!mounted || summary == null) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => RunSummarySheet(summary: summary),
    );
  }

  @override
  Widget build(BuildContext context) {
    final game = context.watch<GameController>();
    final me = game.player!;
    final pos = game.myPosition;
    if (_follow && game.isRunning && pos != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _map.move(pos, _map.camera.zoom);
      });
    }
    final canSimulate = !game.repo.isOnline || kDebugMode;

    return Scaffold(
      appBar: AppBar(
        title: _ScoreTitle(player: me),
        actions: [
          IconButton(
            tooltip: 'Sıralama',
            icon: const Icon(Icons.leaderboard_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const LeaderboardScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Koşu geçmişi',
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const RunHistoryScreen()),
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'pro') ProScreen.open(context);
              if (v == 'settings') {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                );
              }
            },
            itemBuilder: (_) => [
              if (!game.isPro)
                const PopupMenuItem(value: 'pro', child: Text('⭐ Pro\'ya geç')),
              const PopupMenuItem(value: 'settings', child: Text('Ayarlar')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (!game.repo.isOnline)
            MaterialBanner(
              content: const Text(
                'Demo modu: veriler bu cihazda. Rakipler bot. Firebase kurulunca çok oyunculu olur.',
              ),
              actions: [const SizedBox.shrink()],
            ),
          Expanded(
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _map,
                  options: MapOptions(
                    initialCenter: pos ?? _istanbul,
                    initialZoom: 16,
                    minZoom: 4,
                    maxZoom: 19,
                    onMapReady: () => _onCamera(_map.camera),
                    onPositionChanged: (camera, hasGesture) {
                      if (hasGesture) _follow = false;
                      _onCamera(camera);
                    },
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.bolgefethi.bolge_fethi',
                    ),
                    PolygonLayer(polygons: _cellPolygons(game.cells, me.uid)),
                    if (game.privacyZone != null)
                      CircleLayer(
                        circles: [
                          CircleMarker(
                            point: game.privacyZone!.center,
                            radius: game.privacyZone!.radiusMeters,
                            useRadiusInMeter: true,
                            color: Colors.grey.withValues(alpha: 0.25),
                            borderColor: Colors.grey,
                            borderStrokeWidth: 1,
                          ),
                        ],
                      ),
                    if (game.tracker != null && game.tracker!.path.length > 1)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: game.tracker!.path,
                            strokeWidth: 5,
                            color: Color(me.color),
                            borderStrokeWidth: 2,
                            borderColor: Colors.white,
                          ),
                        ],
                      ),
                    if (pos != null)
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: pos,
                            width: 26,
                            height: 26,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Color(me.color),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 3,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    blurRadius: 6,
                                    color: Colors.black38,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    const RichAttributionWidget(
                      attributions: [
                        TextSourceAttribution('OpenStreetMap katkıcıları'),
                      ],
                    ),
                  ],
                ),
                if (game.zoomedOutTooFar)
                  const Positioned(
                    top: 12,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Chip(
                        label: Text('Bölgeleri görmek için yakınlaş'),
                      ),
                    ),
                  ),
                Positioned(
                  right: 12,
                  top: 12,
                  child: FloatingActionButton.small(
                    heroTag: 'locate',
                    tooltip: 'Konumuma git',
                    onPressed: _locate,
                    child: const Icon(Icons.my_location),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      // Alt çubukta: kayan bildirimler bu panelin üstünde çıkar, butonu örtmez.
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RunPanel(
            onStart: () => _start(simulate: false),
            onSimulate: canSimulate ? () => _start(simulate: true) : null,
            onStop: _stop,
          ),
          if (!game.isPro) const BannerAdSlot(),
        ],
      ),
    );
  }

  List<Polygon> _cellPolygons(Map<String, CellOwnership> cells, String myUid) =>
      [
        for (final e in cells.entries)
          Polygon(
            points: CellId.parse(e.key).corners,
            color: Color(e.value.color)
                .withValues(alpha: e.value.ownerId == myUid ? 0.5 : 0.38),
            borderStrokeWidth: e.value.ownerId == myUid ? 0.8 : 0,
            borderColor: Color(e.value.color),
          ),
      ];
}

class _ScoreTitle extends StatelessWidget {
  const _ScoreTitle({required this.player});

  final Player player;

  @override
  Widget build(BuildContext context) {
    final week = isoWeekKey(DateTime.now());
    return Row(
      children: [
        CircleAvatar(radius: 10, backgroundColor: Color(player.color)),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(player.name, overflow: TextOverflow.ellipsis),
              Text(
                '${player.totalCells} hücre · bu hafta ${player.weeklyScore(week)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        if (player.isPro) ...[
          const SizedBox(width: 6),
          const Icon(Icons.workspace_premium, color: Colors.amber, size: 20),
        ],
      ],
    );
  }
}
