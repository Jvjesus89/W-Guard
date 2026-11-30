import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'meter_page.dart';
import 'theme.dart';

/// Seleção do hidrômetro (cada usuário vê só os seus, via RLS).
class MetersPage extends StatefulWidget {
  const MetersPage({super.key});

  @override
  State<MetersPage> createState() => _MetersPageState();
}

class _MetersPageState extends State<MetersPage> {
  final _db = Supabase.instance.client;
  late final _meters = _db.from('meters').stream(primaryKey: ['id']).order('name', ascending: true);

  Future<void> _add() async {
    final code = TextEditingController();
    final name = TextEditingController();
    final address = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Adicionar hidrômetro'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: code,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Código (ex.: WG-0001)'),
          ),
          const SizedBox(height: 12),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Nome (ex.: Casa)')),
          const SizedBox(height: 12),
          TextField(controller: address, decoration: const InputDecoration(labelText: 'Endereço (opcional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Adicionar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final id = code.text.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9-]{3,20}$').hasMatch(id) || name.text.trim().isEmpty) {
      _msg('Código: 3 a 20 letras, números ou hífen. Nome é obrigatório.');
      return;
    }
    try {
      await _db.from('meters').insert({
        'id': id,
        'name': name.text.trim(),
        if (address.text.trim().isNotEmpty) 'address': address.text.trim(),
      });
    } on PostgrestException catch (e) {
      _msg(e.code == '23505' ? 'Esse código já está cadastrado.' : 'Erro ao salvar: ${e.message}');
    }
  }

  void _msg(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Logo(size: 30),
        actions: [
          IconButton(
            tooltip: 'Sair',
            icon: const Icon(Icons.logout),
            onPressed: () => _db.auth.signOut(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('Hidrômetro'),
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _meters,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('Erro: ${snap.error}'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final meters = snap.data!;
          return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
            Text('Seus hidrômetros', style: display(22)),
            const SizedBox(height: 4),
            Text('Escolha qual deseja acompanhar.', style: TextStyle(color: WG.muted)),
            const SizedBox(height: 16),
            if (meters.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Nenhum hidrômetro ainda. Toque em "+ Hidrômetro" e use o código do aparelho.'),
                ),
              ),
            for (final m in meters)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    leading: const Logo(size: 40, showName: false),
                    title: Text(m['name'], style: display(17)),
                    subtitle: Text([m['id'], if (m['address'] != null) m['address']].join(' · ')),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(
                        m['valve_open'] == true ? Icons.lock_open : Icons.lock,
                        color: m['valve_open'] == true ? WG.brand : WG.red,
                        semanticLabel: m['valve_open'] == true ? 'Válvula aberta' : 'Válvula fechada',
                      ),
                      const Icon(Icons.chevron_right),
                    ]),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => MeterPage(meterId: m['id'], name: m['name'])),
                    ),
                  ),
                ),
              ),
          ]);
        },
      ),
    );
  }
}
