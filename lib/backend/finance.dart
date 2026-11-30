import '/backend/supabase/supabase.dart';

/// Decimal strings cross the API boundary; monetary arithmetic stays in Postgres.
String financeDecimal(String input, {int precision = 2}) {
  var value = input.trim();
  if (value.contains(',')) {
    final grouped =
        RegExp('^(?:[0-9]+|[0-9]{1,3}(?:\\.[0-9]{3})+),[0-9]{1,$precision}\$');
    if (!grouped.hasMatch(value)) {
      throw const FormatException('Separadores de valor inválidos.');
    }
    value = value.replaceAll('.', '').replaceAll(',', '.');
  }
  if (!RegExp('^[0-9]+(?:\\.[0-9]{1,$precision})?\$').hasMatch(value)) {
    throw const FormatException(
        'Informe um valor válido, sem símbolo de moeda.');
  }
  return value;
}

String financeDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

class FinanceApi {
  static Future<Map<String, dynamic>> workspace(String currency, DateTime from,
          DateTime to, String? status, int offset) async =>
      Map<String, dynamic>.from(
          await SupaFlow.client.rpc('s3_finance_workspace', params: {
        'p_currency': currency,
        'p_from': financeDate(from),
        'p_to': financeDate(to),
        'p_status': status,
        'p_offset': offset,
      }) as Map);

  static Future<Map<String, dynamic>> quote(String id, DateTime date) async =>
      Map<String, dynamic>.from(
          await SupaFlow.client.rpc('s3_payment_quote', params: {
        'p_installment': id,
        'p_on': financeDate(date),
      }) as Map);

  static Future<List<Map<String, dynamic>>> history(String id) async =>
      (await SupaFlow.client
              .rpc('s3_payment_history', params: {'p_installment': id}) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
}
