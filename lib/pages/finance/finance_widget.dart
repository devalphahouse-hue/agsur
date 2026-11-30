import '/pages/sprint3_theme.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '/backend/finance.dart';
import '/backend/supabase/supabase.dart';
import '/core_ui/core_ui.dart';
import '/security/access_control.dart';

String _error(Object e) {
  if (e is PostgrestException) {
    if (e.code == '23505') {
      return 'Já existe um cadastro com essa identificação.';
    }
    if (['23514', '22003', '22P02'].contains(e.code)) {
      return 'Confira os valores, as taxas e a quantidade de parcelas.';
    }
    if (['42883', 'PGRST202', '42P01'].contains(e.code)) {
      return 'O módulo financeiro ainda precisa ser publicado no servidor.';
    }
    return e.message;
  }
  if (e is FormatException) return e.message.toString();
  return 'Não foi possível concluir. Verifique a conexão e tente novamente.';
}

String _money(dynamic value, String currency) => NumberFormat.currency(
        locale: 'pt_BR', symbol: currency == 'USD' ? 'US\$' : 'R\$')
    .format(num.tryParse('$value') ?? 0);
String _date(String value) =>
    DateFormat('dd/MM/yyyy').format(DateTime.parse(value));
const _statuses = {
  'open': 'A vencer',
  'overdue': 'Em atraso',
  'paid': 'Quitada',
  'void': 'Cancelada'
};

class FinanceWidget extends StatefulWidget {
  const FinanceWidget({super.key});
  static const routeName = 'Finance';
  static const routePath = '/financeiro';
  @override
  State<FinanceWidget> createState() => _FinanceWidgetState();
}

