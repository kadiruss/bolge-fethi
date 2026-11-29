import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../state/game_controller.dart';
import '../../state/world_controller.dart';
import '../screens/flag_editor_screen.dart';
import '../ui_utils.dart';
import 'avatar.dart';
import 'flag_widget.dart';

/// Profil fotoğrafı + bayrak kartı: "Fotoğraf seç" ve "Bayrağını düzenle".
class ProfileIdentityCard extends StatefulWidget {
  const ProfileIdentityCard({super.key, this.picker});

  /// Testlerde sahte seçici vermek için.
  final ImagePicker? picker;

  @override
  State<ProfileIdentityCard> createState() => _ProfileIdentityCardState();
}

class _ProfileIdentityCardState extends State<ProfileIdentityCard> {
  bool _uploading = false;

  Future<void> _pickPhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Galeriden seç'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Fotoğraf çek'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    final world = context.read<WorldController>();
    try {
      final file = await (widget.picker ?? ImagePicker()).pickImage(
        source: source,
        maxWidth: 1024,
      );
      if (file == null) return;
      setState(() => _uploading = true);
      final bytes = await file.readAsBytes();
      await world.uploadPhoto(bytes);
      if (mounted) showSnack(context, 'Fotoğrafın güncellendi');
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Fotoğraf yüklenemedi: ${friendlyError(e)}');
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final world = context.watch<WorldController>();
    final player = world.me ?? context.watch<GameController>().player;
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                PlayerAvatar(
                  player?.visiblePhotoUrl,
                  name: player?.name,
                  fallbackColor: player == null ? null : Color(player.color),
                  radius: 36,
                ),
                if (_uploading) const CircularProgressIndicator(),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (player != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          FlagWidget(player.effectiveFlag, width: 36),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              player.clanTag == null
                                  ? player.name
                                  : '${player.name} [${player.clanTag}]',
                              style: theme.textTheme.titleMedium,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (player?.photoHidden ?? false)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        'Fotoğrafın şikayetler nedeniyle gizlendi.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _uploading ? null : _pickPhoto,
                        icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                        label: const Text('Fotoğraf seç'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => FlagEditorScreen.open(context),
                        icon: const Icon(Icons.flag_outlined, size: 18),
                        label: const Text('Bayrağını düzenle'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
