// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/flutter_flow_util.dart';
// Imports other custom actions
// Imports custom functions
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!


import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:intl/intl.dart';
import 'package:http/http.dart' as http;

import 'abrir_pdf_gerado.dart';

// ===================== HELPERS =====================

DateTime addMonths(DateTime date, int months) {
  int newYear = date.year + ((date.month + months - 1) ~/ 12);
  int newMonth = ((date.month + months - 1) % 12) + 1;
  int newDay = date.day;
  int lastDayOfNewMonth = DateTime(newYear, newMonth + 1, 0).day;
  if (newDay > lastDayOfNewMonth) newDay = lastDayOfNewMonth;
  return DateTime(newYear, newMonth, newDay);
}

// Regra de negócio (cliente, 2026-07-15): TODO valor monetário do PDF
// arredonda SEMPRE PARA CIMA na unidade inteira — $ 1.138.684,91 vira
// $ 1.138.685,00. O round nos centavos antes do ceil evita que ruído de
// ponto flutuante (ex.: X,000000002) empurre o valor um dólar acima.
// EXCEÇÃO (cliente, 2026-07-21): a tabela de parcelas do plano de
// financiamento NÃO arredonda — ver calcularParcelas.
double roundUp(double value) {
  return ((value * 100).round() / 100).ceilToDouble();
}

String formatCurrency(double value) {
  final formatter = NumberFormat("#,##0.00", "en_US");
  return "\$ ${formatter.format(roundUp(value))}";
}

// Formata SEM arredondar para cima (centavos reais). Uso exclusivo da
// tabela de parcelas — o resto do PDF segue formatCurrency/roundUp.
String formatCurrencyExact(double value) {
  final formatter = NumberFormat("#,##0.00", "en_US");
  return "\$ ${formatter.format(value)}";
}

String formatCurrencyU(double value) {
  final formatter = NumberFormat("#,##0.00", "en_US");
  return "U\$${formatter.format(roundUp(value))}";
}

Future<pw.ImageProvider> safeNetworkImage(String url) async {
  final uri = Uri.parse(url);
  final res = await http.get(uri);
  if (res.statusCode != 200) {
    throw Exception('Falha ao baixar imagem ($url). Status: ${res.statusCode}');
  }
  final contentType = res.headers['content-type'] ?? '';
  if (!contentType.startsWith('image/')) {
    throw Exception('URL não retornou imagem válida. content-type="$contentType"');
  }
  return pw.MemoryImage(res.bodyBytes);
}

String normalizeTypeDoc(dynamic v) {
  if (v == null) return '';
  final s = v.toString().trim();
  if (s.isEmpty) return '';
  if (s.toLowerCase() == 'não cadastrado' || s.toLowerCase() == 'nao cadastrado') return '';
  return s;
}

// ===================== PARCELAS =====================
// Regra do cliente (2026-07-21): aqui NÃO se arredonda nada — nem
// principal, nem juros, nem pgto total, nem saldo. O crédito total (esse
// sim já arredondado) é dividido pelo nº de parcelas e os juros são
// calculados sobre o saldo exato; os centavos reais ficam no PDF.
// Arredondar cada linha desalinharia a soma das parcelas do crédito
// total financiado.
List<Map<String, dynamic>> calcularParcelas(
  double creditoTotal,
  int numParcelas,
  DateTime dataCredito,
  double taxaJurosEfetivos,
) {
  final double principalParcelado = creditoTotal / numParcelas;
  double principalRestante = creditoTotal;
  List<Map<String, dynamic>> parcelas = [];
  DateTime dataParcela = addMonths(dataCredito, 6);

  for (int i = 1; i <= numParcelas; i++) {
    DateTime dataAnterior = (i == 1) ? dataCredito : addMonths(dataCredito, 6 * (i - 1));
    int diasJuros = dataParcela.difference(dataAnterior).inDays;
    double juros = (principalRestante * taxaJurosEfetivos / 360) * diasJuros;
    double pagamentoTotal = principalParcelado + juros;
    principalRestante -= principalParcelado;
    if (principalRestante < 0) principalRestante = 0;
    // Última parcela: mata o resíduo de ponto flutuante da divisão.
    if (i == numParcelas && principalRestante < 1) principalRestante = 0;

    parcelas.add({
      'n': i.toString(),
      'data': DateFormat('dd/MM/yyyy').format(dataParcela),
      'principal': formatCurrencyExact(principalParcelado),
      'juros': formatCurrencyExact(juros),
      'total': formatCurrencyExact(pagamentoTotal),
      'saldo': formatCurrencyExact(principalRestante),
      'dias': diasJuros.toString(),
    });
    dataParcela = addMonths(dataParcela, 6);
  }
  return parcelas;
}

