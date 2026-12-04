import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../models/render_settings.dart';
import '../services/engine_service.dart';
import '../services/license_service.dart';

class ConvertScreen extends StatefulWidget {
  final VoidCallback onVideoCreated;
  final VoidCallback onOpenLicense;

  const ConvertScreen({
    super.key,
    required this.onVideoCreated,
    required this.onOpenLicense,
  });

  @override
  State<ConvertScreen> createState() => _ConvertScreenState();
}

class _ConvertScreenState extends State<ConvertScreen> {
  RenderSettings _settings = RenderSettings();
  final List<PickedFile> _audios = [];
  final List<PickedFile> _images = [];
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _subtitleCtrl = TextEditingController();
  final TextEditingController _wmCtrl = TextEditingController();
  final TextEditingController _introTitleCtrl = TextEditingController();
  final TextEditingController _introSubCtrl = TextEditingController();
  final TextEditingController _outroTitleCtrl = TextEditingController();
  final TextEditingController _outroSubCtrl = TextEditingController();

  StreamSubscription<ConvertEvent>? _sub;
  bool _converting = false;
  int _percent = 0;
  String _stage = '';
  int _elapsedMs = 0;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _sub = EngineService.events().listen(_onEngineEvent);
  }

  Future<void> _loadSettings() async {
    final s = await RenderSettings.load();
    if (!mounted) return;
    setState(() {
      _settings = s;
      _titleCtrl.text = s.title;
      _subtitleCtrl.text = s.subtitle;
      _wmCtrl.text = s.watermarkText;
      _introTitleCtrl.text = s.introTitle;
      _introSubCtrl.text = s.introSubtitle;
      _outroTitleCtrl.text = s.outroTitle;
      _outroSubCtrl.text = s.outroSubtitle;
    });
  }

  void _saveSettings() {
    _settings.save();
  }

  void _onEngineEvent(ConvertEvent ev) {
    if (!mounted) return;
    if (ev.type == 'progress') {
      setState(() {
        _converting = true;
        _percent = ev.percent;
        _stage = ev.stage;
        _elapsedMs = ev.elapsedMs;
      });
    } else if (ev.type == 'done') {
      setState(() {
        _converting = false;
        _percent = 100;
        _stage = 'Done';
      });
      widget.onVideoCreated();
      _showDoneDialog(ev);
    } else if (ev.type == 'error') {
      setState(() => _converting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ev.message.isEmpty ? 'Conversion failed' : ev.message)),
      );
    }
  }

  void _showDoneDialog(ConvertEvent ev) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Video Ready!'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${EngineService.formatDuration(ev.durationMs)}  •  ${EngineService.formatSize(ev.size)}',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 6),
            Text(
              'Rendered in ${(ev.elapsedMs / 1000).toStringAsFixed(1)}s',
              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              EngineService.shareVideo(ev.uri, ev.path);
            },
            child: const Text('Share'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              EngineService.openVideo(ev.uri, ev.path);
            },
            child: const Text('Play'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickAudio() async {
    final license = context.read<LicenseService>();
    final picked = await EngineService.pickAudio(multiple: license.isPro);
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _audios.addAll(picked);
      if (_nameCtrl.text.trim().isEmpty) {
        final base = picked.first.name.replaceAll(RegExp(r'\.[^.]+$'), '');
        _nameCtrl.text = base;
      }
    });
  }

  Future<void> _pickImages() async {
    final license = context.read<LicenseService>();
    final picked = await EngineService.pickImage(multiple: license.isPro);
    if (picked.isEmpty || !mounted) return;
    for (int i = 0; i < picked.length; i++) {
      picked[i].cachePath = await EngineService.copyToCache(picked[i].uri, tag: 'bg$i');
    }
    if (!mounted) return;
    setState(() {
      if (!license.isPro) _images.clear();
      _images.addAll(picked);
    });
  }

  Future<void> _pickLogo() async {
    final picked = await EngineService.pickLogo();
    if (picked == null || !mounted) return;
    final cached = await EngineService.copyToCache(picked.uri, tag: 'logo');
    if (!mounted) return;
    setState(() {
      _settings.logoUri = picked.uri;
      _settings.logoPath = cached ?? '';
    });
    _saveSettings();
  }

  Future<void> _startConvert() async {
    if (_audios.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an audio file first.')),
      );
      return;
    }
    final license = context.read<LicenseService>();
    final blocked = license.checkRenderAllowed(
      audios: _audios,
      images: _images,
      settings: _settings,
    );
    if (blocked != null) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppTheme.surface,
          title: const Text('PRO Feature'),
          content: Text(blocked),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                widget.onOpenLicense();
              },
              child: const Text('Activate PRO'),
            ),
          ],
        ),
      );
      return;
    }

    final outName = _nameCtrl.text.trim().isEmpty
        ? 'video_${DateTime.now().millisecondsSinceEpoch}'
        : _nameCtrl.text.trim();

    final spec = _settings.toNativeMap(
      audios: _audios.map((e) => e.uri).toList(),
      images: _images.map((e) => e.uri).toList(),
      outputName: outName,
      isPro: license.isPro,
    );

    setState(() {
      _converting = true;
      _percent = 1;
      _stage = 'Starting…';
      _elapsedMs = 0;
    });

    try {
      await EngineService.convert(spec);
    } catch (e) {
      if (!mounted) return;
      setState(() => _converting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _nameCtrl.dispose();
    _titleCtrl.dispose();
    _subtitleCtrl.dispose();
    _wmCtrl.dispose();
    _introTitleCtrl.dispose();
    _introSubCtrl.dispose();
    _outroTitleCtrl.dispose();
    _outroSubCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final license = context.watch<LicenseService>();
    final totalDur = _audios.fold<int>(0, (s, a) => s + a.durationMs);
    final totalSize = _audios.fold<int>(0, (s, a) => s + a.size);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Audio Video Maker'),
                if (license.isPro) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      gradient: AppTheme.brandGradient,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text('PRO', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                ],
              ],
            ),
            const Text(
              'Any audio → video • 100% offline',
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, fontWeight: FontWeight.w400),
            ),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _buildPreviewCard(license.isPro),
          const SizedBox(height: 14),
          if (_converting) _buildProgressCard(),
          if (_converting) const SizedBox(height: 14),
          _buildAudioCard(totalDur, totalSize, license.isPro),
          const SizedBox(height: 12),
          _buildImageCard(license.isPro),
          const SizedBox(height: 12),
          _buildOutputNameCard(),
          const SizedBox(height: 12),
          _buildSettingsCard(license.isPro),
          const SizedBox(height: 12),
          _buildProToolsCard(license.isPro),
          const SizedBox(height: 20),
          _buildConvertButton(license.isPro),
        ],
      ),
    );
  }

  Widget _buildPreviewCard(bool isPro) {
    final ratio = switch (_settings.aspect) {
      '9:16' => 9 / 16,
      '1:1' => 1.0,
      _ => 16 / 9,
    };
    final bgPath = _images.isNotEmpty ? _images.first.cachePath : null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: AspectRatio(
                  aspectRatio: ratio,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (bgPath != null && File(bgPath).existsSync())
                          Image.file(
                            File(bgPath),
                            fit: _settings.fillMode == 'fit' ? BoxFit.contain : BoxFit.cover,
                          )
                        else
                          Image.asset('assets/images/default_bg.jpg', fit: BoxFit.cover),
                        if (_settings.dim > 0)
                          Container(color: Colors.black.withValues(alpha: _settings.dim / 100.0)),
                        if (_settings.showMusicIcon && _images.isEmpty)
                          const Center(
                            child: Text('♫', style: TextStyle(fontSize: 48, color: Colors.white70)),
                          ),
                        if (_settings.title.trim().isNotEmpty || _settings.subtitle.trim().isNotEmpty)
                          Align(
                            alignment: switch (_settings.captionPosition) {
                              'top' => Alignment.topCenter,
                              'center' => Alignment.center,
                              _ => Alignment.bottomCenter,
                            },
                            child: Container(
                              margin: const EdgeInsets.all(10),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_settings.title.trim().isNotEmpty)
                                    Text(
                                      _settings.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                    ),
                                  if (_settings.subtitle.trim().isNotEmpty)
                                    Text(
                                      _settings.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11, color: Colors.white70),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        if (_settings.watermarkText.trim().isNotEmpty)
                          Align(
                            alignment: _alignFor(_settings.watermarkPosition),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                _settings.watermarkText,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white.withValues(alpha: _settings.watermarkOpacity / 100.0),
                                ),
                              ),
                            ),
                          ),
                        if (_settings.logoPath.isNotEmpty && File(_settings.logoPath).existsSync())
                          Align(
                            alignment: _alignFor(_settings.logoPosition),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Image.file(
                                File(_settings.logoPath),
                                width: _settings.logoSize == 'small'
                                    ? 22
                                    : (_settings.logoSize == 'large' ? 40 : 30),
                                height: _settings.logoSize == 'small'
                                    ? 22
                                    : (_settings.logoSize == 'large' ? 40 : 30),
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        if (!isPro)
                          Align(
                            alignment: Alignment.bottomRight,
                            child: Container(
                              margin: const EdgeInsets.all(6),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                gradient: AppTheme.brandGradient,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Text(
                                'Made with Audio Video Maker',
                                style: TextStyle(fontSize: 8, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Output ${_settings.resolutionLabel} • ${_settings.fps} fps${isPro ? ' • no badge' : ''}',
              style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Alignment _alignFor(String pos) => switch (pos) {
        'tl' => Alignment.topLeft,
        'bl' => Alignment.bottomLeft,
        'br' => Alignment.bottomRight,
        'center' => Alignment.center,
        _ => Alignment.topRight,
      };

  Widget _buildProgressCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _stage.isEmpty ? 'Working…' : _stage,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Text('$_percent%', style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.accentPink)),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: _percent / 100.0,
                minHeight: 8,
                backgroundColor: AppTheme.surfaceAlt,
                color: AppTheme.accentPink,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  'Elapsed ${EngineService.formatDuration(_elapsedMs)}  •  keep the app open',
                  style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => EngineService.cancel(),
                  child: const Text('Cancel', style: TextStyle(color: AppTheme.accentPink)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAudioCard(int totalDur, int totalSize, bool isPro) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.audiotrack_rounded, color: AppTheme.accentPink),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Audio', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                FilledButton.tonalIcon(
                  onPressed: _converting ? null : _pickAudio,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(_audios.isEmpty ? 'Select Audio' : 'Add'),
                ),
              ],
            ),
            if (_audios.isEmpty) ...[
              const SizedBox(height: 8),
              Text(
                isPro
                    ? 'Select one or multiple audio files (MP3, AAC, M4A, WAV, OGG).'
                    : 'Free: unlimited videos • up to 10 min audio each • PRO for 10+ hours',
                style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
            ] else ...[
              const SizedBox(height: 10),
              ..._audios.asMap().entries.map((entry) {
                final i = entry.key;
                final a = entry.value;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            Text(
                              '${EngineService.formatDuration(a.durationMs)}  •  ${EngineService.formatSize(a.size)}',
                              style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: _converting ? null : () => setState(() => _audios.removeAt(i)),
                      ),
                    ],
                  ),
                );
              }),
              if (_audios.length > 1)
                Text(
                  '${_audios.length} audio files  •  ${EngineService.formatDuration(totalDur)}  •  ${EngineService.formatSize(totalSize)}',
                  style: const TextStyle(fontSize: 12, color: AppTheme.accentOrange, fontWeight: FontWeight.w600),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildImageCard(bool isPro) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.image_rounded, color: AppTheme.accentOrange),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Background', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                if (_images.isNotEmpty)
                  TextButton(
                    onPressed: _converting ? null : () => setState(() => _images.clear()),
                    child: const Text('Clear'),
                  ),
                FilledButton.tonalIcon(
                  onPressed: _converting ? null : _pickImages,
                  icon: const Icon(Icons.photo_library_rounded, size: 18),
                  label: Text(_images.isEmpty ? 'Choose Image' : (isPro ? 'Add' : 'Change')),
                ),
              ],
            ),
            if (_images.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 60,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _images.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final path = _images[i].cachePath;
                    return Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: path != null && File(path).existsSync()
                              ? Image.file(File(path), width: 60, height: 60, fit: BoxFit.cover)
                              : Container(width: 60, height: 60, color: AppTheme.surfaceAlt),
                        ),
                        Positioned(
                          right: 2,
                          top: 2,
                          child: GestureDetector(
                            onTap: () => setState(() => _images.removeAt(i)),
                            child: Container(
                              decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                              padding: const EdgeInsets.all(2),
                              child: const Icon(Icons.close, size: 14),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              if (_images.length > 1) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Text('Slideshow timing', style: TextStyle(fontSize: 13)),
                    const Spacer(),
                    Text('${_settings.slideSeconds}s per image', style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                  ],
                ),
                Slider(
                  value: _settings.slideSeconds.toDouble().clamp(3, 120),
                  min: 3,
                  max: 120,
                  divisions: 39,
                  onChanged: (v) {
                    setState(() => _settings.slideSeconds = v.round());
                    _saveSettings();
                  },
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOutputNameCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: TextField(
          controller: _nameCtrl,
          decoration: const InputDecoration(
            labelText: 'Output File Name',
            hintText: 'my_video',
            suffixText: '.mp4',
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsCard(bool isPro) {
    return Card(
      child: ExpansionTile(
        initiallyExpanded: true,
        shape: const Border(),
        title: const Text('Settings', style: TextStyle(fontWeight: FontWeight.w700)),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        children: [
          _chipRow('Aspect Ratio', ['16:9', '9:16', '1:1'], _settings.aspect, (v) {
            setState(() => _settings.aspect = v);
            _saveSettings();
          }),
          const SizedBox(height: 10),
          _chipRow('Quality', ['small', 'balanced', 'hd', 'fullhd'], _settings.quality, (v) {
            setState(() => _settings.quality = v);
            _saveSettings();
          }),
          const SizedBox(height: 10),
          _chipRow('Fill Mode', ['blur', 'fill', 'fit'], _settings.fillMode, (v) {
            setState(() => _settings.fillMode = v);
            _saveSettings();
          }),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text('FPS', style: TextStyle(fontSize: 13)),
              const Spacer(),
              Text('${_settings.fps} fps • 1 = smallest', style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
            ],
          ),
          Slider(
            value: _settings.fps.toDouble(),
            min: 1,
            max: 5,
            divisions: 4,
            onChanged: (v) {
              setState(() => _settings.fps = v.round());
              _saveSettings();
            },
          ),
          Row(
            children: [
              const Text('Background Dim', style: TextStyle(fontSize: 13)),
              const Spacer(),
              Text('${_settings.dim}%', style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
            ],
          ),
          Slider(
            value: _settings.dim.toDouble(),
            min: 0,
            max: 80,
            divisions: 16,
            onChanged: (v) {
              setState(() => _settings.dim = v.round());
              _saveSettings();
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Show music icon (when no image)', style: TextStyle(fontSize: 13)),
            value: _settings.showMusicIcon,
            onChanged: (v) {
              setState(() => _settings.showMusicIcon = v);
              _saveSettings();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildProToolsCard(bool isPro) {
    final active = _settings.proToolsInUse;
    return Card(
      child: ExpansionTile(
        shape: const Border(),
        title: Row(
          children: [
            const Text('PRO Tools', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(width: 8),
            if (active.isNotEmpty)
              Text('(${active.length} on)', style: const TextStyle(fontSize: 12, color: AppTheme.accentOrange)),
          ],
        ),
        subtitle: Text(
          isPro
              ? 'Branding is saved and applied to every video.'
              : 'Preview is live. Activate PRO to render with these.',
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        children: [
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(labelText: 'Title caption'),
            onChanged: (v) {
              setState(() => _settings.title = v);
              _saveSettings();
            },
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _subtitleCtrl,
            decoration: const InputDecoration(labelText: 'Subtitle'),
            onChanged: (v) {
              setState(() => _settings.subtitle = v);
              _saveSettings();
            },
          ),
          const SizedBox(height: 8),
          _chipRow('Caption Position', ['top', 'center', 'bottom'], _settings.captionPosition, (v) {
            setState(() => _settings.captionPosition = v);
            _saveSettings();
          }),
          const Divider(height: 24, color: AppTheme.border),
          TextField(
            controller: _wmCtrl,
            decoration: const InputDecoration(labelText: 'Watermark text (e.g. @yourchannel)'),
            onChanged: (v) {
              setState(() => _settings.watermarkText = v);
              _saveSettings();
            },
          ),
          const SizedBox(height: 8),
          _chipRow('Watermark Position', ['tl', 'tr', 'bl', 'br', 'center'], _settings.watermarkPosition, (v) {
            setState(() => _settings.watermarkPosition = v);
            _saveSettings();
          }),
          Row(
            children: [
              const Text('Watermark Opacity', style: TextStyle(fontSize: 13)),
              const Spacer(),
              Text('${_settings.watermarkOpacity}%', style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
            ],
          ),
          Slider(
            value: _settings.watermarkOpacity.toDouble(),
            min: 10,
            max: 100,
            divisions: 9,
            onChanged: (v) {
              setState(() => _settings.watermarkOpacity = v.round());
              _saveSettings();
            },
          ),
          const Divider(height: 24, color: AppTheme.border),
          Row(
            children: [
              const Text('Logo overlay', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              const Spacer(),
              if (_settings.logoUri.isNotEmpty)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _settings.logoUri = '';
                      _settings.logoPath = '';
                    });
                    _saveSettings();
                  },
                  child: const Text('Remove'),
                ),
              FilledButton.tonal(
                onPressed: _pickLogo,
                child: Text(_settings.logoUri.isEmpty ? 'Choose PNG logo' : 'Change logo'),
              ),
            ],
          ),
          if (_settings.logoUri.isNotEmpty) ...[
            const SizedBox(height: 8),
            _chipRow('Logo Position', ['tl', 'tr', 'bl', 'br'], _settings.logoPosition, (v) {
              setState(() => _settings.logoPosition = v);
              _saveSettings();
            }),
            const SizedBox(height: 8),
            _chipRow('Logo Size', ['small', 'medium', 'large'], _settings.logoSize, (v) {
              setState(() => _settings.logoSize = v);
              _saveSettings();
            }),
          ],
          const Divider(height: 24, color: AppTheme.border),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Intro card', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Show intro before the audio', style: TextStyle(fontSize: 12)),
            value: _settings.introEnabled,
            onChanged: (v) {
              setState(() => _settings.introEnabled = v);
              _saveSettings();
            },
          ),
          if (_settings.introEnabled) ...[
            TextField(
              controller: _introTitleCtrl,
              decoration: const InputDecoration(labelText: 'Intro Title'),
              onChanged: (v) {
                _settings.introTitle = v;
                _saveSettings();
              },
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _introSubCtrl,
              decoration: const InputDecoration(labelText: 'Intro Subtitle'),
              onChanged: (v) {
                _settings.introSubtitle = v;
                _saveSettings();
              },
            ),
            Slider(
              value: _settings.introSeconds.toDouble(),
              min: 1,
              max: 15,
              divisions: 14,
              label: '${_settings.introSeconds}s',
              onChanged: (v) {
                setState(() => _settings.introSeconds = v.round());
                _saveSettings();
              },
            ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Outro card', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Show outro after the audio', style: TextStyle(fontSize: 12)),
            value: _settings.outroEnabled,
            onChanged: (v) {
              setState(() => _settings.outroEnabled = v);
              _saveSettings();
            },
          ),
          if (_settings.outroEnabled) ...[
            TextField(
              controller: _outroTitleCtrl,
              decoration: const InputDecoration(labelText: 'Outro Title'),
              onChanged: (v) {
                _settings.outroTitle = v;
                _saveSettings();
              },
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _outroSubCtrl,
              decoration: const InputDecoration(labelText: 'Outro Subtitle'),
              onChanged: (v) {
                _settings.outroSubtitle = v;
                _saveSettings();
              },
            ),
            Slider(
              value: _settings.outroSeconds.toDouble(),
              min: 1,
              max: 15,
              divisions: 14,
              label: '${_settings.outroSeconds}s',
              onChanged: (v) {
                setState(() => _settings.outroSeconds = v.round());
                _saveSettings();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _chipRow(String label, List<String> options, String current, ValueChanged<String> onPick) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: options.map((o) {
            final selected = o == current;
            return ChoiceChip(
              label: Text(o.toUpperCase(), style: const TextStyle(fontSize: 12)),
              selected: selected,
              selectedColor: AppTheme.accentPink.withValues(alpha: 0.25),
              onSelected: (_) => onPick(o),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildConvertButton(bool isPro) {
    return SizedBox(
      height: 54,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: _converting ? null : AppTheme.brandGradient,
          color: _converting ? AppTheme.surfaceAlt : null,
          borderRadius: BorderRadius.circular(14),
        ),
        child: ElevatedButton.icon(
          onPressed: _converting ? null : _startConvert,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          icon: Icon(_converting ? Icons.hourglass_top_rounded : Icons.movie_creation_rounded),
          label: Text(
            _converting ? 'Working… $_percent%' : 'Convert Now',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}
