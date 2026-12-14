import '/backend/supabase/supabase.dart';
import '/core_ui/core_ui.dart';

/// Leads convertidos continuam vinculados às suas propostas. Uma conta pode
/// acessar vários leads com o mesmo e-mail sem mover users.lead_id.
class LeadConversion {
  LeadConversion._();

  static const _cacheKey = 'leads.convertedIds';

  /// Ids de leads que já possuem cliente vinculado.
  static Future<Set<String>> convertedLeadIds({
    Duration ttl = const Duration(minutes: 2),
  }) async {
    return QueryCache.fetch<Set<String>>(
      key: _cacheKey,
      ttl: ttl,
      fetcher: () async {
        final rows = await SupaFlow.client
            .from('proposal')
            .select('lead_id')
            .eq('is_contract', true)
            .eq('is_deleted', false);
        final users = await UsersTable()
            .queryRows(queryFn: (q) => q.eqOrNull('is_deleted', false));
        return {
          ...rows.map((r) => r['lead_id']).whereType<String>(),
          ...users.map((u) => u.leadId).whereType<String>()
        };
      },
    );
  }

  /// Invalidar depois de converter proposta em contrato (ou excluir cliente),
  /// senão a listagem de Leads segue mostrando quem acabou de virar cliente.
  static void invalidate() => QueryCache.invalidate(_cacheKey);
}
