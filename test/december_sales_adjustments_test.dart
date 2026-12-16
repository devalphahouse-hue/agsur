import 'package:a_g_sur_back_office/backend/supabase/supabase.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:a_g_sur_back_office/proposal/components/proposal_items_editor.dart';
import 'package:a_g_sur_back_office/proposal/components/sales_configuration.dart';
import 'package:a_g_sur_back_office/proposal/components/proposal_financing_fields.dart';
import 'package:a_g_sur_back_office/pages/shared/cancel_contract_dialog/cancel_contract_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    GoogleFonts.config.allowRuntimeFetching = false;
    final icons = File(
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts/MaterialIcons-Regular.otf');
    final iconBytes = ByteData.sublistView(await icons.readAsBytes());
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(iconBytes));
    await loader.load();
    final font = ByteData.sublistView(
        await File('assets/fonts/Roboto-Regular.ttf').readAsBytes());
    for (final family in ['Roboto', 'Inter', 'Ahem']) {
      await (FontLoader(family)..addFont(Future.value(font))).load();
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
      final key = utf8.decode(message!.buffer
          .asUint8List(message.offsetInBytes, message.lengthInBytes));
      if (key == 'AssetManifest.bin') {
        return const StandardMessageCodec().encodeMessage({
          for (final family in ['Inter', 'Roboto'])
            for (final weight in [
              'Regular',
              'Medium',
              'SemiBold',
              'Bold',
              'ExtraBold'
            ])
              '$family-$weight.ttf': [
                {'asset': '$family-$weight.ttf'}
              ]
        });
      }
      return font;
    });
  });

  Future<void> mount(WidgetTester t, Widget child, {double width = 390}) async {
    t.view.physicalSize = Size(width, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(body: SingleChildScrollView(child: child))));
    await t.pumpAndSettle();
  }

  test(
      'Configuração aparece somente no bloco obrigatório, mantendo outros opcionais',
      () {
    final categories = [
      CategoryRow({
        'id': 'configuration',
        'category_name': 'AERONAVE - PAINEL, FILTRO, FAIXA'
      }),
      CategoryRow({
        'id': 'navigation',
        'category_name': 'INSTRUMENTOS, INSTALAÇÕES ELÉTRICA E AVIONICOS'
      }),
      CategoryRow({'id': 'transfer', 'category_name': 'TRANSLADO'}),
    ];
    final visible = visibleProposalOptionalCategories(categories);
    expect(visible.map((row) => row.id), ['navigation', 'transfer']);
    expect(categories.length, 3,
        reason: 'O catálogo e o histórico são preservados.');
    expect(
        visibleProposalOptionalCategories([
          CategoryRow({
            'id': 'configuration',
            'category_name': '  Aeronave – painel / filtro / faixa  '
          }),
          CategoryRow(
              {'id': 'upgrade', 'category_name': 'Painel digital adicional'}),
        ]).map((row) => row.id),
        ['upgrade']);
  });

  testWidgets(
      'Catalog item quantity is editable by seller without granting discounts',
      (t) async {
    ProposalItemDraft? saved;
    const item = ProposalItemDraft(
        name: 'Bicos de pulverização',
        quantity: 50,
        price: 150,
        catalogId: 'catalog');
    await mount(
        t,
        Builder(
            builder: (ctx) => ProposalItemsEditor(
                items: const [item],
                onEdit: (i) async {
                  saved =
                      await editProposalItem(ctx, item: i, canDiscount: false);
                })),
        width: 320);
    await t.tap(find.byTooltip('Editar quantidade e desconto'));
    await t.pumpAndSettle();
    expect(find.text('Quantidade'), findsOneWidget);
    expect(find.text('Desconto (%)'), findsNothing);
    await t.enterText(find.byType(TextFormField).first, '60');
    await t.tap(find.text('Salvar'));
    await t.pumpAndSettle();
    expect(saved?.quantity, 60);
    expect(saved?.price, 150);
    expect(saved?.total, 9000);
    expect(saved?.toDatabase()['quantity'], 60);
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'Mandatory configuration updates the draft and fits a narrow app screen',
      (t) async {
    final config = SalesConfiguration();
    await mount(t, SalesConfigurationEditor(draft: config), width: 320);
    for (final pair in [(0, 'MVP'), (1, 'Azul'), (2, 'Xflow')]) {
      await t.tap(find.byType(DropdownButtonFormField<String>).at(pair.$1));
      await t.pumpAndSettle();
      await t.tap(find.text(pair.$2).last);
      await t.pumpAndSettle();
    }
    expect(config.complete, isTrue);
    expect(
        config.toJson(), {'panel': 'MVP', 'stripe': 'Azul', 'filter': 'Xflow'});
    expect(t.takeException(), isNull);
  });
  testWidgets(
      'Financing uses supplied delivery date and recomputes total entry',
      (t) async {
    final entry = TextEditingController(text: '15%');
    addTearDown(entry.dispose);
    await mount(
        t,
        ProposalFinancingFields(
            creditDate: DateTime(2027, 7, 16),
            term: '7',
            entryController: entry,
            onDate: (_) {},
            onTerm: (_) {}),
        width: 320);
    expect(find.text('16/07/2027'), findsOneWidget);
    expect(find.textContaining('Entrada total: 15%'), findsOneWidget);
    await t.enterText(find.byType(TextField), '20%');
    await t.pumpAndSettle();
    expect(find.textContaining('Entrada total: 20%'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('Typing an observation clears the stale cancellation error',
      (t) async {
    CancelamentoInfo? result;
    await mount(
        t,
        Builder(
            builder: (ctx) => TextButton(
                onPressed: () async {
                  result = await askCancelContract(ctx, referencia: '#123');
                },
                child: const Text('Abrir'))));
    await t.tap(find.text('Abrir'));
    await t.pumpAndSettle();
    await t.tap(find.byType(DropdownButton<MotivoCancelamento>));
    await t.pumpAndSettle();
    await t.tap(find.text('Outro').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Cancelar contrato'));
    await t.pumpAndSettle();
    expect(find.text('Descreva o motivo na observação.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Teste autorizado');
    await t.pumpAndSettle();
    expect(find.text('Descreva o motivo na observação.'), findsNothing);
    await t.tap(find.text('Cancelar contrato'));
    await t.pumpAndSettle();
    expect(result?.observacao, 'Teste autorizado');
    expect(t.takeException(), isNull);
  });
}
