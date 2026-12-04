import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';

class FriendsScreen extends StatefulWidget {
  const FriendsScreen({super.key});
  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  final _code = TextEditingController();
  String? _myCode;
  List<Map<String, dynamic>> _friends = [], _incoming = [], _outgoing = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<Map<String, dynamic>> _list(dynamic v) =>
      (v as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  Future<void> _load() async {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final me = await FirebaseFirestore.instance.doc('users/$uid').get();
    final res = await Api.instance.listFriends();
    if (!mounted) return;
    setState(() {
      _myCode = me.data()?['inviteCode'] as String?;
      _friends = _list(res['friends']);
      _incoming = _list(res['incoming']);
      _outgoing = _list(res['outgoing']);
    });
  }

  void _toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _add() async {
    try {
      await Api.instance.sendFriendRequest(_code.text);
      _code.clear();
      _toast('İstek gönderildi.');
      await _load();
    } catch (e) {
      _toast('$e');
    }
  }

  Future<void> _invite(String uid) async {
    try {
      await Api.instance.sendAvailabilityInvite(uid);
      _toast('Davet gönderildi 🙌');
    } catch (e) {
      _toast('$e');
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: ListTile(
              title: const Text('Davet kodun'),
              subtitle: Text(_myCode ?? '…', style: const TextStyle(fontSize: 22, letterSpacing: 4)),
              trailing: Wrap(children: [
                IconButton(icon: const Icon(Icons.copy), onPressed: () => Clipboard.setData(ClipboardData(text: _myCode ?? ''))),
                IconButton(
                  icon: const Icon(Icons.share),
                  onPressed: () => Share.share('Pinn\'de beni ekle! Kodum: $_myCode'),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _code,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Arkadaşının kodu', border: OutlineInputBorder()),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _add, child: const Text('Ekle')),
          ]),
          if (_incoming.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Gelen istekler', style: Theme.of(context).textTheme.titleMedium),
            for (final r in _incoming)
              ListTile(
                title: Text(r['displayName'] as String),
                trailing: Wrap(children: [
                  IconButton(
                    icon: const Icon(Icons.check, color: Colors.green),
                    onPressed: () async {
                      await Api.instance.respondFriendRequest(r['pairKey'] as String, true);
                      _load();
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.red),
                    onPressed: () async {
                      await Api.instance.respondFriendRequest(r['pairKey'] as String, false);
                      _load();
                    },
                  ),
                ]),
              ),
          ],
          const SizedBox(height: 16),
          Text('Arkadaşların (${_friends.length})', style: Theme.of(context).textTheme.titleMedium),
          for (final f in _friends)
            ListTile(
              leading: CircleAvatar(child: Text((f['displayName'] as String).characters.first.toUpperCase())),
              title: Text(f['displayName'] as String),
              trailing: Wrap(children: [
                TextButton(onPressed: () => _invite(f['uid'] as String), child: const Text('Müsait misin? 🙌')),
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'remove') await Api.instance.removeFriend(f['uid'] as String);
                    if (v == 'report') await Api.instance.reportUser(f['uid'] as String, 'Uygulama içi şikâyet');
                    _load();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'remove', child: Text('Arkadaşlıktan çıkar')),
                    PopupMenuItem(value: 'report', child: Text('Şikâyet et ve engelle')),
                  ],
                ),
              ]),
            ),
          if (_outgoing.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Bekleyen istekler', style: Theme.of(context).textTheme.titleMedium),
            for (final r in _outgoing) ListTile(title: Text(r['displayName'] as String), subtitle: const Text('Yanıt bekleniyor')),
          ],
        ]),
      );
}
