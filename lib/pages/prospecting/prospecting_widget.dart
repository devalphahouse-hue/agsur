import '/pages/sprint3_theme.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:url_launcher/url_launcher.dart';
import '/backend/supabase/supabase.dart';
import '/core_ui/core_ui.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/security/access_control.dart';
import '/leads/view_edit_lead/view_edit_lead_widget.dart';

String _failure(Object e) {
  if (e is PostgrestException) {
    if (e.code == '23505') {
      return 'O contato ou vínculo já está cadastrado. Atualize a lista.';
    }
    if (['42883', 'PGRST202', '42P01'].contains(e.code)) {
      return 'A prospecção ainda precisa ser publicada no servidor.';
    }
    return e.message;
  }
  if (e is FunctionException) {
    final code = e.details is Map ? e.details['error'] : null;
    return switch (code) {
      'google_places_not_configured' =>
        'A busca ainda não está configurada. Cadastre GOOGLE_PLACES_API_KEY no servidor.',
      'google_quota' => 'A cota do Google foi atingida. Tente mais tarde.',
      'search_rate_limit' => 'Limite de buscas atingido. Aguarde um minuto.',
      'invalid_session' => 'Sua sessão expirou. Entre novamente.',
      'search_not_available' =>
        'Busca indisponível para este usuário. Verifique a configuração do servidor.',
      _ => 'Não foi possível consultar o Google. Tente novamente.',
    };
  }
  return 'Não foi possível concluir. Verifique a conexão e tente novamente.';
}

class ProspectingWidget extends StatefulWidget {
  const ProspectingWidget({super.key});
  static const routeName = 'Prospecting';
  static const routePath = '/prospeccao';
  @override
  State<ProspectingWidget> createState() => _ProspectingWidgetState();
}

class _ProspectingWidgetState extends State<ProspectingWidget> {
  final _segment = TextEditingController(), _location = TextEditingController();
  List<Map<String, dynamic>> _places = [];
  String? _next, _errorMessage;
  bool _busy = false, _searched = false;
  String? _searchedSegment, _searchedLocation;
  @override
  void dispose() {
    _segment.dispose();
    _location.dispose();
    super.dispose();
  }

