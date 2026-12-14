/// Reutiliza uma única conta por e-mail sem mover o vínculo original do cliente.
/// Compartilhar o acesso entre leads exige confirmação explícita na tela.
enum ClientReuseDecision {
  /// Sem cadastro ativo com o e-mail: segue o fluxo normal de criação.
  criarNovo,

  /// Recompra: o cliente existente já pertence a este lead. Reusa como hoje.
  reusarMesmoLead,

  /// Cliente existente sem lead vinculado (ex.: criado à mão na tela
  /// Clientes antes de 2026-07-29). Reusa E grava o `lead_id` — sem o
  /// vínculo o lead nunca sai da lista de leads.
  reusarEVincular,

  /// O mesmo acesso verá ambos os contratos; a UI pede confirmação explícita.
  /// O vínculo original de users.lead_id e os dados de cada proposta são preservados.
  confirmarAcessoCompartilhado,

  /// O e-mail pertence a um usuário que não é Cliente (perfil do painel,
  /// piloto, oficina). Nunca é alvo válido de conversão — bloquear.
  bloquearNaoCliente,
}

ClientReuseDecision decideClientReuse({
  required String proposalLeadId,
  required bool userExists,
  bool existingIsCliente = false,
  String? existingLeadId,
}) {
  if (!userExists) {
    return ClientReuseDecision.criarNovo;
  }
  if (!existingIsCliente) {
    return ClientReuseDecision.bloquearNaoCliente;
  }
  final linkedLeadId = existingLeadId?.trim() ?? '';
  if (linkedLeadId.isEmpty) {
    return ClientReuseDecision.reusarEVincular;
  }
  return linkedLeadId == proposalLeadId
      ? ClientReuseDecision.reusarMesmoLead
      : ClientReuseDecision.confirmarAcessoCompartilhado;
}
