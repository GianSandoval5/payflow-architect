import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payflow/client.dart';
import 'package:payflow/main.dart';
import 'package:payflow/model.dart';

void main() {
  test('El QR solo permite el alias', () {
    expect(readQr(qrFor('ana_01')), 'ana_01');
    for (final code in [
      'https://bad.invalid',
      'payflow://receive/abc?cents=500',
      'payflow://receive/a/b',
      'payflow://receive/%2F',
      'payflow://receive/',
    ]) {
      expect(readQr(code), isNull);
    }
  });
  test('Centavos enteros sin redondeo', () {
    expect(parseAmount('27,60'), 2760);
    expect(parseAmount('0.1'), 10);
    expect(soles(122760), 'S/ 1,227.60');
    for (final text in ['-1', '0', '1.201', '1000000.01', '2e3']) {
      expect(parseAmount(text), isNull);
    }
  });
  test('La operación pendiente conserva su clave', () {
    final order = Pending('diego', 'Diego', 1000, 'Prueba', 'key');
    final saved = Pending.fromJson(order.toJson());
    expect(saved.key, order.key);
    expect(saved.body, order.body);
  });
  test('Rechaza HTTP hacia un host externo', () {
    expect(
      () => WalletClient(endpoint: 'http://example.org/api/'),
      throwsArgumentError,
    );
  });
  testWidgets('Alterna ingreso y registro', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: PayFlow()));
    expect(find.text('Iniciar sesión'), findsOneWidget);
    await tester.ensureVisible(find.text('Crear una cuenta'));
    await tester.tap(find.text('Crear una cuenta'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(3));
  });
}
