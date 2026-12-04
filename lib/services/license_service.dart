import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/license_core.dart';
import '../models/render_settings.dart';
import 'engine_service.dart';

class LicenseService extends ChangeNotifier {
  static const String _keyPref = 'license_key';
  static const int freeMaxDurationMs = 10 * 60 * 1000; // 10 minutes

  String _deviceId = '----';
  String _deviceCode = '----';
  String _licenseKey = '';
  LicenseInfo _info = LicenseInfo.none;
  bool _loaded = false;

  String get deviceId => _deviceId;
  String get deviceCode => _deviceCode;
  String get licenseKey => _licenseKey;
  LicenseInfo get info => _info;
  bool get isPro => _info.valid;
  bool get isExpired => _info.expired;
  bool get loaded => _loaded;

  Future<void> init() async {
    _deviceId = await EngineService.deviceId();
    _deviceCode = LicenseCore.deviceCode(_deviceId);
    final prefs = await SharedPreferences.getInstance();
    _licenseKey = prefs.getString(_keyPref) ?? '';
    if (_licenseKey.isNotEmpty) {
      _info = LicenseCore.verify(_licenseKey, _deviceId);
    }
    _loaded = true;
    notifyListeners();
  }

  Future<bool> activate(String key) async {
    final trimmed = key.trim();
    final verified = LicenseCore.verify(trimmed, _deviceId);
    if (!verified.valid) return false;
    _licenseKey = trimmed;
    _info = verified;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPref, trimmed);
    notifyListeners();
    return true;
  }

  Future<void> removeLicense() async {
    _licenseKey = '';
    _info = LicenseInfo.none;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyPref);
    notifyListeners();
  }

  /// Returns an error message if blocked by Free plan limits, or null if allowed.
  String? checkRenderAllowed({
    required List<PickedFile> audios,
    required List<PickedFile> images,
    required RenderSettings settings,
  }) {
    if (isPro) return null;
    if (audios.length > 1) {
      return 'Merging several audio files is a PRO feature.';
    }
    final totalMs = audios.fold<int>(0, (sum, a) => sum + a.durationMs);
    if (totalMs > freeMaxDurationMs) {
      return 'Free version supports audio up to 10 minutes per video. Activate PRO for 10+ hour audio.';
    }
    if (images.length > 1) {
      return 'Slideshow with several images is a PRO feature.';
    }
    final proTools = settings.proToolsInUse;
    if (proTools.isNotEmpty) {
      return 'These PRO tools are enabled: ${proTools.join(', ')}. Activate PRO to use them.';
    }
    return null;
  }
}
