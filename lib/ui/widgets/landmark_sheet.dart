import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/economy/rules.dart';
import '../../core/geo/cell_grid.dart';
import '../../core/models/models.dart';
import '../../state/world_controller.dart';
import '../ui_utils.dart';
import 'avatar.dart';
import 'flag_widget.dart';

/// Simge yapı seviyesine göre ikon.
IconData landmarkTierIcon(LandmarkTier t) => switch (t) {
  LandmarkTier.local => Icons.place,
  LandmarkTier.historic => Icons.account_balance,
  LandmarkTier.legendary => Icons.castle,
};

Color landmarkTierColor(LandmarkTier t) => switch (t) {
  LandmarkTier.local => const Color(0xFF607D8B),
  LandmarkTier.historic => const Color(0xFF8D6E63),
  LandmarkTier.legendary => const Color(0xFFFFB300),
};

/// Simge yapı detayları. WorldController'dan [landmarkId] ile canlı yenilenir.
class LandmarkSheet extends StatefulWidget {
  const LandmarkSheet({super.key, required this.landmarkId});

  final String landmarkId;

  static Future<void> show(BuildContext context, String landmarkId) =>
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => LandmarkSheet(landmarkId: landmarkId),
      );

  @override
  State<LandmarkSheet> createState() => _LandmarkSheetState();
}

