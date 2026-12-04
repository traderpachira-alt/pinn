import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

/// Sessiz bölgeler (ev, iş, okul…) ve engellenenler.
/// Müsaitken sessiz bölgede konum paylaşılmaz ve eşleşme aranmaz.
class SafetyScreen extends StatelessWidget {
  const SafetyScreen({super.key});

  String get _uid => FirebaseAuth.instance.currentUser!.uid;
  CollectionReference<Map<String, dynamic>> get _zones =>
      FirebaseFirestore.instance.collection('users/$_uid/quietZones');
  CollectionReference<Map<String, dynamic>> get _blocks =>
      FirebaseFirestore.instance.collection('users/$_uid/blocks');

  Future<void> _addHere(BuildContext context) async {
    final label = await showDialog<String>(
      context: context,
      builder: (_) {
        final c = TextEditingController(text: 'Ev');
        return AlertDialog(
          title: const Text('Bu konumu sessiz bölge yap'),
          content: TextField(controller: c, decoration: const InputDecoration(labelText: 'Ad (Ev, İş, Okul…)')),
          actions: [TextButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('Ekle'))],
        );
      },
    );
    if (label == null) return;
    final p = await Geolocator.getCurrentPosition();
    await _zones.add({'label': label, 'lat': p.latitude, 'lng': p.longitude, 'radiusM': 200});
  }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        Text('Sessiz bölgeler', style: Theme.of(context).textTheme.titleMedium),
        const Text('Müsaitken bile bu yerlerde konumun paylaşılmaz.', style: TextStyle(fontSize: 12)),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _zones.snapshots(),
          builder: (_, snap) => Column(children: [
            for (final d in snap.data?.docs ?? [])
              ListTile(
                leading: const Icon(Icons.home_outlined),
                title: Text(d['label'] as String),
                subtitle: Text('Yarıçap ${d['radiusM']} m'),
                trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => d.reference.delete()),
              ),
          ]),
        ),
        OutlinedButton.icon(onPressed: () => _addHere(context), icon: const Icon(Icons.add_location_alt), label: const Text('Bulunduğum yeri ekle')),
        const SizedBox(height: 24),
        Text('Engellenenler', style: Theme.of(context).textTheme.titleMedium),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _blocks.snapshots(),
          builder: (_, snap) {
            final docs = snap.data?.docs ?? [];
            if (docs.isEmpty) return const Padding(padding: EdgeInsets.all(12), child: Text('Kimseyi engellemedin.'));
            return Column(children: [
              for (final d in docs)
                ListTile(
                  leading: const Icon(Icons.block),
                  title: Text('Kullanıcı ${d.id.substring(0, 6)}…'),
                  trailing: TextButton(onPressed: () => d.reference.delete(), child: const Text('Engeli kaldır')),
                ),
            ]);
          },
        ),
      ]);
}
