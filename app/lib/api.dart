import 'package:cloud_functions/cloud_functions.dart';

/// Cloud Functions çağrıları. Konum gibi hassas işlemler yalnızca buradan geçer.
class Api {
  Api._();
  static final instance = Api._();

  final _fn = FirebaseFunctions.instanceFor(region: 'europe-west1');

  Future<Map<String, dynamic>> _call(String name, [Map<String, dynamic>? data]) async {
    final res = await _fn.httpsCallable(name).call<Map<Object?, Object?>>(data ?? {});
    return Map<String, dynamic>.from(res.data);
  }

  Future<String> ensureProfile(String displayName) async =>
      (await _call('ensureProfile', {'displayName': displayName}))['inviteCode'] as String;

  Future<void> sendFriendRequest(String code) => _call('sendFriendRequest', {'code': code});
  Future<void> respondFriendRequest(String pairKey, bool accept) =>
      _call('respondFriendRequest', {'pairKey': pairKey, 'accept': accept});
  Future<void> removeFriend(String uid) => _call('removeFriend', {'uid': uid});
  Future<Map<String, dynamic>> listFriends() => _call('listFriends');

  Future<int> startSession({required String tag, required int durationMinutes}) async =>
      (await _call('startSession', {'tag': tag, 'durationMinutes': durationMinutes}))['expiresAtMs'] as int;
  Future<void> stopSession() => _call('stopSession');

  /// Dönüş: {sharing: bool, reason?: String, notified: int}
  Future<Map<String, dynamic>> updateLocation(double lat, double lng) =>
      _call('updateLocation', {'lat': lat, 'lng': lng});

  Future<Map<String, dynamic>> listActiveFriends() => _call('listActiveFriends');
  Future<void> sendAvailabilityInvite(String friendUid) =>
      _call('sendAvailabilityInvite', {'friendUid': friendUid});
  Future<Map<String, dynamic>> listFriendPlans() => _call('listFriendPlans');
  Future<void> reportUser(String uid, String reason) => _call('reportUser', {'uid': uid, 'reason': reason});
}

const tagLabels = {
  'any': '🙌 Fark etmez',
  'coffee': '☕ Kahve',
  'walk': '🚶 Yürüyüş',
  'food': '🍔 Yemek',
};

String distanceLabel(String? bucket) => switch (bucket) {
      'near' => 'Yakınında (≈1 km içinde)',
      'around' => 'Aynı bölgede',
      'far' => 'Uzakta',
      _ => 'Yakınlığı görmek için sen de müsait ol',
    };
