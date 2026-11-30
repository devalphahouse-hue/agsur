import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:a_g_sur_back_office/backend/finance.dart';
import 'package:a_g_sur_back_office/pages/finance/finance_widget.dart';
import 'package:a_g_sur_back_office/pages/prospecting/prospecting_widget.dart';
import 'package:a_g_sur_back_office/security/access_control.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final writes = <Map<String, dynamic>>[];
  bool missingKey = false;
  String? searchText;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    GoogleFonts.config.allowRuntimeFetching = false;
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
    await Supabase.initialize(
        url: 'https://sprint3.invalid',
        anonKey: 'test',
        debug: false,
        authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            detectSessionInUri: false,
            localStorage: EmptyLocalStorage()),
        httpClient: MockClient((r) async {
          http.Response response(Object? value, {int status = 200}) =>
              http.Response(jsonEncode(value), status,
                  request: r, headers: {'content-type': 'application/json'});
          final path = r.url.path;
          if (path.endsWith('/s3_finance_workspace')) {
            return response({
              'dimensions': [
                {
                  'id': 'account-test',
                  'kind': 'account',
                  'name': 'Vendas',
                  'active': true
                },
                {
                  'id': 'center-test',
                  'kind': 'cost_center',
                  'name': 'Base SP',
                  'active': true
                }
              ],
              'rows': [
                {
                  'id': 'installment-test',
                  'entry_id': 'entry-test',
                  'title': 'Teste financeiro',
                  'installment_no': 1,
                  'installment_count': 1,
                  'due_on': financeDate(DateTime.now()),
                  'account': 'Vendas',
                  'cost_center': 'Base SP',
                  'kind': 'receivable',
                  'amount': 100,
                  'status': 'open',
                  'quote': {'balance': 100}
                }
              ],
              'total': 1,
              'summary': {
                'expected_in': 100,
                'expected_out': 0,
                'received': 0,
                'paid': 0,
                'open_in': 100,
                'open_out': 0,
                'overdue': 0
              }
            });
          }
          if (path.endsWith('/s3_payment_quote')) {
            return response(
                {'balance': 100, 'principal': 100, 'fine': 0, 'interest': 0});
          }
          if (path.endsWith('/s3_record_payment') ||
              path.endsWith('/s3_create_entry')) {
            writes.add(Map<String, dynamic>.from(jsonDecode(r.body)));
            return response('payment-test');
          }
          if (path.endsWith('/places-search')) {
            searchText = r.body;
            if (missingKey) {
              return response({'error': 'google_places_not_configured'},
                  status: 503);
            }
            return response({
              'places': [
                {
                  'id': 'ChIJ_demo',
                  'name': 'Empresa teste Google',
                  'address': 'Endereço consultado',
                  'phone': '+55 11 99999-1111',
                  'rating': 4.5,
                  'ratingCount': 20,
                  'attributions': []
                }
              ],
              'nextPageToken': null
            });
          }
          return response([]);
        }));
  });
  setUp(() {
    writes.clear();
    missingKey = false;
    AccessControl.current = PanelRole.adminMaster;
  });
  tearDownAll(() async => Supabase.instance.dispose());
  tearDown(() => AccessControl.current = PanelRole.none);
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 3; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 35)));
      await t.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> open(WidgetTester t, Widget widget,
      {double width = 1280}) async {
    t.view.physicalSize = Size(width, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: Brightness.light, useMaterial3: false),
        home:
            Scaffold(backgroundColor: const Color(0xFF313131), body: widget)));
    await settle(t);
  }

  test('valores entram como decimais exatos e rejeitam separadores ambíguos',
      () {
    expect(financeDecimal('1.234,56'), '1234.56');
    expect(financeDecimal('1234.56'), '1234.56');
    expect(financeDecimal('0,0250', precision: 4), '0.0250');
    for (final value in [
      '-1',
      'NaN',
      'Infinity',
      '1e3',
      'R\$ 2',
      '1.2,30',
      '2,123'
    ]) {
      expect(() => financeDecimal(value), throwsFormatException);
    }
    expect(financeDate(DateTime(2028, 2, 29)), '2028-02-29');
  });
  test('RBAC limita financeiro e oferece prospecção aos perfis comerciais', () {
    for (final role in [
      PanelRole.vendedor,
      PanelRole.vendedorAdmin,
      PanelRole.adminDocumentacao
    ]) {
      expect(AccessControl.canView(role, 'Finance'), isFalse);
      expect(AccessControl.canView(role, 'Prospecting'), isTrue);
    }
    expect(AccessControl.canView(PanelRole.adminMaster, 'Finance'), isTrue);
    expect(
        AccessControl.canView(PanelRole.adminRecepcao, 'Prospecting'), isFalse);
  });
  testWidgets(
      'financeiro abre saldo e registra baixa parcial sem converter em transferência',
      (t) async {
    await open(t, const FinanceWidget());
    expect(find.text('Teste financeiro'), findsOneWidget);
    await t.ensureVisible(find.text('Registrar baixa'));
    await t.tap(find.text('Registrar baixa'));
    await settle(t);
    await t.enterText(find.byType(TextField).last, '40,00');
    await t.tap(find.text('Confirmar baixa'));
    await settle(t);
    expect(writes, hasLength(1));
    expect(writes.single['p_amount'], '40.00');
    expect(writes.single['p_request_id'], isNotEmpty);
    expect(writes.single['p_source'], isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('cadastro financeiro envia parcelas e classificações ao backend',
      (t) async {
    await open(t, const FinanceWidget());
    await t.tap(find.text('Novo lançamento'));
    await settle(t);
    await t.enterText(find.byType(TextField).at(0), 'Recebimento parcelado');
    await t.enterText(find.byType(TextField).at(1), '100,00');
    await t.enterText(find.byType(TextField).at(2), '3');
    final account = find.byType(DropdownButtonFormField<String>).at(1);
    await t.ensureVisible(account);
    await t.tap(account);
    await settle(t);
    await t.tap(find.text('Vendas').last);
    await settle(t);
    final center = find.byType(DropdownButtonFormField<String>).at(2);
    await t.ensureVisible(center);
    await t.tap(center);
    await settle(t);
    await t.tap(find.text('Base SP').last);
    await settle(t);
    await t.ensureVisible(find.text('Salvar'));
    await t.tap(find.text('Salvar'));
    await settle(t);
    expect(writes, hasLength(1));
    expect(writes.single['p_amount'], '100.00');
    expect(writes.single['p_count'], 3);
    expect(writes.single['p_account_id'], 'account-test');
    expect(writes.single['p_cost_center_id'], 'center-test');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'prospecção mostra os dados consultados sem copiar para novo cadastro',
      (t) async {
    await open(t, const ProspectingWidget());
    await t.enterText(find.byType(TextField).at(0), 'Oficina');
    await t.enterText(find.byType(TextField).at(1), 'São Paulo');
    await t.tap(find.text('Buscar empresas'));
    await settle(t);
    expect(find.text('Empresa teste Google'), findsOneWidget);
    expect(searchText, contains('São Paulo'));
    expect(find.text('Google Maps'), findsOneWidget);
    await t.ensureVisible(find.text('Vincular ao CRM'));
    await t.tap(find.text('Vincular ao CRM'));
    await settle(t);
    final fields = t
        .widgetList<TextField>(find.byType(TextField))
        .where((w) => w.controller != null)
        .toList();
    expect(fields.where((w) => w.controller!.text == 'Empresa teste Google'),
        isEmpty);
    expect(fields.where((w) => w.controller!.text == '+55 11 99999-1111'),
        isEmpty);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
      'ausência da chave mostra ação de configuração sem resultado falso',
      (t) async {
    missingKey = true;
    await open(t, const ProspectingWidget());
    await t.enterText(find.byType(TextField).at(0), 'Oficina');
    await t.enterText(find.byType(TextField).at(1), 'São Paulo');
    await t.tap(find.text('Buscar empresas'));
    await settle(t);
    expect(find.textContaining('GOOGLE_PLACES_API_KEY'), findsOneWidget);
    expect(find.text('Empresa teste Google'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('financeiro e prospecção cabem em tela de celular', (t) async {
    await open(t, const FinanceWidget(), width: 390);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await open(t, const ProspectingWidget(), width: 390);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('link direto não fica travado enquanto o menu resolve o perfil',
      (t) async {
    AccessControl.current = PanelRole.none;
    await open(t, const FinanceWidget());
    expect(find.text('Teste financeiro'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await open(t, const ProspectingWidget());
    expect(find.text('Buscar empresas'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
