import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';

/// Amblem anahtarı → Material ikonu. Bkz. DESIGN.md §7.
const flagEmblemIcons = <String, IconData>{
  'star': Icons.star,
  'crescent': Icons.nightlight_round,
  'sun': Icons.wb_sunny,
  'bolt': Icons.bolt,
  'crown': Icons.emoji_events,
  'shield': Icons.shield,
  'wolf': Icons.pets,
  'eagle': Icons.flutter_dash,
  'lion': Icons.cruelty_free,
  'tree': Icons.park,
  'mountain': Icons.terrain,
  'wave': Icons.waves,
  'fire': Icons.local_fire_department,
  'anchor': Icons.anchor,
  'heart': Icons.favorite,
};

/// Desen anahtarı → Türkçe ad.
const flagPatternLabels = <String, String>{
  'solid': 'Düz',
  'horizontal': 'Yatay',
  'vertical': 'Dikey',
  'diagonal': 'Çapraz',
  'cross': 'Haç',
  'chevron': 'Ok',
  'stripes': 'Çizgili',
  'quarters': 'Dörtlü',
};

/// Amblem anahtarı → Türkçe ad.
const flagEmblemLabels = <String, String>{
  'none': 'Yok',
  'star': 'Yıldız',
  'crescent': 'Hilal',
  'sun': 'Güneş',
  'bolt': 'Şimşek',
  'crown': 'Taç',
  'shield': 'Kalkan',
  'wolf': 'Kurt',
  'eagle': 'Kartal',
  'lion': 'Aslan',
  'tree': 'Ağaç',
  'mountain': 'Dağ',
  'wave': 'Dalga',
  'fire': 'Ateş',
  'anchor': 'Çapa',
  'heart': 'Kalp',
};

/// Oyuncu/klan bayrağı. En-boy oranı 3:2.
class FlagWidget extends StatefulWidget {
  const FlagWidget(
    this.spec, {
    super.key,
    this.width = 48,
    this.waving = false,
  });

  final FlagSpec spec;
  final double width;

  /// Hafif dalgalanma animasyonu.
  final bool waving;

  @override
  State<FlagWidget> createState() => _FlagWidgetState();
}

class _FlagWidgetState extends State<FlagWidget>
    with SingleTickerProviderStateMixin {
  AnimationController? _wave;

  @override
  void initState() {
    super.initState();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(FlagWidget old) {
    super.didUpdateWidget(old);
    if (old.waving != widget.waving) _syncAnimation();
  }

  void _syncAnimation() {
    if (widget.waving) {
      _wave ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1800),
      )..repeat();
    } else {
      _wave?.dispose();
      _wave = null;
    }
  }

  @override
  void dispose() {
    _wave?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = Size(widget.width, widget.width * 2 / 3);
    final label = flagEmblemLabels[widget.spec.emblem];
    return Semantics(
      image: true,
      label:
          'Bayrak: ${flagPatternLabels[widget.spec.pattern] ?? ''}'
          '${label != null && widget.spec.emblem != 'none' ? ', $label' : ''}',
      child: SizedBox.fromSize(
        size: size,
        child: _wave == null
            ? CustomPaint(painter: FlagPainter(widget.spec))
            : AnimatedBuilder(
                animation: _wave!,
                builder: (_, _) => CustomPaint(
                  painter: FlagPainter(widget.spec, phase: _wave!.value),
                ),
              ),
      ),
    );
  }
}

/// Bayrağı çizer. [phase] null değilse dalgalı çizer (0..1).
class FlagPainter extends CustomPainter {
  FlagPainter(this.spec, {this.phase});

  final FlagSpec spec;
  final double? phase;

