import 'package:a_g_sur_back_office/pages/items/create_items_standard/create_items_standard_widget.dart';
import 'package:a_g_sur_back_office/pages/items/create_items_options/create_items_options_widget.dart';
import 'package:a_g_sur_back_office/pages/tracking/view_tracking/view_tracking_widget.dart';
import 'package:a_g_sur_back_office/leads/view_edit_lead/lead_referral_section.dart';
import 'package:provider/provider.dart';
import 'package:a_g_sur_back_office/app_state.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:a_g_sur_back_office/pages/aircrafts/available_aircrafts/stock_entry_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:a_g_sur_back_office/pages/shared/modal_register_collab/modal_register_collab_widget.dart';
import 'package:a_g_sur_back_office/pages/shared/modal_register_seller/modal_register_seller_widget.dart';
import 'package:a_g_sur_back_office/pages/shared/modal_register_lead/modal_register_lead_widget.dart';
import 'package:a_g_sur_back_office/pages/shared/modal_register_pilot/modal_register_pilot_widget.dart';
import 'package:a_g_sur_back_office/pages/shared/modal_register_address/modal_register_address_widget.dart';

import 'package:a_g_sur_back_office/core_ui/core_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'https://mobile-test.invalid',
        anonKey: 'test',
        authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          const id = '11111111-1111-4111-8111-111111111111';
          final table = request.url.path.split('/').last;
          final data = switch (table) {
            'aircraft_items' => [
                {
                  'id': id,
                  'item_name': 'Certificado de exportação da aeronave',
                  'qty': 1,
                  'price': 0.0,
                  'category_id': id,
                  'deleted': false
                }
              ],
            'category' => [
                {
                  'id': id,
                  'category_name': 'Equipamentos de série e opcionais',
                  'item_type': 'series',
                  'deleted': false
                }
              ],
            'aircraft_item_links' => [
                {'id': id, 'aircraft_item_id': id, 'aircraft_id': id}
              ],
            'aircrafts' => [
                {
                  'id': id,
                  'aircraft_model': 'AT-402B-34AG',
                  'aircraft_year': '2026',
                  'price': 1340280.0,
                  'deleted': false,
                  'active': true
                }
              ],
            _ => <Map<String, dynamic>>[],
          };
          return http.Response(jsonEncode(data), 200,
              request: request,
              headers: {
                'content-type': 'application/json',
                'content-range': data.isEmpty ? '*/0' : '0-0/1'
              });
        }));
    GoogleFonts.config.allowRuntimeFetching = false;
    final icons = File(
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts/MaterialIcons-Regular.otf');
    final iconBytes = ByteData.sublistView(await icons.readAsBytes());
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(iconBytes));
    await loader.load();
    final font = ByteData.sublistView(
        await File('assets/fonts/Roboto-Regular.ttf').readAsBytes());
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

  tearDownAll(() async => Supabase.instance.dispose());

  Future<void> mount(WidgetTester tester, Widget child,
      {double width = 390,
      double scale = 1,
      double keyboard = 0,
      double height = 844}) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: MediaQuery(
        data: MediaQueryData(
            size: Size(width, height),
            textScaler: TextScaler.linear(scale),
            viewInsets: EdgeInsets.only(bottom: keyboard)),
        child: Scaffold(body: child),
      ),
    ));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.pumpAndSettle();
  }

  AppDataTable<String> table(
      {Set<String>? selected,
      ValueChanged<Set<String>>? onSelect,
      VoidCallback? onOpen,
      VoidCallback? onAction,
      Future<void> Function(Set<String>)? onBulk}) {
    return AppDataTable<String>(
      items: const ['Felter Teste — Cliente com nome completo'],
      rowId: (_) => '1',
      selectedIds: selected,
      onSelectionChanged: onSelect,
      onRowTap: (_) => onOpen?.call(),
      onBulkAction: onBulk,
      columns: [
        AppDataColumn(
            label: 'Cliente', flex: 3, cell: (s) => AppCellText(s, bold: true)),
        AppDataColumn(
            label: 'Contato',
            cell: (_) => const AppCellText('felter.teste@empresa.com.br')),
        AppDataColumn(
            label: 'Valor',
            width: 160,
            cell: (_) => const AppCellText('US\$ 1.340.280,00')),
        AppDataColumn(
            label: 'Ações',
            width: 64,
            cell: (_) => IconButton(
                tooltip: 'Abrir registro',
                onPressed: onAction,
                icon: const Icon(Icons.edit_outlined))),
      ],
    );
  }

  for (final width in [320.0, 390.0, 600.0, 768.0]) {
    testWidgets('Lista, cabeçalhos e formulários cabem em $width px',
        (tester) async {
      await mount(
          tester,
          SingleChildScrollView(
              child: Column(children: [
            AppPageHeader(title: 'Propostas e contratos', actions: [
              AppPrimaryButton(
                  label: 'Criar proposta personalizada', onPressed: () {}),
              AppSecondaryButton(
                  label: 'Exportar informações', onPressed: () {}),
            ]),
            Padding(padding: const EdgeInsets.all(16), child: table()),
            const Padding(
                padding: EdgeInsets.all(16),
                child: ResponsiveRow(children: [
                  Expanded(child: AppFormField(label: 'Nome completo')),
                  SizedBox(width: 16),
                  Expanded(child: AppFormField(label: 'E-mail')),
                ])),
            const AppPersonCard(
                name: 'Cliente com nome e sobrenome completos',
                isActive: true,
                subtitle: 'contato@empresa-agricola.com.br',
                metas: [
                  AppPersonMeta(
                      Icons.business, 'Empresa agrícola com nome completo')
                ]),
            AppDetailHero(
                title: 'Cliente com nome completo e empresa agrícola',
                badge: const AppStatusBadge(label: 'Cliente ativo'),
                actions: [
                  AppPrimaryButton(label: 'Salvar alterações', onPressed: () {})
                ],
                stats: const [
                  HeroStat(label: 'Contratos', value: '15'),
                  HeroStat(label: 'Total negociado', value: 'US\$ 1.340.280,00')
                ]),
          ])),
          width: width);
      expect(tester.takeException(), isNull);
      final horizontal = tester
          .widgetList<Scrollable>(find.byType(Scrollable))
          .where((s) =>
              (s.axisDirection == AxisDirection.right ||
                  s.axisDirection == AxisDirection.left) &&
              s.restorationId != 'editable');
      expect(horizontal, isEmpty);
      expect(find.text('US\$ 1.340.280,00'), findsNWidgets(2));
    });
  }

  testWidgets('Cards preservam seleção, seleção bloqueada e ações',
      (tester) async {
    var selected = <String>{};
    var opened = 0;
    var edited = 0;
    var deleted = <String>{};
    await mount(
        tester,
        StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
                child: table(
                    selected: selected,
                    onSelect: (ids) => setState(() => selected = ids),
                    onOpen: () => opened++,
                    onAction: () => edited++,
                    onBulk: (ids) async => deleted = ids))));
    await tester.tap(find.text('Selecionar todos desta página'));
    await tester.pumpAndSettle();
    expect(selected, {'1'});
    await tester.tap(find.text('Excluir selecionados'));
    expect(deleted, {'1'});
    await tester.ensureVisible(find.byTooltip('Abrir registro'));
    await tester.tap(find.byTooltip('Abrir registro'));
    expect(edited, 1);
    expect(opened, 0);
    await tester
        .ensureVisible(find.text('Felter Teste — Cliente com nome completo'));
    await tester.tap(find.text('Felter Teste — Cliente com nome completo'));
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Layout usa a largura do conteúdo mesmo em viewport desktop',
      (tester) async {
    await mount(
        tester,
        Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                    child: Column(children: [
                  table(),
                  const ResponsiveRow(children: [
                    Expanded(child: AppFormField(label: 'Nome')),
                    Expanded(child: AppFormField(label: 'Sobrenome')),
                  ]),
                ])))),
        width: 1280);
    expect(
        find.text('Cliente'), findsOneWidget); // Card, não cabeçalho de tabela.
    expect(
        tester.getTopLeft(find.text('Sobrenome', findRichText: true)).dy,
        greaterThan(
            tester.getTopLeft(find.text('Nome', findRichText: true)).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Desktop mantém colunas', (tester) async {
    await mount(tester, table(), width: 1280);
    expect(find.text('CLIENTE'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Detalhes com ações longas e texto ampliado cabem em 320 px',
      (tester) async {
    await mount(
        tester,
        AppDetailsScaffold(
            title: 'Detalhes da proposta personalizada',
            actions: [
              AppPrimaryButton(
                  label: 'Salvar alterações da proposta', onPressed: () {}),
              AppSecondaryButton(label: 'Gerar PDF', onPressed: () {})
            ],
            body: const AppFormField(label: 'Descrição')),
        width: 320,
        scale: 1.4);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Modal permite alcançar campos e salvar com teclado aberto',
      (tester) async {
    var saved = false;
    await mount(
        tester,
        AppModal(
            icon: Icons.person,
            title: 'Cadastrar colaborador',
            footer: ResponsiveRow(children: [
              AppSecondaryButton(label: 'Cancelar', onPressed: () {}),
              AppPrimaryButton(
                  label: 'Cadastrar colaborador',
                  onPressed: () => saved = true),
            ]),
            child: Column(
                children: List.generate(
                    6,
                    (i) => Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: AppFormField(label: 'Campo $i'))))),
        width: 320,
        scale: 1.3,
        keyboard: 320);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Campo 5', findRichText: true));
    await tester.ensureVisible(find.text('Cadastrar colaborador').last);
    await tester.tap(find.text('Cadastrar colaborador').last);
    expect(saved, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Modal em paisagem mantém o botão acessível com teclado',
      (tester) async {
    await mount(
        tester,
        AppModal(
            icon: Icons.edit,
            title: 'Editar cadastro',
            child: const AppFormField(label: 'Nome'),
            footer: AppPrimaryButton(label: 'Salvar', onPressed: () {})),
        width: 844,
        height: 390,
        keyboard: 240);
    await tester.ensureVisible(find.text('Salvar'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Seleção bloqueada continua indisponível no card',
      (tester) async {
    var changed = false;
    await mount(
        tester,
        SingleChildScrollView(
            child: AppDataTable<String>(
          items: const ['Protegido'],
          rowId: (s) => s,
          isSelectable: (_) => false,
          onSelectionChanged: (_) => changed = true,
          columns: [AppDataColumn(label: 'Nome', cell: (s) => AppCellText(s))],
        )));
    final checkboxes = tester.widgetList<Checkbox>(find.byType(Checkbox));
    expect(checkboxes.every((c) => c.onChanged == null), isTrue);
    expect(changed, isFalse);
    expect(tester.takeException(), isNull);
  });

  final modals = <String, Widget Function()>{
    'entrada no estoque': () => const StockEntryModal(),
    'colaborador': () => const ModalRegisterCollabWidget(databaseRefresh: null),
    'vendedor': () => const ModalRegisterSellerWidget(refreshDatabase: null),
    'lead': () => const ModalRegisterLeadWidget(btnAction: null),
    'piloto': () => const ModalRegisterPilotWidget(btnAction: null),
    'endereço': () =>
        const ModalRegisterAddressWidget(companyId: null, btnAction: null),
  };
  for (final entry in modals.entries) {
    testWidgets('Cadastro real de ${entry.key} em celular estreito',
        (tester) async {
      await mount(tester, entry.value(), width: 320, scale: 1.2, keyboard: 280);
      expect(tester.takeException(), isNull);
      final scroll = find.byType(SingleChildScrollView).first;
      await tester.drag(scroll, const Offset(0, -1800));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  for (final optional in [false, true]) {
    testWidgets(
        'Lista preenchida de itens ${optional ? 'opcionais' : 'de série'} em 320 px',
        (tester) async {
      await mount(
          tester,
          ChangeNotifierProvider.value(
              value: FFAppState(),
              child: optional
                  ? const CreateItemsOptionsWidget()
                  : const CreateItemsStandardWidget()),
          width: 320,
          scale: 1.2);
      expect(tester.takeException(), isNull);
      expect(
          find.textContaining('Certificado de exportação', findRichText: true),
          findsWidgets);
    });
  }
  testWidgets('Indicação de venda não corta o título com fonte ampliada',
      (tester) async {
    await mount(
        tester,
        const SingleChildScrollView(
            child: LeadReferralSection(leadId: 'test', canEdit: false)),
        width: 320,
        scale: 1.4);
    expect(tester.takeException(), isNull);
  });
  for (final width in [390.0, 1280.0]) {
    testWidgets('Rastreamento preenchido com checklist cabe em $width px',
        (tester) async {
      await http.runWithClient(() async {
        await mount(tester, const ViewTrackingWidget(userAircraftId: 'test'),
            width: width);
        expect(tester.takeException(), isNull);
        expect(find.text('Documentação da oficina'), findsOneWidget);
      },
          () => MockClient((r) async => http.Response(
              jsonEncode({
                'tracking': [
                  {
                    'id': 'track-test',
                    'tracking_description': 'Documentação da oficina',
                    'order': '16',
                    'isCheck': false
                  }
                ],
                'track_company': {'company_name': 'Agro Exemplo'},
                'track_proposal': {'id_ref': '2026001'},
              }),
              200,
              request: r,
              headers: {'content-type': 'application/json'})));
    });
  }

  testWidgets('Captura da lista mobile sem rolagem lateral', (tester) async {
    final boundary = GlobalKey();
    await mount(
        tester,
        RepaintBoundary(
            key: boundary,
            child: Container(
                color: const Color(0xFF313131),
                child: AppListScaffold(
                    eyebrow: 'Comercial',
                    title: 'Clientes',
                    actions: [
                      AppPrimaryButton(
                          label: 'Cadastrar cliente',
                          icon: Icons.add,
                          onPressed: () {})
                    ],
                    body: table(onAction: () {})))));
    await tester.runAsync(() async {
      final image = await (boundary.currentContext!.findRenderObject()
              as RenderRepaintBoundary)
          .toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final output = File('build/test-output/mobile-clientes.png');
      await output.parent.create(recursive: true);
      await output.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
    expect(tester.takeException(), isNull);
  });
}
