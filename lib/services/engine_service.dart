import 'package:flutter/services.dart';

class PickedFile {
  final String uri;
  final String name;
  final int size;
  final int durationMs;
  String? cachePath;

  PickedFile({
    required this.uri,
    required this.name,
    required this.size,
    required this.durationMs,
    this.cachePath,
  });

  factory PickedFile.fromMap(Map<dynamic, dynamic> m) => PickedFile(
        uri: (m['uri'] as String?) ?? '',
        name: (m['name'] as String?) ?? 'file',
        size: (m['size'] as num?)?.toInt() ?? 0,
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
        cachePath: m['cachePath'] as String?,
      );
}

class VideoItem {
  final String uri;
  final String name;
  final int size;
  final int durationMs;
  final int dateAdded;
  final String path;

  const VideoItem({
    required this.uri,
    required this.name,
    required this.size,
    required this.durationMs,
    required this.dateAdded,
    required this.path,
  });

  factory VideoItem.fromMap(Map<dynamic, dynamic> m) => VideoItem(
        uri: (m['uri'] as String?) ?? '',
        name: (m['name'] as String?) ?? 'video.mp4',
        size: (m['size'] as num?)?.toInt() ?? 0,
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
        dateAdded: (m['dateAdded'] as num?)?.toInt() ?? 0,
        path: (m['path'] as String?) ?? '',
      );
}

class ConvertEvent {
  final String type; // progress | done | error
  final int percent;
  final String stage;
  final int elapsedMs;
  final String path;
  final String? uri;
  final int durationMs;
  final int size;
  final String message;

  const ConvertEvent({
    required this.type,
    this.percent = 0,
    this.stage = '',
    this.elapsedMs = 0,
    this.path = '',
    this.uri,
    this.durationMs = 0,
    this.size = 0,
    this.message = '',
  });

  factory ConvertEvent.fromMap(Map<dynamic, dynamic> m) => ConvertEvent(
        type: (m['type'] as String?) ?? '',
        percent: (m['percent'] as num?)?.toInt() ?? 0,
        stage: (m['stage'] as String?) ?? '',
        elapsedMs: (m['elapsedMs'] as num?)?.toInt() ?? 0,
        path: (m['path'] as String?) ?? '',
        uri: m['uri'] as String?,
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
        size: (m['size'] as num?)?.toInt() ?? 0,
        message: (m['message'] as String?) ?? '',
      );
}

class EngineService {
  static const MethodChannel _ch = MethodChannel('avm/engine');
  static const EventChannel _ev = EventChannel('avm/events');

  static Stream<ConvertEvent> events() {
    return _ev.receiveBroadcastStream().map((e) {
      if (e is Map) return ConvertEvent.fromMap(e);
      return const ConvertEvent(type: '');
    });
  }

  static Future<List<PickedFile>> pickAudio({bool multiple = false}) async {
    final res = await _ch.invokeMethod('pickAudio', {'multiple': multiple});
    if (res is List) {
      return res.whereType<Map>().map(PickedFile.fromMap).toList();
    }
    return [];
  }

  static Future<List<PickedFile>> pickImage({bool multiple = false}) async {
    final res = await _ch.invokeMethod('pickImage', {'multiple': multiple});
    if (res is List) {
      return res.whereType<Map>().map(PickedFile.fromMap).toList();
    }
    return [];
  }

  static Future<PickedFile?> pickLogo() async {
    final res = await _ch.invokeMethod('pickLogo');
    if (res is List && res.isNotEmpty && res.first is Map) {
      return PickedFile.fromMap(res.first as Map);
    }
    return null;
  }

  static Future<String?> copyToCache(String uri, {String tag = 'preview'}) async {
    return await _ch.invokeMethod<String>('copyToCache', {'uri': uri, 'tag': tag});
  }

  static Future<void> convert(Map<String, dynamic> spec) async {
    await _ch.invokeMethod('convert', spec);
  }

  static Future<void> cancel() async {
    await _ch.invokeMethod('cancel');
  }

  static Future<List<VideoItem>> listVideos() async {
    final res = await _ch.invokeMethod('listVideos');
    if (res is List) {
      return res.whereType<Map>().map(VideoItem.fromMap).toList();
    }
    return [];
  }

  static Future<String?> thumbnail(String uri, String path) async {
    return await _ch.invokeMethod<String>('thumbnail', {'uri': uri, 'path': path});
  }

  static Future<void> openVideo(String? uri, String? path) async {
    await _ch.invokeMethod('openVideo', {'uri': uri, 'path': path});
  }

  static Future<void> shareVideo(String? uri, String? path) async {
    await _ch.invokeMethod('shareVideo', {'uri': uri, 'path': path});
  }

  static Future<bool> renameVideo(String? uri, String? path, String name) async {
    final res = await _ch.invokeMethod<bool>('renameVideo', {'uri': uri, 'path': path, 'name': name});
    return res ?? false;
  }

  static Future<int> deleteVideos(List<VideoItem> items) async {
    final payload = items.map((v) => {'uri': v.uri, 'path': v.path}).toList();
    final res = await _ch.invokeMethod<int>('deleteVideos', {'items': payload});
    return res ?? 0;
  }

  static Future<void> openFolder() async {
    await _ch.invokeMethod('openFolder');
  }

  static Future<String> deviceId() async {
    try {
      final res = await _ch.invokeMethod<String>('deviceId');
      return res ?? 'web-preview-device';
    } catch (_) {
      return 'web-preview-device';
    }
  }

  static Future<void> sendEmail({
    required String to,
    required String subject,
    required String body,
  }) async {
    await _ch.invokeMethod('sendEmail', {'to': to, 'subject': subject, 'body': body});
  }

  static Future<void> shareText(String text) async {
    await _ch.invokeMethod('shareText', {'text': text});
  }

  static String formatDuration(int ms) {
    if (ms <= 0) return '0:00';
    final totalSec = ms ~/ 1000;
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    if (h > 0) {
      return '${h}h ${m.toString().padLeft(2, '0')}m ${s.toString().padLeft(2, '0')}s';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String formatSize(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
