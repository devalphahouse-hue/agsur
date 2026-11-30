import '/backend/supabase/database/tables/users.dart';

/// Níveis de acesso do painel (RBAC).
///
/// Fonte da verdade única para "quem vê o quê". O menu (`menu_widget`) e o
/// router (`nav.dart`) consultam esta camada; telas com edição condicional
/// (ex.: `view_tracking`) usam [AccessControl.canEditTracking].
///
/// Mapeamento a partir de `users`:
///   profile_type = 'Admin Master'                    → adminMaster (vê tudo)
///   profile_type = 'Vendedor'                        → vendedor
///   profile_type = 'Vendedor' + access_level='vendedor_admin' → vendedorAdmin
///   profile_type = 'Admin' + access_level='documentacao' → adminDocumentacao
///   profile_type = 'Admin' + access_level (outro/NULL)   → adminRecepcao
enum PanelRole {
  adminMaster,
  adminRecepcao,
  adminDocumentacao,
  vendedorAdmin,
  vendedor,
  none
}

class AccessControl {
  AccessControl._();

  /// Papel do usuário logado, cacheado para uso síncrono no router.
  /// Setado no login e a cada build do menu; limpo no logout.
  static PanelRole current = PanelRole.none;

  static PanelRole roleOf(UsersRow? user) =>
      roleOfStrings(user?.profileType, user?.accessLevel);

  /// Deriva o papel a partir das strings cruas (usado no login, antes de
  /// carregar um UsersRow completo).
  static PanelRole roleOfStrings(String? profileType, String? accessLevel) {
    if (profileType == 'Admin Master') return PanelRole.adminMaster;
    if (profileType == 'Vendedor') {
      return accessLevel == 'vendedor_admin'
          ? PanelRole.vendedorAdmin
          : PanelRole.vendedor;
    }
    if (profileType == 'Admin') {
      return accessLevel == 'documentacao'
          ? PanelRole.adminDocumentacao
          : PanelRole.adminRecepcao;
    }
    return PanelRole.none;
  }

  // ── Grupos de rotas (por routeName) ──────────────────────────────────────
  static const _common = {
    'HomePage',
    'Chat',
    'ChatDetail',
    'Profile',
    'ProfileEdit'
  };
  static const _solicitacoes = {'ProfileAnalysis'};
  static const _funil = {
    'Prospecting',
    'ReminderHistory',
    'Leads',
    'ViewEditLead',
    'Proposals',
    'ViewEditProposal',
    'CreateProposal',
    'Contracts',
    'ViewContract',
    'Clients',
    'ViewEditClient',
  };
  static const _pilotos = {'Pilots', 'ViewEditPilots'};
  static const _oficinas = {'oficina', 'oficina_details'};
  static const _vendedores = {'Sellers', 'ViewEditSeller'};
  static const _colaboradores = {'Employees', 'ViewEditEmployees'};
  static const _rastreio = {'Trackings', 'ViewTracking'};
  static const _aeronaves = {
    'RegistedAircraft', 'CreateAircraft', 'AircraftDetails',
    'AvailableAircrafts', 'CreateCategory',
    // Telas de itens por categoria (série/opcionais) — acessadas a partir
    // da tela Categorias desde 2026-07-14 (antes eram rotas órfãs).
    'CreateItemsStandard', 'CreateItemsOptions',
  };
  static const _cartaServico = {'ServicesOffering'};
  static const _cotacao = {'PartQuote'};
  static const _garantias = {'Guarantees'};
  static const _certificados = {'Certificates'};
  static const _taxas = {'ViewEditRates', 'CreateRates'};
  static const _termos = {'ViewEditContractTerms', 'CreateContractTerms'};

  /// Conjunto de rotas permitidas para o papel. adminMaster = tudo.
  static Set<String> allowedRoutes(PanelRole role) {
    switch (role) {
      case PanelRole.adminMaster:
        return _all;
      case PanelRole.adminRecepcao:
        return {
          ..._common,
          ..._pilotos,
          ..._oficinas,
          ..._garantias,
          ..._certificados,
          ..._cartaServico,
          ..._cotacao,
        };
      case PanelRole.vendedorAdmin:
      case PanelRole.adminDocumentacao:
        return {
          ..._common,
          ..._solicitacoes,
          ..._funil,
          ..._rastreio,
          ..._aeronaves,
          ..._cartaServico,
          ..._garantias,
          ..._taxas,
          ..._termos,
        };
      case PanelRole.vendedor:
        // Estoque em leitura (reunião de 2026-09-22: "all sales reps gain full
        // visibility into the aircraft stock"). Entrada/saída/edição seguem
        // com documentação/master — quem decide é a guarda do banco
        // (canManageStock).
        return {..._common, ..._funil, ..._rastreio, 'AvailableAircrafts'};
      case PanelRole.none:
        return _common;
    }
  }

  static final Set<String> _all = {
    'Finance',
    ..._common,
    ..._solicitacoes,
    ..._funil,
    ..._pilotos,
    ..._oficinas,
    ..._vendedores,
    ..._colaboradores,
    ..._rastreio,
    ..._aeronaves,
    ..._cartaServico,
    ..._cotacao,
    ..._garantias,
    ..._certificados,
    ..._taxas,
    ..._termos,
  };

  static bool canView(PanelRole role, String routeName) =>
      role == PanelRole.adminMaster || allowedRoutes(role).contains(routeName);

  /// Só master e documentação podem editar/checar o rastreio. Vendedor
  /// visualiza (view-only); recepção nem vê a tela.
  static bool canEditTracking(PanelRole role) =>
      role == PanelRole.adminMaster ||
      role == PanelRole.adminDocumentacao ||
      role == PanelRole.vendedorAdmin;

  /// Master e documentação abrem proposta/contrato em modo edição
  /// (`typeAccess=edit`: campos editáveis + converter proposta em contrato).
  /// Vendedor e recepção abrem em visualização. As listagens
  /// (`proposals`/`contracts`) consultam isto ao navegar — não hardcode
  /// perfil lá.
  static bool canEditFunil(PanelRole role) =>
      role == PanelRole.adminMaster ||
      role == PanelRole.adminDocumentacao ||
      role == PanelRole.vendedorAdmin;

  static bool canEditProposal(PanelRole role) =>
      role == PanelRole.vendedor || canEditFunil(role);

  static bool canDiscount(PanelRole role) => canEditFunil(role);

  /// Entrada/saída/edição de unidades do estoque. Espelha a guarda do banco
  /// (`tg_available_aircrafts_guard` + RPCs `stock_*`, migration
  /// 20260922120000), que exige `auth_is_admin_documentacao()`.
  static bool canManageStock(PanelRole role) =>
      role == PanelRole.adminMaster ||
      role == PanelRole.adminDocumentacao ||
      role == PanelRole.vendedorAdmin;
}
