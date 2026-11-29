import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../state/game_controller.dart';
import '../widgets/color_picker.dart';
import '../widgets/profile_identity.dart';

/// İlk açılışta ve ayarlarda: fatih adı ve bölge rengi seçimi.
class ProfileSetupScreen extends StatefulWidget {
  const ProfileSetupScreen({super.key, this.editing = false});

  final bool editing;

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  late final TextEditingController _name;
  late int _color;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = context.read<GameController>().player;
    _name = TextEditingController(text: p?.name ?? '');
    _color = p?.color ?? freeColors.first;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _valid =>
      _name.text.trim().length >= 3 && _name.text.trim().length <= 20;

  Future<void> _save() async {
    setState(() => _saving = true);
    await context.read<GameController>().createProfile(_name.text, _color);
    if (mounted && widget.editing) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: widget.editing ? AppBar(title: const Text('Profil')) : null,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (!widget.editing) ...[
              const SizedBox(height: 32),
              Icon(Icons.flag_rounded, size: 72, color: Color(_color)),
              const SizedBox(height: 16),
              Text(
                'Bölge Fethi',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'Yürü, koş, pedal çevir. Geçtiğin her sokak senin rengine boyansın. '
                'Rakiplerinin bölgesinden geçersen orası artık senin!',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 32),
            ],
            if (widget.editing) ...[
              const ProfileIdentityCard(),
              const SizedBox(height: 24),
            ],
            TextField(
              controller: _name,
              maxLength: 20,
              decoration: const InputDecoration(
                labelText: 'Fatih adın',
                hintText: 'ör. Sabah Koşucusu',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            Text('Bölge rengin', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            ColorPicker(
              selected: _color,
              onSelected: (c) => setState(() => _color = c),
            ),
            const SizedBox(height: 32),
            FilledButton(
              onPressed: _valid && !_saving ? _save : null,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(widget.editing ? 'Kaydet' : 'Fethe başla'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