  Future<void> _search({bool next = false}) async {
    if (_busy) return;
    final segment = next ? _searchedSegment! : _segment.text.trim(),
        location = next ? _searchedLocation! : _location.text.trim();
    if (segment.length < 2 || location.length < 2) {
      setState(() => _errorMessage =
          'Informe segmento e localização (mínimo 2 caracteres cada).');
      return;
    }
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    try {
      final response = await SupaFlow.client.functions.invoke('places-search',
          body: {
            'segment': segment,
            'location': location,
            if (next) 'pageToken': _next
          });
      if (!mounted) return;
      final data = Map<String, dynamic>.from(response.data as Map);
      final rows = (data['places'] as List)
          .map((p) => Map<String, dynamic>.from(p as Map))
          .toList();
      setState(() {
        _places = rows;
        _next = data['nextPageToken'];
        _searched = true;
        _searchedSegment = segment;
        _searchedLocation = location;
      });
    } catch (e) {
      if (mounted) setState(() => _errorMessage = _failure(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(dynamic raw) async {
    final uri = Uri.tryParse('$raw');
    if (uri == null || !['http', 'https'].contains(uri.scheme)) return;
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
          mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Não foi possível abrir o endereço.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Não foi possível abrir o endereço.')));
      }
    }
  }

  Future<void> _contact(Map<String, dynamic> place) async {
    final id = await showDialog<String>(
        barrierDismissible: false,
        context: context,
        builder: (_) => _ProspectContactDialog(placeId: place['id']));
    if (id == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('Oportunidade vinculada ao CRM.'),
        action: SnackBarAction(
            label: 'Abrir lead',
            onPressed: () => context.pushNamed(ViewEditLeadWidget.routeName,
                queryParameters: {
                  'leadId': serializeParam(id, ParamType.String),
                  'typeAccess': serializeParam('edit', ParamType.String),
                  'fullname': serializeParam('Lead', ParamType.String)
                }.withoutNulls))));
  }

  @override
  Widget build(BuildContext context) => Sprint3Theme(builder: _screen);

  Widget _screen(BuildContext context) {
    if (AccessControl.current != PanelRole.none &&
        !AccessControl.canView(
            AccessControl.current, ProspectingWidget.routeName)) {
      return const Center(child: Text('Sem acesso à prospecção.'));
    }
    return AppListScaffold(
        eyebrow: 'FUNIL COMERCIAL',
        title: 'Prospecção de empresas',
        description:
            'Busque por segmento e região. Consulte dados públicos e vincule oportunidades ao CRM.',
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                    width: 300,
                    child: TextField(
                        controller: _segment,
                        enabled: !_busy,
                        maxLength: 100,
                        decoration: const InputDecoration(
                            labelText: 'Segmento',
                            hintText: 'Ex.: aviação agrícola'))),
                SizedBox(
                    width: 300,
                    child: TextField(
                        controller: _location,
                        enabled: !_busy,
                        maxLength: 150,
                        decoration: const InputDecoration(
                            labelText: 'Cidade, estado ou região',
                            hintText: 'Ex.: Ribeirão Preto, SP'),
                        onSubmitted: (_) => _search())),
                FilledButton.icon(
                    onPressed: _busy ? null : () => _search(),
                    icon: const Icon(Icons.search),
                    label: Text(_busy ? 'Consultando…' : 'Buscar empresas')),
              ]),
          if (_busy) const LinearProgressIndicator(),
          if (_errorMessage != null)
            Padding(
                padding: const EdgeInsets.all(16), child: Text(_errorMessage!)),
          if (_searched) ...[
            const SizedBox(height: 12),
            const Text('Google Maps',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
            Text(
                'Resultados de “$_searchedSegment” em $_searchedLocation. Dados consultados agora; disponibilidade de telefone e site varia por empresa.'),
            if (_places.isEmpty)
              const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                      'Nenhuma empresa encontrada. Experimente outro segmento ou região.')),
            ..._places.map((p) => Card(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p['name'],
                              style: Theme.of(context).textTheme.titleLarge),
                          const SizedBox(height: 8),
                          Text(p['address'] ?? ''),
                          if ((p['phone'] as String? ?? '').isNotEmpty)
                            SelectableText(p['phone']),
                          if (p['rating'] != null)
                            Text(
                                'Avaliação: ${p['rating']} / 5 (${p['ratingCount'] ?? 0} avaliações)'),
                          for (final a in p['attributions'] as List? ?? [])
                            TextButton(
                                onPressed: a['uri'] == null
                                    ? null
                                    : () => _open(a['uri']),
                                child: Text(a['provider'] ?? '')),
                          Wrap(spacing: 8, runSpacing: 6, children: [
                            if (p['website'] != null)
                              TextButton.icon(
                                  onPressed: () => _open(p['website']),
                                  icon: const Icon(Icons.language),
                                  label: const Text('Site')),
                            if (p['maps'] != null)
                              TextButton.icon(
                                  onPressed: () => _open(p['maps']),
                                  icon: const Icon(Icons.map_outlined),
                                  label: const Text('Ver no Google Maps')),
                            FilledButton(
                                onPressed: () => _contact(p),
                                child: const Text('Vincular ao CRM'))
                          ]),
                        ])))),
            if (_next != null)
              TextButton(
                  onPressed: _busy ? null : () => _search(next: true),
                  child: const Text('Próxima página')),
          ],
          const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text(
                  'No CRM, informe os dados obtidos diretamente com o contato ou vincule um lead já cadastrado. As avaliações e os dados da consulta permanecem no Google; o vínculo guarda apenas o identificador do local.')),
        ]));
  }
}

class _ProspectContactDialog extends StatefulWidget {
  const _ProspectContactDialog({required this.placeId});
  final String placeId;
  @override
  State<_ProspectContactDialog> createState() => _ProspectContactDialogState();
}

class _ProspectContactDialogState extends State<_ProspectContactDialog> {
  final _name = TextEditingController(),
      _phone = TextEditingController(),
      _email = TextEditingController(),
      _company = TextEditingController(),
      _leadSearch = TextEditingController();
  final _request = const Uuid().v4();
  late Future<List<Map<String, dynamic>>> _leads;
  bool _existing = false, _busy = false;
  String? _selected, _errorMessage;
  @override
  void initState() {
    super.initState();
    _leads = _loadLeads();
  }

