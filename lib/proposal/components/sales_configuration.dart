import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '/backend/supabase/supabase.dart';
import '/core_ui/core_ui.dart';
import '/security/access_control.dart';

/// Panel, stripe and filter are selected in the mandatory configuration editor.
/// Keep their old catalog group out of proposal optionals without changing the
/// catalog or previously saved items. Ignore case, spacing and punctuation.
List<CategoryRow> visibleProposalOptionalCategories(
        Iterable<CategoryRow> rows) =>
    rows
        .where((row) =>
            row.categoryName
                .toLowerCase()
                .replaceAll(RegExp(r'[^a-z0-9]'), '') !=
            'aeronavepainelfiltrofaixa')
        .toList();

class SalesConfiguration {
  String? panel, stripe, filter;
  bool get complete => panel != null && stripe != null && filter != null;
  Map<String, dynamic> toJson() =>
      {'panel': panel, 'stripe': stripe, 'filter': filter};
}

/// Shared by proposal, contract and tracking; persisted values are enforced by SQL.
class SalesConfigurationEditor extends StatefulWidget {
  const SalesConfigurationEditor(
      {super.key,
      this.proposalId,
      this.draft,
      this.editable = true,
      this.onSaved});
  final String? proposalId;
  final SalesConfiguration? draft;
  final bool editable;
  final Future<void> Function()? onSaved;
  @override
  State<SalesConfigurationEditor> createState() =>
      _SalesConfigurationEditorState();
}

class _SalesConfigurationEditorState extends State<SalesConfigurationEditor> {
  late final SalesConfiguration _value = widget.draft ?? SalesConfiguration();
  bool _loading = false, _saving = false, _contract = false;
  String? _error;
  DateTime? _deadline, _override;
  bool get _admin => AccessControl.canDiscount(AccessControl.current);
  bool get _editable =>
      widget.editable &&
      (!_contract ||
          (_admin &&
              _deadline != null &&
              !_deadline!.isBefore(DateUtils.dateOnly(DateTime.now()))));
  @override
  void initState() {
    super.initState();
    if (widget.proposalId != null) _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await SupaFlow.client
          .from('proposal')
          .select(
              'configuration_panel,configuration_stripe,configuration_filter,is_contract')
          .eq('id', widget.proposalId!)
          .single();
      final date = await SupaFlow.client
          .rpc('contract_edit_deadline', params: {'p_id': widget.proposalId});
      if (!mounted) return;
      setState(() {
        _value.panel = r['configuration_panel'];
        _value.stripe = r['configuration_stripe'];
        _value.filter = r['configuration_filter'];
        _contract = r['is_contract'] == true;
        _deadline = DateTime.tryParse(date?.toString() ?? '');
        _error = null;
      });
    } catch (_) {
      if (mounted)
        setState(() => _error =
            'Não foi possível carregar a configuração. Tente novamente.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (!_value.complete) {
      setState(() => _error = 'Selecione painel, faixa e filtro.');
      return;
    }
    setState(() => _saving = true);
    try {
      await SupaFlow.client.rpc('save_sales_configuration', params: {
        'p_id': widget.proposalId,
        'p_panel': _value.panel,
        'p_stripe': _value.stripe,
        'p_filter': _value.filter,
        'p_deadline': _override == null
            ? null
            : DateFormat('yyyy-MM-dd').format(_override!)
      });
      await _load();
      await widget.onSaved?.call();
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Configuração salva e vinculada ao rastreio.')));
    } catch (e) {
      if (mounted)
        setState(() => _error =
            e is PostgrestException ? e.message : 'Não foi possível salvar.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _select(String label, List<String> options, String? value,
          void Function(String?) set) =>
      Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: DropdownButtonFormField<String>(
            isExpanded: true,
            value: options.contains(value) ? value : null,
            dropdownColor: const Color(0xff404040),
            style: const TextStyle(color: Colors.white, fontFamily: 'Roboto'),
            decoration: InputDecoration(
                labelText: '$label *',
                labelStyle: const TextStyle(color: Colors.white70),
                border: const OutlineInputBorder()),
            items: options
                .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                .toList(),
            onChanged: _editable && !_saving
                ? (s) => setState(() {
                      set(s);
                      _error = null;
                    })
                : null,
          ));
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.all(16),
      child: AppCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Configuração obrigatória da aeronave',
            style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 16)),
        const SizedBox(height: 12),
        if (_loading)
          const LinearProgressIndicator()
        else ...[
          _select('Painel', ['MVP', 'Analógico'], _value.panel,
              (s) => _value.panel = s),
          _select('Faixa', ['Azul', 'Verde', 'Preta', 'Vermelha'],
              _value.stripe, (s) => _value.stripe = s),
          _select('Filtro', ['Xflow', 'Redondo'], _value.filter,
              (s) => _value.filter = s),
          Text(
              _deadline == null
                  ? 'Prazo padrão: 125 dias antes da entrega. Defina a previsão de entrega ou um prazo administrativo.'
                  : 'Edição até ${DateFormat('dd/MM/yyyy').format(_deadline!)}. Alerta no painel a partir de 10 dias antes.',
              style: const TextStyle(color: Colors.white70)),
          if (_contract && !_editable)
            const Text(
                'Edição encerrada. Solicite a revisão do prazo ao administrador.',
                style: TextStyle(color: Colors.amber)),
          if (widget.proposalId != null && _admin && _contract)
            TextButton.icon(
                icon: const Icon(Icons.event),
                label: const Text('Alterar prazo de edição'),
                onPressed: _saving
                    ? null
                    : () async {
                        final d = await showDatePicker(
                            context: context,
                            initialDate: _deadline ?? DateTime.now(),
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2100));
                        if (d != null && mounted)
                          setState(() {
                            _override = d;
                            _deadline = d;
                          });
                      }),
          if (widget.proposalId != null && _editable)
            AppPrimaryButton(
                label: _saving ? 'Salvando…' : 'Salvar configuração',
                onPressed: _saving ? null : _save),
        ],
        if (_error != null)
          Text(_error!, style: const TextStyle(color: Colors.redAccent)),
        if (_error != null && widget.proposalId != null)
          TextButton(onPressed: _load, child: const Text('Recarregar')),
      ])));
}

class TrackingConfigurationEditor extends StatefulWidget {
  const TrackingConfigurationEditor(
      {super.key, required this.userAircraftId, this.onSaved});
  final String userAircraftId;
  final Future<void> Function()? onSaved;
  @override
  State<TrackingConfigurationEditor> createState() =>
      _TrackingConfigurationEditorState();
}

class _TrackingConfigurationEditorState
    extends State<TrackingConfigurationEditor> {
  late final _proposal = SupaFlow.client
      .from('user_aircraft')
      .select('proposal_id')
      .eq('id', widget.userAircraftId)
      .single();
  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
      future: _proposal,
      builder: (context, s) {
        if (s.hasError)
          return const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                  'Não foi possível carregar a personalização. Reabra a etapa.'));
        if (!s.hasData)
          return const Padding(
              padding: EdgeInsets.all(24), child: LinearProgressIndicator());
        return SalesConfigurationEditor(
            proposalId: s.data!['proposal_id'], onSaved: widget.onSaved);
      });
}
