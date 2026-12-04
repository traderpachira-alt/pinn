import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'api.dart';

enum SessionState { off, starting, on, paused }

/// "Müsaitim" oturumu. Sadece kullanıcı açtığında konum akar; süre dolunca,
/// kullanıcı kapatınca ya da sessiz bölgeye girince durur.
class LocationSession extends ChangeNotifier {
  LocationSession._();
  static final instance = LocationSession._();

  SessionState state = SessionState.off;
  DateTime? expiresAt;
  String tag = 'any';
  String? message; // kullanıcıya gösterilecek bilgi (ör. sessiz bölge)
  int lastNotified = 0;

  StreamSubscription<Position>? _sub;
  Timer? _expiry;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);

  /// Gönderim aralığı: pil için 90 sn; sunucu zaten ~100 m'ye yuvarlıyor.
  static const _minInterval = Duration(seconds: 90);

  bool get isOn => state == SessionState.on || state == SessionState.paused;

  Future<String?> start({required String tag, required int minutes}) async {
    final denied = await _ensurePermission();
    if (denied != null) return denied;

    state = SessionState.starting;
    notifyListeners();

    final expMs = await Api.instance.startSession(tag: tag, durationMinutes: minutes);
    this.tag = tag;
    expiresAt = DateTime.fromMillisecondsSinceEpoch(expMs);
    state = SessionState.on;
    message = null;

    _expiry?.cancel();
    _expiry = Timer(expiresAt!.difference(DateTime.now()), stop);

    _sub = Geolocator.getPositionStream(locationSettings: _settings()).listen(_onPosition, onError: (_) {});
    notifyListeners();
    return null;
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _expiry?.cancel();
    state = SessionState.off;
    expiresAt = null;
    notifyListeners();
    try {
      await Api.instance.stopSession();
    } catch (_) {/* sunucu süresi dolunca zaten temizler */}
  }

  Future<void> _onPosition(Position p) async {
    final now = DateTime.now();
    if (now.difference(_lastSent) < _minInterval) return;
    _lastSent = now;
    try {
      final res = await Api.instance.updateLocation(p.latitude, p.longitude);
      lastNotified = (res['notified'] as int?) ?? 0;
      if (res['sharing'] == false) {
        state = SessionState.paused;
        message = 'Sessiz bölgedesin: konumun paylaşılmıyor.';
      } else {
        state = SessionState.on;
        message = null;
      }
      notifyListeners();
    } catch (_) {/* geçici ağ hatası: sonraki güncellemede tekrar denenir */}
  }

  LocationSettings _settings() {
    const accuracy = LocationAccuracy.medium; // pil dostu; ~100 m yeterli
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: accuracy,
        distanceFilter: 50,
        intervalDuration: _minInterval,
        // Oturum açıkken kalıcı bildirim: kullanıcı paylaşımın sürdüğünü her an görür.
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Müsaitsin',
          notificationText: 'Yakındaki arkadaşların için konum paylaşılıyor. Kapatmak için uygulamayı aç.',
          enableWakeLock: false,
        ),
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: accuracy,
        distanceFilter: 50,
        activityType: ActivityType.fitness,
        pauseLocationUpdatesAutomatically: true,
        showBackgroundLocationIndicator: true, // mavi çubuk: şeffaflık
        allowBackgroundLocationUpdates: true,
      );
    }
    return const LocationSettings(accuracy: accuracy, distanceFilter: 50);
  }

  Future<String?> _ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) return 'Konum servisi kapalı.';
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      return 'Konum izni gerekli. Ayarlardan izin verebilirsin.';
    }
    return null;
  }
}
