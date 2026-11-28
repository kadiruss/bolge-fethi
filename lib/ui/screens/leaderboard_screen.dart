import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/models.dart';
import '../../state/game_controller.dart';
import 'pro_screen.dart';

/// Haftalık sıralama. Ücretsiz: ilk 10 + kendi sıran. Pro: ilk 100.
class LeaderboardScreen extends StatefulWidget {
  const LeaderboardScreen({super.key});

  static const freeLimit = 10;

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends State<LeaderboardScreen> {
  late Future<List<Player>> _future;

  @override
  void initState() {
    super.initState();
    _future = context.read<GameController>().leaderboard();
  }

  @override
  Widget build(BuildContext context) {
    final game = context.watch<GameController>();
    final week = isoWeekKey(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: Text('Haftalık sıralama · $week')),
      body: FutureBuilder<List<Player>>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text('Sıralama yüklenemedi.\n${snap.error}'));
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final all = snap.data!;
          final myIndex = all.indexWhere((p) => p.uid == game.uid);
          final visible = game.isPro
              ? all
              : all.take(LeaderboardScreen.freeLimit).toList();
          final showMine =
              !game.isPro && myIndex >= LeaderboardScreen.freeLimit;

          return ListView(
            children: [
              for (var i = 0; i < visible.length; i++)
                _row(
                  context,
                  i + 1,
                  visible[i],
                  week,
                  me: visible[i].uid == game.uid,
                ),
              if (showMine) ...[
                const Divider(),
                _row(context, myIndex + 1, all[myIndex], week, me: true),
              ],
              if (!game.isPro && all.length > LeaderboardScreen.freeLimit)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: OutlinedButton.icon(
                    onPressed: () => ProScreen.open(context),
                    icon: const Icon(Icons.lock_open),
                    label: const Text('Tüm sıralamayı Pro ile gör'),
                  ),
                ),
              if (all.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'Bu hafta henüz kimse fetih yapmadı. İlk sen ol!',
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _row(
    BuildContext context,
    int rank,
    Player p,
    String week, {
    required bool me,
  }) {
    final medal = switch (rank) {
      1 => '🥇',
      2 => '🥈',
      3 => '🥉',
      _ => '$rank',
    };
    return ListTile(
      selected: me,
      leading: SizedBox(
        width: 36,
        child: Center(child: Text(medal, style: const TextStyle(fontSize: 18))),
      ),
      title: Row(
        children: [
          CircleAvatar(radius: 8, backgroundColor: Color(p.color)),
          const SizedBox(width: 8),
          Flexible(child: Text(me ? '${p.name} (sen)' : p.name)),
          if (p.isPro) ...[
            const SizedBox(width: 4),
            const Icon(Icons.workspace_premium, size: 16, color: Colors.amber),
          ],
        ],
      ),
      trailing: Text(
        '${p.weeklyScore(week)} hücre',
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
    );
  }
}
