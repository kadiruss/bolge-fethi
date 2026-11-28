import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../state/game_controller.dart';
import '../screens/pro_screen.dart';

/// Renk seçici. Pro renkler ücretsiz kullanıcıda kilitli görünür.
class ColorPicker extends StatelessWidget {
  const ColorPicker({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final isPro = context.watch<GameController>().isPro;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final c in [...freeColors, ...proColors])
          _swatch(context, c, locked: !isPro && proColors.contains(c)),
      ],
    );
  }

  Widget _swatch(BuildContext context, int color, {required bool locked}) {
    final isSelected = color == selected;
    return Semantics(
      button: true,
      selected: isSelected,
      label: locked ? 'Pro renk, kilitli' : 'Renk',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => locked ? ProScreen.open(context) : onSelected(color),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: Color(color).withValues(alpha: locked ? 0.35 : 1),
            shape: BoxShape.circle,
            border: Border.all(
              width: isSelected ? 4 : 1,
              color: isSelected
                  ? Theme.of(context).colorScheme.onSurface
                  : Colors.black26,
            ),
          ),
          child: locked
              ? const Icon(Icons.lock, size: 18, color: Colors.white)
              : isSelected
              ? const Icon(Icons.check, color: Colors.white)
              : null,
        ),
      ),
    );
  }
}
