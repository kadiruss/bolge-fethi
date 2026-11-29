import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/economy/rules.dart';
import '../../core/models/models.dart';
import '../../state/game_controller.dart';
import '../../state/world_controller.dart';
import '../ui_utils.dart';
import '../widgets/avatar.dart';
import '../widgets/flag_widget.dart';
import 'flag_editor_screen.dart';
import 'pro_screen.dart';

/// Klan ekranı: klansızsa kur/katıl, klandaysa üyeler ve davet kodu.
class ClanScreen extends StatelessWidget {
  const ClanScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => const ClanScreen()),
  );

  @override
  Widget build(BuildContext context) {
    final world = context.watch<WorldController>();
    final clan = world.clan;
    return Scaffold(
      appBar: AppBar(title: Text(clan == null ? 'Klan' : clan.name)),
      body: clan == null ? const _NoClan() : _InClan(clan: clan),
    );
  }
}

class _NoClan extends StatefulWidget {
  const _NoClan();

  @override
  State<_NoClan> createState() => _NoClanState();
}

class _NoClanState extends State<_NoClan> {
  final _code = TextEditingController();
  bool _joining = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    setState(() => _joining = true);
    try {
      await context.read<WorldController>().joinClan(
        _code.text.trim().toUpperCase(),
      );
      if (mounted) showSnack(context, 'Klana katıldın!');
    } catch (e) {
      if (mounted) showSnack(context, 'Katılamadın: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  void _create() {
    if (!context.read<GameController>().isPro) {
      ProScreen.open(context);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CreateClanScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isPro = context.watch<GameController>().isPro;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(Icons.groups, size: 64),
        const SizedBox(height: 8),
        Text(
          'Arkadaşlarınla birlikte fethet',
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text(
          'Klan üyeleri güçlü kuleleri birlikte kuşatır ve birbirinin '
          'yapılarını savunur. Haritada klan bayrağınız dalgalanır.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _create,
          icon: Icon(isPro ? Icons.add : Icons.lock),
          label: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(isPro ? 'Klan kur' : 'Klan kur (Pro)'),
          ),
        ),
        const SizedBox(height: 28),
        Text('Davet koduyla katıl', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('invite-code'),
          controller: _code,
          maxLength: 6,
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
            _UpperCase(),
          ],
          decoration: const InputDecoration(
            labelText: 'Davet kodu',
            hintText: 'ör. K7F2QX',
            border: OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _code.text.trim().length == 6 && !_joining ? _join : null,
          child: const Padding(
            padding: EdgeInsets.all(10),
            child: Text('Katıl'),
          ),
        ),
      ],
    );
  }
}

/// Klan kurma formu (Pro).
class CreateClanScreen extends StatefulWidget {
  const CreateClanScreen({super.key});

  @override
  State<CreateClanScreen> createState() => _CreateClanScreenState();
}

class _CreateClanScreenState extends State<CreateClanScreen> {
  final _name = TextEditingController();
  final _tag = TextEditingController();
  late FlagSpec _flag;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final me =
        context.read<WorldController>().me ??
        context.read<GameController>().player;
    _flag = me?.effectiveFlag ?? const FlagSpec();
  }

  @override
  void dispose() {
    _name.dispose();
    _tag.dispose();
    super.dispose();
  }

  bool get _valid {
    final n = _name.text.trim().length;
    return n >= 3 &&
        n <= 24 &&
        RegExp(r'^[A-Z0-9ÇĞİÖŞÜ]{2,4}$').hasMatch(_tag.text.trim());
  }

  Future<void> _pickFlag() async {
    final f = await FlagEditorScreen.pick(context, initial: _flag);
    if (f != null && mounted) setState(() => _flag = f);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await context.read<WorldController>().createClan(
        name: _name.text.trim(),
        tag: _tag.text.trim(),
        flag: _flag,
      );
      if (!mounted) return;
      showSnack(context, 'Klanın kuruldu!');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showSnack(context, 'Klan kurulamadı: ${friendlyError(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Klan kur')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            key: const ValueKey('clan-name'),
            controller: _name,
            maxLength: 24,
            decoration: const InputDecoration(
              labelText: 'Klan adı',
              hintText: 'ör. Boğaz Kartalları',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('clan-tag'),
            controller: _tag,
            maxLength: 4,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
              _UpperCase(),
            ],
            decoration: const InputDecoration(
              labelText: 'Etiket (2-4 harf/rakam)',
              hintText: 'ör. BGZ',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Text('Bayrak', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Row(
            children: [
              FlagWidget(_flag, width: 90),
              const SizedBox(width: 16),
              OutlinedButton.icon(
                onPressed: _pickFlag,
                icon: const Icon(Icons.edit),
                label: const Text('Bayrağı düzenle'),
              ),
            ],
          ),
          const SizedBox(height: 28),
          FilledButton(
            onPressed: _valid && !_saving ? _save : null,
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Klanı kur'),
            ),
          ),
        ],
      ),
    );
  }
}

class _InClan extends StatelessWidget {
  const _InClan({required this.clan});

  final Clan clan;

  Future<void> _leave(BuildContext context) async {
    final world = context.read<WorldController>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Klandan ayrıl?'),
        content: Text(
          '${clan.name} klanından ayrılacaksın. Tekrar katılmak için davet kodu gerekir.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ayrıl'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await world.leaveClan();
      if (context.mounted) showSnack(context, 'Klandan ayrıldın.');
    } catch (e) {
      if (context.mounted) showSnack(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final world = context.watch<WorldController>();
    final theme = Theme.of(context);
    final members = [...world.clanMembers]
      ..sort((a, b) {
        if (a.uid == clan.leaderUid) return -1;
        if (b.uid == clan.leaderUid) return 1;
        return a.name.compareTo(b.name);
      });
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: [
        Center(child: FlagWidget(clan.flag, width: 140, waving: true)),
        const SizedBox(height: 12),
        Text(
          '${clan.name} [${clan.tag}]',
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall,
        ),
        Text(
          '${clan.memberCount}/${GameRules.maxClanMembers} üye',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        ListTile(
          leading: const Icon(Icons.key),
          title: const Text('Davet kodu'),
          subtitle: Text(
            clan.inviteCode,
            style: theme.textTheme.titleLarge?.copyWith(letterSpacing: 4),
          ),
          trailing: IconButton(
            tooltip: 'Kodu kopyala',
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: clan.inviteCode));
              if (context.mounted) showSnack(context, 'Davet kodu kopyalandı');
            },
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text('Üyeler', style: theme.textTheme.titleMedium),
        ),
        for (final m in members)
          ListTile(
            leading: PlayerAvatar(
              world.photoFor(m.uid, m.photoUrl),
              name: m.name,
              fallbackColor: Color(m.color),
            ),
            title: Text(
              m.uid == world.me?.uid ? '${m.name} (sen)' : m.name,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: m.uid == clan.leaderUid ? const Text('Lider') : null,
            trailing: m.uid == clan.leaderUid
                ? const Icon(
                    Icons.emoji_events,
                    color: Colors.amber,
                    semanticLabel: 'Lider',
                  )
                : null,
          ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            onPressed: () => _leave(context),
            icon: const Icon(Icons.logout),
            label: const Text('Klandan ayrıl'),
          ),
        ),
      ],
    );
  }
}

class _UpperCase extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => newValue.copyWith(text: newValue.text.toUpperCase());
}