/// Normaliza texto livre antes de renderizar no PDF. A fonte padrão do
/// pacote `pdf` (Helvetica/WinAnsi) não cobre aspas curvas, travessões,
/// reticências, prime/double-prime (pés/polegadas), nbsp e símbolos afins —
/// eles saíam como caracteres quebrados/inválidos (BUG-004). Aqui os mapeamos
/// para equivalentes ASCII seguros. Acentos do português já são suportados.
String _pdfSafe(String? input) {
  if (input == null) return '';
  var s = input;
  const replacements = <String, String>{
    '‘': "'", // U+2018
    '’': "'", // U+2019
    '‚': "'", // U+201A
    '‛': "'", // U+201B
    '“': '"', // U+201C
    '”': '"', // U+201D
    '„': '"', // U+201E
    '‟': '"', // U+201F
    '′': "'", // U+2032
    '″': '"', // U+2033
    '‵': "'", // U+2035
    '‶': '"', // U+2036
    '–': '-', // U+2013
    '—': '-', // U+2014
    '‒': '-', // U+2012
    '―': '-', // U+2015
    '…': '...', // U+2026
    ' ': ' ', // U+00A0
    ' ': ' ', // U+202F
    ' ': ' ', // U+2007
    ' ': ' ', // U+2009
    '•': '-', // U+2022
    '●': '-', // U+25CF
    '·': '-', // U+00B7
    '™': '(TM)', // U+2122
    '®': '(R)', // U+00AE
    '℠': '(SM)', // U+2120
    '﻿': '', // U+FEFF
    '​': '', // U+200B
    '‌': '', // U+200C
    '‍': '', // U+200D
  };
  replacements.forEach((k, v) => s = s.replaceAll(k, v));
  // Remove caracteres de controle remanescentes (preserva \n e \t).
  s = s.replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F]'), '');
  return s;
}

// Padding compacto das linhas da página do plano de financiamento — ela
// concentra parcelas + condições + banco + totais num único A4 (layout da
// colagem do cliente, 2026-07-21) e não fecha com o padding padrão.
const _densePad = pw.EdgeInsets.symmetric(vertical: 1.2, horizontal: 8);

// ===================== COLORS =====================
final _darkBg = PdfColor.fromHex('#333333');
final _white = PdfColors.white;
final _black = PdfColors.black;
final _headerTableBg = PdfColor.fromHex('#4a4a4a');
final _lightGrey = PdfColor.fromHex('#f5f5f5');

// ===================== SHARED WIDGETS =====================

pw.Widget _buildHeader(pw.ImageProvider logoImage, String year, String clientName, String invoiceRef, String date, String previsaoEntrega, {String? proposalYear}) {
  return pw.Column(children: [
    // Dark banner with logo + PROPOSTA title
    pw.Container(
      color: _darkBg,
      padding: const pw.EdgeInsets.all(12),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            flex: 3,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Image(logoImage, width: 220),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Representante AGSUR AVIONES',
                  style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold),
                ),
                pw.Text(
                  'CNPJ.: 38.097.750/0001-04 / IE.: 127.705.682.110',
                  style: pw.TextStyle(fontSize: 6, color: _white),
                ),
                pw.Text(
                  'Rua Francisco Antonio Miranda, 31 - 07090-140 - Guarulhos-SP / Brasil',
                  style: pw.TextStyle(fontSize: 6, color: _white),
                ),
              ],
            ),
          ),
          pw.Expanded(
            flex: 2,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text('PROPOSTA - ${proposalYear ?? year}',
                    style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: _white)),
                pw.SizedBox(height: 4),
                pw.Text('Previsão de Entrega.:',
                    style: pw.TextStyle(fontSize: 8, color: _white)),
                pw.Text(previsaoEntrega,
                    style: pw.TextStyle(fontSize: 8, color: _white)),
                pw.SizedBox(height: 8),
                pw.Text(clientName,
                    style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: _white)),
                pw.SizedBox(height: 4),
                pw.Text('INVOICE.: $invoiceRef',
                    style: pw.TextStyle(fontSize: 7, color: _white)),
                pw.Text('DATE.: $date',
                    style: pw.TextStyle(fontSize: 7, color: _white)),
              ],
            ),
          ),
        ],
      ),
    ),
  ]);
}

pw.Widget _buildPageNumber(int page, int total) {
  return pw.Container(
    alignment: pw.Alignment.bottomRight,
    child: pw.Text('PAGE $page / $total', style: pw.TextStyle(fontSize: 8)),
  );
}

pw.Widget _labelValue(String label, String value, {bool bold = true, double fontSize = 8}) {
  return pw.Row(children: [
    pw.Expanded(
      child: pw.Text(label, style: pw.TextStyle(fontSize: fontSize, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
    ),
    pw.Text(value, style: pw.TextStyle(fontSize: fontSize)),
  ]);
}

pw.Widget _tableHeader(String title) {
  return pw.Container(
    width: double.infinity,
    color: _headerTableBg,
    padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 8),
    child: pw.Text(title,
        style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: _white),
        textAlign: pw.TextAlign.center),
  );
}

