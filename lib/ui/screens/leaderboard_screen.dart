import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/models.dart';
import '../../state/game_controller.dart';
import '../../state/world_controller.dart';
import '../ui_utils.dart';
import '../widgets/avatar.dart';
import '../widgets/flag_widget.dart';
import 'pro_screen.dart';

/// Puan sıralaması (DESIGN §12): haftalık, tüm zamanlar, klanlar.
/// Ücretsiz: ilk 10 + kendi sıran. Pro: ilk 100.
class LeaderboardScreen extends StatelessWidget {
  const LeaderboardScreen({super.key});

  static const freeLimit = 10;
  static const proLimit = 100;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Sıralama'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Haftalık'),
              Tab(text: 'Tüm zamanlar'),
              Tab(text: 'Klanlar'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _PlayersTab(weekly: true),
            _PlayersTab(weekly: false),
            _ClansTab(),
          ],
        ),
      ),
    );
  }
}

String _medal(int rank) => switch (rank) {
  1 => '🥇',
  2 => '🥈',
  3 => '🥉',
  _ => '$rank',
};

Widget _rankBadge(int rank) => SizedBox(
  width: 36,
  child: Center(
    child: Text(_medal(rank), style: const TextStyle(fontSize: 18)),
  ),
);

Widget _proUpsell(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.all(16),
  child: OutlinedButton.icon(
    onPressed: () => ProScreen.open(context),
    icon: const Icon(Icons.lock_open),
    label: Text(text),
  ),
);

Widget _empty(String text) => Padding(
  padding: const EdgeInsets.all(32),
  child: Text(text, textAlign: TextAlign.center),
);

class _PlayersTab extends StatefulWidget {
  const _PlayersTab({required this.weekly});

  final bool weekly;

  @override
  State<_PlayersTab> createState() => _PlayersTabState();
}

class _PlayersTabState extends State<_PlayersTab>
    with AutomaticKeepAliveClientMixin {
  late final String _week = isoWeekKey(DateTime.now());
  late Future<(List<Player>, int?)> _future = _load();

  @override
  bool get wantKeepAlive => true;

  Future<(List<Player>, int?)> _load() async {
    final game = context.read<GameController>();
    final world = context.read<WorldController>();
    final repo = game.repo;
    final limit = game.isPro
        ? LeaderboardScreen.proLimit
        : LeaderboardScreen.freeLimit;
    final list = widget.weekly
        ? await repo.weeklyLeaderboard(_week, limit: limit)
        : await repo.allTimeLeaderboard(limit: limit);
    final me = world.me ?? game.player;
    int? rank;
    if (me != null && !list.any((p) => p.uid == me.uid)) {
      try {
        rank = await repo.rankOf(me, weekKey: widget.weekly ? _week : null);
      } catch (_) {
        rank = null;
      }
    }
    return (list, rank);
  }

  int _points(Player p) => widget.weekly ? p.weeklyPointsFor(_week) : p.score;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final game = context.watch<GameController>();
    final world = context.watch<WorldController>();
    final me = world.me ?? game.player;
    return RefreshIndicator(
      onRefresh: () async {
        setState(() => _future = _load());
        await _future;
      },
      child: FutureBuilder<(List<Player>, int?)>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return ListView(
              children: [
                _empty('Sıralama yüklenemedi.\n${friendlyError(snap.error!)}'),
              ],
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final (list, myRank) = snap.data!;
          return ListView(
            children: [
              if (widget.weekly)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    '$_week · her pazartesi sıfırlanır',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              for (var i = 0; i < list.length; i++)
                _row(
                  context,
                  i + 1,
                  list[i],
                  world,
                  me: list[i].uid == me?.uid,
                ),
              if (myRank != null && me != null) ...[
                const Divider(),
                _row(context, myRank, me, world, me: true),
              ],
              if (list.isEmpty)
                _empty(
                  widget.weekly
                      ? 'Bu hafta henüz kimse puan almadı. İlk sen ol!'
                      : 'Henüz kimse puan almadı.',
                ),
              if (!game.isPro && list.length >= LeaderboardScreen.freeLimit)
                _proUpsell(context, 'İlk 100\'ü Pro ile gör'),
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
    WorldController world, {
    required bool me,
  }) {
    return ListTile(
      selected: me,
      leading: _rankBadge(rank),
      title: Row(
        children: [
          PlayerAvatar(
            world.photoFor(p.uid, p.visiblePhotoUrl),
            fallbackColor: Color(p.color),
            name: p.name,
            radius: 14,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              [
                if (p.clanTag != null) '[${p.clanTag}]',
                me ? '${p.name} (sen)' : p.name,
              ].join(' '),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (p.isPro) ...[
            const SizedBox(width: 4),
            const Icon(Icons.workspace_premium, size: 16, color: Colors.amber),
          ],
        ],
      ),
      trailing: Text(
        '${formatCoins(_points(p))} puan',
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
    );
  }
}

class _ClansTab extends StatefulWidget {
  const _ClansTab();

  @override
  State<_ClansTab> createState() => _ClansTabState();
}

class _ClansTabState extends State<_ClansTab>
    with AutomaticKeepAliveClientMixin {
  late final String _week = isoWeekKey(DateTime.now());
  late Future<List<Clan>> _future = _load();

  @override
  bool get wantKeepAlive => true;

  Future<List<Clan>> _load() {
    final game = context.read<GameController>();
    return game.repo.clanLeaderboard(
      _week,
      limit: game.isPro
          ? LeaderboardScreen.proLimit
          : LeaderboardScreen.freeLimit,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final game = context.watch<GameController>();
    final myClan = context.watch<WorldController>().clan;
    return RefreshIndicator(
      onRefresh: () async {
        setState(() => _future = _load());
        await _future;
      },
      child: FutureBuilder<List<Clan>>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return ListView(
              children: [
                _empty(
                  'Klan sıralaması yüklenemedi.\n${friendlyError(snap.error!)}',
                ),
              ],
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final clans = snap.data!;
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'Üyelerin bu haftaki toplam puanı',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              for (var i = 0; i < clans.length; i++)
                ListTile(
                  selected: clans[i].id == myClan?.id,
                  leading: _rankBadge(i + 1),
                  title: Row(
                    children: [
                      FlagWidget(clans[i].flag, width: 28),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '[${clans[i].tag}] ${clans[i].name}'
                          '${clans[i].id == myClan?.id ? ' (klanın)' : ''}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  subtitle: Text('${clans[i].memberCount} üye'),
                  trailing: Text(
                    '${formatCoins(clans[i].weeklyPointsFor(_week))} puan',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              if (clans.isEmpty) _empty('Bu hafta henüz klan puanı yok.'),
              if (!game.isPro && clans.length >= LeaderboardScreen.freeLimit)
                _proUpsell(context, 'Tüm klan sıralamasını Pro ile gör'),
            ],
          );
        },
      ),
    );
  }
}
