import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:intl/intl.dart';

import '/security/action_feedback.dart';
import '/pages/shared/cancel_contract_dialog/cancel_contract_dialog.dart';
import '/security/write_guard.dart';
import '/backend/paged_query.dart';

import '/auth/supabase_auth/auth_util.dart';
import '/backend/supabase/supabase.dart';
import '/core_ui/core_ui.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/security/access_control.dart';
import '/index.dart';
import 'contracts_model.dart';

export 'contracts_model.dart';

class ContractsWidget extends StatefulWidget {
  const ContractsWidget({super.key});

  static String routeName = 'Contracts';
  static String routePath = '/contracts';

  @override
  State<ContractsWidget> createState() => _ContractsWidgetState();
}

class _ContractsWidgetState extends State<ContractsWidget> {
  late ContractsModel _model;
  final scaffoldKey = GlobalKey<ScaffoldState>();
  String _query = '';
  bool _showCancelled = false;
  bool _disposed = false;
  int _page = 1;
  int _perPage = kDefaultPerPage;

  void _goToPage(int p) => safeSetState(() => _page = p);
  void _setPerPage(int n) => safeSetState(() {
        _perPage = n;
        _page = 1;
      });

  /// `is_contract=true` também vai para o servidor: filtrar em Dart depois de
  /// paginar devolveria páginas curtas e um total errado (a view traz
  /// propostas e contratos na mesma consulta).
  Future<PagedResult<VwContractDataRow>> _fetchPage() => queryPage(
        table: VwContractDataTable(),
        page: _page,
        perPage: _perPage,
        queryFn: (q) {
          var f = q.eq('is_contract', true);
          f = _showCancelled
              ? f.not('cancelled_at', 'is', null)
              : f.isFilter('cancelled_at', null);
          if (_query.trim().isNotEmpty) {
            f = f.or(orIlike(
              const ['company_name', 'id_ref', 'aircraft_model'],
              _query,
            ));
          }
          return f.order('created_at');
        },
      );

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => ContractsModel());

    SchedulerBinding.instance.addPostFrameCallback((_) async {
      try {
        final user = await QueryCache.fetch<List<UsersRow>>(
          key: 'contracts.currentUser:$currentUserUid',
          ttl: const Duration(minutes: 5),
          fetcher: () => UsersTable().queryRows(
            queryFn: (q) => q.eqOrNull('id', currentUserUid),
          ),
        );
        if (_disposed) return;
        _model.user = user;
        safeSetState(() {});
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _model.dispose();
    super.dispose();
  }

  bool get _canEdit => AccessControl.canEditFunil(
      AccessControl.roleOf(_model.user?.firstOrNull));

  String _money(num? v) {
    if (v == null) return r'$ 0';
    return formatNumber(v,
        formatType: FormatType.decimal,
        decimalType: DecimalType.periodDecimal,
        currency: r'$ ');
  }

  void _refresh() => safeSetState(() {});

  /// Contrato não se exclui — se cancela.
  ///
  /// A diferença não é de nomenclatura: exclusão apagaria a venda do histórico,
  /// enquanto o cancelamento **preserva o registro** e acrescenta motivo, autor
  /// e data. O contrato continua na listagem com o selo "Cancelado".
  ///
  /// Grava direto em `contract` (não na proposta): a proposta segue existindo e
  /// válida — o que foi cancelado é o contrato.
  Future<void> _confirmCancel(VwContractDataRow item) async {
    final ref = '#${item.idRef ?? '0000000'}';
    final contractId = item.contractId;
    if (contractId == null || contractId.isEmpty) {
      showWriteError(context,
          'Contrato sem registro vinculado. Atualize a página e tente de novo.');
      return;
    }

    String? unavailable;
    try {
      final recipients=await SupaFlow.client.rpc('whatsapp_reminder_recipients',params:{'p_lead_id':item.leadId,'p_type':'vendedor'});
      final valid=(recipients as List).any((r){final digits=(r['phone']?.toString() ?? '').replaceAll(RegExp(r'[^0-9]'),'');return RegExp(r'^(55)?[1-9][0-9]{9,10}$').hasMatch(digits);});
      if(!valid) unavailable='O vendedor responsável está sem telefone válido ou ativo. Atualize o cadastro em Vendedores para habilitar o WhatsApp. Você pode manter o retorno interno.';
    } catch (_) {unavailable='Não foi possível verificar o WhatsApp do vendedor. O retorno pode ser programado no painel.';}
    if(!mounted)return;
    final info = await askCancelContract(context, referencia: ref, whatsappUnavailableReason: unavailable);
    if (info == null || !mounted) return;

    // Segundo passo: repete o que será gravado antes de gravar.
    final confirmou =
        await confirmCancelSummary(context, referencia: ref, info: info);
    if (!confirmou || !mounted) return;

    final ok = await runAction(
      context,
      contexto: 'contratos.cancelar',
      success: 'Contrato $ref cancelado',
      failure: 'Não foi possível cancelar o contrato.',
      action: () async {
        await SupaFlow.client.rpc('cancel_contract_with_follow_up', params: {
          'p_contract_id': contractId,
          'p_reason': info.motivo.codigo,
          'p_note': info.observacao,
          'p_follow_up_at': info.followUpAt?.toUtc().toIso8601String(),
          'p_whatsapp_consent': info.whatsAppConsent,
        });
      },
    );
    if (ok) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return AppListScaffold(
      eyebrow: 'Funil de vendas',
      title: 'Contratos',
      description:
          'Contratos ativos e cancelados. Use o filtro Cancelados para consultar motivo e retorno. O cliente permanece em Clientes.',
      search: AppSearchInput(
        value: _query,
        placeholder: 'Buscar por empresa, ID ou aeronave...',
        onChanged: (v) => setState(() {
          _query = v;
          _page = 1;
        }),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final (cancelled, label) in [
                (false, 'Em andamento'),
                (true, 'Cancelados')
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _showCancelled == cancelled,
                  onSelected: (_) => setState(() {
                    _showCancelled = cancelled;
                    _page = 1;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          FutureBuilder<PagedResult<VwContractDataRow>>(
            future: _fetchPage(),
            builder: (context, snap) {
              if (snap.hasError)
                return const Text('Não foi possível carregar os contratos.');
              if (!snap.hasData) {
                return Column(
                  children: List.generate(
                    4,
                    (_) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: AppSkeleton.box(height: 86),
                    ),
                  ),
                );
              }
              final paged = snap.data!;
              final list = paged.items;
              if (list.isEmpty) {
                return AppCard(
                  child: AppEmptyState(
                    icon: Icons.description_outlined,
                    title: _showCancelled
                        ? 'Nenhum contrato cancelado'
                        : 'Nenhum contrato encontrado',
                    description:
                        _query.isEmpty ? null : 'Tente outro termo de busca.',
                  ),
                );
              }
              // Sem seleção múltipla: cancelamento exige um motivo POR contrato.
              // Em lote, ou o usuário atribuiria o mesmo motivo a todos (registro
              // sem valor) ou responderia N modais seguidas.
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppDataTable<VwContractDataRow>(
                    items: list,
                    rowId: (c) => c.id ?? '',
                    onRowTap: (c) => context.pushNamed(
                      ViewContractWidget.routeName,
                      queryParameters: {
                        'proposalId': serializeParam(c.id, ParamType.String),
                        'typeAccess': serializeParam(
                            _canEdit ? 'edit' : 'view', ParamType.String),
                        'companyName':
                            serializeParam(c.companyName, ParamType.String),
                      }.withoutNulls,
                    ),
                    columns: [
                      AppDataColumn(
                        label: 'ID',
                        width: 96,
                        cell: (c) =>
                            AppCellText('#${c.idRef ?? '0000000'}', bold: true),
                      ),
                      AppDataColumn(
                        label: 'Aeronave',
                        flex: 3,
                        cell: (c) => AppCellText(
                          c.aircraftModel ?? 'Modelo não informado',
                          muted: true,
                        ),
                      ),
                      AppDataColumn(
                        label: 'Empresa',
                        flex: 3,
                        cell: (c) => AppCellText(
                          (c.companyName ?? '').isNotEmpty
                              ? c.companyName!
                              : '—',
                          muted: true,
                        ),
                      ),
                      AppDataColumn(
                        label: 'Vendedor',
                        flex: 2,
                        cell: (c) => AppCellText(
                          (c.createdByName ?? '').isNotEmpty
                              ? c.createdByName!
                              : '—',
                          muted: true,
                        ),
                      ),
                      AppDataColumn(
                        label: 'Data',
                        width: 100,
                        cell: (c) => AppCellText(
                          c.createdAt != null
                              ? dateTimeFormat('d/M/y', c.createdAt)
                              : '—',
                          muted: true,
                        ),
                      ),
                      AppDataColumn(
                        label: 'Valor/Status',
                        width: 150,
                        align: Alignment.centerRight,
                        cell: (c) => Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AppStatusBadge(
                              label: c.isCancelled ? 'Cancelado' : 'Contrato',
                              icon: c.isCancelled
                                  ? Icons.block_rounded
                                  : Icons.verified_outlined,
                              tone: c.isCancelled
                                  ? AppStatusTone.danger
                                  : AppStatusTone.success,
                              dense: true,
                            ),
                            const SizedBox(height: 5),
                            AppCellText(_money(c.fullprice), bold: true),
                            if (c.isCancelled) ...[
                              const SizedBox(height: 3),
                              AppCellText(
                                MotivoCancelamento.rotuloDe(
                                    c.cancellationReason),
                                muted: true,
                              ),
                              if ((c.cancellationNote ?? '').isNotEmpty)
                                AppCellText(c.cancellationNote!, muted: true),
                              if (c.cancellationFollowUpAt
                                  case final DateTime due)
                                AppCellText(
                                  c.cancellationFollowUpDoneAt != null
                                      ? 'Contato concluído'
                                      : 'Retorno em ${DateFormat('dd/MM/yyyy HH:mm').format(due.toLocal())}',
                                  muted: true,
                                ),
                            ],
                          ],
                        ),
                      ),
                      AppDataColumn(
                        label: 'Ações',
                        width: 64,
                        align: Alignment.centerRight,
                        // Já cancelado não mostra a ação — cancelar duas vezes só
                        // sobrescreveria o motivo e a data do primeiro cancelamento.
                        cell: (c) => _canEdit && !c.isCancelled
                            ? AppRowAction(
                                icon: Icons.block_rounded,
                                tooltip: 'Cancelar contrato',
                                danger: true,
                                onPressed: () => _confirmCancel(c),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                  AppPagination(
                    result: paged,
                    onPageChanged: _goToPage,
                    onPerPageChanged: _setPerPage,
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