class _FinanceWidgetState extends State<FinanceWidget> {
  String _currency = 'USD';
  String? _status;
  late DateTime _from, _to;
  int _offset = 0, _generation = 0;
  Map<String, dynamic>? _data;
  String? _failure;
  bool _loading = false;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    _from = DateTime(n.year, n.month, 1);
    _to = DateTime(n.year, n.month + 1, 0);
    _load();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_loading) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _generation++;
    super.dispose();
  }

  Future<void> _load({bool clear = false}) async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _failure = null;
      if (clear) _data = null;
    });
    try {
      final data =
          await FinanceApi.workspace(_currency, _from, _to, _status, _offset);
      if (mounted && generation == _generation) setState(() => _data = data);
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() => _failure = _error(e));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _action(Future<void> Function() fn) async {
    try {
      await fn();
      if (mounted) await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_error(e))));
      }
    }
  }

  Future<void> _range() async {
    final selected = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
        initialDateRange: DateTimeRange(start: _from, end: _to));
    if (selected == null || !mounted) return;
    setState(() {
      _from = selected.start;
      _to = selected.end;
      _offset = 0;
    });
    await _load(clear: true);
  }

  Future<String?> _reason(String title) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
                title: Text(title),
                content: TextField(
                    controller: controller,
                    maxLength: 500,
                    decoration: const InputDecoration(
                        labelText: 'Motivo (mínimo 3 caracteres)')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('Voltar')),
                  FilledButton(
                      onPressed: () {
                        if (controller.text.trim().length >= 3) {
                          Navigator.pop(c, controller.text.trim());
                        }
                      },
                      child: const Text('Confirmar'))
                ]));
    // Dialog routes finish their exit animation before disposing their fields.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    controller.dispose();
    return result;
  }

  Future<void> _history(Map<String, dynamic> row) async {
    await showDialog<void>(
        barrierDismissible: false,
        context: context,
        builder: (_) => _HistoryDialog(
            row: row,
            currency: _currency,
            onReverse: (id) async {
              final reason = await _reason('Estornar baixa');
              if (reason == null) return false;
              await SupaFlow.client.rpc('s3_reverse_payment',
                  params: {'p_id': id, 'p_reason': reason});
              return true;
            }));
    if (mounted) await _load();
  }

  Widget _tile(BuildContext context, String title, dynamic value) => SizedBox(
      width: 230,
      child: Card(
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title),
                    const SizedBox(height: 8),
                    Text(_money(value, _currency),
                        style: Theme.of(context).textTheme.titleLarge)
                  ]))));
  @override
  Widget build(BuildContext context) => Sprint3Theme(builder: _screen);

  Widget _screen(BuildContext context) {
    if (AccessControl.current != PanelRole.none &&
        AccessControl.current != PanelRole.adminMaster) {
      return const Center(
          child: Text('Acesso financeiro restrito ao Admin Master.'));
    }
    final rows = (_data?['rows'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final s = Map<String, dynamic>.from(_data?['summary'] as Map? ?? {});
    return AppListScaffold(
        eyebrow: 'GESTÃO FINANCEIRA',
        title: 'Contas e fluxo de caixa',
        description:
            'Valores por moeda. Atualização a cada 30 segundos. Baixas são registros no sistema.',
        actions: [
          IconButton(
              tooltip: 'Atualizar',
              onPressed: _loading ? null : () => _load(),
              icon: const Icon(Icons.refresh)),
          OutlinedButton(
              onPressed: _data == null
                  ? null
                  : () async {
                      await showDialog<void>(
                          barrierDismissible: false,
                          context: context,
                          builder: (_) => _DimensionsDialog(
                              dimensions: List<Map<String, dynamic>>.from(
                                  (_data!['dimensions'] as List).map(
                                      (e) => Map<String, dynamic>.from(e)))));
                      if (mounted) await _load();
                    },
              child: const Text('Plano de contas e centros')),
          FilledButton(
              onPressed: _data == null
                  ? null
                  : () async {
                      await showDialog<void>(
                          barrierDismissible: false,
                          context: context,
                          builder: (_) => _EntryDialog(
                              currency: _currency,
                              dimensions: List<Map<String, dynamic>>.from(
                                  (_data!['dimensions'] as List).map(
                                      (e) => Map<String, dynamic>.from(e)))));
                      if (mounted) await _load();
                    },
              child: const Text('Novo lançamento'))
        ],
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(
              spacing: 14,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownButton<String>(
                    value: _currency,
                    items: const [
                      DropdownMenuItem(value: 'USD', child: Text('USD')),
                      DropdownMenuItem(value: 'BRL', child: Text('BRL'))
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        _currency = v;
                        _offset = 0;
                      });
                      _load(clear: true);
                    }),
                OutlinedButton.icon(
                    onPressed: _range,
                    icon: const Icon(Icons.date_range),
                    label: Text(
                        '${_date(financeDate(_from))} até ${_date(financeDate(_to))}')),
                DropdownButton<String>(
                    value: _status ?? 'all',
                    items: [
                      const DropdownMenuItem(
                          value: 'all', child: Text('Todas as parcelas')),
                      ..._statuses.entries.map((e) =>
                          DropdownMenuItem(value: e.key, child: Text(e.value)))
                    ],
                    onChanged: (v) {
                      setState(() {
                        _status = v == 'all' ? null : v;
                        _offset = 0;
                      });
                      _load(clear: true);
                    }),
              ]),
          if (_loading) const LinearProgressIndicator(),
          if (_failure != null)
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(children: [
                      Text(_failure!),
                      TextButton(
                          onPressed: () => _load(),
                          child: const Text('Tentar novamente'))
                    ]))),
          if (_data != null) ...[
            const SizedBox(height: 16),
            Text('Fluxo do período',
                style: Theme.of(context).textTheme.titleLarge),
            const Text(
                'Previsto: principal por vencimento. Realizado: pagamentos por data da baixa, incluindo encargos. O saldo não inclui caixa anterior.'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _tile(context, 'Entradas previstas', s['expected_in']),
              _tile(context, 'Saídas previstas', s['expected_out']),
              _tile(context, 'Recebido', s['received']),
              _tile(context, 'Pago', s['paid']),
              _tile(
                  context,
                  'Saldo previsto',
                  (num.tryParse('${s['expected_in']}') ?? 0) -
                      (num.tryParse('${s['expected_out']}') ?? 0)),
              _tile(
                  context,
                  'Saldo realizado',
                  (num.tryParse('${s['received']}') ?? 0) -
                      (num.tryParse('${s['paid']}') ?? 0)),
              _tile(context, 'A receber em aberto', s['open_in']),
              _tile(context, 'A pagar em aberto', s['open_out']),
              _tile(context, 'Saldo vencido (pagar e receber)', s['overdue'])
            ]),
            const SizedBox(height: 20),
            Text('Parcelas (${_data!['total']})',
                style: Theme.of(context).textTheme.titleLarge),
            if (rows.isEmpty)
              const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Nenhuma parcela neste período.')),
            ...rows.map((r) => Card(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(spacing: 12, runSpacing: 8, children: [
                            Text(r['title'] as String,
                                style: Theme.of(context).textTheme.titleMedium),
                            Chip(label: Text(_statuses[r['status']] ?? '')),
                            Text(r['kind'] == 'receivable'
                                ? 'A receber'
                                : 'A pagar')
                          ]),
                          Text(
                              'Parcela ${r['installment_no']}/${r['installment_count']} • ${_date(r['due_on'])} • ${r['account']} / ${r['cost_center']}'),
                          Text(
                              'Principal: ${_money(r['amount'], _currency)} • Saldo com encargos: ${_money(r['quote']['balance'], _currency)}'),
                          Wrap(spacing: 8, children: [
                            TextButton(
                                onPressed: () => _history(r),
                                child: const Text('Histórico / estorno')),
                            if (r['status'] != 'paid' && r['status'] != 'void')
                              FilledButton(
                                  onPressed: () async {
                                    await showDialog<void>(
                                        barrierDismissible: false,
                                        context: context,
                                        builder: (_) => _PaymentDialog(
                                            row: r, currency: _currency));
                                    if (mounted) await _load();
                                  },
                                  child: const Text('Registrar baixa')),
                            if (r['status'] != 'void')
                              TextButton(
                                  onPressed: () async {
                                    final reason = await _reason(
                                        'Cancelar lançamento inteiro');
                                    if (reason != null) {
                                      await _action(() async {
                                        await SupaFlow.client
                                            .rpc('s3_void_entry', params: {
                                          'p_id': r['entry_id'],
                                          'p_reason': reason
                                        });
                                      });
                                    }
                                  },
                                  child: const Text('Cancelar lançamento')),
                          ]),
                        ])))),
            Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  TextButton(
                      onPressed: _offset == 0 || _loading
                          ? null
                          : () {
                              setState(() => _offset -= 50);
                              _load(clear: true);
                            },
                      child: const Text('Anterior')),
                  Text(
                      '${_offset + (rows.isEmpty ? 0 : 1)}–${_offset + rows.length} de ${_data!['total']}'),
                  TextButton(
                      onPressed:
                          _offset + rows.length >= (_data!['total'] as num) ||
                                  _loading
                              ? null
                              : () {
                                  setState(() => _offset += 50);
                                  _load(clear: true);
                                },
                      child: const Text('Próxima'))
                ]),
          ],
        ]));
  }
}

