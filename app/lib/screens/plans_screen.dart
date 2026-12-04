import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../api.dart';

/// Planlı müsaitlik: "Cumartesi 14:00–18:00 AVM'de olacağım".
/// Plan başlayınca sahibine "müsait ol?" bildirimi gider; konum paylaşımı
/// kullanıcı dokunmadan ASLA başlamaz.
class PlansScreen extends StatefulWidget {
  const PlansScreen({super.key});
  @override
  State<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends State<PlansScreen> {
  List<Map<String, dynamic>> _friendPlans = [];

  String get _uid => FirebaseAuth.instance.currentUser!.uid;

  @override
  void initState() {
    super.initState();
    _loadFriends();
  }

  Future<void> _loadFriends() async {
    final res = await Api.instance.listFriendPlans();
    if (!mounted) return;
    setState(() => _friendPlans = (res['plans'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList());
  }

  String _fmt(DateTime d) =>
      '${d.day}.${d.month} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  Future<void> _create() async {
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (date == null || !mounted) return;
    final start = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 14, minute: 0));
    if (start == null || !mounted) return;
    final end = await showTimePicker(context: context, initialTime: TimeOfDay(hour: (start.hour + 3) % 24, minute: 0));
    if (end == null || !mounted) return;
    final place = await _askPlace();

    final s = DateTime(date.year, date.month, date.day, start.hour, start.minute);
    var e = DateTime(date.year, date.month, date.day, end.hour, end.minute);
    if (!e.isAfter(s)) e = e.add(const Duration(days: 1));

    await FirebaseFirestore.instance.collection('plans').add({
      'ownerUid': _uid,
      'startsAt': Timestamp.fromDate(s),
      'endsAt': Timestamp.fromDate(e),
      'tag': 'any',
      'place': place ?? '',
      'reminded': false,
    });
    setState(() {});
  }

  Future<String?> _askPlace() {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Nerede olacaksın? (isteğe bağlı)'),
        content: TextField(controller: c, maxLength: 60, decoration: const InputDecoration(hintText: 'ör. Kanyon AVM')),
        actions: [TextButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('Tamam'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        floatingActionButton: FloatingActionButton.extended(onPressed: _create, icon: const Icon(Icons.add), label: const Text('Plan ekle')),
        body: RefreshIndicator(
          onRefresh: _loadFriends,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Text('Planların', style: Theme.of(context).textTheme.titleMedium),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('plans')
                  .where('ownerUid', isEqualTo: _uid)
                  .where('endsAt', isGreaterThan: Timestamp.now())
                  .snapshots(),
              builder: (_, snap) {
                final docs = snap.data?.docs ?? [];
                if (docs.isEmpty) return const Padding(padding: EdgeInsets.all(12), child: Text('Henüz planın yok.'));
                return Column(children: [
                  for (final d in docs)
                    ListTile(
                      title: Text('${_fmt((d['startsAt'] as Timestamp).toDate())} – ${_fmt((d['endsAt'] as Timestamp).toDate())}'),
                      subtitle: Text((d['place'] as String).isEmpty ? 'Yer belirtilmedi' : d['place'] as String),
                      trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => d.reference.delete()),
                    ),
                ]);
              },
            ),
            const SizedBox(height: 16),
            Text('Arkadaşlarının planları', style: Theme.of(context).textTheme.titleMedium),
            if (_friendPlans.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Planlı müsaitlik yok.')),
            for (final p in _friendPlans)
              ListTile(
                leading: const Icon(Icons.event_available),
                title: Text('${p['ownerName']} · ${_fmt(DateTime.fromMillisecondsSinceEpoch(p['startsAtMs'] as int))}'
                    ' – ${_fmt(DateTime.fromMillisecondsSinceEpoch(p['endsAtMs'] as int))}'),
                subtitle: Text((p['place'] as String).isEmpty ? '' : p['place'] as String),
              ),
          ]),
        ),
      );
}
