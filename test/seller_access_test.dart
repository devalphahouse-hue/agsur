import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:a_g_sur_back_office/security/access_control.dart';
import 'package:a_g_sur_back_office/pages/shared/modal_register_seller/modal_register_seller_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    GoogleFonts.config.allowRuntimeFetching = false;
    // Typography is not under test: supply a local font for each Inter weight.
    final font = ByteData.sublistView(
        await File('assets/fonts/Roboto-Regular.ttf').readAsBytes());
    final names = ['Regular', 'Medium', 'SemiBold', 'Bold'];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
      final key = utf8.decode(message!.buffer
          .asUint8List(message.offsetInBytes, message.lengthInBytes));
      if (key == 'AssetManifest.bin') {
        return const StandardMessageCodec().encodeMessage({
          for (final family in ['Inter', 'Roboto'])
            for (final name in names)
              '$family-$name.ttf': [
                {'asset': '$family-$name.ttf'}
              ]
        });
      }
      return font;
    });
  });
  tearDown(() => AccessControl.current = PanelRole.none);

  testWidgets(
      'master pode escolher Vendedor Admin no cadastro, desativado por padrão',
      (t) async {
    AccessControl.current = PanelRole.adminMaster;
    await t.pumpWidget(const MaterialApp(
        home:
            Scaffold(body: ModalRegisterSellerWidget(refreshDatabase: null))));
    expect(find.text('Vendedor Admin'), findsOneWidget);
    expect(
        t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    await t.tap(find.byType(SwitchListTile));
    await t.pump();
    expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
  });

  for (final role in [
    PanelRole.vendedor,
    PanelRole.vendedorAdmin,
    PanelRole.adminDocumentacao
  ]) {
    testWidgets('$role não oferece promoção de acesso no cadastro', (t) async {
      AccessControl.current = role;
      await t.pumpWidget(const MaterialApp(
          home: Scaffold(
              body: ModalRegisterSellerWidget(refreshDatabase: null))));
      expect(find.text('Vendedor Admin'), findsNothing);
    });
  }
  test(
      'vendedor comum mantém estoque em leitura; Vendedor Admin gerencia aeronaves',
      () {
    expect(AccessControl.roleOfStrings('Vendedor', null), PanelRole.vendedor);
    expect(AccessControl.canManageStock(PanelRole.vendedor), isFalse);
    expect(AccessControl.canView(PanelRole.vendedor, 'AvailableAircrafts'),
        isTrue);
    for (final route in [
      'CreateAircraft',
      'AircraftDetails',
      'RegistedAircraft'
    ]) {
      expect(AccessControl.canView(PanelRole.vendedor, route), isFalse);
      expect(AccessControl.canView(PanelRole.vendedorAdmin, route), isTrue);
    }
    expect(AccessControl.roleOfStrings('Vendedor', 'vendedor_admin'),
        PanelRole.vendedorAdmin);
    expect(AccessControl.canManageStock(PanelRole.vendedorAdmin), isTrue);
  });
}
