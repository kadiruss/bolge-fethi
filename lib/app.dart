import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'data/game_repository.dart';
import 'services/ads_service.dart';
import 'services/location_service.dart';
import 'services/motion_service.dart';
import 'services/notification_service.dart';
import 'services/subscription_service.dart';
import 'state/game_controller.dart';
import 'state/world_controller.dart';
import 'ui/screens/map_screen.dart';
import 'ui/screens/profile_setup_screen.dart';

class BolgeFethiApp extends StatefulWidget {
  const BolgeFethiApp({super.key, required this.repo, this.location, this.ads});

  final GameRepository repo;

  /// Testlerde sahte konum vermek için.
  final LocationService? location;

  /// Testlerde reklamları kapatmak için.
  final AdsService? ads;

  @override
  State<BolgeFethiApp> createState() => _BolgeFethiAppState();
}

class _BolgeFethiAppState extends State<BolgeFethiApp> {
  late final GameController game;
  late final WorldController world;
  late final SubscriptionService subscriptions;
  late final AdsService ads = widget.ads ?? AdsService();
  String? _worldUid;
  final notifications = NotificationService();

  @override
  void initState() {
    super.initState();
    final location = widget.location ?? LocationService();
    game = GameController(
      repo: widget.repo,
      location: location,
      // Testlerde sahte konum verilince hareket sensörleri kullanılmaz.
      motion: widget.location == null ? MotionService() : null,
    )..init();
    world = WorldController(repo: widget.repo, location: location);
    game.addListener(_maybeInitWorld);
    subscriptions = SubscriptionService(
      verify: (productId, token) => widget.repo.verifyProPurchase(
        productId: productId,
        purchaseToken: token,
      ),
    );
    subscriptions.proChanges.listen(game.applyProStatus);
    subscriptions.init().catchError((Object _) {});
    ads.init();
  }

  /// Oturum açılınca dünya katmanını bir kez başlatır. Başarısız olursa
  /// (sunucu yok, henüz hazır değil) v1 hücre/koşu akışı çalışmaya devam eder.
  Future<void> _maybeInitWorld() async {
    final uid = game.uid;
    if (uid == null || uid == _worldUid) return;
    _worldUid = uid;
    try {
      await world.init(uid);
    } catch (e) {
      debugPrint('Dünya katmanı başlatılamadı: $e');
    }
    // "Kulen saldırı altında!" bildirimleri: jetonu kaydet, ön planda gelen
    // bildirimi harita mesajı olarak göster. Demo modunda hiçbir şey yapmaz.
    try {
      if (await notifications.init(widget.repo, uid)) {
        notifications.messages.listen(world.announce);
      }
    } catch (e) {
      debugPrint('Bildirimler başlatılamadı: $e');
    }
  }

  @override
  void dispose() {
    game.removeListener(_maybeInitWorld);
    notifications.dispose();
    world.dispose();
    game.dispose();
    subscriptions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: game),
        ChangeNotifierProvider.value(value: world),
        Provider.value(value: subscriptions),
        Provider.value(value: ads),
      ],
      child: MaterialApp(
        title: 'Bölge Fethi',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorSchemeSeed: const Color(0xFF1E88E5),
          useMaterial3: true,
        ),
        darkTheme: ThemeData(
          colorSchemeSeed: const Color(0xFF1E88E5),
          brightness: Brightness.dark,
          useMaterial3: true,
        ),
        home: const _Gate(),
      ),
    );
  }
}

class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    final game = context.watch<GameController>();
    if (game.loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (game.uid == null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              game.error ?? 'Bir hata oluştu.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    if (game.needsProfile) return const ProfileSetupScreen();
    return const MapScreen();
  }
}
