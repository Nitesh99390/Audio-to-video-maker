import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class RenderSettings {
  static const String _prefsKey = 'render_settings_v2';

  String aspect;
  String quality;
  int fps;
  String fillMode;
  int dim;
  bool showMusicIcon;

  String title;
  String subtitle;
  String captionPosition;

  String watermarkText;
  String watermarkPosition;
  int watermarkOpacity;

  String logoUri;
  String logoPath;
  String logoPosition;
  String logoSize;

  bool introEnabled;
  int introSeconds;
  String introTitle;
  String introSubtitle;

  bool outroEnabled;
  int outroSeconds;
  String outroTitle;
  String outroSubtitle;

  int slideSeconds;

  RenderSettings({
    this.aspect = '16:9',
    this.quality = 'balanced',
    this.fps = 1,
    this.fillMode = 'blur',
    this.dim = 0,
    this.showMusicIcon = true,
    this.title = '',
    this.subtitle = '',
    this.captionPosition = 'bottom',
    this.watermarkText = '',
    this.watermarkPosition = 'tr',
    this.watermarkOpacity = 70,
    this.logoUri = '',
    this.logoPath = '',
    this.logoPosition = 'tl',
    this.logoSize = 'medium',
    this.introEnabled = false,
    this.introSeconds = 5,
    this.introTitle = '',
    this.introSubtitle = '',
    this.outroEnabled = false,
    this.outroSeconds = 5,
    this.outroTitle = 'Thanks for watching',
    this.outroSubtitle = 'Like • Share • Subscribe',
    this.slideSeconds = 30,
  });

  List<String> get proToolsInUse {
    final list = <String>[];
    if (quality == 'fullhd') list.add('Full HD 1080p');
    if (title.trim().isNotEmpty || subtitle.trim().isNotEmpty) list.add('Title caption');
    if (watermarkText.trim().isNotEmpty) list.add('Text watermark');
    if (logoUri.isNotEmpty) list.add('Logo overlay');
    if (introEnabled) list.add('Intro card');
    if (outroEnabled) list.add('Outro card');
    return list;
  }

  String get resolutionLabel {
    final longSide = switch (quality) {
      'small' => 640,
      'hd' => 1280,
      'fullhd' => 1920,
      _ => 960,
    };
    return switch (aspect) {
      '9:16' => '${((longSide * 9) ~/ 16) & -2}×$longSide',
      '1:1' => '${((longSide * 3) ~/ 4) & -2}×${((longSide * 3) ~/ 4) & -2}',
      _ => '$longSide×${((longSide * 9) ~/ 16) & -2}',
    };
  }

  Map<String, dynamic> toNativeMap({
    required List<String> audios,
    required List<String> images,
    required String outputName,
    required bool isPro,
  }) {
    return {
      'audios': audios,
      'images': images,
      'outputName': outputName,
      'aspect': aspect,
      'quality': (!isPro && quality == 'fullhd') ? 'hd' : quality,
      'fps': fps,
      'fillMode': fillMode,
      'dim': dim,
      'showMusicIcon': showMusicIcon,
      'title': isPro ? title : '',
      'subtitle': isPro ? subtitle : '',
      'captionPosition': captionPosition,
      'watermarkText': isPro ? watermarkText : '',
      'watermarkPosition': watermarkPosition,
      'watermarkOpacity': watermarkOpacity,
      'logoUri': isPro ? logoUri : '',
      'logoPosition': logoPosition,
      'logoSize': logoSize,
      'showBadge': !isPro,
      'introEnabled': isPro && introEnabled,
      'introSeconds': introSeconds,
      'introTitle': introTitle,
      'introSubtitle': introSubtitle,
      'outroEnabled': isPro && outroEnabled,
      'outroSeconds': outroSeconds,
      'outroTitle': outroTitle,
      'outroSubtitle': outroSubtitle,
      'slideSeconds': slideSeconds,
    };
  }

  Map<String, dynamic> toJson() => {
        'aspect': aspect,
        'quality': quality,
        'fps': fps,
        'fillMode': fillMode,
        'dim': dim,
        'showMusicIcon': showMusicIcon,
        'title': title,
        'subtitle': subtitle,
        'captionPosition': captionPosition,
        'watermarkText': watermarkText,
        'watermarkPosition': watermarkPosition,
        'watermarkOpacity': watermarkOpacity,
        'logoUri': logoUri,
        'logoPath': logoPath,
        'logoPosition': logoPosition,
        'logoSize': logoSize,
        'introEnabled': introEnabled,
        'introSeconds': introSeconds,
        'introTitle': introTitle,
        'introSubtitle': introSubtitle,
        'outroEnabled': outroEnabled,
        'outroSeconds': outroSeconds,
        'outroTitle': outroTitle,
        'outroSubtitle': outroSubtitle,
        'slideSeconds': slideSeconds,
      };

  static RenderSettings fromJson(Map<String, dynamic> j) => RenderSettings(
        aspect: (j['aspect'] as String?) ?? '16:9',
        quality: (j['quality'] as String?) ?? 'balanced',
        fps: (j['fps'] as num?)?.toInt() ?? 1,
        fillMode: (j['fillMode'] as String?) ?? 'blur',
        dim: (j['dim'] as num?)?.toInt() ?? 0,
        showMusicIcon: (j['showMusicIcon'] as bool?) ?? true,
        title: (j['title'] as String?) ?? '',
        subtitle: (j['subtitle'] as String?) ?? '',
        captionPosition: (j['captionPosition'] as String?) ?? 'bottom',
        watermarkText: (j['watermarkText'] as String?) ?? '',
        watermarkPosition: (j['watermarkPosition'] as String?) ?? 'tr',
        watermarkOpacity: (j['watermarkOpacity'] as num?)?.toInt() ?? 70,
        logoUri: (j['logoUri'] as String?) ?? '',
        logoPath: (j['logoPath'] as String?) ?? '',
        logoPosition: (j['logoPosition'] as String?) ?? 'tl',
        logoSize: (j['logoSize'] as String?) ?? 'medium',
        introEnabled: (j['introEnabled'] as bool?) ?? false,
        introSeconds: (j['introSeconds'] as num?)?.toInt() ?? 5,
        introTitle: (j['introTitle'] as String?) ?? '',
        introSubtitle: (j['introSubtitle'] as String?) ?? '',
        outroEnabled: (j['outroEnabled'] as bool?) ?? false,
        outroSeconds: (j['outroSeconds'] as num?)?.toInt() ?? 5,
        outroTitle: (j['outroTitle'] as String?) ?? 'Thanks for watching',
        outroSubtitle: (j['outroSubtitle'] as String?) ?? 'Like • Share • Subscribe',
        slideSeconds: (j['slideSeconds'] as num?)?.toInt() ?? 30,
      );

  static Future<RenderSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        return fromJson(jsonDecode(raw) as Map<String, dynamic>);
      }
    } catch (_) {}
    return RenderSettings();
  }

  Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(toJson()));
    } catch (_) {}
  }
}
