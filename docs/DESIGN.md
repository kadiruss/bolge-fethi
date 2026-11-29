# Bölge Fethi: Ekonomi, Simge Yapılar, Kuleler, Klanlar (v2 tasarımı)

Bu belge **tek doğruluk kaynağıdır**. Dart (`lib/core/economy/rules.dart`) ve
TypeScript (`functions/src/rules.ts`) kuralları birebir aynı olmalıdır; aşağıdaki
**test vektörleri** iki tarafta da test edilir.

## 1. Kavramlar

| Kavram | Açıklama |
|---|---|
| Hücre | ~44×42 m kare. Koşarak boyanır (v1). Para **getirmez**. |
| Simge yapı (landmark) | Piramit, Efes, Big Ben, saat kulesi... Fiziksel olarak yanına gidilip ele geçirilir. **Saatlik para** getirir. |
| Altın (coin) | Oyun parası. Simge yapılardan + koşu ödülünden kazanılır. Yalnızca sunucu yazar. |
| Kule | Sahip olunan simge yapıya altınla kurulur. Ayakta kaldıkça seviye atlar, ele geçirmeyi zorlaştırır. |
| Kuşatma (siege) | Simge yapıyı almak için yarıçap içinde belirli süre, belirli kişi sayısıyla bulunmak. |
| Klan | Oyuncu grubu. Kuşatmaya birlikte katılır, birbirinin yapılarını savunur. |
| Bayrak | Oyuncunun/klanın kişisel bayrağı: desen + 3 renk + amblem. |

## 2. Simge yapı seviyeleri

| Tier | Örnek | Yarıçap | Gelir/saat | Kule maliyeti |
|---|---|---|---|---|
| `local` | Saat kulesi, çeşme, meydan, kale kalıntısı | 60 m | 5 | 50 |
| `historic` | Galata Kulesi, Rumeli Hisarı, Aspendos | 100 m | 20 | 200 |
| `legendary` | Giza Piramitleri, Efes Antik Kenti, Big Ben, Eyfel, Kolezyum | 150 m | 100 | 1000 |

- Pro oyuncular **%25 fazla** gelir alır (aşağı yuvarlanır, toplama sırasında uygulanır).
- Gelir en fazla **24 saat** birikir (`maxIncomeHours`). Toplanmayan fazlası yanar.

