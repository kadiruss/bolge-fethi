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
import '../../state/world_controller.dart';
import '../ui_utils.dart';
import '../widgets/banner_ad_slot.dart';
import '../widgets/flag_widget.dart';
import '../widgets/landmark_sheet.dart';
import '../widgets/run_panel.dart';
import '../widgets/siege_banner.dart';
import '../widgets/wallet_chip.dart';
import 'clan_screen.dart';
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
  StreamSubscription<String>? _worldMessages;
  bool _follow = true;
  late final GameController _game;
  late final WorldController _world;
  LatLng? _lastPos;
  Set<String> _lastRegions = const {};
  String? _selectedLandmark;
  String? _siegeId;
  SiegeState? _siegeState;

  @override
  void initState() {
    super.initState();
    _game = context.read<GameController>();
    _world = context.read<WorldController>();
    _events = _game.captureEvents.listen(_showCapture);
    _worldMessages = _world.messages.listen(_showWorldMessage);
    _game.addListener(_onGameChanged);
    _world.addListener(_onWorldChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _locate());
  }

  @override
  void dispose() {
    _events?.cancel();
    _worldMessages?.cancel();
    _game.removeListener(_onGameChanged);
    _world.removeListener(_onWorldChanged);
    super.dispose();
  }

  /// Dünya katmanı henüz hazır değilse (ör. çevrimdışı) v1 akışı bozulmasın.
  void _safeWorld(void Function(WorldController w) f) {
    try {
      f(_world);
    } catch (e) {
      debugPrint('WorldController: $e');
    }
  }

  void _onGameChanged() {
    final pos = _game.myPosition;
    if (pos == null || pos == _lastPos) return;
    _lastPos = pos;
    _safeWorld((w) => w.updatePosition(pos));
  }

  void _onWorldChanged() {
    final id = _world.siegeLandmarkId ?? _siegeId;
    final state = _world.siegeStatus?.state;
    if (state == SiegeState.captured && _siegeState != SiegeState.captured) {
      final name = _world.landmarks
          .where((l) => l.id == id)
          .map((l) => l.name)
          .firstOrNull;
      _celebrate(name);
    }
    _siegeId = _world.siegeLandmarkId;
    _siegeState = _world.siegeLandmarkId == null ? null : state;
  }

  void _celebrate(String? name) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          content: Text(
            '🎉 ${name ?? 'Simge yapı'} artık senin! Her saat altın kazandıracak.',
          ),
        ),
      );
  }

  void _showWorldMessage(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(behavior: SnackBarBehavior.floating, content: Text(msg)),
      );
  }

  Future<void> _openLandmark(String id) async {
    setState(() => _selectedLandmark = id);
    await LandmarkSheet.show(context, id);
    if (mounted) setState(() => _selectedLandmark = null);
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
    final regions = CellGrid.regionsInBounds(
      south: b.south,
      west: b.west,
      north: b.north,
      east: b.east,
    );
    // GameController ile aynı sınır: çok uzaklaşınca yükleme yapma.
    if (regions.length > 60) return;
    final set = regions.toSet();
    if (setEquals(set, _lastRegions)) return;
    _lastRegions = set;
    _safeWorld((w) => w.setVisibleRegions(set));
  }

  /// Koşu ödülünü ister; hata olursa sessizce null.
  Future<int?> _claimReward(String runId) async {
    try {
      return await _world.claimRunReward(runId);
    } catch (e) {
      debugPrint('Koşu ödülü alınamadı: $e');
      return null;
    }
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
      builder: (_) =>
          RunSummarySheet(summary: summary, reward: _claimReward(summary.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final game = context.watch<GameController>();
    final world = context.watch<WorldController>();
    final me = game.player!;
    final now = DateTime.now();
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
          const WalletChip(),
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
              if (v == 'clan') ClanScreen.open(context);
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
              const PopupMenuItem(value: 'clan', child: Text('Klan')),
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
                    CircleLayer(circles: _landmarkCircles(world)),
                    MarkerLayer(
                      markers: [
                        for (final l in world.landmarks)
                          Marker(
                            key: ValueKey('landmark-${l.id}'),
                            point: l.position,
                            width: 84,
                            height: 84,
                            child: LandmarkMarker(
                              landmark: l,
                              now: now,
                              flag: l.ownerUid == null
                                  ? null
                                  : (l.ownerClanId != null &&
                                        l.ownerClanId == world.clan?.id)
                                  ? world.clan!.flag
                                  : l.ownerFlag ?? const FlagSpec(),
                              onTap: () => _openLandmark(l.id),
                            ),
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
                            // Altındaki simge yapıya dokunulabilsin.
                            child: IgnorePointer(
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
          const SiegeBanner(),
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

  List<CircleMarker> _landmarkCircles(WorldController world) {
    final circles = <CircleMarker>[];
    for (final l in world.landmarks) {
      var show = l.id == _selectedLandmark || l.id == world.siegeLandmarkId;
      if (!show) {
        try {
          show = world.isInRange(l);
        } catch (_) {}
      }
      if (!show) continue;
      final color = landmarkTierColor(l.tier);
      circles.add(
        CircleMarker(
          point: l.position,
          radius: l.radiusMeters.toDouble(),
          useRadiusInMeter: true,
          color: color.withValues(alpha: 0.15),
          borderColor: color,
          borderStrokeWidth: 2,
        ),
      );
    }
    return circles;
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
    final live =
        context.select<WorldController, Player?>((w) => w.me) ?? player;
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
                // Puanlar sunucudan canlı gelir (WorldController.me).
                '${formatCoins(live.weeklyPointsFor(week))} puan bu hafta · '
                '${player.totalCells} hücre',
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

/// Haritadaki simge yapı işaretçisi: seviye ikonu, sahip bayrağı, kule rozeti,
/// kuşatma göstergesi. 84×84 kutuda ortalanır.
class LandmarkMarker extends StatelessWidget {
  const LandmarkMarker({
    super.key,
    required this.landmark,
    required this.now,
    required this.onTap,
    this.flag,
  });

  final Landmark landmark;
  final DateTime now;
  final VoidCallback onTap;

  /// Sahibin (veya klanının) bayrağı; sahipsizse null.
  final FlagSpec? flag;

  @override
  Widget build(BuildContext context) {
    final l = landmark;
    final legendary = l.tier == LandmarkTier.legendary;
    final size = legendary ? 48.0 : 36.0;
    const c = 42.0; // kutunun merkezi
    final color = landmarkTierColor(l.tier);
    return Semantics(
      button: true,
      label: '${l.name}, ${l.tier.label}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: c - size / 2,
              top: c - size / 2,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: color, width: legendary ? 3 : 2),
                  boxShadow: [
                    if (legendary)
                      const BoxShadow(
                        color: Color(0xCCFFC107),
                        blurRadius: 16,
                        spreadRadius: 3,
                      )
                    else
                      const BoxShadow(color: Colors.black38, blurRadius: 4),
                  ],
                ),
                child: Icon(
                  landmarkTierIcon(l.tier),
                  color: color,
                  size: size * 0.6,
                ),
              ),
            ),
            if (flag != null)
              Positioned(
                left: c + size / 2 - 8,
                top: c - size / 2 - 20,
                child: FlagPin(flag!, height: 28),
              ),
            if (l.tower != null)
              Positioned(
                left: 0,
                right: 0,
                top: c + size / 2 - 6,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '🏰 L${l.tower!.level(now)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            if (l.siege != null)
              Positioned(
                left: c - size / 2 - 12,
                top: c - size / 2 - 10,
                child: const _SiegePulse(),
              ),
          ],
        ),
      ),
    );
  }
}

/// Atan çapraz kılıçlar.
class _SiegePulse extends StatefulWidget {
  const _SiegePulse();

  @override
  State<_SiegePulse> createState() => _SiegePulseState();
}

class _SiegePulseState extends State<_SiegePulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: Tween(begin: 0.8, end: 1.15).animate(_c),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: const BoxDecoration(
          color: Color(0xFFD32F2F),
          shape: BoxShape.circle,
        ),
        child: const Text(
          '⚔️',
          semanticsLabel: 'Kuşatma altında',
          style: TextStyle(fontSize: 14),
        ),
      ),
    );
  }
}
