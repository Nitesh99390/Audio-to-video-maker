import 'dart:convert';
import 'package:crypto/crypto.dart';

class LicenseInfo {
  final bool valid;
  final bool expired;
  final bool lifetime;
  final DateTime? expiresAt;
  final String planName;

  const LicenseInfo({
    required this.valid,
    required this.expired,
    required this.lifetime,
    required this.expiresAt,
    required this.planName,
  });

  int get daysLeft {
    if (lifetime || expiresAt == null) return 99999;
    final diff = expiresAt!.difference(DateTime.now()).inDays;
    return diff < 0 ? 0 : diff + 1;
  }

  static const LicenseInfo none = LicenseInfo(
    valid: false,
    expired: false,
    lifetime: false,
    expiresAt: null,
    planName: 'Free',
  );
}

class LicenseCore {
  static const String _secret = '2ba2abac5bdff9bcd06ad9872ea1f3c2135a10794802cdb7-AVMPRO';
  static const String _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String normalize(String input) {
    return input.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  }

  static String deviceCode(String rawDeviceId) {
    final digest = sha256.convert(utf8.encode('AVM-DEVICE|$rawDeviceId')).bytes;
    final chars = StringBuffer();
    for (int i = 0; i < 8; i++) {
      chars.write(_alphabet[digest[i] % _alphabet.length]);
    }
    final code = chars.toString();
    return '${code.substring(0, 4)}-${code.substring(4, 8)}';
  }

  static String _sign(String payload) {
    final digest = sha256.convert(utf8.encode('$_secret|$payload')).bytes;
    final buf = StringBuffer();
    for (int i = 0; i < 12; i++) {
      buf.write(_alphabet[digest[i] % _alphabet.length]);
    }
    return buf.toString();
  }

  /// Format: AVM-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX
  /// Normalized payload (after AVM): [8 chars expiry YYYYMMDD or 99999999][5 chars plan][12 chars sig] = 25 chars
  static LicenseInfo verify(String key, String rawDeviceId) {
    final clean = normalize(key);
    if (!clean.startsWith('AVM') || clean.length != 28) {
      return LicenseInfo.none;
    }
    final body = clean.substring(3);
    final expStr = body.substring(0, 8);
    final planTag = body.substring(8, 13);
    final sig = body.substring(13, 25);

    final devCode = normalize(deviceCode(rawDeviceId));
    final expected = _sign('CK|$devCode|$expStr|$planTag');
    if (sig != expected) {
      return LicenseInfo.none;
    }

    final lifetime = expStr == '99999999';
    DateTime? expiresAt;
    bool expired = false;
    if (!lifetime) {
      final y = int.tryParse(expStr.substring(0, 4));
      final m = int.tryParse(expStr.substring(4, 6));
      final d = int.tryParse(expStr.substring(6, 8));
      if (y == null || m == null || d == null) return LicenseInfo.none;
      expiresAt = DateTime(y, m, d, 23, 59, 59);
      expired = DateTime.now().isAfter(expiresAt);
    }

    final planName = switch (planTag) {
      'LIFET' => 'Lifetime',
      'YEARL' => 'Yearly',
      'MONTH' => 'Monthly',
      _ => 'Custom',
    };

    return LicenseInfo(
      valid: !expired,
      expired: expired,
      lifetime: lifetime,
      expiresAt: expiresAt,
      planName: planName,
    );
  }
}
