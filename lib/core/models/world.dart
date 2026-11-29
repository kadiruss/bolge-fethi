import 'package:latlong2/latlong.dart';

import '../economy/rules.dart';

/// Simge yapı değer seviyesi.
enum LandmarkTier {
  local,
  historic,
  legendary;

  static LandmarkTier parse(String? s) =>
      LandmarkTier.values.firstWhere((t) => t.name == s, orElse: () => local);

  String get label => switch (this) {
    local => 'Yerel',
    historic => 'Tarihi',
    legendary => 'Efsanevi',
  };
}

/// Kişisel bayrak: desen + 3 renk + amblem. Bkz. DESIGN.md §7.
class FlagSpec {
  const FlagSpec({
    this.pattern = 'solid',
    this.colors = const [0xFF1E88E5, 0xFFFFFFFF, 0xFFE53935],
    this.emblem = 'none',
  });

  static const freePatterns = ['solid', 'horizontal', 'vertical', 'diagonal'];
  static const proPatterns = ['cross', 'chevron', 'stripes', 'quarters'];
  static const freeEmblems = [
    'none',
    'star',
    'crescent',
    'sun',
    'bolt',
    'crown',
    'shield',
    'wolf',
  ];
  static const proEmblems = [
    'eagle',
    'lion',
    'tree',
    'mountain',
    'wave',
    'fire',
    'anchor',
    'heart',
  ];

  final String pattern;

  /// Tam 3 ARGB renk.
  final List<int> colors;
  final String emblem;

  bool get requiresPro =>
      proPatterns.contains(pattern) || proEmblems.contains(emblem);

  FlagSpec copyWith({String? pattern, List<int>? colors, String? emblem}) =>
      FlagSpec(
        pattern: pattern ?? this.pattern,
        colors: colors ?? this.colors,
        emblem: emblem ?? this.emblem,
      );

  Map<String, dynamic> toMap() => {
    'pattern': pattern,
    'colors': colors,
    'emblem': emblem,
  };