class _LandmarkSheetState extends State<LandmarkSheet> {
  Timer? _tick;
  Landmark? _last;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Geri sayımlar için saniyede bir yenile.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, {String? success}) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted && success != null) showSnack(context, success);
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startSiege(WorldController world, Landmark l) async {
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    try {
      await world.startSiege(l.id);
      if (mounted) await navigator.maybePop();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showSnack(context, friendlyError(e));
      }
    }
  }

  Future<void> _report(WorldController world, Landmark l) async {
    const reasons = [
      'Uygunsuz fotoğraf',
      'Uygunsuz isim',
      'Hile / sahte konum',
      'Diğer',
    ];
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('${l.ownerName ?? 'Oyuncu'} şikayet et'),
        children: [
          for (final r in reasons)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, r),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(r),
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Vazgeç', textAlign: TextAlign.end),
          ),
        ],
      ),
    );
    if (reason == null || !mounted) return;
    await _run(
      () => world.reportUser(l.ownerUid!, reason),
      success: 'Şikayetin alındı. Teşekkürler.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final world = context.watch<WorldController>();
    final l =
        world.landmarks.where((x) => x.id == widget.landmarkId).firstOrNull ??
        _last;
    _last = l;
    if (l == null) {
      return const SizedBox(
        height: 160,
        child: Center(child: Text('Simge yapı bulunamadı.')),
      );
    }
    final now = DateTime.now();
    final theme = Theme.of(context);
    final myUid = world.me?.uid;
    final mine = l.ownerUid != null && l.ownerUid == myUid;
    final friendly = l.ownerUid != null && world.isFriendly(l);
    final isPro = world.me?.isPro ?? false;
    final perHour = GameRules.incomePerHour(l.tier);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  landmarkTierIcon(l.tier),
                  color: landmarkTierColor(l.tier),
                  size: 32,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(l.name, style: theme.textTheme.titleLarge),
                ),
                Chip(
                  label: Text(l.tier.label),
                  avatar: l.tier == LandmarkTier.legendary
                      ? const Icon(Icons.auto_awesome, size: 16)
                      : null,
                  backgroundColor: landmarkTierColor(l.tier)
                      .withValues(alpha: 0.18),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Gelir: $perHour 🪙/saat'
              '${isPro ? ' (+%25 Pro)' : ''} · Yarıçap ${l.radiusMeters} m',
              style: theme.textTheme.bodyMedium,
            ),
            const Divider(height: 24),
            if (l.ownerUid == null)
              const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.flag_outlined),
                title: Text('Sahipsiz'),
                subtitle: Text('İlk ele geçiren sahibi olur.'),
              )
            else
              _OwnerRow(
                landmark: l,
                world: world,
                mine: mine,
                onReport: _report,
              ),
            const SizedBox(height: 8),
            if (friendly)
              ..._friendlySection(world, l, now, mine: mine, theme: theme)
            else
              ..._enemySection(world, l, now, theme: theme),
          ],
        ),
      ),
    );
  }

  List<Widget> _friendlySection(
    WorldController world,
    Landmark l,
    DateTime now, {
    required bool mine,
    required ThemeData theme,
  }) {
    final req = GameRules.captureRequirement(l, now);
    final tower = l.tower;
    final reason = mine ? world.cannotBuildTowerReason(l) : null;
    return [
      if (mine)
        _InfoLine(
          icon: Icons.savings_outlined,
          text: 'Biriken gelir: ${formatCoins(l.pendingIncome(now))} 🪙',
        )
      else
        const _InfoLine(
          icon: Icons.groups_outlined,
          text: 'Klan arkadaşının yapısı',
        ),
      if (tower != null) ...[
        _InfoLine(
          icon: Icons.fort,
          text: '🏰 Kule L${tower.level(now)}',
          bold: true,
        ),
        if (tower.level(now) < GameRules.maxTowerLevel)
          _InfoLine(
            icon: Icons.trending_up,
            text: 'Sonraki seviye: ${_minutesUntilNextLevel(tower, now)} dk',
          ),
        _InfoLine(
          icon: Icons.shield_outlined,
          text:
              'Rakiplerin ele geçirmesi için: ${req.attackers} kişi · '
              '${req.duration.inMinutes} dk',
        ),
      ] else if (mine) ...[
        _InfoLine(
          icon: Icons.shield_outlined,
          text:
              'Kulesiz: ${req.attackers} kişi ${req.duration.inMinutes} dk\'da alabilir.',
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: reason != null || _busy
              ? null
              : () => _run(
                  () => world.buildTower(l.id),
                  success: '🏰 Kule kuruldu!',
                ),
          icon: const Icon(Icons.fort),
          label: Text(
            'Kule kur (${formatCoins(GameRules.towerCost(l.tier))} 🪙)',
          ),
        ),
        if (reason != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              reason,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
      ],
      if (l.siege != null) ...[
        const SizedBox(height: 8),
        _InfoLine(
          icon: Icons.warning_amber,
          text: '⚔️ Saldırı altında! Yarıçapta kalırsan sayaç durur.',
          color: theme.colorScheme.error,
        ),
        if (world.siegeLandmarkId != l.id)
          OutlinedButton(
            onPressed: !_busy && world.isInRange(l)
                ? () => _startSiege(world, l)
                : null,
            child: Text(
              world.isInRange(l)
                  ? 'Savun'
                  : 'Savunmak için ${_approach(world, l)}',
            ),
          ),
      ],
    ];
  }

  List<Widget> _enemySection(
    WorldController world,
    Landmark l,
    DateTime now, {
    required ThemeData theme,
  }) {
    final req = GameRules.captureRequirement(l, now);
    final protected = l.isProtected(now);
    final inRange = world.isInRange(l);
    final sieging = world.siegeLandmarkId == l.id;
    final tower = l.tower;
    return [
      if (tower != null)
        _InfoLine(
          icon: Icons.fort,
          text: '🏰 Kule L${tower.level(now)}',
          bold: true,
        ),
      _InfoLine(
        icon: Icons.groups_outlined,
        text: '${req.attackers} kişi · ${req.duration.inMinutes} dk gerekiyor',
        bold: true,
      ),
      if (req.attackers >= 2)
        const _InfoLine(icon: Icons.info_outline, text: 'Aynı klandan olmalı'),
      if (protected)
        _InfoLine(
          icon: Icons.shield,
          text:
              '🛡️ Koruma altında: ${formatCountdown(l.protectedUntil!.difference(now))}',
          color: theme.colorScheme.tertiary,
        ),
      if (l.siege != null && !sieging)
        _InfoLine(
          icon: Icons.warning_amber,
          text: '⚔️ Şu an kuşatma altında',
          color: theme.colorScheme.error,
        ),
      const SizedBox(height: 12),
      if (sieging)
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _run(world.stopSiege),
          icon: const Icon(Icons.close),
          label: const Text('Kuşatmadan vazgeç'),
        )
      else
        FilledButton.icon(
          onPressed: inRange && !protected && !_busy
              ? () => _startSiege(world, l)
              : null,
          icon: Icon(inRange ? Icons.sports_martial_arts : Icons.near_me),
          label: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              protected
                  ? 'Koruma bitince saldırabilirsin'
                  : inRange
                  ? 'Ele geçir'
                  : _approach(world, l),
            ),
          ),
        ),
      // Demo modunda kuşatmayı yürümeden deneyebilmek için (çevrimiçide yok).
      if (!world.repo.isOnline && !inRange && !sieging)
        TextButton.icon(
          onPressed: () => world.simulatePositionAt(l.position),
          icon: const Icon(Icons.smart_toy_outlined),
          label: const Text('Demo: yapının yanına git'),
        ),
    ];
  }

  /// "Yaklaş: 320 m" — yarıçapın kenarına kalan mesafe.
  String _approach(WorldController world, Landmark l) {
    final pos = world.position;
    if (pos == null) return 'Yaklaş (konum bekleniyor)';
    final d = CellGrid.haversineMeters(pos, l.position) - l.radiusMeters;
    return 'Yaklaş: ${formatDistance(math.max(1, d))}';
  }

  int _minutesUntilNextLevel(Tower t, DateTime now) {
    final next = t.builtAt.add(Duration(hours: t.level(now)));
    final secs = next.difference(now).inSeconds;
    return math.max(1, (secs / 60).ceil());
  }
}