  List<Color> get _c {
    final cs = spec.colors.length == 3 ? spec.colors : const FlagSpec().colors;
    return [for (final c in cs) Color(c)];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = Radius.circular(math.max(1, size.width * 0.04));
    final p = phase;
    if (p == null) {
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(rect, radius));
      _paintFlat(canvas, size);
      canvas.restore();
      _paintBorder(canvas, rect, radius);
      return;
    }
    // Dalga: bayrağı dikey dilimlere bölüp her dilimi sinüsle kaydır.
    const slices = 16;
    final amp = size.height * 0.05;
    final sliceW = size.width / slices;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, radius));
    for (var i = 0; i < slices; i++) {
      final x = i * sliceW;
      final t = i / slices;
      // Direğe yakın taraf daha az dalgalanır.
      final dy = math.sin((t * 2 + p) * 2 * math.pi) * amp * t;
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(x, 0, sliceW + 0.6, size.height));
      canvas.translate(0, dy);
      _paintFlat(canvas, size);
      final shade = math.cos((t * 2 + p) * 2 * math.pi) * 0.12 * t;
      canvas.drawRect(
        Rect.fromLTWH(x, -amp, sliceW + 0.6, size.height + 2 * amp),
        Paint()
          ..color = (shade > 0 ? Colors.white : Colors.black).withValues(
            alpha: shade.abs(),
          ),
      );
      canvas.restore();
    }
    canvas.restore();
    _paintBorder(canvas, rect, radius);
  }

  void _paintBorder(Canvas canvas, Rect rect, Radius radius) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(0.25), radius),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..color = Colors.black26,
    );
  }

  void _paintFlat(Canvas canvas, Size size) {
    final c = _c;
    final w = size.width;
    final h = size.height;
    Paint fill(Color color) => Paint()..color = color;
    Color center = c[0];

    switch (spec.pattern) {
      case 'horizontal':
        for (var i = 0; i < 3; i++) {
          canvas.drawRect(
            Rect.fromLTWH(0, h * i / 3, w, h / 3 + 0.5),
            fill(c[i]),
          );
        }
        center = c[1];
      case 'vertical':
        for (var i = 0; i < 3; i++) {
          canvas.drawRect(
            Rect.fromLTWH(w * i / 3, 0, w / 3 + 0.5, h),
            fill(c[i]),
          );
        }
        center = c[1];
      case 'diagonal':
        canvas.drawRect(Offset.zero & size, fill(c[2]));
        canvas.drawPath(
          Path()
            ..moveTo(0, 0)
            ..lineTo(w, 0)
            ..lineTo(0, h)
            ..close(),
          fill(c[0]),
        );
        canvas.drawLine(
          Offset(w, 0),
          Offset(0, h),
          Paint()
            ..color = c[1]
            ..strokeWidth = h * 0.22,
        );
        center = c[1];
      case 'cross':
        canvas.drawRect(Offset.zero & size, fill(c[0]));
        final cx = w * 0.38;
        final outer = h * 0.26;
        final inner = h * 0.12;
        canvas.drawRect(
          Rect.fromLTWH(0, (h - outer) / 2, w, outer),
          fill(c[1]),
        );
        canvas.drawRect(Rect.fromLTWH(cx - outer / 2, 0, outer, h), fill(c[1]));
        canvas.drawRect(
          Rect.fromLTWH(0, (h - inner) / 2, w, inner),
          fill(c[2]),
        );
        canvas.drawRect(Rect.fromLTWH(cx - inner / 2, 0, inner, h), fill(c[2]));
        center = c[0];
      case 'chevron':
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h / 2 + 0.5), fill(c[1]));
        canvas.drawRect(Rect.fromLTWH(0, h / 2, w, h / 2), fill(c[2]));
        canvas.drawPath(
          Path()
            ..moveTo(0, 0)
            ..lineTo(w * 0.42, h / 2)
            ..lineTo(0, h)
            ..close(),
          fill(c[0]),
        );
        center = c[1];
      case 'stripes':
        const n = 7;
        for (var i = 0; i < n; i++) {
          canvas.drawRect(
            Rect.fromLTWH(0, h * i / n, w, h / n + 0.5),
            fill(i.isEven ? c[0] : c[1]),
          );
        }
        canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.4, h * 4 / n), fill(c[2]));
        center = c[1];
      case 'quarters':
        canvas.drawRect(
          Rect.fromLTWH(0, 0, w / 2 + 0.5, h / 2 + 0.5),
          fill(c[0]),
        );
        canvas.drawRect(
          Rect.fromLTWH(w / 2, 0, w / 2, h / 2 + 0.5),
          fill(c[1]),
        );
        canvas.drawRect(
          Rect.fromLTWH(0, h / 2, w / 2 + 0.5, h / 2),
          fill(c[1]),
        );
        canvas.drawRect(Rect.fromLTWH(w / 2, h / 2, w / 2, h / 2), fill(c[0]));
        // Ortada amblem için yuvarlak zemin.
        canvas.drawCircle(Offset(w / 2, h / 2), h * 0.3, fill(c[2]));
        center = c[2];
      default: // solid
        canvas.drawRect(Offset.zero & size, fill(c[0]));
        center = c[0];
    }
    _paintEmblem(canvas, size, center, c);
  }

  void _paintEmblem(Canvas canvas, Size size, Color background, List<Color> c) {
    final icon = flagEmblemIcons[spec.emblem];
    if (icon == null) return;
    final color = emblemColor(background, c);
    final fontSize = size.height * 0.5;
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontSize: fontSize,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: color,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset((size.width - tp.width) / 2, (size.height - tp.height) / 2),
    );
  }

  /// Arka plana en çok zıtlık veren renk (bayrağın kendi renkleri öncelikli).
  static Color emblemColor(Color background, List<Color> palette) {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
    }

    var best = palette.first;
    var bestC = 0.0;
    for (final p in palette) {
      final k = contrast(p, background);
      if (k > bestC) {
        best = p;
        bestC = k;
      }
    }
    if (bestC >= 2.2) return best;
    return background.computeLuminance() > 0.45 ? Colors.black87 : Colors.white;
  }

  @override
  bool shouldRepaint(FlagPainter old) => old.spec != spec || old.phase != phase;
}

/// Harita işaretçileri için direkli küçük bayrak.
class FlagPin extends StatelessWidget {
  const FlagPin(this.spec, {super.key, this.height = 34});

  final FlagSpec spec;
  final double height;

  @override
  Widget build(BuildContext context) {
    final flagW = height * 0.75;
    final poleW = math.max(1.5, height * 0.06);
    return SizedBox(
      width: flagW + poleW,
      height: height,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: Container(
              width: poleW,
              decoration: BoxDecoration(
                color: const Color(0xFF5D4037),
                borderRadius: BorderRadius.circular(poleW),
                boxShadow: const [
                  BoxShadow(blurRadius: 2, color: Colors.black38),
                ],
              ),
            ),
          ),
          Positioned(
            left: poleW,
            top: height * 0.04,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                boxShadow: [BoxShadow(blurRadius: 3, color: Colors.black26)],
              ),
              child: FlagWidget(spec, width: flagW),
            ),
          ),
        ],
      ),
    );
  }
}