  static FlagSpec? fromMap(Object? m) {
    if (m is! Map) return null;
    final colors = (m['colors'] as List?)
        ?.map((e) => (e as num).toInt())
        .toList();
    return FlagSpec(
      pattern: m['pattern'] as String? ?? 'solid',
      colors: colors != null && colors.length == 3
          ? colors
          : const FlagSpec().colors,
      emblem: m['emblem'] as String? ?? 'none',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FlagSpec &&
      other.pattern == pattern &&
      other.emblem == emblem &&
      other.colors.length == colors.length &&
      [for (var i = 0; i < colors.length; i++) other.colors[i] == colors[i]]
          .every((x) => x);

  @override
  int get hashCode => Object.hash(pattern, emblem, Object.hashAll(colors));
}

/// Simge yapı üzerindeki kule.
class Tower {
  const Tower({
    required this.builderUid,
    required this.builtAt,
    required this.cost,
  });

  final String builderUid;
  final DateTime builtAt;
  final int cost;

  int level(DateTime now) => GameRules.towerLevel(now.difference(builtAt));

  Map<String, dynamic> toMap() => {
    'builderUid': builderUid,
    'builtAt': builtAt.millisecondsSinceEpoch,
    'cost': cost,
  };

  static Tower? fromMap(Object? m) {
    if (m is! Map) return null;
    return Tower(
      builderUid: m['builderUid'] as String,
      builtAt: _date(m['builtAt'])!,
      cost: (m['cost'] as num).toInt(),
    );
  }
}

/// Devam eden kuşatma.
class Siege {
  const Siege({
    required this.attackerUid,
    this.attackerClanId,
    required this.startedAt,
    required this.lastTickAt,
    this.progressSec = 0,
    this.participants = const {},
    this.defenders = const {},
  });

  final String attackerUid;
  final String? attackerClanId;
  final DateTime startedAt;
  final DateTime lastTickAt;
  final int progressSec;

  /// uid → son ping zamanı.
  final Map<String, DateTime> participants;
  final Map<String, DateTime> defenders;

  int activeAttackers(DateTime now) => _active(participants, now);
  int activeDefenders(DateTime now) => _active(defenders, now);

  static int _active(Map<String, DateTime> m, DateTime now) => m.values
      .where((t) => now.difference(t) <= GameRules.presenceTimeout)
      .length;

  Map<String, dynamic> toMap() => {
    'attackerUid': attackerUid,
    'attackerClanId': attackerClanId,
    'startedAt': startedAt.millisecondsSinceEpoch,
    'lastTickAt': lastTickAt.millisecondsSinceEpoch,
    'progressSec': progressSec,
    'participants': {
      for (final e in participants.entries)
        e.key: e.value.millisecondsSinceEpoch,
    },
    'defenders': {
      for (final e in defenders.entries) e.key: e.value.millisecondsSinceEpoch,
    },
  };

  Siege copyWith({
    String? attackerUid,
    Object? attackerClanId = _unset,
    DateTime? startedAt,
    DateTime? lastTickAt,
    int? progressSec,
    Map<String, DateTime>? participants,
    Map<String, DateTime>? defenders,
  }) => Siege(
    attackerUid: attackerUid ?? this.attackerUid,
    attackerClanId: identical(attackerClanId, _unset)
        ? this.attackerClanId
        : attackerClanId as String?,
    startedAt: startedAt ?? this.startedAt,
    lastTickAt: lastTickAt ?? this.lastTickAt,
    progressSec: progressSec ?? this.progressSec,
    participants: participants ?? this.participants,
    defenders: defenders ?? this.defenders,
  );

  static Siege? fromMap(Object? m) {
    if (m is! Map) return null;
    Map<String, DateTime> times(Object? x) => x is Map
        ? {for (final e in x.entries) e.key as String: _date(e.value)!}
        : const {};
    return Siege(
      attackerUid: m['attackerUid'] as String,
      attackerClanId: m['attackerClanId'] as String?,
      startedAt: _date(m['startedAt'])!,
      lastTickAt: _date(m['lastTickAt'])!,
      progressSec: (m['progressSec'] as num?)?.toInt() ?? 0,
      participants: times(m['participants']),
      defenders: times(m['defenders']),
    );
  }
}

/// Piramit, Efes, Big Ben, mahalle saat kulesi...
class Landmark {
  const Landmark({
    required this.id,
    required this.name,
    required this.position,
    required this.tier,
    required this.radiusMeters,
    required this.region,
    this.source = 'osm',
    this.ownerUid,
    this.ownerName,
    this.ownerPhotoUrl,
    this.ownerClanId,
    this.ownerClanTag,
    this.ownerFlag,
    this.capturedAt,
    this.incomeSince,
    this.protectedUntil,
    this.tower,
    this.siege,
  });

  final String id;
  final String name;
  final LatLng position;
  final LandmarkTier tier;
  final int radiusMeters;
  final String region;
  final String source;

  final String? ownerUid;
  final String? ownerName;
  final String? ownerPhotoUrl;
  final String? ownerClanId;
  final String? ownerClanTag;
  final FlagSpec? ownerFlag;
  final DateTime? capturedAt;
  final DateTime? incomeSince;
  final DateTime? protectedUntil;
  final Tower? tower;
  final Siege? siege;

  bool isProtected(DateTime now) =>
      protectedUntil != null && now.isBefore(protectedUntil!);

  /// Toplanmayı bekleyen gelir (Pro çarpanı hariç).
  int pendingIncome(DateTime now) => incomeSince == null
      ? 0
      : GameRules.income(tier, now.difference(incomeSince!));

  /// Kopya. Boş bırakılabilir alanlar için açıkça `null` verilebilir
  /// (ör. `copyWith(tower: null)` kuleyi kaldırır).
  Landmark copyWith({
    String? name,
    LatLng? position,
    LandmarkTier? tier,
    int? radiusMeters,
    String? region,
    String? source,
    Object? ownerUid = _unset,
    Object? ownerName = _unset,
    Object? ownerPhotoUrl = _unset,
    Object? ownerClanId = _unset,
    Object? ownerClanTag = _unset,
    Object? ownerFlag = _unset,
    Object? capturedAt = _unset,
    Object? incomeSince = _unset,
    Object? protectedUntil = _unset,
    Object? tower = _unset,
    Object? siege = _unset,
  }) {
    T? pick<T>(Object? v, T? current) =>
        identical(v, _unset) ? current : v as T?;
    return Landmark(
      id: id,
      name: name ?? this.name,
      position: position ?? this.position,
      tier: tier ?? this.tier,
      radiusMeters: radiusMeters ?? this.radiusMeters,
      region: region ?? this.region,
      source: source ?? this.source,
      ownerUid: pick<String>(ownerUid, this.ownerUid),
      ownerName: pick<String>(ownerName, this.ownerName),
      ownerPhotoUrl: pick<String>(ownerPhotoUrl, this.ownerPhotoUrl),
      ownerClanId: pick<String>(ownerClanId, this.ownerClanId),
      ownerClanTag: pick<String>(ownerClanTag, this.ownerClanTag),
      ownerFlag: pick<FlagSpec>(ownerFlag, this.ownerFlag),
      capturedAt: pick<DateTime>(capturedAt, this.capturedAt),
      incomeSince: pick<DateTime>(incomeSince, this.incomeSince),
      protectedUntil: pick<DateTime>(protectedUntil, this.protectedUntil),
      tower: pick<Tower>(tower, this.tower),
      siege: pick<Siege>(siege, this.siege),
    );
  }

  Map<String, dynamic> toMap() => {
    'name': name,
    'lat': position.latitude,
    'lng': position.longitude,
    'tier': tier.name,
    'radiusM': radiusMeters,
    'region': region,
    'source': source,
    'ownerUid': ownerUid,
    'ownerName': ownerName,
    'ownerPhotoUrl': ownerPhotoUrl,
    'ownerClanId': ownerClanId,
    'ownerClanTag': ownerClanTag,
    'ownerFlag': ownerFlag?.toMap(),
    'capturedAt': capturedAt?.millisecondsSinceEpoch,
    'incomeSince': incomeSince?.millisecondsSinceEpoch,
    'protectedUntil': protectedUntil?.millisecondsSinceEpoch,
    'tower': tower?.toMap(),
    'siege': siege?.toMap(),
  };

  factory Landmark.fromMap(String id, Map<String, dynamic> m) {
    final tier = LandmarkTier.parse(m['tier'] as String?);
    return Landmark(
      id: id,
      name: m['name'] as String? ?? '?',
      position: LatLng(
        (m['lat'] as num).toDouble(),
        (m['lng'] as num).toDouble(),
      ),
      tier: tier,
      radiusMeters:
          (m['radiusM'] as num?)?.toInt() ?? GameRules.radiusMeters(tier),
      region: m['region'] as String? ?? '',
      source: m['source'] as String? ?? 'osm',
      ownerUid: m['ownerUid'] as String?,
      ownerName: m['ownerName'] as String?,
      ownerPhotoUrl: m['ownerPhotoUrl'] as String?,
      ownerClanId: m['ownerClanId'] as String?,
      ownerClanTag: m['ownerClanTag'] as String?,
      ownerFlag: FlagSpec.fromMap(m['ownerFlag']),
      capturedAt: _date(m['capturedAt']),
      incomeSince: _date(m['incomeSince']),
      protectedUntil: _date(m['protectedUntil']),
      tower: Tower.fromMap(m['tower']),
      siege: Siege.fromMap(m['siege']),
    );
  }
}

class Clan {
  const Clan({
    required this.id,
    required this.name,
    required this.tag,
    required this.flag,
    required this.leaderUid,
    required this.memberCount,
    required this.inviteCode,
    this.weeklyScore = 0,
    this.scoreWeek = '',
  });

  final String id;
  final String name;
  final String tag;
  final FlagSpec flag;
  final String leaderUid;
  final int memberCount;
  final String inviteCode;

  /// Üyelerin [scoreWeek] haftasındaki toplam puanı (sunucu yazar).
  final int weeklyScore;
  final String scoreWeek;

  int weeklyPointsFor(String week) => scoreWeek == week ? weeklyScore : 0;

  Map<String, dynamic> toMap() => {
    'name': name,
    'tag': tag,
    'flag': flag.toMap(),
    'leaderUid': leaderUid,
    'memberCount': memberCount,
    'inviteCode': inviteCode,
    'weeklyScore': weeklyScore,
    'scoreWeek': scoreWeek,
  };

  factory Clan.fromMap(String id, Map<String, dynamic> m) => Clan(
    id: id,
    name: m['name'] as String,
    tag: m['tag'] as String,
    flag: FlagSpec.fromMap(m['flag']) ?? const FlagSpec(),
    leaderUid: m['leaderUid'] as String,
    memberCount: (m['memberCount'] as num?)?.toInt() ?? 1,
    inviteCode: m['inviteCode'] as String? ?? '',
    weeklyScore: (m['weeklyScore'] as num?)?.toInt() ?? 0,
    scoreWeek: m['scoreWeek'] as String? ?? '',
  );
}

/// `siegePing` sonucu. Bkz. DESIGN.md §10.
enum SiegeState {
  capturing,
  contested,
  waitingForMembers,
  captured,
  tooFar,
  tooFast,
  protected,
  ownLandmark,

  /// DESIGN §13: araç tespit edildi, 10 dk ping'ler sayılmaz.
  vehicleCooldown;

  static SiegeState parse(String? s) =>
      SiegeState.values.firstWhere((v) => v.name == s, orElse: () => tooFar);
}

class SiegeStatus {
  const SiegeStatus({
    required this.state,
    this.activeAttackers = 0,
    this.requiredAttackers = 1,
    this.progressSec = 0,
    this.requiredSec = 0,
  });

  final SiegeState state;
  final int activeAttackers;
  final int requiredAttackers;
  final int progressSec;
  final int requiredSec;

  double get progress =>
      requiredSec == 0 ? 0 : (progressSec / requiredSec).clamp(0, 1).toDouble();

  factory SiegeStatus.fromMap(Map<String, dynamic> m) => SiegeStatus(
    state: SiegeState.parse(m['state'] as String?),
    activeAttackers: (m['activeAttackers'] as num?)?.toInt() ?? 0,
    requiredAttackers: (m['requiredAttackers'] as num?)?.toInt() ?? 1,
    progressSec: (m['progressSec'] as num?)?.toInt() ?? 0,
    requiredSec: (m['requiredSec'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> toMap() => {
    'state': state.name,
    'activeAttackers': activeAttackers,
    'requiredAttackers': requiredAttackers,
    'progressSec': progressSec,
    'requiredSec': requiredSec,
  };
}

const Object _unset = Object();

DateTime? _date(Object? v) =>
    v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
