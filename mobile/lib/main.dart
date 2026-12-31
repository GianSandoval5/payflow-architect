import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:uuid/uuid.dart';

import 'client.dart';
import 'model.dart';

final clientProvider = Provider((ref) {
  final client = WalletClient();
  ref.onDispose(client.close);
  return client;
});

void main() => runApp(const ProviderScope(child: PayFlow()));

const pine = Color(0xff0b423e), mint = Color(0xff9af5c6);
const storage = FlutterSecureStorage();

class PayFlow extends StatelessWidget {
  const PayFlow({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'PayFlow',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: pine, primary: pine),
      scaffoldBackgroundColor: const Color(0xfff4f7f6),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
    ),
    home: const Home(),
  );
}

class Home extends ConsumerStatefulWidget {
  const Home({super.key});
  @override
  ConsumerState<Home> createState() => _HomeState();
}

class _HomeState extends ConsumerState<Home> {
  final name = TextEditingController(),
      alias = TextEditingController(),
      password = TextEditingController();
  bool register = false, busy = false, hidden = false, bio = false;
  Json? wallet;
  Pending? pending;
  WalletClient get client => ref.read(clientProvider);
  String get me => wallet!['owner']['handle'];
  String get pendingKey => 'pending:${client.base}:$me';
  @override
  void dispose() {
    for (final c in [name, alias, password]) {
      c.dispose();
    }
    super.dispose();
  }

