import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/models.dart';
import '../../state/game_controller.dart';
import '../../state/world_controller.dart';
import '../ui_utils.dart';
import '../widgets/flag_widget.dart';
import 'pro_screen.dart';

/// Bayrak paleti: oyun renkleri + temel bayrak renkleri.
const flagPalette = <int>[
  0xFFFFFFFF,
  0xFF000000,
  0xFFE30A17, // al
  0xFFFFC107, // altın
  ...freeColors,
  ...proColors,
];

/// Bayrak düzenleyici. [pickMode] açıksa kaydetmez, seçilen bayrağı
/// `Navigator.pop` ile döner (ör. klan kurarken).
class FlagEditorScreen extends StatefulWidget {
  const FlagEditorScreen({super.key, this.initial, this.pickMode = false});

  final FlagSpec? initial;
  final bool pickMode;

  /// Kendi bayrağını düzenle ve kaydet.
  static Future<void> open(BuildContext context) => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => const FlagEditorScreen()),
  );

  /// Bayrak seç (kaydetmez).
  static Future<FlagSpec?> pick(BuildContext context, {FlagSpec? initial}) =>
      Navigator.push<FlagSpec>(
        context,
        MaterialPageRoute(
          builder: (_) => FlagEditorScreen(initial: initial, pickMode: true),
        ),
      );

  @override
  State<FlagEditorScreen> createState() => _FlagEditorScreenState();
}

class _FlagEditorScreenState extends State<FlagEditorScreen> {
  late FlagSpec _flag;
  int _slot = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final world = context.read<WorldController>();
    final player = world.me ?? context.read<GameController>().player;
    _flag = widget.initial ?? player?.effectiveFlag ?? const FlagSpec();
  }

  void _setColor(int color) {
    final colors = [..._flag.colors];
    colors[_slot] = color;
    setState(() => _flag = _flag.copyWith(colors: colors));
  }

  Future<void> _save(bool isPro) async {
    if (_flag.requiresPro && !isPro) {
      await ProScreen.open(context);
      return;
    }
    if (widget.pickMode) {
      Navigator.pop(context, _flag);
      return;
    }
    setState(() => _saving = true);
    try {
      await context.read<WorldController>().saveFlag(_flag);
      if (!mounted) return;
      showSnack(context, 'Bayrağın kaydedildi');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showSnack(context, 'Kaydedilemedi: ${friendlyError(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isPro = context.watch<GameController>().isPro;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.pickMode ? 'Klan bayrağı' : 'Bayrağın'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Center(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(16),
              ),
              child: FlagWidget(
                _flag,
                key: const ValueKey('flag-preview'),
                width: 180,
                waving: true,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('Desen', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final p in [
                ...FlagSpec.freePatterns,
                ...FlagSpec.proPatterns,
              ])
                _OptionTile(
                  key: ValueKey('pattern-$p'),
                  label: flagPatternLabels[p] ?? p,
                  selected: _flag.pattern == p,
                  locked: !isPro && FlagSpec.proPatterns.contains(p),
                  onTap: () =>
                      setState(() => _flag = _flag.copyWith(pattern: p)),
                  child: FlagWidget(
                    _flag.copyWith(pattern: p, emblem: 'none'),
                    width: 54,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Text('Renkler', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    key: ValueKey('slot-$i'),
                    avatar: CircleAvatar(
                      backgroundColor: Color(_flag.colors[i]),
                      radius: 9,
                    ),
                    label: Text('Renk ${i + 1}'),
                    selected: _slot == i,
                    onSelected: (_) => setState(() => _slot = i),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in flagPalette)
                _Swatch(
                  key: ValueKey('color-$c'),
                  color: c,
                  selected: _flag.colors[_slot] == c,
                  onTap: () => _setColor(c),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Text('Amblem', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in [...FlagSpec.freeEmblems, ...FlagSpec.proEmblems])
                _OptionTile(
                  key: ValueKey('emblem-$e'),
                  label: flagEmblemLabels[e] ?? e,
                  selected: _flag.emblem == e,
                  locked: !isPro && FlagSpec.proEmblems.contains(e),
                  onTap: () =>
                      setState(() => _flag = _flag.copyWith(emblem: e)),
                  child: SizedBox(
                    width: 54,
                    height: 36,
                    child: Icon(
                      flagEmblemIcons[e] ?? Icons.block,
                      size: 28,
                      color: e == 'none'
                          ? theme.colorScheme.outline
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 28),
          if (_flag.requiresPro && !isPro)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '⭐ Bu desen veya amblem Pro\'ya özel.',
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          FilledButton.icon(
            onPressed: _saving ? null : () => _save(isPro),
            icon: Icon(_flag.requiresPro && !isPro ? Icons.lock : Icons.check),
            label: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _flag.requiresPro && !isPro
                    ? 'Pro\'ya geç'
                    : widget.pickMode
                    ? 'Bu bayrağı seç'
                    : 'Kaydet',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Seçilebilir kart; Pro'ya özelse kilit gösterir ve Pro ekranını açar.
class _OptionTile extends StatelessWidget {
  const _OptionTile({
    super.key,
    required this.label,
    required this.selected,
    required this.locked,
    required this.onTap,
    required this.child,
  });

  final String label;
  final bool selected;
  final bool locked;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: locked ? '$label, Pro, kilitli' : label,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: locked ? () => ProScreen.open(context) : onTap,
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              width: selected ? 3 : 1,
              color: selected ? scheme.primary : scheme.outlineVariant,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  Opacity(opacity: locked ? 0.4 : 1, child: child),
                  if (locked)
                    const Icon(Icons.lock, size: 18, color: Colors.amber),
                ],
              ),
              const SizedBox(height: 4),
              Text(label, style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    super.key,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final int color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Color(color);
    return Semantics(
      button: true,
      selected: selected,
      label: 'Renk',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: c,
            shape: BoxShape.circle,
            border: Border.all(
              width: selected ? 4 : 1,
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : Colors.black26,
            ),
          ),
          child: selected
              ? Icon(
                  Icons.check,
                  size: 18,
                  color: c.computeLuminance() > 0.5
                      ? Colors.black87
                      : Colors.white,
                )
              : null,
        ),
      ),
    );
  }
}
