import 'dart:async';

import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../services/subscription_service.dart';
import '../../state/game_controller.dart';

/// Pro abonelik satış ekranı (paywall).
class ProScreen extends StatefulWidget {
  const ProScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.push(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const ProScreen(),
    ),
  );

  static const features = [
    (Icons.block, 'Reklamsız', 'Haritada ve koşuda hiç reklam yok.'),
    (
      Icons.route,
      'Sınırsız rota geçmişi',
      'Tüm koşuların, rotaların haritada.',
    ),
    (
      Icons.leaderboard,
      'Tam sıralama',
      'İlk 100 ve haftalık rekabetin tamamı.',
    ),
    (Icons.palette, '12 özel renk', 'Bölgeni şehirde fark edilir kıl.'),
    (
      Icons.workspace_premium,
      'Pro rozeti',
      'Sıralamada ve profilinde altın rozet.',
    ),
    (
      Icons.savings,
      '+%25 altın geliri',
      'Simge yapılarından her saat daha fazla altın.',
    ),
    (Icons.fort, '6 kule hakkı (ücretsiz 3)', 'Daha çok yapıyı kuleyle koru.'),
    (
      Icons.groups,
      'Klan kurma',
      'Arkadaşlarınla klan kur, şehri birlikte fethet.',
    ),
    (
      Icons.flag,
      'Özel bayrak desen ve amblemleri',
      'Haç, ok, çizgili, dörtlü desenler ve kartal, aslan gibi amblemler.',
    ),
  ];

  @override
  State<ProScreen> createState() => _ProScreenState();
}

class _ProScreenState extends State<ProScreen> {
  StreamSubscription<String>? _errors;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _errors = context.read<SubscriptionService>().errors.listen((e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e)));
    });
  }

  @override
  void dispose() {
    _errors?.cancel();
    super.dispose();
  }

  Future<void> _buy(ProductDetails p) async {
    setState(() => _busy = true);
    try {
      await context.read<SubscriptionService>().buy(p);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Satın alma başlatılamadı: $e')));
      }
    }
  }

  Future<void> _activateDemo() async {
    final game = context.read<GameController>();
    await game.repo.verifyProPurchase(productId: 'demo', purchaseToken: 'demo');
    game.applyProStatus(true);
  }

  @override
  Widget build(BuildContext context) {
    final game = context.watch<GameController>();
    final subs = context.read<SubscriptionService>();
    final theme = Theme.of(context);

    if (game.isPro) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.workspace_premium,
                size: 80,
                color: Colors.amber,
              ),
              const SizedBox(height: 16),
              Text('Pro aktif!', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 8),
              const Text('Desteğin için teşekkürler. İyi fetihler!'),
            ],
          ),
        ),
      );
    }

    final yearly = subs.products
        .where((p) => p.id == SubscriptionService.yearlyId)
        .firstOrNull;
    final monthly = subs.products
        .where((p) => p.id == SubscriptionService.monthlyId)
        .firstOrNull;

    return Scaffold(
      appBar: AppBar(title: const Text('Bölge Fethi Pro')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Icon(Icons.workspace_premium, size: 64, color: Colors.amber),
          const SizedBox(height: 8),
          Text(
            'Şehrin hakimi ol',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 20),
          for (final (icon, title, sub) in ProScreen.features)
            ListTile(
              leading: Icon(icon, color: theme.colorScheme.primary),
              title: Text(title),
              subtitle: Text(sub),
            ),
          const SizedBox(height: 20),
          if (yearly != null)
            _PlanButton(
              title: 'Yıllık · ${yearly.price}',
              subtitle: 'En avantajlı plan',
              highlighted: true,
              onPressed: _busy ? null : () => _buy(yearly),
            ),
          if (monthly != null)
            _PlanButton(
              title: 'Aylık · ${monthly.price}',
              subtitle: 'İstediğin zaman iptal et',
              onPressed: _busy ? null : () => _buy(monthly),
            ),
          if (subs.products.isEmpty) ...[
            Text(
              subs.storeAvailable
                  ? 'Abonelik planları yüklenemedi. Play Console\'da '
                        '"${SubscriptionService.monthlyId}" ve "${SubscriptionService.yearlyId}" '
                        'ürünlerinin tanımlı olduğundan emin ol.'
                  : 'Google Play mağazasına ulaşılamadı.',
              textAlign: TextAlign.center,
            ),
            if (!game.repo.isOnline) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _activateDemo,
                child: const Text('Demo: Pro\'yu ücretsiz dene'),
              ),
            ],
          ],
          const SizedBox(height: 8),
          TextButton(
            onPressed: subs.storeAvailable ? subs.restore : null,
            child: const Text('Satın alımları geri yükle'),
          ),
          Text(
            'Abonelik, iptal edilmediği sürece otomatik yenilenir. '
            'Google Play > Abonelikler bölümünden istediğin zaman iptal edebilirsin.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _PlanButton extends StatelessWidget {
  const _PlanButton({
    required this.title,
    required this.subtitle,
    required this.onPressed,
    this.highlighted = false,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onPressed;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final child = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          Text(subtitle),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: highlighted
          ? FilledButton(onPressed: onPressed, child: child)
          : OutlinedButton(onPressed: onPressed, child: child),
    );
  }
}
