import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/economy/rules.dart';
import '../../state/world_controller.dart';
import '../ui_utils.dart';
import 'landmark_sheet.dart';

/// AppBar'daki altın göstergesi: "🪙 1.240". Dokununca cüzdan açılır.
class WalletChip extends StatelessWidget {
  const WalletChip({super.key});

  @override
  Widget build(BuildContext context) {
    final coins = context.select<WorldController, int>((w) => w.me?.coins ?? 0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: ActionChip(
        key: const ValueKey('wallet-chip'),
        tooltip: 'Cüzdan',
        visualDensity: VisualDensity.compact,
        label: Text('🪙 ${formatCoins(coins)}'),
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (_) => const WalletSheet(),
        ),
      ),
    );
  }
}

/// Sahip olunan yapılar, biriken gelir ve "Topla" butonu.
class WalletSheet extends StatefulWidget {
  const WalletSheet({super.key});

  @override
  State<WalletSheet> createState() => _WalletSheetState();
}

class _WalletSheetState extends State<WalletSheet> {
  bool _collecting = false;

  Future<void> _collect(WorldController world) async {
    setState(() => _collecting = true);
    try {
      final got = await world.collectIncome();
      if (!mounted) return;
      showSnack(
        context,
        got > 0
            ? '🪙 +${formatCoins(got)} altın toplandı!'
            : 'Toplanacak gelir yok.',
      );
    } catch (e) {
      if (mounted) showSnack(context, 'Toplanamadı: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _collecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final world = context.watch<WorldController>();
    final theme = Theme.of(context);
    final now = DateTime.now();
    final mine = world.myLandmarks;
    final pending = world.pendingIncome(now);
    final isPro = world.me?.isPro ?? false;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '🪙 ${formatCoins(world.me?.coins ?? 0)}',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'Kuleler: ${world.myTowerCount}/${world.towerLimit}'
                '${isPro ? ' · Pro +%25 gelir' : ''}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              if (mine.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    'Henüz simge yapın yok. Haritadaki yapılara git ve ele geçir; '
                    'her saat altın kazandırırlar.',
                    textAlign: TextAlign.center,
                  ),
                )
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final l in mine)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            landmarkTierIcon(l.tier),
                            color: landmarkTierColor(l.tier),
                          ),
                          title: Text(l.name, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            '${GameRules.incomePerHour(l.tier)} 🪙/saat'
                            '${l.tower != null ? ' · 🏰 L${l.tower!.level(now)}' : ''}',
                          ),
                          trailing: Text(
                            '+${formatCoins(l.pendingIncome(now))}',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: pending > 0 && !_collecting
                    ? () => _collect(world)
                    : null,
                icon: _collecting
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.savings),
                label: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text('Topla (+${formatCoins(pending)})'),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Gelir en fazla ${GameRules.maxIncomeHours} saat birikir.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
