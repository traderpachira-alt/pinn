import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'screens/friends_screen.dart';
import 'screens/home_screen.dart';
import 'screens/plans_screen.dart';
import 'screens/safety_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  runApp(const PinnApp());
}

class PinnApp extends StatelessWidget {
  const PinnApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Pinn',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF6C5CE7), useMaterial3: true),
        home: const _Gate(),
      );
}

/// MVP: anonim giriş + takma ad. (Sonraki adım: Google / Apple ile giriş.)
class _Gate extends StatefulWidget {
  const _Gate();
  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> {
  final _name = TextEditingController();
  bool _ready = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return setState(() => _ready = false);
    final doc = await FirebaseFirestore.instance.doc('users/${user.uid}').get();
    if (doc.exists && doc.data()?['inviteCode'] != null) {
      await _registerPush(user.uid);
      setState(() => _ready = true);
    }
  }

  Future<void> _register() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (FirebaseAuth.instance.currentUser == null) await FirebaseAuth.instance.signInAnonymously();
      await Api.instance.ensureProfile(name);
      await _registerPush(FirebaseAuth.instance.currentUser!.uid);
      setState(() => _ready = true);
    } catch (e) {
      setState(() => _error = 'Giriş yapılamadı: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _registerPush(String uid) async {
    final fm = FirebaseMessaging.instance;
    await fm.requestPermission();
    final token = await fm.getToken();
    if (token != null) await FirebaseFirestore.instance.doc('users/$uid').update({'fcmToken': token});
    fm.onTokenRefresh.listen((t) => FirebaseFirestore.instance.doc('users/$uid').update({'fcmToken': t}));
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return const _Shell();
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('👋 Pinn', textAlign: TextAlign.center, style: TextStyle(fontSize: 36, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text(
              'Arkadaşlarınla aynı yerde olduğun anları yakala.\nSadece sen "müsaitim" dediğinde çalışır.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            TextField(controller: _name, maxLength: 40, decoration: const InputDecoration(labelText: 'Adın', border: OutlineInputBorder())),
            if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 12),
            FilledButton(onPressed: _busy ? null : _register, child: Text(_busy ? 'Bekle…' : 'Başla')),
          ]),
        ),
      ),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell();
  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  int _i = 0;
  static const _pages = [HomeScreen(), FriendsScreen(), PlansScreen(), SafetyScreen()];

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(child: _pages[_i]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _i,
          onDestinationSelected: (v) => setState(() => _i = v),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.radar), label: 'Müsaitlik'),
            NavigationDestination(icon: Icon(Icons.people), label: 'Arkadaşlar'),
            NavigationDestination(icon: Icon(Icons.event), label: 'Planlar'),
            NavigationDestination(icon: Icon(Icons.shield), label: 'Güvenlik'),
          ],
        ),
      );
}