class _EntryDialog extends StatefulWidget {
  const _EntryDialog({required this.currency, required this.dimensions});
  final String currency;
  final List<Map<String, dynamic>> dimensions;
  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController(),
      _amount = TextEditingController(),
      _count = TextEditingController(text: '1'),
      _fine = TextEditingController(text: '0'),
      _interest = TextEditingController(text: '0');
  final _request = const Uuid().v4();
  String _kind = 'receivable';
  String? _account, _cost, _errorMessage;
  bool _busy = false;
  DateTime _due = DateTime.now();
  @override
  void dispose() {
    for (final c in [_title, _amount, _count, _fine, _interest]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    try {
      await SupaFlow.client.rpc('s3_create_entry', params: {
        'p_request_id': _request,
        'p_kind': _kind,
        'p_title': _title.text.trim(),
        'p_currency': widget.currency,
        'p_amount': financeDecimal(_amount.text),
        'p_account_id': _account,
        'p_cost_center_id': _cost,
        'p_first_due': financeDate(_due),
        'p_count': int.tryParse(_count.text),
        'p_fine': financeDecimal(_fine.text),
        'p_interest': financeDecimal(_interest.text, precision: 4)
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = _error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(TextEditingController c, String label,
          {bool numeric = false}) =>
      Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
              controller: c,
              enabled: !_busy,
              decoration: InputDecoration(labelText: label),
              keyboardType: numeric
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : TextInputType.text,
              validator: (v) {
                if (v == null || v.trim().isEmpty) return 'Campo obrigatório';
                if (numeric) {
                  try {
                    financeDecimal(v, precision: c == _interest ? 4 : 2);
                  } catch (_) {
                    return 'Valor inválido';
                  }
                }
                return null;
              }));
  Widget _dimension(String kind, String label, String? selected,
          void Function(String?) change) =>
      DropdownButtonFormField<String>(
          initialValue: selected,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: widget.dimensions
              .where((e) => e['kind'] == kind && e['active'] == true)
              .map((e) => DropdownMenuItem<String>(
                  value: e['id'], child: Text(e['name'])))
              .toList(),
          onChanged: _busy ? null : change,
          validator: (v) => v == null ? 'Selecione uma opção' : null);
  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_busy, child: Sprint3Theme(builder: _screen));

  Widget _screen(BuildContext context) => AlertDialog(
          title: Text('Novo lançamento • ${widget.currency}'),
          content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                  child: Form(
                      key: _form,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        DropdownButtonFormField<String>(
                            initialValue: _kind,
                            items: const [
                              DropdownMenuItem(
                                  value: 'receivable',
                                  child: Text('A receber')),
                              DropdownMenuItem(
                                  value: 'payable', child: Text('A pagar'))
                            ],
                            onChanged: _busy
                                ? null
                                : (v) => setState(() => _kind = v!)),
                        _field(_title, 'Descrição'),
                        _field(_amount, 'Valor total', numeric: true),
                        _field(_count, 'Quantidade de parcelas (1–120)',
                            numeric: true),
                        _dimension('account', 'Plano de contas', _account,
                            (v) => setState(() => _account = v)),
                        _dimension('cost_center', 'Centro de custo', _cost,
                            (v) => setState(() => _cost = v)),
                        TextButton(
                            onPressed: _busy
                                ? null
                                : () async {
                                    final d = await showDatePicker(
                                        context: context,
                                        initialDate: _due,
                                        firstDate: DateTime(2000),
                                        lastDate: DateTime(2100));
                                    if (d != null && mounted) {
                                      setState(() => _due = d);
                                    }
                                  },
                            child: Text(
                                'Primeiro vencimento: ${_date(financeDate(_due))}')),
                        _field(_fine, 'Multa única por atraso (%)',
                            numeric: true),
                        _field(_interest, 'Juros simples ao dia (%)',
                            numeric: true),
                        const Text(
                            'Parcelas mensais. Dias inexistentes usam o último dia do mês. Encargos são cobrados antes do principal nas baixas.'),
                        if (_errorMessage != null) Text(_errorMessage!),
                      ])))),
          actions: [
            TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('Voltar')),
            FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Salvando…' : 'Salvar'))
          ]);
}

