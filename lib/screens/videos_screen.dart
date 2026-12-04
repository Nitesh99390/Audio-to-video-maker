import 'dart:io';
import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../services/engine_service.dart';

class VideosScreen extends StatefulWidget {
  const VideosScreen({super.key});

  @override
  State<VideosScreen> createState() => VideosScreenState();
}

class VideosScreenState extends State<VideosScreen> {
  List<VideoItem> _videos = [];
  final Map<String, String?> _thumbs = {};
  final Set<String> _selected = {};
  bool _loading = true;
  bool _selecting = false;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    setState(() => _loading = true);
    final list = await EngineService.listVideos();
    if (!mounted) return;
    setState(() {
      _videos = list;
      _loading = false;
      _selected.clear();
      _selecting = false;
    });
    for (final v in list) {
      final key = v.uri.isNotEmpty ? v.uri : v.path;
      if (_thumbs.containsKey(key)) continue;
      EngineService.thumbnail(v.uri, v.path).then((p) {
        if (!mounted) return;
        setState(() => _thumbs[key] = p);
      });
    }
  }

  Future<void> _rename(VideoItem v) async {
    final ctrl = TextEditingController(text: v.name.replaceAll(RegExp(r'\.mp4$', caseSensitive: false), ''));
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('Rename video', style: TextStyle(fontWeight: FontWeight.w800)),
        content: TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(suffixText: '.mp4')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Rename')),
        ],
      ),
    );
    if (newName == null || newName.isEmpty) return;
    final ok = await EngineService.renameVideo(v.uri, v.path, newName);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? 'Renamed' : 'Could not rename this video')),
    );
    if (ok) reload();
  }

  Future<void> _deleteItems(List<VideoItem> items) async {
    if (items.isEmpty) return;
    final single = items.length == 1;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(single ? 'Delete this video?' : 'Delete ${items.length} videos?', style: const TextStyle(fontWeight: FontWeight.w800)),
        content: Text(
          single
              ? '${items.first.name}\n\nThis removes the file from your phone. It cannot be undone.'
              : 'These files will be removed from your phone permanently.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.accentPink),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final deleted = await EngineService.deleteVideos(items);
    if (!mounted) return;
    final msg = deleted == 0
        ? 'Could not delete. Please allow the permission when Android asks.'
        : (deleted == 1 ? 'Video deleted' : '$deleted videos deleted');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(18, MediaQuery.of(context).padding.top + 14, 14, 20),
            decoration: const BoxDecoration(
              gradient: AppTheme.brandGradient,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _selecting ? '${_selected.length} selected' : 'My Videos',
                        style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                      ),
                      Text(
                        '${_videos.length} video${_videos.length == 1 ? '' : 's'} • Movies/AudioVideoMaker',
                        style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                if (_selecting) ...[
                  TextButton(
                    onPressed: () {
                      setState(() {
                        if (_selected.length == _videos.length) {
                          _selected.clear();
                        } else {
                          _selected.addAll(_videos.map((v) => v.uri.isNotEmpty ? v.uri : v.path));
                        }
                      });
                    },
                    child: Text(_selected.length == _videos.length ? 'Clear' : 'All', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_rounded, color: Colors.white),
                    onPressed: _selected.isEmpty
                        ? null
                        : () {
                            final items = _videos.where((v) => _selected.contains(v.uri.isNotEmpty ? v.uri : v.path)).toList();
                            _deleteItems(items);
                          },
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    onPressed: () => setState(() {
                      _selecting = false;
                      _selected.clear();
                    }),
                  ),
                ] else ...[
                  if (_videos.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() => _selecting = true),
                      child: const Text('Select', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    ),
                  IconButton(
                    tooltip: 'Open folder',
                    icon: const Icon(Icons.folder_open_rounded, color: Colors.white),
                    onPressed: () => EngineService.openFolder(),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: reload,
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _videos.isEmpty
                      ? ListView(
                          children: const [
                            SizedBox(height: 120),
                            Icon(Icons.video_library_outlined, size: 58, color: AppTheme.textSecondary),
                            SizedBox(height: 12),
                            Center(
                              child: Text(
                                'Your rendered videos live here',
                                style: TextStyle(color: AppTheme.textSecondary, fontSize: 15, fontWeight: FontWeight.w500),
                              ),
                            ),
                          ],
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 110),
                          itemCount: _videos.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) {
                            final v = _videos[i];
                            final key = v.uri.isNotEmpty ? v.uri : v.path;
                            final thumb = _thumbs[key];
                            final isSel = _selected.contains(key);
                            return Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: AppTheme.softShadow,
                              ),
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox(
                                    width: 72,
                                    height: 48,
                                    child: thumb != null && File(thumb).existsSync()
                                        ? Image.file(File(thumb), fit: BoxFit.cover)
                                        : Container(
                                            color: AppTheme.surfaceAlt,
                                            child: const Icon(Icons.movie_rounded, color: AppTheme.textSecondary),
                                          ),
                                  ),
                                ),
                                title: Text(v.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                                subtitle: Text(
                                  '${EngineService.formatDuration(v.durationMs)}  •  ${EngineService.formatSize(v.size)}',
                                  style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                                ),
                                trailing: _selecting
                                    ? Checkbox(
                                        value: isSel,
                                        onChanged: (_) => setState(() {
                                          if (isSel) {
                                            _selected.remove(key);
                                          } else {
                                            _selected.add(key);
                                          }
                                        }),
                                      )
                                    : PopupMenuButton<String>(
                                        onSelected: (act) {
                                          switch (act) {
                                            case 'play':
                                              EngineService.openVideo(v.uri, v.path);
                                            case 'share':
                                              EngineService.shareVideo(v.uri, v.path);
                                            case 'rename':
                                              _rename(v);
                                            case 'delete':
                                              _deleteItems([v]);
                                          }
                                        },
                                        itemBuilder: (_) => const [
                                          PopupMenuItem(value: 'play', child: Text('Play')),
                                          PopupMenuItem(value: 'share', child: Text('Share')),
                                          PopupMenuItem(value: 'rename', child: Text('Rename')),
                                          PopupMenuItem(value: 'delete', child: Text('Delete')),
                                        ],
                                      ),
                                onTap: () {
                                  if (_selecting) {
                                    setState(() {
                                      if (isSel) {
                                        _selected.remove(key);
                                      } else {
                                        _selected.add(key);
                                      }
                                    });
                                  } else {
                                    EngineService.openVideo(v.uri, v.path);
                                  }
                                },
                                onLongPress: () {
                                  setState(() {
                                    _selecting = true;
                                    _selected.add(key);
                                  });
                                },
                              ),
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}