  Future<List<Map<String, dynamic>>> _loadLeads() async {
    var query = SupaFlow.client
        .from('leads')
        .select('id,fullname')
        .eq('active', true)
        .eq('is_deleted', false);
    final term = _leadSearch.text.trim();
    if (term.isNotEmpty) query = query.ilike('fullname', '%$term%');
    return List<Map<String, dynamic>>.from(
        await query.order('fullname').limit(50));
  }

  void _searchLead() {
    setState(() {
      _selected = null;
      _leads = _loadLeads();
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _company, _leadSearch]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_existing && _selected == null) {
      setState(() => _errorMessage = 'Selecione um lead.');
      return;
    }
    if (!_existing &&
        (_name.text.trim().length < 2 ||
            (_phone.text.trim().isEmpty && _email.text.trim().isEmpty))) {
      setState(() =>
          _errorMessage = 'Informe nome e telefone ou e-mail do contato.');
      return;
    }
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    try {
      final id = await SupaFlow.client.rpc('s3_link_place', params: {
        'p_request_id': _request,
        'p_place_id': widget.placeId,
        'p_lead_id': _existing ? _selected : null,
        'p_contact': _existing
            ? null
            : {
                'name': _name.text.trim(),
                'phone': _phone.text.trim(),
                'email': _email.text.trim(),
                'company_name': _company.text.trim()
              }
      });
      if (mounted) Navigator.pop(context, id as String);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = _failure(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_busy, child: Sprint3Theme(builder: _screen));

  Widget _screen(BuildContext context) => AlertDialog(
          title: const Text('Vincular oportunidade ao CRM'),
          content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                SwitchListTile(
                    title: const Text('Vincular lead existente'),
                    value: _existing,
                    onChanged:
                        _busy ? null : (v) => setState(() => _existing = v)),
                if (_existing) ...[
                  TextField(
                      controller: _leadSearch,
                      enabled: !_busy,
                      onSubmitted: (_) => _searchLead(),
                      decoration: InputDecoration(
                          labelText: 'Buscar lead pelo nome',
                          suffixIcon: IconButton(
                              onPressed: _busy ? null : _searchLead,
                              icon: const Icon(Icons.search)))),
                  const Text(
                      'Até 50 resultados. Refine a busca para localizar o contato.'),
                  FutureBuilder<List<Map<String, dynamic>>>(
                      future: _leads,
                      builder: (c, s) {
                        if (s.hasError) return Text(_failure(s.error!));
                        if (!s.hasData) return const LinearProgressIndicator();
                        return DropdownButtonFormField<String>(
                            key: ValueKey(_leadSearch.text),
                            initialValue: _selected,
                            isExpanded: true,
                            decoration: const InputDecoration(
                                labelText: 'Lead cadastrado'),
                            items: s.data!
                                .map((r) => DropdownMenuItem<String>(
                                    value: r['id'],
                                    child: Text(r['fullname'] ?? 'Lead')))
                                .toList(),
                            onChanged: _busy
                                ? null
                                : (v) => setState(() => _selected = v));
                      }),
                ] else ...[
                  const Text(
                      'Cadastre os dados fornecidos pelo próprio contato ou obtidos em fonte independente do Google.'),
                  for (final field in [
                    (_name, 'Nome do contato'),
                    (_phone, 'Telefone'),
                    (_email, 'E-mail'),
                    (_company, 'Empresa')
                  ])
                    Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: TextField(
                            controller: field.$1,
                            enabled: !_busy,
                            maxLength: field.$1 == _company
                                ? 240
                                : field.$1 == _email
                                    ? 254
                                    : field.$1 == _phone
                                        ? 40
                                        : 120,
                            decoration: InputDecoration(labelText: field.$2))),
                ],
                if (_errorMessage != null) Text(_errorMessage!),
              ]))),
          actions: [
            TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('Voltar')),
            FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Salvando…' : 'Salvar vínculo'))
          ]);
}
