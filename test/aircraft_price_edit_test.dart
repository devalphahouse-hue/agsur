import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:a_g_sur_back_office/pages/aircrafts/create_aircraft/create_aircraft_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const aircraftId = '11111111-1111-4111-8111-111111111111';
  final updates = <Map<String, dynamic>>[];
  final manualWrites = <String>[];
  var manuals = <Map<String, dynamic>>[];
  var updateBlocked = false;
  var loadBlocked = false;
  final aircraft = <String, dynamic>{
    'id': aircraftId,
    'aircraft_model': 'AT-402B-15AG',
    'aircraft_year': '2026',
    'aircraft_description': 'Modelo de teste',
    'aircraft_photo_url': 'https://example.invalid/aeronave.png',
    'hopper': 1514,
    'price': 1251990,
    'active': true,
    'deleted': false,
    'created_at': '2026-11-30T12:00:00Z'
  };
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    GoogleFonts.config.allowRuntimeFetching = false;
    final font = ByteData.sublistView(
        await File('assets/fonts/Roboto-Regular.ttf').readAsBytes());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
      final key = utf8.decode(message!.buffer
          .asUint8List(message.offsetInBytes, message.lengthInBytes));
      if (key == 'AssetManifest.bin')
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
      return font;
    });
    await Supabase.initialize(
        url: 'https://aircraft-edit.invalid',
        anonKey: 'unit-test',
        debug: false,
        authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            detectSessionInUri: false,
            localStorage: EmptyLocalStorage()),
        httpClient: MockClient((request) async {
          http.Response json(Object? value, {int status = 200}) =>
              http.Response(jsonEncode(value), status,
                  request: request,
                  headers: {'content-type': 'application/json'});
          if (request.url.path.endsWith('/aircrafts')) {
            if (request.method == 'PATCH') {
              updates.add(Map<String, dynamic>.from(jsonDecode(request.body)));
              expect(
                  request.headers.entries
                      .where((e) => e.key.toLowerCase() == 'prefer')
                      .map((e) => e.value)
                      .join(','),
                  contains('return=representation'));
              return json(updateBlocked
                  ? []
                  : [
                      {...aircraft, ...updates.last}
                    ]);
            }
            if (loadBlocked)
              return json(
                  {'code': '42501', 'message': 'Sem acesso ao catálogo'},
                  status: 403);
            return json([aircraft]);
          }
          if (request.url.path.endsWith('/aircraft_manuals')) {
            if (request.method != 'GET') manualWrites.add(request.method);
            return json(manuals);
          }
          return json([]);
        }));
  });
  setUp(() {
    updates.clear();
    manualWrites.clear();
    manuals = [];
    updateBlocked = false;
    loadBlocked = false;
  });
  tearDownAll(() async => Supabase.instance.dispose());
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> open(WidgetTester t, {double width = 1280}) async {
    t.view.physicalSize = Size(width, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final router = GoRouter(initialLocation: '/edit', routes: [
      GoRoute(
          path: '/edit',
          builder: (c, s) => const Scaffold(
              body: CreateAircraftWidget(aircraftId: aircraftId))),
      GoRoute(
          path: '/catalogo',
          name: 'RegistedAircraft',
          builder: (c, s) => const Scaffold(body: Text('Catálogo de teste')))
    ]);
    addTearDown(router.dispose);
    await t.pumpWidget(MaterialApp.router(routerConfig: router));
    await settle(t);
  }

  Future<void> save(WidgetTester t) async {
    await t.enterText(find.byType(TextField).at(1), r'$1,303,182.00');
    await settle(t);
    await t.ensureVisible(find.text('Salvar alterações'));
    await t.tap(find.text('Salvar alterações'));
    await settle(t);
  }

  testWidgets(
      'alterar preço sem manuais não abre aviso nem cria documentos vazios',
      (t) async {
    await open(t);
    await save(t);
    expect(updates, hasLength(1));
    expect(updates.single['price'], 1303182);
    expect(manualWrites, isEmpty);
    expect(find.text('Catálogo de teste'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('edição e salvamento de aeronave em tela de 320 px', (t) async {
    await open(t, width: 320);
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.byType(TextField).at(1));
    await save(t);
    expect(t.takeException(), isNull);
    expect(updates.single['price'], 1303182);
    expect(find.text('Catálogo de teste'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('edição de preço preserva os três manuais sem regravar arquivos',
      (t) async {
    manuals = [
      for (final entry in [
        ('1', 'Manual do proprietário'),
        ('2', ' Manual de Voo '),
        ('3', 'Manual de peças')
      ])
        {
          'id': entry.$1,
          'aircraft_id': aircraftId,
          'type': entry.$2,
          'documention_name': 'manual.pdf',
          'documention_url': 'https://example.invalid/manual-${entry.$1}.pdf',
          'deleted': false,
          'created_at': '2026-11-30T12:00:00Z'
        }
    ];
    await open(t);
    await save(t);
    expect(updates.single['price'], 1303182);
    expect(manualWrites, isEmpty);
    expect(manuals, hasLength(3));
    expect(find.text('Catálogo de teste'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('manual legado incompleto não obriga reenvio para editar preço',
      (t) async {
    manuals = [
      {
        'id': 'legacy-manual',
        'aircraft_id': aircraftId,
        'type': 'Manual do proprietário',
        'documention_url': null,
        'deleted': false
      }
    ];
    await open(t);
    await save(t);
    expect(updates.single['price'], 1303182);
    expect(manualWrites, isEmpty);
    expect(find.text('Catálogo de teste'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('UPDATE sem linha retornada não exibe sucesso nem sai da edição',
      (t) async {
    updateBlocked = true;
    await open(t);
    await save(t);
    expect(updates, hasLength(1));
    expect(
        find.textContaining('A aeronave não foi atualizada'), findsOneWidget);
    expect(find.text('Catálogo de teste'), findsNothing);
    expect(manualWrites, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
      'falha ao carregar impede sobrescrever o cadastro com campos incompletos',
      (t) async {
    loadBlocked = true;
    await open(t);
    await t.ensureVisible(find.text('Salvar alterações'));
    await t.tap(find.text('Salvar alterações'), warnIfMissed: false);
    await settle(t);
    expect(updates, isEmpty);
    expect(manualWrites, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
}