class _DimensionsDialog extends StatefulWidget {
  const _DimensionsDialog({required this.dimensions});
  final List<Map<String, dynamic>> dimensions;
  @override
  State<_DimensionsDialog> createState() => _DimensionsDialogState();
}

class _DimensionsDialogState extends State<_DimensionsDialog> {
  final _name = TextEditingController();
  String _kind = 'account';
  String? _errorMessage;
  bool _busy = false;
  late final _rows = List<Map<String, dynamic>>.from(widget.dimensions);
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save([Map<String, dynamic>? row]) async {
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    try {
      final id = await SupaFlow.client.rpc('s3_save_dimension', params: {
        'p_kind': row?['kind'] ?? _kind,
        'p_name': row?['name'] ?? _name.text.trim(),
        'p_id': row?['id'],
        'p_active': row == null ? true : row['active'] != true
      });
      if (mounted) {
        setState(() {
          if (row == null) {
            _rows.add({
              'id': id,
              'kind': _kind,
              'name': _name.text.trim(),
              'active': true
            });
            _name.clear();
          } else {
            row['active'] = row['active'] != true;
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => _errorMessage = _error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_busy, child: Sprint3Theme(builder: _screen));

  Widget _screen(BuildContext context) => AlertDialog(
          title: const Text('Plano de contas e centros de custo'),
          content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                DropdownButton<String>(
                    value: _kind,
                    items: const [
                      DropdownMenuItem(
                          value: 'account', child: Text('Plano de contas')),
                      DropdownMenuItem(
                          value: 'cost_center', child: Text('Centro de custo'))
                    ],
                    onChanged:
                        _busy ? null : (v) => setState(() => _kind = v!)),
                TextField(
                    controller: _name,
                    enabled: !_busy,
                    maxLength: 120,
                    decoration: const InputDecoration(labelText: 'Nome')),
                FilledButton(
                    onPressed: _busy ? null : () => _save(),
                    child: const Text('Adicionar')),
                if (_errorMessage != null) Text(_errorMessage!),
                ..._rows.map((r) => ListTile(
                    title: Text(r['name']),
                    subtitle: Text(r['kind'] == 'account'
                        ? 'Plano de contas'
                        : 'Centro de custo'),
                    trailing: Switch(
                        value: r['active'] == true,
                        onChanged: _busy ? null : (_) => _save(r)))),
              ]))),
          actions: [
            TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('Concluir'))
          ]);
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.row, required this.currency});
  final Map<String, dynamic> row;
  final String currency;
  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  final _amount = TextEditingController();
  final _request = const Uuid().v4();
  DateTime _on = DateTime.now();
  Map<String, dynamic>? _quote;
  String? _failure;
  bool _busy = false, _loading = true;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _generation++;
    _amount.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final g = ++_generation;
    setState(() {
      _loading = true;
      _failure = null;
      _quote = null;
    });
    try {
      final q = await FinanceApi.quote(widget.row['id'], _on);
      if (mounted && g == _generation) {
        setState(() {
          _quote = q;
          _amount.text = '${q['balance']}';
        });
      }
    } catch (e) {
      if (mounted && g == _generation) setState(() => _failure = _error(e));
    } finally {
      if (mounted && g == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await SupaFlow.client.rpc('s3_record_payment', params: {
        'p_request_id': _request,
        'p_installment': widget.row['id'],
        'p_amount': financeDecimal(_amount.text),
        'p_on': financeDate(_on)
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _failure = _error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_busy, child: Sprint3Theme(builder: _screen));

  Widget _screen(BuildContext context) => AlertDialog(
          title: const Text('Registrar baixa'),
          content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(widget.row['title']),
                TextButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            final date = await showDatePicker(
                                context: context,
                                initialDate: _on,
                                firstDate: DateTime(2000),
                                lastDate: DateTime.now());
                            if (date != null && mounted) {
                              _on = date;
                              await _load();
                            }
                          },
                    child: Text('Data: ${_date(financeDate(_on))}')),
                if (_loading) const LinearProgressIndicator(),
                if (_quote != null) ...[
                  Text(
                      'Principal em aberto: ${_money(_quote!['principal'], widget.currency)}'),
                  Text(
                      'Multa nesta baixa: ${_money(_quote!['fine'], widget.currency)}'),
                  Text(
                      'Juros nesta baixa: ${_money(_quote!['interest'], widget.currency)}'),
                  Text(
                      'Total em aberto: ${_money(_quote!['balance'], widget.currency)}')
                ],
                TextField(
                    controller: _amount,
                    enabled: !_busy && !_loading,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                        labelText: 'Valor pago (total ou parcial)')),
                if (_failure != null) Text(_failure!),
              ]))),
          actions: [
            TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('Voltar')),
            FilledButton(
                onPressed: _busy || _quote == null ? null : _save,
                child: Text(_busy ? 'Registrando…' : 'Confirmar baixa'))
          ]);
}

