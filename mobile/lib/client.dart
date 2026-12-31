import 'dart:convert';
import 'dart:io';

import 'model.dart';

class ApiError implements Exception {
  final int status;
  final String code;
  ApiError(this.status, this.code);
  @override
  String toString() =>
      const {
        'INSUFFICIENT_FUNDS': 'Saldo insuficiente.',
        'HANDLE_TAKEN': 'Elige otro alias.',
        'INVALID_REGISTRATION': 'Revisa el nombre, alias y contraseña.',
        'UNKNOWN_RECIPIENT': 'No encontramos el alias.',
        'SELF_TRANSFER': 'Elige otro destinatario.',
        'KEY_CONFLICT': 'Clave ya usada. Consulta tu historial.',
        'LOGIN_FAILED': 'El alias o la contraseña son incorrectos.',
        'UNAUTHORIZED': 'Sesión vencida. Vuelve a ingresar.',
        'RATE_LIMIT': 'Espera un minuto para volver a intentarlo.',
      }[code] ??
      'No se pudo procesar la solicitud ($status).';
}

class WalletClient {
  final HttpClient _http;
  final Uri base;
  String? _session;
  WalletClient({String? endpoint})
    : _http = HttpClient()..connectionTimeout = const Duration(seconds: 6),
      base = Uri.parse(
        endpoint ??
            const String.fromEnvironment(
              'PAYFLOW_API',
              defaultValue: 'http://127.0.0.1:8080/api/',
            ),
      ) {
    if (!base.path.endsWith('/api/') ||
        base.host.isEmpty ||
        !(base.scheme == 'https' ||
            (!const bool.fromEnvironment('dart.vm.product') &&
                base.scheme == 'http' &&
                ['10.0.2.2', '127.0.0.1', 'localhost'].contains(base.host)))) {
      throw ArgumentError('Usa un origen HTTPS con ruta /api/.');
    }
    _http.findProxy = (_) => 'DIRECT';
  }
  void close() => _http.close(force: true);
  void forget() => _session = null;

  Future<Json> call(
    String path, {
    Json? body,
    Pending? payment,
    String? owner,
  }) => _call(path, body, payment, owner).timeout(const Duration(seconds: 18));

  Future<Json> _call(
    String path,
    Json? body,
    Pending? payment,
    String? owner,
  ) async {
    final url = base.resolve(path);
    if (url.origin != base.origin || !url.path.startsWith(base.path))
      throw const FormatException();
    final req = await _http.openUrl(
      body == null && payment == null ? 'GET' : 'POST',
      url,
    );
    req.followRedirects = false;
    if (_session != null) req.cookies.add(Cookie('pf', _session!));
    if (payment != null) {
      req.headers.set('Idempotency-Key', payment.key);
      req.headers.set('X-Wallet-Handle', owner!);
    }
    if (body != null || payment != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(payment?.body ?? body)));
    }
    final res = await req.close();
    final data = await utf8.decoder.bind(res).join();
    final json = data.isEmpty ? <String, dynamic>{} : jsonDecode(data) as Json;
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiError(res.statusCode, json['error'] ?? 'UNAVAILABLE');
    }
    for (final c in res.cookies) {
      if (c.name == 'pf') _session = c.value.isEmpty ? null : c.value;
    }
    return json;
  }
}
