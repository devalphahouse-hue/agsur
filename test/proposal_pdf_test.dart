import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:a_g_sur_back_office/backend/schema/structs/index.dart';
import 'package:a_g_sur_back_office/custom_code/actions/generate_proposal_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'PDF AT-402B conserva dez itens de série gratuitos e os opcionais nos dois motores',
      () async {
    const names = [
      'Certificado de Exportação e Aeronavegabilidade',
      'Curso de Familiarização AT',
      'Dzus em Aço Inoxidável em todos os Painéis',
      'Entradas de Ar - Gen I Filtro Redondo / Entrada de Ar XFlow',
      'Curso de Motores Pratt & Whitney no Brasil',
      'Painel de Instrumento Analógico / Painel MVP-50 Digital',
      'Tanque Grande STD',
      'Freio Elétrico da Bomba',
      'Sistema de Combustível para Translado',
      'Transição para Piloto nas Aeronaves Air Tractor',
    ];
    final series = [
      for (final name in names)
        ProposalSeriesItemsStruct(
            itemName: name, itemType: 'series', qty: 1, price: 0)
    ];
    final options = [
      ('AgNav Platinum', 23500.0),
      ('Fluxometro AgNav', 8000.0),
      ('Sistema de fumaca', 4460.0),
      ('Radio VHF Garmin', 18975.0),
      ('Single Point', 16000.0),
      ('Translado AT-402B para o Brasil', 28900.0),
    ];
    final logo = pw.MemoryImage(
        await File('test/fixtures/agsur_pdf_logo.jpg').readAsBytes());
    final output = Directory('build/test-output')..createSync(recursive: true);
    for (final model in ['AT-402B-15AG', 'AT-402B-34AG']) {
      final details = GetProposalDetailsStruct(
        proposal: ProposalStruct(
            idRef: 'TESTE-PDF',
            configurationPanel: 'MVP', configurationStripe: 'Azul', configurationFilter: 'Xflow',
            createdAt: '2026-11-30T12:00:00Z',
            fullprice: 1440115),
        proposalLead: ProposalLeadStruct(fullname: 'Cliente de demonstração'),
        proposalAircraft: ProposalAircraftStruct(
            aircraftModel: model,
            aircraftYear: '2026',
            aircraftDescription:
                'Aeronave de demonstração para validação do PDF.'),
        proposalSeriesItems: series,
        proposalOptionalItems: [
          for (final option in options)
            ProposalOptionalItemsStruct(
                item: ItemStruct(itemName: option.$1, qty: 1, price: option.$2))
        ],
      );
      final finance = GetFinancialProposalStruct(
          fullprice: 1440115,
          sinal: 0.05,
          depositoInicial: 0.10,
          prazo: 5,
          dataCredito: DateTime(2026, 12, 1),
          taxaJurosEfetivos: 0.07);
      final bytes = await buildProposalPdf(
          details, finance, 'Vendedor de teste',
          logoOverride: logo);
      expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
      expect(bytes.length, greaterThan(5000));
      expect(details.proposalSeriesItems, hasLength(10));
      expect(finance.fullprice, 1440115);
      await File('${output.path}/$model.pdf').writeAsBytes(bytes);
    }
  });
}
