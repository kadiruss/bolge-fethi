import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../state/game_controller.dart';
import '../widgets/profile_identity.dart';
import 'clan_screen.dart';
import 'profile_setup_screen.dart';
import 'pro_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final game = context.watch<GameController>();
    return Scaffold(
      appBar: AppBar(title: const Text('Ayarlar')),
      body: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: ProfileIdentityCard(),
          ),
          ListTile(
            leading: CircleAvatar(backgroundColor: Color(game.player!.color)),
            title: Text(game.player!.name),
            subtitle: const Text('Ad ve rengi değiştir'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const ProfileSetupScreen(editing: true),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.groups_outlined),
            title: const Text('Klan'),
            subtitle: const Text('Klan kur, davet koduyla katıl'),
            onTap: () => ClanScreen.open(context),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.shield_outlined),
            title: const Text('Gizli bölge (ev konumu)'),
            subtitle: Text(
              game.privacyZone == null
                  ? 'Kapalı. Evinin çevresi haritada görünebilir.'
                  : 'Açık: 250 m çevresinde hücre fethedilmez ve paylaşılmaz.',
            ),
            trailing: game.privacyZone == null
                ? FilledButton.tonal(
                    onPressed: game.setPrivacyZoneHere,
                    child: const Text('Buraya kur'),
                  )
                : TextButton(
                    onPressed: game.clearPrivacyZone,
                    child: const Text('Kaldır'),
                  ),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.workspace_premium),
            title: Text(game.isPro ? 'Pro aktif' : 'Pro\'ya geç'),
            onTap: () => ProScreen.open(context),
          ),
          ListTile(
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('Mod'),
            subtitle: Text(
              game.repo.isOnline
                  ? 'Çevrimiçi (çok oyunculu)'
                  : 'Demo (veriler bu cihazda, rakipler bot)',
            ),
          ),
        ],
      ),
    );
  }
}
