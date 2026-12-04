import 'package:flutter/material.dart';

import '../api.dart';
import '../location_session.dart';

/// Ana ekran: "Müsaitim" düğmesi + "Kim müsait?" göz atma listesi.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _session = LocationSession.instance;
  String _tag = 'any';
  int _minutes = 120;
  bool _loading = false;
  bool _iAmActive = false;
  List<Map<String, dynamic>> _active = [];

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSession);
    _refresh();
  }

  @override
  void dispose() {
    _session.removeListener(_onSession);
    super.dispose();
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final res = await Api.instance.listActiveFriends();
      _iAmActive = res['iAmActive'] == true;
      _active = (res['friends'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {/* sessiz */}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _toggle() async {
    if (_session.isOn) {
      await _session.stop();
    } else {
      final err = await _session.start(tag: _tag, minutes: _minutes);
      if (err != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
    await _refresh();
  }

  String _remaining() {
    final e = _session.expiresAt;
    if (e == null) return '';
    final d = e.difference(DateTime.now());
    if (d.isNegative) return '';
    return '${d.inHours} sa ${d.inMinutes % 60} dk kaldı';
  }

  @override
  Widget build(BuildContext context) {
    final on = _session.isOn;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          color: on ? Colors.green.shade50 : null,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(on ? '🟢 Müsaitsin' : 'Takılmaya müsait misin?',
                  style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
              if (on) Text(_remaining(), textAlign: TextAlign.center),
              if (_session.message != null)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text(_session.message!, textAlign: TextAlign.center)),
              if (!on) ...[
                const SizedBox(height: 12),
                Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
                  for (final e in tagLabels.entries)
                    ChoiceChip(label: Text(e.value), selected: _tag == e.key, onSelected: (_) => setState(() => _tag = e.key)),
                ]),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 60, label: Text('1 sa')),
                    ButtonSegment(value: 120, label: Text('2 sa')),
                    ButtonSegment(value: 240, label: Text('4 sa')),
                  ],
                  selected: {_minutes},
                  onSelectionChanged: (s) => setState(() => _minutes = s.first),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton(onPressed: _toggle, child: Text(on ? 'Kapat' : 'Müsait ol')),
              const SizedBox(height: 4),
              const Text(
                'Kapalıyken kimse seni göremez ve konumun işlenmez. '
                'Yakınlık bildirimi yalnızca iki taraf da müsaitse gelir.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Text('Şu an müsait olanlar', style: Theme.of(context).textTheme.titleMedium),
          const Spacer(),
          if (_loading) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        if (!_iAmActive)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 4),
            child: Text('Kimlerin müsait olduğunu görebilirsin; yakınlık bilgisi için sen de müsait olmalısın.',
                style: TextStyle(fontSize: 12)),
          ),
        if (_active.isEmpty && !_loading)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Şu an müsait arkadaşın yok.'))),
        for (final f in _active)
          ListTile(
            leading: CircleAvatar(child: Text((f['displayName'] as String).characters.first.toUpperCase())),
            title: Text(f['displayName'] as String),
            subtitle: Text('${tagLabels[f['tag']] ?? ''} · ${distanceLabel(f['distanceBucket'] as String?)}'),
          ),
      ]),
    );
  }
}