### Kaynak ve hariç tutma
- `legendary`: elle hazırlanmış liste `functions/src/data/legendary.json`.
- `historic` / `local`: OpenStreetMap (Overpass API) — sunucu, oyuncu yeni bir
  ~5 km karoya girince (`landmarksInArea`) o karoyu içe aktarır ve 30 gün önbelleğe alır.
  - Dahil: `historic=castle|fort|ruins|archaeological_site|city_gate|tower|palace|monastery*`
    (*yalnızca tarihi yapı olarak, ibadet yeri değilse), `tourism=attraction|museum|viewpoint`,
    `man_made=tower|lighthouse` + `tourism=*`, `amenity=fountain|clock`, adı olan `place=square`.
  - **Hariç (güvenlik/saygı):** `amenity=place_of_worship`, `building=mosque|church|synagogue|temple|cathedral|chapel`,
    `landuse=cemetery`, `amenity=grave_yard`, `historic=memorial|grave|wayside_shrine|tomb`,
    `military=*`, `landuse=military`, `highway=*`, `railway=*`, `aeroway=*`, özel mülk (`access=private|no`).
  - Ad (`name`) zorunlu. `historic` tier: `wikidata` veya `wikipedia` etiketi + (`heritage=*` veya `historic=*`). Diğerleri `local`.
  - Karo başına en fazla 40 yapı (önce wikidata'lılar). Efsanevi bir yapıya 300 m'den yakın OSM sonuçları atılır.

## 3. Kule

- Sahip olduğun simge yapıya kurarsın. Bir yapıda tek kule.
- Kule limiti: ücretsiz **3**, Pro **6** (aynı anda ayakta).
- Seviye: `level = min(24, 1 + floor(saatAyakta))`.
- Yıkılınca maliyetin **%50'si kuleyi kuranın** cüzdanına döner (aşağı yuvarlanır).

## 4. Ele geçirme / kuşatma

`GameRules.captureRequirement(landmark, now)`:

| Durum | Gereken saldıran | Süre |
|---|---|---|
| Sahipsiz | 1 | 2 dk |
| Sahipli, kulesiz | 1 | 3 dk |
| Kuleli, seviye L | `1 + floor((L-1)/6)` (1..4) | `min(60, 5·L)` dk |

- 2+ saldıran gerekiyorsa hepsi **aynı klandan** olmalı.
- İstemci yarıçap içindeyken her **30 sn** `siegePing` gönderir.
- Sunucu: mesafe ≤ yarıçap + min(GPS doğruluğu, 30 m) ve son konumdan bu yana hız ≤ 30 km/s değilse ping reddedilir (`tooFar` / `tooFast`).
- Aktif katılımcı: son ping ≤ **90 sn** önce.
- İlerleme yalnızca (aktif saldıran ≥ gereken) **ve** yarıçapta aktif savunmacı (sahip veya sahibin klanı) **yoksa** artar. Savunmacı varken `contested` (sayaç durur).
- **10 dk** hiç ping gelmezse kuşatma silinir.
- İlerleme ≥ süre → ele geçirildi: kule yıkılır (+%50 iade kurana), sahip = kuşatmayı tamamlayan son ping'i atan oyuncu, `ownerClanId` = onun klanı, `incomeSince = now`, kuşatma silinir.
- Ele geçirmeden sonra **15 dk** koruma (`protectedUntil`): bu sürede yeni kuşatma başlamaz.
- Kuşatma başlayınca sahibe FCM bildirimi: "⚔️ {yapı} saldırı altında!" (en fazla 30 dk'da bir).
- Kendi yapın veya klanının yapısı kuşatılamaz.

## 5. Gelir toplama

- `collectIncome()`: oyuncunun sahip olduğu her yapı için
  `saat = min(24, (now - incomeSince)/1h)`, `altın += floor(saat · gelir(tier))`; sonra `incomeSince = now`.
  Toplam Pro ise ×1.25 (floor). Yapı ele geçirilince birikmiş toplanmamış gelir **yanar**.
- Koşu ödülü `claimRunReward(runId)`: km başına **10** altın, günde en fazla **100** (UTC günü).
  Sunucu kaydedilmiş koşuyu okur, ortalama hız > 30 km/s ise ödül 0. Her koşu bir kez.

## 6. Klanlar

- Oluşturmak **Pro** gerektirir; katılmak ücretsiz. En fazla **30** üye.
- `clans/{clanId}`: `name` (3-24), `tag` (2-4 büyük harf/rakam, benzersiz), `flag`, `leaderUid`, `memberCount`, `inviteCode` (6 karakter), `createdAt`.
- Kullanıcıda `clanId`, `clanTag` (sunucu yazar).
- Lider ayrılırsa en eski üye lider olur; son üye ayrılırsa klan silinir.

## 7. Bayrak (`FlagSpec`)

```json
{ "pattern": "horizontal", "colors": [4293467747, 4294967295, 4280391411], "emblem": "star" }
```
- `pattern`: ücretsiz `solid|horizontal|vertical|diagonal`, Pro ek: `cross|chevron|stripes|quarters`.
- `colors`: tam 3 ARGB int.
- `emblem`: `none|star|crescent|sun|bolt|crown|shield|wolf|eagle|lion|tree|mountain|wave|fire|anchor|heart` (Pro olmayanlar ilk 8).
- Simge yapının üstünde sahibin bayrağı gösterilir (klan varsa klan bayrağı).

## 8. Profil fotoğrafı

- Firebase Storage `avatars/{uid}.jpg`, JPEG, ≤ 512 KB, istemci 512×512'ye küçültür.
- `onAvatarUploaded` fonksiyonu `users/{uid}.photoUrl` yazar.
- `reportUser(targetUid, reason)`: `reports/{reporter_target}`; **3 farklı** raporlayan → `photoHidden = true` (+ log).
- Engelleme: `users/{uid}/blocked/{otherUid}` — istemci engellenenlerin fotoğrafını göstermez.

## 9. Firestore şeması (eklenenler)

```
users/{uid}
  name, color, flag, fcmToken                       ← istemci yazar
  coins, clanId, clanTag, photoUrl, photoHidden,
  lastPos {lat,lng,at}, runRewardDay, runRewardToday ← sunucu yazar
users/{uid}/blocked/{otherUid}                      ← istemci (sahibi)
landmarks/{id}                                      ← yalnızca sunucu yazar, giriş yapan okur
  name, lat, lng, tier, radiusM, region, source('curated'|'osm'), osmId?
  ownerUid?, ownerName?, ownerPhotoUrl?, ownerClanId?, ownerClanTag?, ownerFlag?
  capturedAt?, incomeSince?, protectedUntil?
  tower? { builderUid, builtAt, cost }
  siege? { attackerUid, attackerClanId?, startedAt, lastTickAt, progressSec,
           participants { uid: lastPingMillis }, defenders { uid: lastPingMillis } }
landmarkTiles/{tileKey}  { importedAt, count }      ← sunucu
clans/{clanId}                                      ← sunucu yazar, giriş yapan okur
reports/{id}                                        ← istemci oluşturur (kendi adına), okuyamaz
```
- Zamanlar **epoch milisaniye int**. `region` = v1 hücre bölge anahtarı (`CellId.region`).
- `tileKey` = `floor(lat/0.05):floor(lng/0.05)`.
- Landmark id: efsanevi `cur_{slug}`, OSM `osm_{node|way|relation}_{id}`.

## 10. Callable fonksiyonlar (istemci ↔ sunucu sözleşmesi)

Hepsi `onCall`, giriş zorunlu. Hata: `HttpsError` (`failed-precondition`, `invalid-argument`, `resource-exhausted`...) Türkçe mesajla.

| Ad | Girdi | Çıktı |
|---|---|---|
| `landmarksInArea` | `{lat, lng}` | `{imported: int}` |
| `siegePing` | `{landmarkId, lat, lng, accuracy}` | `SiegeStatus` (aşağıda) |
| `buildTower` | `{landmarkId}` | `{coins}` (kalan) |
| `collectIncome` | `{}` | `{collected, coins}` |
| `claimRunReward` | `{runId}` | `{reward, coins}` |
| `createClan` | `{name, tag, flag}` | `{clanId}` |
| `joinClan` | `{inviteCode}` | `{clanId}` |
| `leaveClan` | `{}` | `{}` |
| `reportUser` | `{targetUid, reason}` | `{}` |

`SiegeStatus`:
```json
{ "state": "capturing|contested|waitingForMembers|captured|tooFar|tooFast|protected|ownLandmark",
  "activeAttackers": 1, "requiredAttackers": 2, "progressSec": 40, "requiredSec": 300 }
```

## 11. Test vektörleri (Dart ve TS'de aynen test edilmeli)

| Girdi | Beklenen |
|---|---|
| towerLevel(0 sa) | 1 |
| towerLevel(0.99 sa) | 1 |
| towerLevel(5 sa) | 6 |
| towerLevel(100 sa) | 24 |
| requiredAttackers(L=1/6/7/12/13/24) | 1/1/2/2/3/4 |
| siegeMinutes(L=1/5/12/24) | 5/25/60/60 |
| captureRequirement(sahipsiz) | 1 kişi, 120 sn |
| captureRequirement(sahipli, kulesiz) | 1 kişi, 180 sn |
| income(legendary, 3 sa, pro=false) | 300 |
| income(local, 30 sa, pro=false) | 120 (24 sa sınırı) |
| income(historic, 2.5 sa) → floor(50) | 50 |
| toplam 300 (pro=true) | 375 |
| towerRefund(1000) / towerRefund(55) | 500 / 27 |
| runReward(4.37 km, bugün 0) | 43 |
| runReward(20 km, bugün 70) | 30 |

## 12. Puan ve sıralama (uygulandı)

Puanları yalnızca sunucu yazar: `users.score` (toplam), `users.weeklyScore` ve `users.scoreWeek`. Haftalık puan `weekKey` mantığıyla sıfırlanır. Klanın haftalık puanı `clans.weeklyScore` alanında, üyelerin puanları toplanarak tutulur.

| Eylem | Puan |
|---|---|
| Boş hücre boyama | 1 |
| Rakipten hücre alma | 2 |
| Koşu (km başına, günlük ödül sınırından bağımsız, 30 km/s hız kontrolüyle) | 5 |
| Simge yapı ele geçirme | `tierÇarpanı × (10 + zorluk)` (aşağıda) |
| Elde tutma (her saat; gelir toplarken ve yapı el değiştirirken hesaplanır, en fazla 24 saat) | 1 / 3 / 10 |

### Ele geçirme puanı: zorluğa göre
- `zorluk = gerekenSaldıran × gerekenDakika`, ele geçirme anındaki `captureRequirement` değerinden hesaplanır.
  - Sahipsiz: 1×2 = 2. Sahipli, kulesiz: 1×3 = 3. Kule L1: 1×5 = 5. L7: 2×35 = 70. L12: 2×60 = 120. L13: 3×60 = 180. L24: 4×60 = 240.
- `tierÇarpanı`: yerel 1, tarihi 3, efsanevi 10.
- Puan, kuşatmaya **aktif katılan her saldırana** ayrı ayrı verilir. Takım çalışması cezalandırılmaz.

| | Sahipsiz | Kulesiz | Kule L1 | Kule L7 | Kule L13 | Kule L24 |
|---|---|---|---|---|---|---|
| Yerel | 12 | 13 | 15 | 80 | 190 | 250 |
| Tarihi | 36 | 39 | 45 | 240 | 570 | 750 |
| Efsanevi | 120 | 130 | 150 | 800 | 1900 | 2500 |

Test vektörleri: `capturePoints(local, sahipsiz) = 12`, `capturePoints(historic, L7) = 240`, `capturePoints(legendary, L24) = 2500`.

### Savunma puanı
- **Püskürtme:** Kuşatma, yapı el değiştirmeden sona ererse (10 dk boyunca saldıran ping'i gelmez) ve kuşatma sırasında en az bir savunmacı yarıçapta aktif bulunduysa, kuşatma püskürtülmüş sayılır.
- Puan: `floor(capturePoints / 2)`. Kuşatmanın başladığı andaki zorluk kullanılır. Puanı, kuşatma sırasında toplam **en az 2 dakika** aktif bulunan her savunmacı ayrı ayrı alır.
- **Hileye karşı koşullar:**
  - Saldırıların toplam en az 2 dk aktif sürmüş olması gerekir. Gelip hemen giden bir saldırı puan vermez.
  - Saldıran ile savunmacı farklı klanlardan olmalıdır (zaten kural gereği).
  - Aynı saldıran ve savunmacı ikilisi günde en fazla 1 kez savunma puanı üretir (`defensePairs/{attacker_defender_day}`). Arkadaşınla sahte saldırı yaparak puan kasılamaz.
  - Aynı yapıdan aynı savunmacıya en fazla 6 saatte bir puan verilir.
- Bunun için `siege` belgesine `defenderActiveSec { uid: saniye }` ve `attackerActiveSec` alanları eklenir.
- Terk edilmiş kuşatmalar bir sonraki ping'i beklemeden sonuçlanmalıdır. Bu yüzden zamanlanmış bir `sweepSieges` fonksiyonu her 10 dakikada bir çalışıp bayat kuşatmaları kapatır ve savunma puanlarını dağıtır.
- Savunmacılara bildirim gider: "🛡️ {yapı} savunuldu! +{puan} puan".

Test vektörleri: `defensePoints(legendary, L24) = 1250`, `defensePoints(local, sahipsiz değil/kulesiz) = 6` (floor(13/2)).

Sıralamalar: haftalık, tüm zamanlar, klan (haftalık). Ücretsiz oyuncu ilk 10'u ve kendi sırasını görür, Pro ilk 100'ü görür.

## 13. Araç engeli: ortalama hız ve araç soğuması (uygulandı)

Amaç: Araçla gezerek hücre boyamak ve araçla gelip hemen kuşatma başlatmak işe yaramasın. Uzaktaki bir yapıya (Efes, Piramitler) araçla gidilebilir, ama son kısım yürüyerek ve bekleyerek yapılmalı.

| Kural | Değer |
|---|---|
| Hız ölçümü | Tek nokta arası değil, **son 60 sn'lik kayan pencerenin ortalama hızı**. GPS sıçramaları yanlış alarm vermez. |
| İzin verilen ortalama | ≤ **30 km/s** (yürüyüş ~5, koşu ~10-15, bisiklet ~15-25) |
| Araç tespiti | 60 sn ortalaması > 30 km/s, **veya** Android Activity Recognition `IN_VEHICLE` (güven ≥ 75), **veya** 60 sn'de ≥ 150 m hareket edilmiş ama adım sayacı 0 ve aktivite `ON_BICYCLE` değil |
| Araç soğuması | Tespitten sonra **10 dk** boyunca hücre boyama ve kuşatma ping'leri sayılmaz. Arayüzde "🚗 Araçtan indin mi? 9:42 sonra fethe devam" geri sayımı gösterilir. Her yeni tespit sayacı yeniden başlatır. |
| Sahte konum | Android `isMocked` olan noktalar reddedilir. Play Integrity yayın öncesi eklenecek (yol haritası). |
| Sunucu | `siegePing`, iki ping arası ortalama hız > 30 km/s ise `tooFast` döner ve `users.vehicleCooldownUntil = now + 10 dk` yazar. Bu süre dolana kadar ping'ler `vehicleCooldown` durumuyla reddedilir. |

Not: Yoğun trafikte araba 15 km/s gidebilir; yalnızca hızla bisikletten ayırt edilemez. Bu yüzden Activity Recognition ve adım tutarlılığı kontrolü de kullanılır. Hiçbir yöntem %100 değildir; katmanlar birlikte caydırır.

`SiegeState`'e `vehicleCooldown` eklenir.

## 14. Hücreleri sunucu yazar: rota doğrulama (uygulandı)

İstemci artık `cells` koleksiyonuna **yazamaz** (`allow write: if false`). Koşu sırasında GPS noktaları en fazla 200'lük parçalar halinde, en geç 30 sn'de bir `submitRunPath({runId, samples:[{lat,lng,t,acc,gap?}]})` callable'ına gönderilir. Sunucu (`functions/src/path.ts`) şunları yapar:

| Denetim | Kural |
|---|---|
| Zaman | Noktalar artan sırada olmalı. En fazla 30 sn gelecekte, en fazla **15 dk eski** olabilir; geçmişe dönük rota uydurulamaz. |
| Doğruluk ve titreme | Doğruluk ≤ 35 m. 4 m'den kısa hareket yok sayılır. |
| Hız | 60 sn kayan pencere ortalaması > 30 km/s ise (pencere 15 sn dolmadıysa tek parça > 50 km/s) **10 dk araç soğuması** başlar. Soğuma `userPrivate.vehicleCooldownUntil` üzerinden kuşatmayla ortak tutulur ve koşular arası sürer. |
| Süreklilik | Bir parçanın ilk noktası, önceki parçanın son noktasıyla birlikte denetlenir. Işınlanma yakalanır. |
| `gap` | İstemcinin bilerek bıraktığı boşluk: gizli bölge veya istemci araç soğuması. Araya hücre çizilmez. Boşluk 10 dk'dan kısaysa hız yine denetlenir. Gizli bölgedeki noktalar **sunucuya hiç gönderilmez**. |
| Hücreler | Dart `CellGrid` ile aynı hesap. Parça başına en fazla 300 hücre, tek transaction'da yazılır. |
| Puan | Boş hücre 1, rakipten alınan 2. **Günde en fazla 600 hücre puanı.** |

Bilinen sınırlar:
- Gerçekçi yürüme hızında uydurulmuş bir rota sunucuda ayırt edilemez. Günlük sınır bu riski sınırlar; asıl çözüm Play Integrity'dir (yol haritası).
- Araca binilen ilk ~10 sn, önceki yürüyüşle ortalandığı için sayılabilir. Ardından 10 dk soğuma başlar.
- Çevrimdışı kalınırsa 15 dk'dan eski noktalar kabul edilmez.
