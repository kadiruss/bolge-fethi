import 'package:firebase_core/firebase_core.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/firestore_game_repository.dart';
import 'data/game_repository.dart';
import 'data/local_game_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('tr_TR');
  Intl.defaultLocale = 'tr_TR';
  runApp(BolgeFethiApp(repo: await _createRepository()));
}

/// Firebase yapılandırılmışsa (google-services.json) çevrimiçi mod,
/// değilse cihazda çalışan demo mod.
Future<GameRepository> _createRepository() async {
  try {
    await Firebase.initializeApp();
    return FirestoreGameRepository();
  } catch (e) {
    debugPrint('Firebase yok, demo moduna geçiliyor: $e');
    return LocalGameRepository();
  }
}
