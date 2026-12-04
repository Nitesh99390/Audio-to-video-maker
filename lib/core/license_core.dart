import 'dart:convert';
import 'package:crypto/crypto.dart';

class LicenseInfo {
  final int planCode;
  final DateTime expiresAt;
  final String rawKey;

  const LicenseInfo({
    required this.planCode,
    required this.expiresAt,
    required this.rawKey,
  });

  bool get isLifetime => planCode == 9 || expiresAt.year >= 2099;

  bool get isExpired {
    if (isLifetime) return false;
    return DateTime.now().toUtc().isAfter(expiresAt.add(const Duration(days: 1)));
  }

  bool get valid => !isExpired;

  int get daysLeft {
    if (isLifetime) return 99999;
    final diff = expiresAt.add(const Duration(days: 1)).difference(DateTime.now().toUtc());
    return diff.inDays;
  }

  String get planName {
    const names = {
      1: 'Trial',
      2: 'Monthly',
      3: 'Quarterly',
      4: 'Half-year',
      5: 'Yearly',
      9: 'Lifetime',
    };
    return names[planCode] ?? 'Custom';
  }
}

abstract class LicenseCore {
  static const String _secret = '2ba2abac5bdff9bcd06ad9872ea1f3c2135a10794802cdb7-AVMPRO';
  static const String _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static final DateTime _epoch = DateTime.utc(2024, 1, 1);

  static String normalizeDeviceId(String raw) {
    return raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  }

  static String deviceCode(String rawDeviceId) {
    final norm = normalizeDeviceId(rawDeviceId);
    final digest = sha256.convert(utf8.encode('AVM-DEVICE|$norm')).bytes;
    final code = _base32(digest, 12);
    return '${code.substring(0, 4)}-${code.substring(4, 8)}-${code.substring(8, 12)}';
  }

  static LicenseInfo? validate(String key, String deviceCodeOrId) {
    final normDev = normalizeDeviceId(deviceCodeOrId);
    var clean = key.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (clean.startsWith('AVM')) {
      clean = clean.substring(3);
    }
    if (clean.length != 25) return null;

    final days = _decodeNumber(clean.substring(0, 4));
    final planCode = _decodeNumber(clean.substring(4, 5));
    final ck = _decodeNumber(clean.substring(5, 10));
    final sig = clean.substring(10);

    if (days == null || planCode == null || ck == null) return null;
    if (ck != _checksum(normDev)) return null;
    if (sig != _signature(normDev, days, planCode)) return null;

    final expiresAt = _epoch.add(Duration(days: days));
    return LicenseInfo(
      planCode: planCode,
      expiresAt: expiresAt,
      rawKey: key.trim().toUpperCase(),
    );
  }

  static String _signature(String normDev, int days, int planCode) {
    final hmac = Hmac(sha256, utf8.encode(_secret));
    final digest = hmac.convert(utf8.encode('$normDev|$days|$planCode')).bytes;
    return _base32(digest, 15);
  }

  static int _checksum(String normDev) {
    final d = sha256.convert(utf8.encode('CK|$normDev')).bytes;
    return ((d[0] << 16) | (d[1] << 8) | d[2]) & 0x1FFFFFF;
  }

  static String _base32(List<int> bytes, int length) {
    final sb = StringBuffer();
    int buf = 0;
    int bits = 0;
    for (final b in bytes) {
      buf = (buf << 8) | (b & 0xFF);
      bits += 8;
      while (bits >= 5 && sb.length < length) {
        bits -= 5;
        sb.write(_alphabet[(buf >> bits) & 0x1F]);
      }
      if (sb.length >= length) break;
    }
    return sb.toString();
  }

  static int? _decodeNumber(String s) {
    int v = 0;
    for (final ch in s.split('')) {
      final idx = _alphabet.indexOf(ch);
      if (idx < 0) return null;
      v = (v << 5) | idx;
    }
    return v;
  }
}