pw.Widget _tableRow(String label, String value, {bool boldLabel = true, pw.EdgeInsets? padding}) {
  return pw.Container(
    padding: padding ?? const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 8),
    decoration: pw.BoxDecoration(
      border: pw.Border(bottom: pw.BorderSide(color: PdfColor.fromHex('#dddddd'), width: 0.5)),
    ),
    child: pw.Row(children: [
      pw.Expanded(
        child: pw.Text(label, style: pw.TextStyle(fontSize: 8, fontWeight: boldLabel ? pw.FontWeight.bold : pw.FontWeight.normal)),
      ),
      pw.Text(value, style: pw.TextStyle(fontSize: 8)),
    ]),
  );
}

// ===================== GERAR PDF =====================
Future<void> generateProposalPdf(
  GetProposalDetailsStruct asGetProposalDetails,
  GetFinancialProposalStruct asGetFinancialProposal,
  String sellerName,
) async {
  await abrirPdfGerado(await buildProposalPdf(asGetProposalDetails,
      asGetFinancialProposal, sellerName), 'Proposta_Agsur.pdf');
}

/// Builds the same invoice without opening a platform print dialog. Keeping
/// rendering separate allows regression tests to inspect the actual PDF bytes.
Future<Uint8List> buildProposalPdf(
  GetProposalDetailsStruct asGetProposalDetails,
  GetFinancialProposalStruct asGetFinancialProposal,
  String sellerName, {
  pw.ImageProvider? logoOverride,
}) async {
  final pdf = pw.Document();

  // Load logo
  final logoImage = logoOverride ?? await safeNetworkImage(
    'https://bkzybtmxxzpxtztesdye.supabase.co/storage/v1/object/public/AGSur//agsur_brasil_logo.jpg',
  );

  // Data extraction
  final proposal = asGetProposalDetails.proposal;
  final lead = asGetProposalDetails.proposalLead;
  final company = asGetProposalDetails.proposalCompany;
  final address = asGetProposalDetails.proposalAddress;
  final aircraft = asGetProposalDetails.proposalAircraft;
  final seriesItems = asGetProposalDetails.proposalSeriesItems ?? [];
  final optionalItems = asGetProposalDetails.proposalOptionalItems ?? [];

  final fullPrice = asGetFinancialProposal.fullprice;
  final sinalPercent = asGetFinancialProposal.sinal;
  final depositoPercent = asGetFinancialProposal.depositoInicial;
  final sinalValor = roundUp(fullPrice * sinalPercent);
  final depositoValor = roundUp(fullPrice * depositoPercent);
  final depositoTotal = roundUp(sinalValor + depositoValor);
  final subtotal = roundUp(fullPrice - sinalValor - depositoValor);
  final taxaPremium = asGetFinancialProposal.taxaPremium;
  final premium = roundUp(subtotal * taxaPremium);
  final creditoTotal = roundUp(subtotal + premium);
  final prazo = asGetFinancialProposal.prazo;
  final qtdParcelas = prazo * 2;
  final taxaJuros = asGetFinancialProposal.taxaJuros;
  final taxaSofr = asGetFinancialProposal.taxaSofr;
  final taxaJurosEfetivos = asGetFinancialProposal.taxaJurosEfetivos;
  final dataCredito = asGetFinancialProposal.dataCredito;
  // % TOTAL DE ENTRADA derivado de sinal + depósito (5% + 10% = 15%). O
  // campo percentual_pgto_total do banco vem 0/null e imprimia "0%"
  // (apontado pelo cliente em 2026-07-21) — não usar.
  final percentualEntrada = sinalPercent + depositoPercent;

  // `dataCredito` é o único campo nullable do struct e sem ele não há como
  // datar parcela nenhuma. O `!` aqui estourava em null-check e o clique em
  // "Gerar PDF" não fazia nada — a exibição da data (DATA DO CREDITO, abaixo)
  // já degradava para vazio; a tabela de parcelas passa a fazer o mesmo.
  final parcelas = dataCredito != null
      ? calcularParcelas(creditoTotal, qtdParcelas, dataCredito, taxaJurosEfetivos)
      : <Map<String, dynamic>>[];

  // Common data
  final year = aircraft.aircraftYear.isNotEmpty ? aircraft.aircraftYear : DateTime.now().year.toString();
  final proposalYear = DateTime.now().year.toString();
  final invoiceRef = proposal.idRef;
  final date = proposal.createdAt != null && proposal.createdAt!.isNotEmpty
      ? DateFormat('dd/MM/yyyy').format(DateTime.parse(proposal.createdAt!))
      : '';
  final clientName = lead.fullname;

  // Document info
  final typeDoc = normalizeTypeDoc(company.typeDoc);
  String docLabel = 'CPF';
  String docValue = '';
  if (typeDoc == '1') {
    docLabel = 'CNPJ';
    docValue = company.cnpj;
  } else if (typeDoc == '2') {
    docLabel = 'CPF';
    docValue = company.cpf;
  }
  if (docValue.isEmpty || docValue.toLowerCase().contains('não cadastrado') || docValue.toLowerCase().contains('nao cadastrado')) {
    docValue = '';
  }

  // Inscrição Estadual
  final ie = company.stateRegistration;

  // Address
  final fullAddress = '${address.street}, ${address.number}${address.complement.isNotEmpty ? ' - ${address.complement}' : ''}';
  final cityState = '${address.city} - ${address.state}';
  final cep = address.zipcode;

  // Forma de pagamento
  final formaPagamento = 'FINANCIADO - $prazo ANOS';
  final deliveryDate = proposal.deliveryDate;
  final previsaoEntrega = deliveryDate == null
      ? 'A definir'
      : DateFormat('dd/MM/yyyy').format(deliveryDate);

  final totalPages = 3;

  // Aircraft title
  final aircraftTitle = '$year ${aircraft.aircraftModel}';

  // Calculate optionals total
  double optionalsTotal = 0.0;
  for (final opt in optionalItems) {
    optionalsTotal += roundUp(opt.item.price * opt.item.qty);
  }
  // Aircraft base price = fullPrice minus optionals (fullPrice already includes optionals)
  final aircraftOnlyPrice = fullPrice - optionalsTotal;
  final aircraftDescription = _pdfSafe(aircraft.aircraftDescription);

  // fullPrice already includes optionals, so invoiceTotal = fullPrice
  final invoiceTotal = fullPrice;

  // ==================== PAGE 1 - INVOICE / ITEMS ====================
  pdf.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      build: (context) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            _buildHeader(logoImage, year, clientName, invoiceRef, date, previsaoEntrega, proposalYear: proposalYear),
            pw.SizedBox(height: 12),

            // SOLD TO / SHIP TO
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                // SOLD TO
                pw.Expanded(
                  child: pw.Container(
                    decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.5)),
                    padding: const pw.EdgeInsets.all(6),
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Container(
                          width: 14,
                          child: pw.Column(
                            children: [
                              pw.Text('S', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                              pw.Text('O', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                              pw.Text('L', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                              pw.Text('D', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                              pw.SizedBox(height: 2),
                              pw.Text('T', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                              pw.Text('O', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                            ],
                          ),
                        ),
                        pw.Expanded(
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(clientName, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                              pw.Text('$docLabel.: $docValue', style: pw.TextStyle(fontSize: 7)),
                              pw.Text('IE.: $ie', style: pw.TextStyle(fontSize: 7)),
                              pw.Text('Endereço.: $fullAddress', style: pw.TextStyle(fontSize: 7)),
                              pw.SizedBox(height: 2),
                              pw.Text('Cidade e UF.: $cityState', style: pw.TextStyle(fontSize: 7)),
                              pw.Text('CEP $cep', style: pw.TextStyle(fontSize: 7)),
                              pw.Text('Pais.: Brasil', style: pw.TextStyle(fontSize: 7)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                pw.SizedBox(width: 8),
                // SHIP TO
                pw.Expanded(
                  child: pw.Container(
                    decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.5)),
                    padding: const pw.EdgeInsets.all(6),
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Container(
                          width: 14,
                          child: pw.Column(
                            children: [
                              pw.Text('S', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                              pw.Text('H', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                              pw.Text('I', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                              pw.Text('P', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                              pw.SizedBox(height: 2),
                              pw.Text('T', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                              pw.Text('O', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                            ],
                          ),
                        ),
                        pw.Expanded(
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(clientName, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                              pw.Text('$docLabel.: $docValue', style: pw.TextStyle(fontSize: 7)),
                              pw.Text('IE.: $ie', style: pw.TextStyle(fontSize: 7)),
                              pw.Text('Endereço.: $fullAddress', style: pw.TextStyle(fontSize: 7)),
                              pw.SizedBox(height: 2),
                              pw.Text('Cidade e UF.: $cityState', style: pw.TextStyle(fontSize: 7)),
                              pw.Text('CEP $cep', style: pw.TextStyle(fontSize: 7)),
                              pw.Text('Pais.: Brasil', style: pw.TextStyle(fontSize: 7)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 8),

            // FORMA DE PAGAMENTO / INCOTERMS
            pw.Row(children: [
              pw.Expanded(
                child: pw.Column(children: [
                  pw.Container(
                    width: double.infinity,
                    decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 0.5))),
                    padding: const pw.EdgeInsets.only(bottom: 2),
                    child: pw.Text('FORMA DE PAGAMENTO',
                        style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
                        textAlign: pw.TextAlign.center),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(formaPagamento, style: pw.TextStyle(fontSize: 8)),
                ]),
              ),
              pw.Expanded(
                child: pw.Column(children: [
                  pw.Container(
                    width: double.infinity,
                    decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 0.5))),
                    padding: const pw.EdgeInsets.only(bottom: 2),
                    child: pw.Text('INCOTERMS',
                        style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
                        textAlign: pw.TextAlign.center),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text('CPT "CARRIAGE PAID TO" - BRASIL', style: pw.TextStyle(fontSize: 8)),
                ]),
              ),
            ]),
            pw.SizedBox(height: 8),

            // ITEMS TABLE HEADER
            pw.Container(
              color: _darkBg,
              padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 4),
              child: pw.Row(children: [
                pw.Container(width: 30, child: pw.Text('ITEM', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold))),
                pw.Container(width: 25, child: pw.Text('QTD', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold))),
                pw.Expanded(child: pw.Text('DESCRIÇÃO', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold))),
                pw.Container(width: 90, child: pw.Text('PREÇO UNITARIO (U\$)', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.right)),
                pw.Container(width: 80, child: pw.Text('TOTAL (U\$)', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.right)),
              ]),
            ),

            // Item 1 - Aircraft (title + description)
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 4),
              decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 0.3))),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Container(
                    width: double.infinity,
                    padding: const pw.EdgeInsets.only(bottom: 2),
                    decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 0.3))),
                    child: pw.Text(aircraftTitle,
                        style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Container(width: 30, child: pw.Text('1', style: pw.TextStyle(fontSize: 7))),
                      pw.Container(width: 25, child: pw.Text('', style: pw.TextStyle(fontSize: 7))),
                      pw.Expanded(
                        child: pw.Text(
                          aircraftDescription,
                          style: pw.TextStyle(fontSize: 7),
                        ),
                      ),
                      pw.Container(
                        width: 90,
                        child: pw.Text(formatCurrencyU(aircraftOnlyPrice), style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.right),
                      ),
                      pw.Container(
                        width: 80,
                        child: pw.Text(formatCurrencyU(aircraftOnlyPrice), style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.right),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            if (proposal.configurationPanel != null || proposal.configurationStripe != null || proposal.configurationFilter != null)
              pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                child: pw.Text(_pdfSafe('Configuracao da aeronave: Painel ${proposal.configurationPanel ?? "a definir"} | Faixa ${proposal.configurationStripe ?? "a definir"} | Filtro ${proposal.configurationFilter ?? "a definir"}'),style: const pw.TextStyle(fontSize: 7))),

            // Itens de série (vêm de fábrica com a aeronave; o preço já está
            // incluso no valor base — por isso "Incluso" e sem coluna de total,
            // senão o leitor somaria de novo).
            ...List.generate(seriesItems.length, (index) {
              final serie = seriesItems[index];
              return pw.Container(
                padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 0.3))),
                child: pw.Row(children: [
                  pw.Container(width: 30, child: pw.Text('', style: pw.TextStyle(fontSize: 7))),
                  pw.Container(width: 25, child: pw.Text('${serie.qty}', style: pw.TextStyle(fontSize: 7))),
                  pw.Expanded(child: pw.Text(_pdfSafe('${serie.itemName} (item de série)'), style: pw.TextStyle(fontSize: 7))),
                  pw.Container(width: 90, child: pw.Text('Incluso', style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.right)),
                  pw.Container(width: 80, child: pw.Text('-', style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.right)),
                ]),
              );
            }),

            // Optional items
            ...List.generate(optionalItems.length, (index) {
              final opt = optionalItems[index];
              final item = opt.item;
              final description = opt.discountPercent > 0
                  ? '${item.itemName} (${opt.discountPercent}% de desconto)'
                  : item.itemName;
              final itemPrice = item.price;
              final itemQty = item.qty;
              final itemTotal = roundUp(itemPrice * itemQty);
              return pw.Container(
                padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 0.3))),
                child: pw.Row(children: [
                  pw.Container(width: 30, child: pw.Text('${index + 2}', style: pw.TextStyle(fontSize: 7))),
                  pw.Container(width: 25, child: pw.Text('$itemQty', style: pw.TextStyle(fontSize: 7))),
                  pw.Expanded(child: pw.Text(_pdfSafe(description), style: pw.TextStyle(fontSize: 7))),
                  pw.Container(width: 90, child: pw.Text(formatCurrencyU(itemPrice), style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.right)),
                  pw.Container(width: 80, child: pw.Text(formatCurrencyU(itemTotal), style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.right)),
                ]),
              );
            }),

            pw.Spacer(),

            // Bottom separator lines
            pw.Divider(thickness: 0.5),
            pw.Divider(thickness: 0.5),

            pw.SizedBox(height: 4),
            _buildPageNumber(1, totalPages),
          ],
        );
      },
    ),
  );

  // ==================== PAGE 2 - FINANCING PLAN ====================
  pdf.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      // Margem menor que as demais páginas: esta concentra parcelas +
      // condições + banco + totais num único A4 (colagem do cliente).
      margin: const pw.EdgeInsets.all(18),
      build: (context) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            _buildHeader(logoImage, year, clientName, invoiceRef, date, previsaoEntrega, proposalYear: proposalYear),
            pw.SizedBox(height: 8),

            // Title
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('PLANO DE FINANCIAMENTO - EXIM BANK',
                    style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                pw.Text('PRAZO- $prazo ANOS',
                    style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
              ],
            ),
            pw.SizedBox(height: 8),

            // Two side-by-side info tables
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                // INFORMAÇÃO DE CRÉDITO
                pw.Expanded(
                  child: pw.Container(
                    decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.5)),
                    child: pw.Column(children: [
                      _tableHeader('INFORMAÇÃO DE CRÉDITO'),
                      _tableRow('PREÇO NA FATURA', formatCurrency(fullPrice), boldLabel: false, padding: _densePad),
                      _tableRow('ENTRADA TOTAL ${(percentualEntrada * 100).toStringAsFixed(2)}%', formatCurrency(depositoTotal), boldLabel: false, padding: _densePad),
                      _tableRow('SUBTORAL', formatCurrency(subtotal), boldLabel: false, padding: _densePad),
                      _tableRow('TAXA PREMIUM (ESTIMATIVA)', '${(taxaPremium * 100).toStringAsFixed(2)}%', boldLabel: false, padding: _densePad),
                      _tableRow('PREMIUM', formatCurrency(premium), boldLabel: false, padding: _densePad),
                      _tableRow('CREDITO TOTAL', formatCurrency(creditoTotal), boldLabel: false, padding: _densePad),
                    ]),
                  ),
                ),
                pw.SizedBox(width: 8),
                // DETALHAMENTO DO CÁLCULO
                pw.Expanded(
                  child: pw.Container(
                    decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.5)),
                    child: pw.Column(children: [
                      _tableHeader('DETALHAMENTO DO CÁLCULO'),
                      _tableRow('DATA DO CREDITO', dataCredito != null ? DateFormat('dd/MM/yyyy').format(dataCredito) : '', boldLabel: false, padding: _densePad),
                      _tableRow('TAXA DE JUROS', '${(taxaJuros * 100).toStringAsFixed(4)}%', boldLabel: false, padding: _densePad),
                      _tableRow('TAXA DE SOFR (ESTIMADA)', '${(taxaSofr * 100).toStringAsFixed(4)}%', boldLabel: false, padding: _densePad),
                      _tableRow('TAXA DE JUROS EFETIVO', '${(taxaJurosEfetivos * 100).toStringAsFixed(4)}%', boldLabel: false, padding: _densePad),
                      _tableRow('PRAZO', '$prazo ANOS', boldLabel: false, padding: _densePad),
                      _tableRow('PAIS', 'BRASIL', boldLabel: false, padding: _densePad),
                      _tableRow('N° DE PAGAMENTOS', '$qtdParcelas', boldLabel: false, padding: _densePad),
                      _tableRow('% TOTAL DE ENTRADA', '${(percentualEntrada * 100).toStringAsFixed(0)}%', boldLabel: false, padding: _densePad),
                    ]),
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 8),

            // Installments table
            pw.Container(
              decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.5)),
              child: pw.Column(children: [
                // Header
                pw.Container(
                  color: _darkBg,
                  padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 4),
                  child: pw.Row(children: [
                    pw.Container(width: 20, child: pw.Text('N°', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center)),
                    pw.Container(width: 65, child: pw.Text('DATA PARCELA', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center)),
                    pw.Expanded(child: pw.Text('PRINCIPAL', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center)),
                    pw.Expanded(child: pw.Text('JUROS', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center)),
                    pw.Expanded(child: pw.Text('PGTO TOTAL', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center)),
                    pw.Expanded(child: pw.Text('PRINCIPAL', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center)),
                    pw.Container(width: 45, child: pw.Text('JUROS DIA', style: pw.TextStyle(fontSize: 7, color: _white, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center)),
                  ]),
                ),
                // Rows (always show 14 rows)
                ...List.generate(14, (i) {
                  final hasData = i < parcelas.length;
                  return pw.Container(
                    padding: const pw.EdgeInsets.symmetric(vertical: 1.2, horizontal: 4),
                    decoration: pw.BoxDecoration(
                      border: pw.Border(bottom: pw.BorderSide(color: PdfColor.fromHex('#dddddd'), width: 0.3)),
                    ),
                    child: pw.Row(children: [
                      pw.Container(width: 20, child: pw.Text('${i + 1}', style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.center)),
                      pw.Container(width: 65, child: pw.Text(hasData ? parcelas[i]['data'] : '', style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.center)),
                      pw.Expanded(child: pw.Text(hasData ? parcelas[i]['principal'] : '', style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.center)),
                      pw.Expanded(child: pw.Text(hasData ? parcelas[i]['juros'] : '', style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.center)),
                      pw.Expanded(child: pw.Text(hasData ? parcelas[i]['total'] : '', style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.center)),
                      pw.Expanded(child: pw.Text(hasData ? parcelas[i]['saldo'] : '', style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.center)),
                      pw.Container(width: 45, child: pw.Text(hasData ? parcelas[i]['dias'] : '', style: pw.TextStyle(fontSize: 7), textAlign: pw.TextAlign.center)),
                    ]),
                  );
                }),
              ]),
            ),
            pw.SizedBox(height: 8),

            // Layout validado com a colagem do cliente (foto de 2026-07-21):
            // nesta página, abaixo da tabela de parcelas, ficam a CONDIÇÕES
            // DE PAGAMENTO (a tabela "que a gente cria", com os depósitos
            // 5%/10%/15%), as informações bancárias e o bloco de totais do
            // invoice com a nota do depósito. A CONDIÇÕES DE FINANCIAMENTO
            // (que saía duplicada junto da tabela) foi removida. Linhas em
            // padding denso para a página fechar em um A4.
            pw.Container(
              decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.5)),
              child: pw.Column(children: [
                _tableHeader('CONDIÇOES DE PAGAMENTO'),
                _tableRow('FINANCIAMENTO', '$prazo ANOS', padding: _densePad),
                _tableRow('PERIODICIDADE', 'PAGAMENTOS SEMESTRAIS', padding: _densePad),
                _tableRow('CARENCIA INICIAL', '6 MESES', padding: _densePad),
                _tableRow('VALOR DO BEM', formatCurrency(fullPrice), padding: _densePad),
                _tableRow('ENTRADA TOTAL ${(percentualEntrada * 100).toStringAsFixed(2)}%', formatCurrency(depositoTotal), padding: _densePad),
                // Ordem validada com o cliente (2026-07-15): SALDO = bem menos
                // entradas; RISCO PAIS = prêmio; TOTAL FINANCIADO = saldo +
                // risco país (crédito total).
                _tableRow('SALDO', formatCurrency(roundUp(creditoTotal - premium)), padding: _densePad),
                _tableRow('RISCO PAIS - TAXA EXIM (ESTIMADA)', formatCurrency(premium), padding: _densePad),
                _tableRow('TOTAL FINANCIADO', formatCurrency(creditoTotal), padding: _densePad),
                _tableRow('CUSTO BANCARIO', formatCurrency(2500), padding: _densePad),
                _tableRow('*PAGAMENTO CAUÇÃO (ATO)', formatCurrency(10000), padding: _densePad),
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                  child: pw.Text(
                    '**pagamento caução é reembolsavel apor 12 meses da entrega da aeroanave, se não houver inadimplemento nas parcelas',
                    style: pw.TextStyle(fontSize: 6, fontStyle: pw.FontStyle.italic),
                    textAlign: pw.TextAlign.center,
                  ),
                ),
              ]),
            ),
            pw.SizedBox(height: 6),

            // INFORMAÇÕES BANCÁRIAS
            pw.Container(
              decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.5)),
              child: pw.Column(children: [
                _tableHeader('INFORMAÇÕES BANCARIAS PARA TRANFERENCIA - VIA BANCO CENTRAL'),
                _tableRow('NOME DO BANCO', 'WELLS FARGO BANK, N.A.', padding: _densePad),
                _tableRow('ENDEREÇO DO BANCO', 'SAN FRANCISCO, CA 94104 USA', padding: _densePad),
                _tableRow('NUMERO DE TRANSITO', '121000248', padding: _densePad),
                _tableRow('SWIFT', 'WFBIUS6S', padding: _densePad),
                _tableRow('NUMERO DA CONTA', '5140101725', padding: _densePad),
                _tableRow('BENEFICIARIO', 'AIR TRACTOR, INC.', padding: _densePad),
              ]),
            ),
            pw.SizedBox(height: 6),

            // SUBTOTAL / SHIPPING / INVOICE TOTAL — rodapé desta página,
            // como na colagem do cliente.
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.end,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
                      pw.Text('SUBTOTAL', style: pw.TextStyle(fontSize: 9)),
                      pw.SizedBox(width: 20),
                      pw.Text(formatCurrency(invoiceTotal), style: pw.TextStyle(fontSize: 9)),
                    ]),
                    pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
                      pw.Text('SHIPPING', style: pw.TextStyle(fontSize: 9)),
                      pw.SizedBox(width: 20),
                      pw.Text('\$ -', style: pw.TextStyle(fontSize: 9)),
                    ]),
                    pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
                      pw.Text('INVOICE TOTAL', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, fontStyle: pw.FontStyle.italic)),
                      pw.SizedBox(width: 20),
                      pw.Text(formatCurrency(invoiceTotal), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                    ]),
                    pw.Text('TODOS OS PREÇOS ESTAO EM USD (DOLAR AMERICANO)',
                        style: pw.TextStyle(fontSize: 6)),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              '**O depósito de ${(sinalPercent * 100).toStringAsFixed(0)}% é reembolsável até 120 dias antes da data estimada de entrega. Após esse prazo, não é mais reembolsável.**',
              style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold, fontStyle: pw.FontStyle.italic),
            ),
            pw.Spacer(),
            _buildPageNumber(2, totalPages),
          ],
        );
      },
    ),
  );

  // ==================== PAGE 3 - TERMOS DE PRE-COMPRA ====================
  pdf.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      build: (context) {
        final boldStyle = pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold);
        final normalStyle = pw.TextStyle(fontSize: 8);

        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            _buildHeader(logoImage, year, clientName, invoiceRef, date, previsaoEntrega, proposalYear: proposalYear),
            pw.SizedBox(height: 16),

            pw.Center(
              child: pw.Text('TERMOS DE PRE-COMPRA',
                  style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
            ),
            pw.SizedBox(height: 12),

            pw.Text(
              'Os presentes Termos de Proposta para Intenção de Compra estabelecem as condições comerciais, financeiras e operacionais aplicáveis à futura aquisição da aeronave, alinhadas às práticas contratuais da Air Tractor e às exigências do EXIM Bank, possuindo caráter pré-contratual.',
              style: normalStyle,
            ),
            pw.SizedBox(height: 8),

            pw.Text('1. ENTRADA (SINAL)', style: boldStyle),
            pw.Text('A entrada total corresponderá a 15% do valor da aeronave, sendo:', style: normalStyle),
            pw.Text('a) 5% pagos antecipadamente, no ato da intenção de compra;', style: normalStyle),
            pw.Text('b) 10% pagos antes do traslado da aeronave.', style: normalStyle),
            pw.Text('1.1 CONDIÇÕES DE ESTORNO', style: boldStyle),
            pw.Text('a) Os 5% antecipados serão estornados em caso de cancelamento até 120 dias antes da entrega;', style: normalStyle),
            pw.Text('b) Os 5% também serão estornados em caso de negativa formal do financiamento pelo EXIM Bank;', style: normalStyle),
            pw.Text('c) Não haverá estorno e será aplicada multa contratual caso o cancelamento ocorra após 120 dias, por vontade própria ou após aprovação do crédito.', style: normalStyle),
            pw.SizedBox(height: 4),

            pw.Text('2. CAUÇÃO', style: boldStyle),
            pw.Text('Será exigida caução no valor de USD 10.000,00, retida pela Air Tractor por 365 dias após a entrega.', style: normalStyle),
            pw.Text('Não haverá estorno em caso de inadimplência. Haverá estorno em caso de adimplência, mediante solicitação com 60 dias de antecedência via e-mail thiago@agsurbrasil.com.br. Em caso de pagamento à vista, esta cláusula não se aplica.', style: normalStyle),
            pw.SizedBox(height: 4),

            pw.Text('3. TAXA BANCÁRIA', style: boldStyle),
            pw.Text('Será devido o pagamento de USD 2.500,00, sem possibilidade de estorno, referente exclusivamente a taxa bancária americana. O valor poderá ser maior em caso de utilização de trading. Em caso de pagamento à vista, esta taxa não se aplica.', style: normalStyle),
            pw.SizedBox(height: 4),

            pw.Text('4. FINANCIAMENTO', style: boldStyle),
            pw.Text('É responsabilidade do comprador fornecer todas as informações e documentos exigidos conforme normas americanas e EXIM Bank.', style: normalStyle),
            pw.SizedBox(height: 4),

            pw.Text('5. JUROS', style: boldStyle),
            pw.Text('Taxa variável baseada na SOFR, recalculada semestralmente.', style: normalStyle),
            pw.SizedBox(height: 4),

            pw.Text('6. TRANSLADO', style: boldStyle),
            pw.Text('O traslado se inicia nos EUA e passa a ser responsabilidade do comprador. Caso utilize empresa própria, deverá informar antes da aprovação do financiamento.', style: normalStyle),
            pw.SizedBox(height: 4),

            pw.Text('7. SEGUROS', style: boldStyle),
            pw.Text('Obrigatória a contratação de seguro Casco, RETA e LUC antes da decolagem ao Brasil.', style: normalStyle),
            pw.SizedBox(height: 4),

            pw.Text('8. IMPORTAÇÃO', style: boldStyle),
            pw.Text('Despachante aduaneiro e benefícios fiscais são de responsabilidade do comprador.', style: normalStyle),
            pw.SizedBox(height: 4),

            pw.Text('9. VTI', style: boldStyle),
            pw.Text('A oficina para Vistoria Técnica Inicial será indicada pelo comprador.', style: normalStyle),
            pw.SizedBox(height: 4),

            pw.Text('10. EQUIPAMENTOS AGRÍCOLAS', style: boldStyle),
            pw.Text('Aquisição por conta do comprador, podendo ser incluída no financiamento se adquirida nos EUA.', style: normalStyle),
            pw.SizedBox(height: 4),

            pw.Text('11. GARANTIA', style: boldStyle),
            pw.Text('Garantia de 365 dias ou 500 horas, o que ocorrer primeiro. Itens de consumo e serviços não estão cobertos.', style: normalStyle),

            pw.Spacer(),

            // Signatures
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
              children: [
                pw.Column(children: [
                  pw.Container(width: 180, decoration: pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: 0.5)))),
                  pw.SizedBox(height: 4),
                  pw.Text('COMPRADOR', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                ]),
                pw.Column(children: [
                  pw.Container(width: 180, decoration: pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: 0.5)))),
                  pw.SizedBox(height: 4),
                  pw.Text('AGSUR BRASIL', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                ]),
              ],
            ),
            pw.SizedBox(height: 8),
            _buildPageNumber(3, totalPages),
          ],
        );
      },
    ),
  );

  return pdf.save();
}