  void notify(String message) {
    if (mounted)
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> guarded(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } on ApiError catch (e) {
      if (e.status == 401 && wallet != null) clear();
      notify(e.toString());
    } on PlatformException {
      notify('No se pudo acceder a la protección del dispositivo.');
    } catch (_) {
      notify(
        'Revisa la conexión. Si confirmaste, reintenta el envío pendiente.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void clear() {
    client.forget();
    password.clear();
    if (mounted)
      setState(() {
        wallet = null;
        pending = null;
        bio = false;
        hidden = false;
      });
  }

  Future<void> enter(String mode) async {
    final user = await client.call(
      'auth/$mode',
      body: mode == 'demo'
          ? {}
          : {
              'handle': alias.text.trim().toLowerCase(),
              'password': password.text,
              if (mode == 'register') 'name': name.text.trim(),
            },
    );
    password.clear();
    final current = await client.call('wallet');
    final saved = await storage.read(
      key: 'pending:${client.base}:${user['handle']}',
    );
    if (mounted)
      setState(() {
        wallet = current;
        pending = saved == null ? null : Pending.fromJson(jsonDecode(saved));
      });
  }

  Future<void> refresh() async {
    final current = await client.call('wallet');
    if (mounted) setState(() => wallet = current);
  }

  Future<bool> authenticate() async {
    try {
      final auth = LocalAuthentication();
      if (await auth.canCheckBiometrics &&
          (await auth.getAvailableBiometrics()).isNotEmpty) {
        return await auth.authenticate(
          localizedReason: 'Autoriza los envíos de PayFlow',
          biometricOnly: true,
        );
      }
    } catch (_) {
      /* A cancellation or unavailable sensor must never approve a payment. */
    }
    notify(
      'Biometría no disponible. Revisa el sensor y las huellas o Face ID registrados.',
    );
    return false;
  }

  Future<void> receive() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Recibir en PayFlow'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(data: qrFor(me), size: 210),
            SelectableText('@$me'),
            const SizedBox(height: 8),
            const Text(
              'Este QR solo comparte tu alias.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Listo'),
          ),
        ],
      ),
    );
  }

  Future<void> details(Json item) async {
    final sent = item['sender']['handle'] == me;
    final other = item[sent ? 'recipient' : 'sender'];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Comprobante'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              soles(item['amountCents']),
              style: Theme.of(ctx).textTheme.headlineMedium,
            ),
            Text("${sent ? 'Para' : 'De'} ${other['name']}"),
            Text(item['note']),
            const SizedBox(height: 16),
            Text(
              DateTime.parse(item['postedAt'])
                  .toLocal()
                  .toString()
                  .split('.')
                  .first,
            ),
            SelectableText(item['id']),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Listo'),
          ),
        ],
      ),
    );
  }

  Future<void> send([String initial = '']) async {
    final order =
        pending ??
        await Navigator.push<Pending>(
          context,
          MaterialPageRoute(builder: (_) => OrderForm(initial, me)),
        );
    if (order == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(pending == null ? 'Confirmar envío' : 'Recuperar envío'),
        content: Text(
          '${soles(order.amount)} a ${order.name}\n@${order.recipient}\n${order.note}\n\nDinero ficticio',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(pending == null ? 'Confirmar' : 'Reintentar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (bio && !await authenticate()) return;
    await storage.write(key: pendingKey, value: jsonEncode(order.toJson()));
    pending = order;
    late Json receipt;
    try {
      receipt = await client.call('transfers', payment: order, owner: me);
    } on ApiError catch (e) {
      if (e.status >= 400 &&
          e.status < 500 &&
          e.status != 401 &&
          e.status != 429) {
        await storage.delete(key: pendingKey);
        pending = null;
      }
      rethrow;
    }
    await storage.delete(key: pendingKey);
    pending = null;
    if (mounted) await details(receipt);
    await refresh();
  }

  Widget login() => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      const SizedBox(height: 46),
      const Icon(Icons.account_balance_wallet_rounded, color: pine, size: 55),
      const SizedBox(height: 14),
      const Text(
        'PayFlow',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 38,
          fontWeight: FontWeight.w900,
          color: pine,
        ),
      ),
      const Text('Billetera de prueba en soles', textAlign: TextAlign.center),
      const SizedBox(height: 36),
      if (register)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: name,
            decoration: const InputDecoration(labelText: 'Nombre'),
          ),
        ),
      TextField(
        controller: alias,
        autocorrect: false,
        decoration: const InputDecoration(labelText: 'Alias'),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: password,
        obscureText: true,
        decoration: const InputDecoration(
          labelText: 'Contraseña',
          hintText: 'Mínimo 10 caracteres',
        ),
      ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: () => guarded(() => enter(register ? 'register' : 'login')),
        child: Text(register ? 'Crear billetera' : 'Iniciar sesión'),
      ),
      TextButton(
        onPressed: () => setState(() => register = !register),
        child: Text(register ? 'Ya tengo cuenta' : 'Crear una cuenta'),
      ),
      const Divider(height: 32),
      FilledButton.tonal(
        onPressed: () => guarded(() => enter('demo')),
        child: const Text('Entrar a la demo'),
      ),
    ],
  );

  Widget dashboard(Json w) {
    final history = w['activity'] as Json;
    final items = (history['items'] as List).cast<Json>();
    return RefreshIndicator(
      onRefresh: () => guarded(refresh),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              const Text(
                'PayFlow',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  color: pine,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Actualizar',
                onPressed: () => guarded(refresh),
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: 'Cerrar sesión',
                onPressed: () => guarded(() async {
                  try {
                    await client.call('auth/logout', body: {});
                  } finally {
                    clear();
                  }
                }),
                icon: const Icon(Icons.logout),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: pine,
              borderRadius: BorderRadius.circular(26),
            ),
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Saldo ficticio · PEN',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                    IconButton(
                      color: Colors.white,
                      tooltip: 'Visibilidad del saldo',
                      onPressed: () => setState(() => hidden = !hidden),
                      icon: Icon(
                        hidden ? Icons.visibility_off : Icons.visibility,
                      ),
                    ),
                  ],
                ),
                FittedBox(
                  child: Text(
                    hidden ? 'S/ ••••••' : soles(w['balanceCents']),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 36,
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: mint,
                          foregroundColor: pine,
                        ),
                        onPressed: () => guarded(() => send()),
                        child: Text(pending == null ? 'Enviar' : 'Reintentar'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.tonal(
                        onPressed: receive,
                        child: const Text('Mi QR'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (pending != null)
            const Text(
              'Hay un envío pendiente. Reintenta con la misma clave antes de hacer otro.',
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Confirmar con biometría'),
            subtitle: const Text('Solo durante esta sesión'),
            value: bio,
            onChanged: (value) => guarded(() async {
              if (await authenticate() && mounted) setState(() => bio = value);
            }),
          ),
          const Divider(),
          const Text(
            'Movimientos',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 19),
          ),
          for (final item in items) movement(item),
          if (history['next'] != null)
            TextButton(
              onPressed: () => guarded(() async {
                final next = await client.call(
                  'activity?before=${history['next']}',
                );
                history['items'] = [...items, ...next['items']];
                history['next'] = next['next'];
              }),
              child: const Text('Cargar anteriores'),
            ),
        ],
      ),
    );
  }

  Widget movement(Json item) {
    final sent = item['sender']['handle'] == me;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: sent ? Colors.blueGrey.shade50 : mint,
        child: Icon(
          sent ? Icons.north_east : Icons.south_west,
          size: 18,
          color: pine,
        ),
      ),
      title: Text(
        item[sent ? 'recipient' : 'sender']['name'],
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        item['note'],
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        "${sent ? '−' : '+'} ${soles(item['amountCents'])}",
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      onTap: () => details(item),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Stack(
        children: [
          AbsorbPointer(
            absorbing: busy,
            child: wallet == null ? login() : dashboard(wallet!),
          ),
          if (busy) const LinearProgressIndicator(),
        ],
      ),
    ),
  );
}

