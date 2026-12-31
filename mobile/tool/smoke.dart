import 'dart:convert';

import '../lib/client.dart';
import '../lib/model.dart';

void verify(bool ok) {
  if (!ok) throw StateError('El comprobante o saldo no coincide.');
}

Future<void> main() async {
  final a = WalletClient(), b = WalletClient();
  try {
    final from = (await a.call('auth/demo', body: {}))['handle'];
    final to = (await b.call('auth/demo', body: {}))['handle'];
    final dest = readQr(qrFor(to));
    final recipient = await a.call('contacts/$dest');
    final order = Pending(
      dest!,
      recipient['name'],
      parseAmount('27,60')!,
      'Prueba QR',
      '9507daf1-4346-49fb-8f46-407e52018d5f',
    );
    final sent = await a.call('transfers', payment: order, owner: from);
    final saved = Pending.fromJson(jsonDecode(jsonEncode(order.toJson())));
    final replay = await a.call('transfers', payment: saved, owner: from);
    verify(sent['id'] == replay['id']);
    verify((await a.call('wallet'))['balanceCents'] == 120000);
    verify((await b.call('wallet'))['balanceCents'] == 125520);
    await a.call('auth/logout', body: {});
    await b.call('auth/logout', body: {});
    print(
      'OK · dos sesiones, alias QR, saldo bilateral, reintento y cierre de sesión',
    );
  } finally {
    a.close();
    b.close();
  }
}
