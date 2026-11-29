import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/models.dart';
import '../../state/world_controller.dart';
import '../ui_utils.dart';

/// Kuşatma sürerken koşu panelinin üstünde gösterilen şerit.
class SiegeBanner extends StatelessWidget {
  const SiegeBanner({super.key});

  static String stateText(SiegeState? s) => switch (s) {
    null => 'Kuşatma başlatılıyor…',
    SiegeState.capturing => 'Ele geçiriliyor…',
    SiegeState.contested => '⚔️ Savunmacı var, sayaç durdu',
    SiegeState.waitingForMembers => 'Klan arkadaşlarını bekle',
    SiegeState.tooFar => 'Bölgenin dışındasın',
    SiegeState.tooFast => '🚗 Araç algılandı: 10 dk sayılmaz',
    SiegeState.vehicleCooldown => '🚗 Araç soğuması: biraz yürü ve bekle',
    SiegeState.protected => 'Yapı koruma altında',
    SiegeState.ownLandmark => '🛡️ Yapını savunuyorsun',
    SiegeState.captured => '🎉 Ele geçirildi!',
  };

  @override
  Widget build(BuildContext context) {
    final world = context.watch<WorldController>();
    final id = world.siegeLandmarkId;
    if (id == null) return const SizedBox.shrink();
    final l = world.landmarks.where((x) => x.id == id).firstOrNull;
    final status = world.siegeStatus;
    final theme = Theme.of(context);
    final bad = switch (status?.state) {
      SiegeState.tooFar ||
      SiegeState.tooFast ||
      SiegeState.protected ||
      SiegeState.contested => true,
      _ => false,
    };
    final remaining = status == null
        ? null
        : Duration(
            seconds: (status.requiredSec - status.progressSec).clamp(
              0,
              1 << 30,
            ),
          );

    return Material(
      key: const ValueKey('siege-banner'),
      color: bad
          ? theme.colorScheme.errorContainer
          : theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            const Text('⚔️', style: TextStyle(fontSize: 26)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l?.name ?? 'Kuşatma',
                    style: theme.textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: status?.progress ?? 0,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          stateText(status?.state),
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (status != null)
                        Text(
                          'Saldıranlar ${status.activeAttackers}/${status.requiredAttackers}'
                          '${remaining != null && status.state != SiegeState.captured ? ' · ${formatCountdown(remaining)}' : ''}',
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () async {
                try {
                  await world.stopSiege();
                } catch (e) {
                  if (context.mounted) showSnack(context, friendlyError(e));
                }
              },
              child: const Text('Vazgeç'),
            ),
          ],
        ),
      ),
    );
  }
}
