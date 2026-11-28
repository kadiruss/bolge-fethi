# Bölge Fethi 🗺️🏃

Yürü, koş, pedal çevir: geçtiğin her sokak senin rengine boyansın. Rakiplerinin bölgesinden geçersen orası artık senin!

Google Play için Flutter + Firebase ile yazılmış, **Pro abonelikli** bir konum tabanlı oyun.

## Oyun nasıl çalışır?

- Dünya ~44 m × 42 m'lik hücrelere bölünür (`lib/core/geo/cell_grid.dart`).
- "Fethe başla" ile koşu başlar; GPS rotanın geçtiği her hücre senin olur.
- Başka bir oyuncunun hücresinden geçersen onu **ele geçirirsin**.
- Haftalık sıralama her pazartesi (ISO haftası) sıfırlanır.

### Hile ve güvenlik önlemleri
| Önlem | Nerede |
|---|---|
| 30 km/s üstü hız sayılmaz (araç), uyarı gösterilir | `RunTracker` |
| GPS doğruluğu 35 m'den kötüyse nokta atılır | `RunTracker` |
| Puanları ve Pro durumunu yalnızca sunucu yazar | `firestore.rules`, `functions/` |
| Başkası adına hücre yazılamaz, zaman damgası ±10 dk | `firestore.rules` |
| **Gizli bölge:** ev konumunun 250 m çevresi asla paylaşılmaz | Ayarlar |

## Ücretsiz ve Pro

| | Ücretsiz | Pro |
|---|---|---|
| Bölge fethi, harita | ✅ | ✅ |
| Reklam | Banner | **Yok** |
| Sıralama | İlk 10 + kendi sıran | İlk 100 |
| Koşu geçmişi | Son 3 (haritasız) | Sınırsız + rota haritası |
| Renkler | 6 | 18 |
| Pro rozeti | – | ✅ |

Ürün kimlikleri: `pro_monthly`, `pro_yearly` (`lib/services/subscription_service.dart`).

## Hemen dene (demo modu, Firebase gerekmez)

```bash
flutter pub get
flutter run            # Android telefon/emülatör bağlıyken
```

`google-services.json` yoksa uygulama **demo modunda** açılır: veriler cihazda tutulur, ilk konumun çevresine 3 rakip bot yerleşir. Harita altındaki 🤖 butonu GPS olmadan sahte bir yürüyüş başlatır (emülatörde test için).

Testler:
```bash
flutter test                                   # 15 test: ızgara, hile filtresi, oyun akışı, ekranlar
cd functions && npm install && npm test        # sunucu testleri
cd test/firestore_rules && npm install && npm test   # 17 güvenlik kuralı testi (Java gerekir)
```

## Yayına hazırlık adımları

### 1. Uygulama kimliği
`android/app/build.gradle.kts` içindeki `applicationId` (şu an `com.bolgefethi.bolge_fethi`) Play'e ilk yüklemeden önce kesinleşmeli; sonradan değiştirilemez. Değiştirirsen `functions` içindeki `PLAY_PACKAGE_NAME` değerini de güncelle.

### 2. Firebase
1. [Firebase Console](https://console.firebase.google.com)'da proje oluştur, **Blaze** planına geç (Cloud Functions için gerekli; düşük kullanımda ücretsiz kotalar yeter).
2. Android uygulaması ekle, `google-services.json` dosyasını `android/app/` içine koy.
3. Authentication → **Anonim** girişi etkinleştir.
4. Firestore'u oluştur, sonra:
   ```bash
   npm i -g firebase-tools && firebase login
   firebase use --add
   firebase deploy --only firestore,functions
   ```

### 3. Google Play Console
1. Uygulamayı oluştur, ilk sürümü **dahili test** kanalına yükle (abonelik ürünleri için önce bir sürüm gerekir).
2. Gelir elde etme → Abonelikler: `pro_monthly` ve `pro_yearly` oluştur. İsteğe bağlı olarak yıllık plana 7 günlük ücretsiz deneme ekle.
3. Kurulum → API erişimi: Firebase projesinin Cloud Functions servis hesabını (`<proje>@appspot.gserviceaccount.com`) bağla. Bu hesaba "Finansal verileri görüntüle" ve "Siparişleri ve abonelikleri yönet" izinlerini ver.
4. Gelir elde etme → Gerçek zamanlı geliştirici bildirimleri: Pub/Sub konusu `play-billing` olarak ayarla. Yenileme ve iptal olayları bu konu üzerinden gelir.
5. **Politika formları:**
   - *Konum izni:* Uygulama yalnızca ön plan servisi kullanır, `ACCESS_BACKGROUND_LOCATION` istemez.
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

- [ ] **Klanlar** (Pro): takım kur, şehri birlikte boya, klan sıralaması
- [ ] Google ile giriş: anonim hesabı kalıcı hesaba bağlama (telefon değişince ilerleme kaybolmasın)
- [ ] Hücre gücü: kendi bölgende tekrar koşunca hücre güçlenir, ele geçirmek için birkaç geçiş gerekir
- [ ] Bildirim: "Bölgen saldırı altında!" (FCM), oyuncuyu geri getiren en güçlü araç
- [ ] Adım entegrasyonu (Health Connect), Adım Macerası fikriyle birleştirme
- [ ] Sunucu tarafı hız doğrulaması (Cloud Function'da hücre sırası ve zaman kontrolü)
- [ ] Haftalık sezon ödülleri ve rozetler