class _OwnerRow extends StatelessWidget {
  const _OwnerRow({
    required this.landmark,
    required this.world,
    required this.mine,
    required this.onReport,
  });

  final Landmark landmark;
  final WorldController world;
  final bool mine;
  final Future<void> Function(WorldController, Landmark) onReport;

  @override
  Widget build(BuildContext context) {
    final l = landmark;
    final uid = l.ownerUid!;
    final blocked = world.blocked.contains(uid);
    final flag = l.ownerFlag ?? const FlagSpec();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: PlayerAvatar(
        world.photoFor(uid, l.ownerPhotoUrl),
        name: l.ownerName,
        fallbackColor: Color(flag.colors.first),
      ),
      title: Text(
        mine ? '${l.ownerName ?? 'Sen'} (sen)' : l.ownerName ?? 'Bilinmeyen',
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (l.ownerClanTag != null) '[${l.ownerClanTag}]',
          if (l.capturedAt != null)
            'Sahip ${_ago(DateTime.now().difference(l.capturedAt!))}',
        ].join(' · '),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FlagWidget(flag, width: 36),
          if (!mine)
            PopupMenuButton<String>(
              tooltip: 'Diğer',
              onSelected: (v) async {
                if (v == 'report') {
                  await onReport(world, l);
                } else if (v == 'block') {
                  try {
                    await world.setBlocked(uid, blocked: !blocked);
                    if (context.mounted) {
                      showSnack(
                        context,
                        blocked ? 'Engel kaldırıldı' : 'Oyuncu engellendi',
                      );
                    }
                  } catch (e) {
                    if (context.mounted) showSnack(context, friendlyError(e));
                  }
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'report', child: Text('Şikayet et')),
                PopupMenuItem(
                  value: 'block',
                  child: Text(blocked ? 'Engeli kaldır' : 'Engelle'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  static String _ago(Duration d) {
    if (d.inDays > 0) return '${d.inDays} gündür';
    if (d.inHours > 0) return '${d.inHours} saattir';
    return '${math.max(1, d.inMinutes)} dakikadır';
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({
    required this.icon,
    required this.text,
    this.bold = false,
    this.color,
  });

  final IconData icon;
  final String text;
  final bool bold;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: color,
                fontWeight: bold ? FontWeight.w600 : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