class OrderForm extends ConsumerStatefulWidget {
  final String initial, owner;
  const OrderForm(this.initial, this.owner, {super.key});
  @override
  ConsumerState<OrderForm> createState() => _OrderFormState();
}

class _OrderFormState extends ConsumerState<OrderForm> {
  late final alias = TextEditingController(text: widget.initial);
  final amount = TextEditingController(), note = TextEditingController();
  String error = '';
  bool busy = false;
  @override
  void dispose() {
    alias.dispose();
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> scan() async {
    final value = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const Scan()),
    );
    if (value == null || !mounted) return;
    final target = readQr(value);
    setState(() {
      error = target == null ? 'QR de PayFlow inválido.' : '';
      alias.text = target ?? '';
    });
  }

  Future<void> review() async {
    final target = alias.text.trim().toLowerCase().replaceFirst(
      RegExp('^@'),
      '',
    );
    final cents = parseAmount(amount.text);
    if (!aliasPattern.hasMatch(target) ||
        target == widget.owner ||
        cents == null) {
      setState(() => error = 'Revisa el alias y el monto en soles.');
      return;
    }
    setState(() => busy = true);
    try {
      final found = await ref.read(clientProvider).call('contacts/$target');
      if (mounted)
        Navigator.pop(
          context,
          Pending(
            found['handle'],
            found['name'],
            cents,
            note.text.trim(),
            const Uuid().v4(),
          ),
        );
    } catch (e) {
      if (mounted)
        setState(() {
          busy = false;
          error = e is ApiError ? e.toString() : 'Revisa la conexión.';
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Enviar dinero')),
    body: ListView(
      padding: const EdgeInsets.all(22),
      children: [
        OutlinedButton.icon(
          onPressed: busy ? null : scan,
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Escanear QR'),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: alias,
          enabled: !busy,
          decoration: const InputDecoration(
            labelText: 'Alias del destinatario',
            hintText: 'diego',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: amount,
          enabled: !busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Monto',
            prefixText: 'S/ ',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: note,
          maxLength: 100,
          enabled: !busy,
          decoration: const InputDecoration(labelText: 'Nota opcional'),
        ),
        if (error.isNotEmpty)
          Text(error, style: const TextStyle(color: Colors.red)),
        FilledButton(
          onPressed: busy ? null : review,
          child: const Text('Revisar envío'),
        ),
      ],
    ),
  );
}

class Scan extends StatefulWidget {
  const Scan({super.key});
  @override
  State<Scan> createState() => _ScanState();
}

class _ScanState extends State<Scan> {
  bool done = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Leer QR de PayFlow')),
    body: MobileScanner(
      onDetect: (capture) {
        if (done || capture.barcodes.isEmpty || !mounted) return;
        final value = capture.barcodes.first.rawValue;
        if (value == null) return;
        done = true;
        Navigator.pop(context, value);
      },
      errorBuilder: (_, _) => const Center(
        child: Text('Cámara no disponible. Vuelve e ingresa el alias.'),
      ),
    ),
  );
}
