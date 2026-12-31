typedef Json = Map<String, dynamic>;
final aliasPattern = RegExp(r'^[a-z][a-z0-9_]{2,29}$');

int? parseAmount(String input) {
  final text = input.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,7}(\.\d{1,2})?$').hasMatch(text)) return null;
  final parts = text.split('.');
  final amount =
      int.parse(parts.first) * 100 +
      (parts.length == 2 ? int.parse(parts.last.padRight(2, '0')) : 0);
  return amount >= 1 && amount <= 100000000 ? amount : null;
}

String soles(int amount) {
  final whole = (amount ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return 'S/ $whole.${(amount % 100).toString().padLeft(2, '0')}';
}

// QR codes contain a destination only. Never accept an endpoint or a payment instruction.
String qrFor(String handle) {
  if (!aliasPattern.hasMatch(handle)) throw const FormatException();
  return 'payflow://receive/$handle';
}

String? readQr(String code) {
  const prefix = 'payflow://receive/';
  if (!code.startsWith(prefix)) return null;
  final handle = code.substring(prefix.length);
  return aliasPattern.hasMatch(handle) ? handle : null;
}

class Pending {
  final String recipient, name, key, note;
  final int amount;
  Pending(this.recipient, this.name, this.amount, this.note, this.key);
  Pending.fromJson(Json j)
    : this(j['recipient'], j['name'], j['amountCents'], j['note'], j['key']);
  Json get body => {
    'recipient': recipient,
    'amountCents': amount,
    'note': note,
  };
  Json toJson() => {...body, 'name': name, 'key': key};
}