class _HistoryDialog extends StatefulWidget {
  const _HistoryDialog(
      {required this.row, required this.currency, required this.onReverse});
  final Map<String, dynamic> row;
  final String currency;
  final Future<bool> Function(String) onReverse;
  @override
  State<_HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<_HistoryDialog> {
  late Future<List<Map<String, dynamic>>> _future;
  String? _errorMessage;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _future = FinanceApi.history(widget.row['id']);
  }

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_busy, child: Sprint3Theme(builder: _screen));

  Widget _screen(BuildContext context) => AlertDialog(
          title: const Text('Histórico de baixas'),
          content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (_errorMessage != null) Text(_errorMessage!),
                FutureBuilder<List<Map<String, dynamic>>>(
                    future: _future,
                    builder: (c, s) {
                      if (s.hasError) return Text(_error(s.error!));
                      if (!s.hasData) return const LinearProgressIndicator();
                      if (s.data!.isEmpty) {
                        return const Text('Nenhuma baixa registrada.');
                      }
                      return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: s.data!
                              .map((p) => ListTile(
                                  title: Text(
                                      '${_money(p['amount'], widget.currency)} • ${_date(p['paid_on'])}'),
                                  subtitle: Text(
                                      '${p['source'] == 'automatic' ? 'Automática' : 'Manual'} • ${p['reversed_at'] == null ? 'Registrada' : 'Estornada: ${p['reversal_reason']}'}'),
                                  trailing: p['reversed_at'] != null
                                      ? null
                                      : TextButton(
                                          onPressed: _busy
                                              ? null
                                              : () async {
                                                  setState(() => _busy = true);
                                                  try {
                                                    if (await widget.onReverse(
                                                            p['id']) &&
                                                        mounted) {
                                                      setState(() => _future =
                                                          FinanceApi.history(
                                                              widget
                                                                  .row['id']));
                                                    }
                                                  } catch (e) {
                                                    if (mounted) {
                                                      setState(() =>
                                                          _errorMessage =
                                                              _error(e));
                                                    }
                                                  } finally {
                                                    if (mounted) {
                                                      setState(
                                                          () => _busy = false);
                                                    }
                                                  }
                                                },
                                          child: const Text('Estornar'))))
                              .toList());
                    }),
              ]))),
          actions: [
            TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('Fechar'))
          ]);
}
