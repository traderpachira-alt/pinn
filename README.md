# Pinn

Arkadaşlarınla aynı yerde olduğun anları yakala. Kullanıcı **"Müsaitim"** modunu kendisi açar;
yalnızca iki taraf da müsaitken ve ~1 km içindeyken ikisine de bildirim gider.

## Gizlilik ilkeleri (kodda zorunlu kılınır)

- Kapalıyken konum **hiç işlenmez**. Oturum süresi dolunca sunucu konumu siler (`cleanupExpired`).
- Konum, sunucuda **~100 m ızgaraya yuvarlanır**; istemci konum koleksiyonunu okuyamaz (`firestore.rules`).
- "Kim müsait?" listesi kim/etiket/kalan süreyi gösterir. **Kaba mesafe kovası** (yakın / aynı bölge / uzak)
  yalnızca çağıran da müsaitse döner. Kesin mesafe hiçbir zaman dönmez.
- Sessiz bölgeler (ev/iş/okul): müsaitken bile konum saklanmaz, eşleşme aranmaz.
- Engel, şikâyet, çift yönlü onaylı arkadaşlık, çift bildirim soğuma süresi (1 saat), davet sınırı (3 saatte 1).

## Yapı

```
functions/   Firebase Cloud Functions (TypeScript). İş kuralları: src/logic.ts (testli)
app/         Flutter uygulaması (iOS + Android)
firestore.rules, firestore.indexes.json, firebase.json
```

## Arka uç

```bash
cd functions
npm install
npm test            # iş kuralı testleri
npm run typecheck
```

Dağıtım için bir Firebase projesi açıp `firebase use <proje>` ve `firebase deploy` çalıştırın
(Authentication'da **Anonymous** girişi açın, Blaze planı gerekir: zamanlanmış fonksiyonlar için).

## Mobil uygulama

Bu repoda Flutter'ın platform klasörleri (`android/`, `ios/`) yoktur. Oluşturmak için:

```bash
cd app
flutter create . --org com.example --project-name pinn
flutterfire configure          # firebase_options / google-services dosyalarını üretir
flutter pub get
flutter run
```

### Gerekli platform ayarları

**Android** `android/app/src/main/AndroidManifest.xml`:
```xml
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION"/>
<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
```
`minSdkVersion 23` ve `geolocator` için dokümandaki foreground service ayarını uygulayın.

**iOS** `ios/Runner/Info.plist`:
```xml
<key>NSLocationWhenInUseUsageDescription</key>
<string>Müsait olduğunda yakındaki arkadaşlarını bulmak için konumun kullanılır.</string>
<key>UIBackgroundModes</key>
<array><string>location</string><string>remote-notification</string></array>
```
Xcode'da *Push Notifications* ve *Background Modes → Location updates* yeteneklerini açın.

## Durum

| Parça | Durum |
|---|---|
| İş kuralları + testler (`logic.ts`) | ✅ 15 test geçiyor |
| Cloud Functions tip kontrolü | ✅ |
| Güvenlik kuralları, indeksler | ✅ yazıldı, emülatörde denenmedi |
| Flutter uygulaması | ⚠️ yazıldı, **derlenmedi** (bu ortamda Flutter yok) |

## Sonraki adımlar

1. Firebase projesi + emülatörle fonksiyonları uçtan uca deneme
2. Google/Apple ile giriş (anonim girişin yerine)
3. Google Play "arka plan konum" ve App Store gizlilik beyanları
4. AVM/bina düzeyi hassasiyet (BLE), buluşma anında kısa süreli ortak harita
5. KVKK aydınlatma metni ve açık rıza ekranı
