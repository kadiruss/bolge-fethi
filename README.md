# Bölge Fethi 🗺️🏃

Yürü, koş, pedal çevir: geçtiğin her sokak senin rengine boyansın. Rakiplerinin bölgesinden geçersen orası artık senin!

Google Play için Flutter + Firebase ile yazılmış, **Pro abonelikli** bir konum tabanlı oyun.

## Oyun nasıl çalışır?

- Dünya ~44 m × 42 m'lik hücrelere bölünür (`lib/core/geo/cell_grid.dart`).
- "Fethe başla" ile koşu başlar; GPS rotanın geçtiği her hücre senin olur.
- Başka bir oyuncunun hücresinden geçersen onu **ele geçirirsin**.
- **Simge yapılar:** Piramitler, Efes, Big Ben (84 efsanevi yapı) ve oyuncunun bölgesindeki tarihi/yerel yapılar (OpenStreetMap'ten otomatik). Yanına gidip belirli süre kalarak ele geçirilir, **saatlik altın** getirir.
- **Kule:** Altınla kurulur, her saat güçlenir; rakibin ele geçirmesi için gereken kişi (1-4) ve süre (5-60 dk) artar. Yıkılınca maliyetin yarısı kurana döner.
- **Klanlar, bayrak ve profil fotoğrafı:** Yapıların üstünde sahibinin bayrağı dalgalanır.
- **Puan ve sıralama:** Ele geçirme puanı zorluğa göre (kuleli efsanevi yapı 2.500 puana kadar), savunmacılara da puan. Haftalık, tüm zamanlar ve klan sıralaması; haftalık her pazartesi sıfırlanır.

Tüm kurallar ve sayılar: [`docs/DESIGN.md`](docs/DESIGN.md).

### Hile ve güvenlik önlemleri
| Önlem | Nerede |
|---|---|
| Son 60 sn **ortalama hız** > 30 km/s → araç; **10 dk soğuma** (hücre ve kuşatma sayılmaz) | `RunTracker`, `siegePing` |
| Telefonun hareket algılaması (`IN_VEHICLE`) ve adım tutarlılığı (adım yok + hareket var) | `MotionService` |
| Sahte konum (`isMocked`) reddedilir | `RunTracker` |
| Savunma puanı hilesine karşı: ikili günde 1, yapı başına 6 saatte 1 | `score.ts` |
| Son konum ve bildirim jetonu herkese açık profilde değil, gizli belgelerde | `userPrivate`, `userTokens` |
| GPS doğruluğu 35 m'den kötüyse nokta atılır | `RunTracker` |
| Puanları ve Pro durumunu yalnızca sunucu yazar | `firestore.rules`, `functions/` |
| **Hücreleri yalnızca sunucu yazar**: rota zamanı, hızı ve sürekliliği doğrulanır; günde en fazla 600 hücre puanı | `submitRunPath`, `firestore.rules` |
| **Gizli bölge:** ev konumunun 250 m çevresi asla paylaşılmaz | Ayarlar |

## Ücretsiz ve Pro

| | Ücretsiz | Pro |
|---|---|---|
| Bölge fethi, harita | ✅ | ✅ |
| Reklam | Banner | **Yok** |
| Sıralama (haftalık/tüm/klan) | İlk 10 + kendi sıran | İlk 100 |
| Koşu geçmişi | Son 3 (haritasız) | Sınırsız + rota haritası |
| Renkler | 6 | 18 |
| Bayrak desen/amblem | 4 desen, 8 amblem | 8 desen, 16 amblem |
| Altın geliri | Normal | **+%25** |
| Kule hakkı | 3 | 6 |
| Klan | Katılabilir | **Kurabilir** |
| Pro rozeti | – | ✅ |

Ürün kimlikleri: `pro_monthly`, `pro_yearly` (`lib/services/subscription_service.dart`).

## Hemen dene (demo modu, Firebase gerekmez)

```bash
flutter pub get
flutter run            # Android telefon/emülatör bağlıyken
```

`google-services.json` yoksa uygulama **demo modunda** açılır: veriler cihazda tutulur, çevrene 3 rakip bot, 8 simge yapı (bir kısmı kuleli) ve `DEMO01` kodlu bir bot klanı yerleşir. Harita altındaki 🤖 butonu GPS olmadan sahte bir yürüyüş başlatır; simge yapı sayfasındaki **"Demo: yapının yanına git"** butonu kuşatmayı yürümeden denemeyi sağlar.

Testler:
```bash
flutter test                                          # 90 test: kurallar, kuşatma, puan, araç tespiti, ekranlar, uçtan uca
cd functions && npm install && npm test               # 81 sunucu birim testi
cd test/firestore_rules && npm install && npm test    # 83 Firestore + 12 Storage kural testi + emülatörde uçtan uca (Java gerekir)
```

## Yayına hazırlık adımları

### 1. Uygulama kimliği
`android/app/build.gradle.kts` içindeki `applicationId` (şu an `com.bolgefethi.bolge_fethi`) Play'e ilk yüklemeden önce kesinleşmeli; sonradan değiştirilemez. Değiştirirsen `functions` içindeki `PLAY_PACKAGE_NAME` değerini de güncelle.

### 2. Firebase
1. [Firebase Console](https://console.firebase.google.com)'da proje oluştur, **Blaze** planına geç (Cloud Functions için gerekli; düşük kullanımda ücretsiz kotalar yeter).
2. Android uygulaması ekle, `google-services.json` dosyasını `android/app/` içine koy.
3. Authentication → **Anonim** girişi etkinleştir.
4. Firestore ve **Storage**'ı oluştur, sonra:
   ```bash
   npm i -g firebase-tools && firebase login
   firebase use --add
   firebase deploy --only firestore,storage,functions
   cd functions && npm run seed      # 84 efsanevi yapıyı yükler
   ```
   `sweepSieges` her 10 dk çalışır (Cloud Scheduler; Blaze planında otomatik açılır).
5. ⚠️ `functions/src/data/legendary.json` içinde `"approx": true` işaretli 23 yapının koordinatlarını yayından önce haritadan doğrula (oyuncu yarıçap içinde olmalı).

### 3. Google Play Console
1. Uygulamayı oluştur, ilk sürümü **dahili test** kanalına yükle (abonelik ürünleri için önce bir sürüm gerekir).
2. Gelir elde etme → Abonelikler: `pro_monthly` ve `pro_yearly` oluştur. İsteğe bağlı olarak yıllık plana 7 günlük ücretsiz deneme ekle.
3. Kurulum → API erişimi: Firebase projesinin Cloud Functions servis hesabını (`<proje>@appspot.gserviceaccount.com`) bağla. Bu hesaba "Finansal verileri görüntüle" ve "Siparişleri ve abonelikleri yönet" izinlerini ver.
4. Gelir elde etme → Gerçek zamanlı geliştirici bildirimleri: Pub/Sub konusu `play-billing` olarak ayarla. Yenileme ve iptal olayları bu konu üzerinden gelir.
5. **Politika formları:**
   - *Konum izni:* Uygulama yalnızca ön plan servisi kullanır, `ACCESS_BACKGROUND_LOCATION` istemez.
   - *Fiziksel aktivite izni (`ACTIVITY_RECOGNITION`):* yalnızca koşu sırasında araç tespiti (hile önleme) için.
   - *Kullanıcı içeriği (profil fotoğrafı):* şikayet et/engelle mevcut; 3 farklı şikayette fotoğraf otomatik gizlenir.
   - *Ön plan servisi türü:* `location`. Gerekçe olarak "kullanıcının başlattığı koşu takibi" yaz.
   - *Veri güvenliği:* hassas konum, uygulama işlevselliği için toplanıyor ve diğer oyunculara hücre olarak gösteriliyor.

### 4. AdMob
`AndroidManifest.xml` içindeki `APPLICATION_ID` ile banner kimliği şu an **Google test kimlikleri**. Gerçek kimlikleri girdikten sonra derle:
```bash
flutter build appbundle --dart-define=ADMOB_BANNER_ID=ca-app-pub-XXXX/YYYY
```

### 5. Yayın imzası
```bash
keytool -genkey -v -keystore ~/bolge-fethi.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```
`android/key.properties` dosyası oluştur (git'e eklenmez):
```
storePassword=...
keyPassword=...
keyAlias=upload
storeFile=/home/sen/bolge-fethi.jks
```

### 6. ⚠️ Harita karoları
Şu an OpenStreetMap'in **ücretsiz genel sunucusu** kullanılıyor. OSM'nin kullanım politikası yoğun trafikli uygulamalarda bunu **yasaklıyor**. Yayından önce MapTiler, Stadia Maps veya Thunderforest gibi bir sağlayıcıdan anahtar alıp `TileLayer.urlTemplate` değerini değiştir (`map_screen.dart`, `run_history_screen.dart`).

## Mimari

```
lib/
  core/            Saf Dart oyun mantığı (Flutter'sız, tamamen test edilebilir)
    geo/           Hücre ızgarası
    run/           GPS filtreleme, mesafe, hız sınırı, gizli bölge
    models/        Player, CellOwnership, RunSummary
  data/            GameRepository: Firestore (çevrimiçi) / Local (demo)
  services/        GPS, Play Billing, AdMob
  state/           GameController (ChangeNotifier)
  ui/              Ekranlar ve bileşenler
functions/         Cloud Functions: puanlama, abonelik doğrulama, Play bildirimleri
firestore.rules    Güvenlik kuralları
```

**Firestore şeması**
- `users/{uid}`: name, color (istemci yazar); totalCells, weeklyCells, weekKey, isPro (sunucu yazar)
- `cells/{row:col}`: ownerId, ownerName, color, capturedAt, region
- `users/{uid}/runs/{id}`: koşu özeti ve rota
- `purchases/{token}`: abonelik jetonu ile kullanıcı eşlemesi (yalnızca sunucu)

## Yol haritası (sonraki adımlar)

- [x] Klanlar, bayrak, profil fotoğrafı (şikayet/engelle)
- [x] Altın, simge yapılar, kule, kuşatma
- [x] Puan ve sıralama (haftalık / tüm zamanlar / klan), savunma puanı
- [x] Araç engeli: ortalama hız, 10 dk soğuma, hareket algılama, adım tutarlılığı, sahte konum
- [x] "Kulen saldırı altında!" bildirimleri (FCM)
- [ ] **Gerçek cihazda saha testi** ve oyun dengesi (gelir, kule hızı, puanlar)
- [ ] **Play Integrity API** (rootlu/sahte cihaz tespiti) — gerçek para ekonomisi için şart
- [ ] Google ile giriş: anonim hesabı kalıcı hesaba bağlama (telefon değişince ilerleme kaybolmasın)
- [x] Hücreleri sunucu yazar: rota doğrulama, süreklilik, günlük 600 hücre puanı sınırı (DESIGN §14)
- [ ] Ücretli harita karo sağlayıcısına geçiş (bkz. yukarıdaki uyarı)
- [ ] Efsanevi yapı koordinatlarının doğrulanması (`approx` işaretliler)
- [ ] Adım entegrasyonu (Health Connect), Adım Macerası fikriyle birleştirme
- [ ] Haftalık sezon ödülleri ve rozetler
