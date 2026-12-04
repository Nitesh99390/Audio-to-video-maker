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
    setState(() => _settings = s);
  }

  void _save() => _settings.save();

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
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('Video Ready!', style: TextStyle(fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${EngineService.formatDuration(ev.durationMs)}  •  ${EngineService.formatSize(ev.size)}',
              style: const TextStyle(color: AppTheme.textSecondary, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 6),
            Text(
              'Rendered in ${(ev.elapsedMs / 1000).toStringAsFixed(1)}s',
              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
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
        _nameCtrl.text = picked.first.name.replaceAll(RegExp(r'\.[^.]+$'), '');
      }
    });
  }

  Future<void> _pickImages() async {
    final license = context.read<LicenseService>();
    final picked = await EngineService.pickImage(multiple: license.isPro);
    if (picked.isEmpty || !mounted) return;
    for (int i = 0; i < picked.length; i++) {
      if (picked[i].cachePath == null || picked[i].cachePath!.isEmpty) {
        picked[i].cachePath = await EngineService.copyToCache(picked[i].uri, tag: 'bg$i');
      }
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
    final cached = (picked.cachePath != null && picked.cachePath!.isNotEmpty)
        ? picked.cachePath
        : await EngineService.copyToCache(picked.uri, tag: 'logo');
    if (!mounted) return;
    setState(() {
      _settings.logoUri = (cached != null && cached.isNotEmpty) ? 'file://$cached' : picked.uri;
      _settings.logoPath = cached ?? '';
    });
    _save();
  }

  Future<void> _handleMainCta() async {
    if (_converting) return;
    if (_audios.isEmpty) {
      await _pickAudio();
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
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: const Text('PRO Feature', style: TextStyle(fontWeight: FontWeight.w800)),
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
      images: _images.map((e) => (e.cachePath != null && e.cachePath!.isNotEmpty) ? 'file://${e.cachePath}' : e.uri).toList(),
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final license = context.watch<LicenseService>();
    final isPro = license.isPro;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Column(
        children: [
          _buildHeader(isPro),
          Expanded(
            child: Stack(
              children: [
                ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 180),
                  children: [
                    _buildStatRow(),
                    const SizedBox(height: 16),
                    if (_converting) ...[
                      _buildProgressCard(),
                      const SizedBox(height: 16),
                    ],
                    _buildPreviewCard(isPro),
                    const SizedBox(height: 16),
                    _buildAudioCard(isPro),
                    const SizedBox(height: 16),
                    _buildSettingsCard(),
                    const SizedBox(height: 16),
                    _buildProToolsCard(isPro),
                  ],
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 92,
                  child: _buildGradientCta(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(bool isPro) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(18, MediaQuery.of(context).padding.top + 14, 18, 20),
      decoration: const BoxDecoration(
        gradient: AppTheme.brandGradient,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.32)),
            ),
            child: const Icon(Icons.graphic_eq_rounded, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Audio Video Maker',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Any audio → video • 100% offline',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: widget.onOpenLicense,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.white.withValues(alpha: 0.38)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isPro ? Icons.verified_rounded : Icons.workspace_premium_outlined,
                    color: Colors.white,
                    size: 15,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    isPro ? 'PRO' : 'FREE',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                      letterSpacing: 0.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatRow() {
    return Row(
      children: [
        Expanded(
          child: _statTile(
            icon: Icons.bolt_rounded,
            iconBg: const Color(0xFFFFF2E5),
            iconColor: AppTheme.accentOrange,
            title: 'Super fast',
            subtitle: '10h ≈ 2 min',
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _statTile(
            icon: Icons.hd_rounded,
            iconBg: const Color(0xFFEAF2FF),
            iconColor: const Color(0xFF3B82F6),
            title: _settings.resolutionLabel,
            subtitle: '${_settings.fps} fps • ${_settings.aspect}',
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _statTile(
            icon: Icons.wifi_off_rounded,
            iconBg: const Color(0xFFE6F9F5),
            iconColor: AppTheme.teal,
            title: '100% offline',
            subtitle: 'No internet',
          ),
        ),
      ],
    );
  }

  Widget _statTile({
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: iconBg, borderRadius: BorderRadius.circular(11)),
            child: Icon(icon, color: iconColor, size: 19),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: AppTheme.textPrimary),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _stage.isEmpty ? 'Working…' : _stage,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
              ),
              Text(
                '$_percent%',
                style: const TextStyle(fontWeight: FontWeight.w800, color: AppTheme.accentPink, fontSize: 15),
              ),
            ],
          ),
          const SizedBox(height: 10),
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
                'Elapsed ${EngineService.formatDuration(_elapsedMs)} • keep the app open',
                style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => EngineService.cancel(),
                child: const Text('Cancel', style: TextStyle(color: AppTheme.accentPink, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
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

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: _converting ? null : _pickImages,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 230),
                child: AspectRatio(
                  aspectRatio: ratio,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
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
                            child: Icon(Icons.music_note_rounded, size: 72, color: Colors.white),
                          ),
                        if (_settings.title.trim().isNotEmpty || _settings.subtitle.trim().isNotEmpty)
                          Align(
                            alignment: switch (_settings.captionPosition) {
                              'top' => Alignment.topCenter,
                              'center' => Alignment.center,
                              _ => Alignment.bottomCenter,
                            },
                            child: Container(
                              margin: const EdgeInsets.all(12),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_settings.title.trim().isNotEmpty)
                                    Text(
                                      _settings.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                                    ),
                                  if (_settings.subtitle.trim().isNotEmpty)
                                    Text(
                                      _settings.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white70, fontSize: 11),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        if (_settings.watermarkText.trim().isNotEmpty)
                          Align(
                            alignment: _alignFor(_settings.watermarkPosition),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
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
                              padding: const EdgeInsets.all(10),
                              child: Image.file(
                                File(_settings.logoPath),
                                width: _settings.logoSize == 'small' ? 24 : (_settings.logoSize == 'large' ? 42 : 32),
                                height: _settings.logoSize == 'small' ? 24 : (_settings.logoSize == 'large' ? 42 : 32),
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        Positioned(
                          left: 10,
                          top: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _settings.aspect,
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 10,
                          top: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.image_outlined, color: Colors.white, size: 14),
                                const SizedBox(width: 5),
                                Text(
                                  _images.isEmpty ? 'Change Image' : '${_images.length} Image${_images.length > 1 ? 's' : ''}',
                                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (!isPro)
                          Positioned(
                            right: 10,
                            bottom: 10,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                gradient: AppTheme.brandGradient,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Text(
                                'Made with Audio Video Maker',
                                style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.auto_awesome_rounded, color: AppTheme.accentOrange, size: 17),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Tap the preview to change the background',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ),
              if (_images.isNotEmpty)
                GestureDetector(
                  onTap: () => setState(() => _images.clear()),
                  child: const Text('Reset', style: TextStyle(color: AppTheme.accentPink, fontWeight: FontWeight.w700, fontSize: 12)),
                ),
            ],
          ),
        ],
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

  Widget _buildAudioCard(bool isPro) {
    final totalDur = _audios.fold<int>(0, (s, a) => s + a.durationMs);
    final totalSize = _audios.fold<int>(0, (s, a) => s + a.size);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        children: [
          InkWell(
            onTap: _converting ? null : _pickAudio,
            borderRadius: BorderRadius.circular(14),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: const BoxDecoration(
                    color: Color(0xFFFFEEF2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.library_music_rounded, color: AppTheme.accentPink, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _audios.isEmpty ? 'Select audio' : '${_audios.length} audio file${_audios.length > 1 ? 's' : ''} selected',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _audios.isEmpty
                            ? 'MP3, M4A, WAV, OGG, FLAC…'
                            : '${EngineService.formatDuration(totalDur)}  •  ${EngineService.formatSize(totalSize)}',
                        style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceAlt,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.chevron_right_rounded, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          if (_audios.isNotEmpty) ...[
            const Divider(height: 22, color: AppTheme.border),
            ..._audios.asMap().entries.map((entry) {
              final i = entry.key;
              final a = entry.value;
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    const Icon(Icons.audiotrack_rounded, size: 17, color: AppTheme.accentPink),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${a.name} (${EngineService.formatDuration(a.durationMs)})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close_rounded, size: 18, color: AppTheme.textSecondary),
                      onPressed: _converting ? null : () => setState(() => _audios.removeAt(i)),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 6),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                hintText: 'Output file name',
                suffixText: '.mp4',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSettingsCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF2FF),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(Icons.tune_rounded, color: Color(0xFF3B82F6), size: 20),
              ),
              const SizedBox(width: 10),
              const Text('Settings', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF2FF),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.crop_landscape_rounded, size: 14, color: Color(0xFF3B82F6)),
                    const SizedBox(width: 4),
                    Text(
                      _settings.resolutionLabel,
                      style: const TextStyle(color: Color(0xFF3B82F6), fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          const Text('ASPECT RATIO', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary, letterSpacing: 0.8)),
          const SizedBox(height: 10),
          Row(
            children: ['16:9', '9:16', '1:1'].map((a) {
              final sel = _settings.aspect == a;
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: a == '1:1' ? 0 : 8),
                  child: GestureDetector(
                    onTap: () {
                      setState(() => _settings.aspect = a);
                      _save();
                    },
                    child: Container(
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        gradient: sel ? AppTheme.brandGradient : null,
                        color: sel ? null : AppTheme.surfaceAlt,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        a,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: sel ? Colors.white : AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          Row(
            children: const [
              Text('QUALITY', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary, letterSpacing: 0.8)),
              Spacer(),
              Icon(Icons.workspace_premium_outlined, size: 14, color: Color(0xFFE6A100)),
              SizedBox(width: 4),
              Text('1080p is PRO', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: const [
              ('small', 'Small'),
              ('balanced', 'Balanced'),
              ('hd', 'HD'),
              ('fullhd', '1080p'),
            ].map((item) {
              final sel = _settings.quality == item.$1;
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: item.$1 == 'fullhd' ? 0 : 8),
                  child: GestureDetector(
                    onTap: () {
                      setState(() => _settings.quality = item.$1);
                      _save();
                    },
                    child: Container(
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: sel ? AppTheme.darkPill : AppTheme.surfaceAlt,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        item.$2,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: sel ? Colors.white : AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          const Text('BACKGROUND', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary, letterSpacing: 0.8)),
          const SizedBox(height: 10),
          Row(
            children: const [
              ('blur', 'Blur'),
              ('fill', 'Fill'),
              ('fit', 'Fit'),
            ].map((item) {
              final sel = _settings.fillMode == item.$1;
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: item.$1 == 'fit' ? 0 : 8),
                  child: GestureDetector(
                    onTap: () {
                      setState(() => _settings.fillMode = item.$1);
                      _save();
                    },
                    child: Container(
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: sel ? AppTheme.darkPill : AppTheme.surfaceAlt,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        item.$2,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                          color: sel ? Colors.white : AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Icon(Icons.brightness_6_outlined, size: 19, color: AppTheme.textSecondary),
              const SizedBox(width: 8),
              const Text('Darken', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: AppTheme.teal,
                    inactiveTrackColor: AppTheme.surfaceAlt,
                    thumbColor: Colors.white,
                    overlayColor: AppTheme.teal.withValues(alpha: 0.15),
                  ),
                  child: Slider(
                    value: _settings.dim.toDouble(),
                    min: 0,
                    max: 80,
                    divisions: 16,
                    onChanged: (v) {
                      setState(() => _settings.dim = v.round());
                      _save();
                    },
                  ),
                ),
              ),
              Text('${_settings.dim}%', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
            ],
          ),
          const Divider(height: 20, color: AppTheme.border),
          Row(
            children: [
              const Icon(Icons.music_note_rounded, size: 20, color: AppTheme.textSecondary),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Show music icon', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                    Text('Only when no custom image is used', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                  ],
                ),
              ),
              Switch(
                value: _settings.showMusicIcon,
                activeTrackColor: AppTheme.teal,
                activeThumbColor: Colors.white,
                onChanged: (v) {
                  setState(() => _settings.showMusicIcon = v);
                  _save();
                },
              ),
            ],
          ),
          const Divider(height: 20, color: AppTheme.border),
          Row(
            children: [
              const Icon(Icons.speed_rounded, size: 20, color: AppTheme.textSecondary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Frame rate', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                    Text('${_settings.fps} fps • 1 = smallest', style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                  ],
                ),
              ),
              Row(
                children: [1, 2, 5].map((f) {
                  final sel = _settings.fps == f;
                  return Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: GestureDetector(
                      onTap: () {
                        setState(() => _settings.fps = f);
                        _save();
                      },
                      child: Container(
                        width: 44,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: sel ? AppTheme.darkPill : AppTheme.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '$f',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: sel ? Colors.white : AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProToolsCard(bool isPro) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF8E1),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(Icons.workspace_premium_outlined, color: Color(0xFFE6A100), size: 20),
              ),
              const SizedBox(width: 10),
              const Text('PRO Tools', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const Spacer(),
              if (!isPro)
                GestureDetector(
                  onTap: widget.onOpenLicense,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppTheme.darkPill,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text('Unlock', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            isPro
                ? 'Branding is saved and applied to every video.'
                : 'Preview is live. Activate PRO to render with these.',
            style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 14),
          _proRow(
            icon: Icons.title_rounded,
            iconBg: const Color(0xFFEAF2FF),
            iconColor: const Color(0xFF3B82F6),
            title: 'Title caption',
            status: (_settings.title.isEmpty && _settings.subtitle.isEmpty) ? 'Off' : _settings.title.ifEmpty('Subtitle on'),
            onTap: _openCaptionSheet,
          ),
          _proRow(
            icon: Icons.branding_watermark_rounded,
            iconBg: const Color(0xFFFFEEF2),
            iconColor: AppTheme.accentPink,
            title: 'Text watermark',
            status: _settings.watermarkText.isEmpty ? 'Off' : _settings.watermarkText,
            onTap: _openWatermarkSheet,
          ),
          _proRow(
            icon: Icons.image_rounded,
            iconBg: const Color(0xFFE6F9F5),
            iconColor: AppTheme.teal,
            title: 'Logo overlay',
            status: _settings.logoUri.isEmpty ? 'Off' : '${_settings.logoPosition.toUpperCase()} • ${_settings.logoSize}',
            onTap: _openLogoSheet,
          ),
          _proRow(
            icon: Icons.play_circle_filled_rounded,
            iconBg: const Color(0xFFE8F8EE),
            iconColor: const Color(0xFF16A34A),
            title: 'Intro card',
            status: _settings.introEnabled ? '${_settings.introSeconds}s • ${_settings.introTitle.ifEmpty('Default')}' : 'Off',
            onTap: () => _openCardSheet(isOutro: false),
          ),
          _proRow(
            icon: Icons.stop_circle_rounded,
            iconBg: const Color(0xFFFFF3E0),
            iconColor: AppTheme.accentOrange,
            title: 'Outro card',
            status: _settings.outroEnabled ? '${_settings.outroSeconds}s • ${_settings.outroTitle.ifEmpty('Default')}' : 'Off',
            onTap: () => _openCardSheet(isOutro: true),
          ),
          _proRow(
            icon: Icons.collections_rounded,
            iconBg: const Color(0xFF7C4DFF),
            iconColor: Colors.white,
            title: 'Slideshow timing',
            status: '${_settings.slideSeconds}s per image',
            statusColor: const Color(0xFF7C4DFF),
            showDivider: false,
            onTap: _openSlideshowSheet,
          ),
        ],
      ),
    );
  }

  Widget _proRow({
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
    required String title,
    required String status,
    Color? statusColor,
    bool showDivider = true,
    required VoidCallback onTap,
  }) {
    return Column(
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: iconBg, borderRadius: BorderRadius.circular(12)),
                  child: Icon(icon, color: iconColor, size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppTheme.textPrimary)),
                      const SizedBox(height: 2),
                      Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: statusColor ?? AppTheme.textSecondary, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: AppTheme.surfaceAlt, borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.chevron_right_rounded, size: 19, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
        ),
        if (showDivider) const Divider(height: 1, color: AppTheme.border),
      ],
    );
  }

  Widget _buildGradientCta() {
    return GestureDetector(
      onTap: _converting ? null : _handleMainCta,
      child: Container(
        height: 54,
        decoration: BoxDecoration(
          gradient: _converting ? null : AppTheme.brandGradient,
          color: _converting ? AppTheme.surfaceAlt : null,
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: AppTheme.accentPink.withValues(alpha: 0.30),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              _converting
                  ? Icons.hourglass_top_rounded
                  : (_audios.isEmpty ? Icons.library_music_rounded : Icons.bolt_rounded),
              color: _converting ? AppTheme.textSecondary : Colors.white,
              size: 20,
            ),
            const SizedBox(width: 8),
            Text(
              _converting
                  ? 'Working… $_percent%'
                  : (_audios.isEmpty ? 'Select Audio' : 'Convert Now'),
              style: TextStyle(
                color: _converting ? AppTheme.textSecondary : Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openCaptionSheet() {
    final tCtrl = TextEditingController(text: _settings.title);
    final sCtrl = TextEditingController(text: _settings.subtitle);
    String pos = _settings.captionPosition;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) => Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Title caption', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              TextField(controller: tCtrl, decoration: const InputDecoration(hintText: 'Title')),
              const SizedBox(height: 10),
              TextField(controller: sCtrl, decoration: const InputDecoration(hintText: 'Subtitle')),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                children: ['top', 'center', 'bottom'].map((p) => ChoiceChip(
                  label: Text(p.toUpperCase()),
                  selected: pos == p,
                  onSelected: (_) => setM(() => pos = p),
                )).toList(),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  onPressed: () {
                    setState(() {
                      _settings.title = tCtrl.text;
                      _settings.subtitle = sCtrl.text;
                      _settings.captionPosition = pos;
                    });
                    _save();
                    Navigator.pop(ctx);
                  },
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openWatermarkSheet() {
    final wCtrl = TextEditingController(text: _settings.watermarkText);
    String pos = _settings.watermarkPosition;
    int op = _settings.watermarkOpacity;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) => Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Text watermark', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              TextField(controller: wCtrl, decoration: const InputDecoration(hintText: 'Watermark text (e.g. @yourchannel)')),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: ['tl', 'tr', 'bl', 'br', 'center'].map((p) => ChoiceChip(
                  label: Text(p.toUpperCase()),
                  selected: pos == p,
                  onSelected: (_) => setM(() => pos = p),
                )).toList(),
              ),
              Slider(
                value: op.toDouble(),
                min: 10,
                max: 100,
                divisions: 9,
                label: '$op%',
                onChanged: (v) => setM(() => op = v.round()),
              ),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  onPressed: () {
                    setState(() {
                      _settings.watermarkText = wCtrl.text;
                      _settings.watermarkPosition = pos;
                      _settings.watermarkOpacity = op;
                    });
                    _save();
                    Navigator.pop(ctx);
                  },
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openLogoSheet() {
    String pos = _settings.logoPosition;
    String size = _settings.logoSize;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Logo overlay', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: () async {
                        await _pickLogo();
                        setM(() {});
                      },
                      child: Text(_settings.logoUri.isEmpty ? 'Choose PNG logo' : 'Change logo'),
                    ),
                  ),
                  if (_settings.logoUri.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _settings.logoUri = '';
                          _settings.logoPath = '';
                        });
                        _save();
                        Navigator.pop(ctx);
                      },
                      child: const Text('Remove'),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: ['tl', 'tr', 'bl', 'br'].map((p) => ChoiceChip(
                  label: Text(p.toUpperCase()),
                  selected: pos == p,
                  onSelected: (_) => setM(() => pos = p),
                )).toList(),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: ['small', 'medium', 'large'].map((s) => ChoiceChip(
                  label: Text(s.toUpperCase()),
                  selected: size == s,
                  onSelected: (_) => setM(() => size = s),
                )).toList(),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  onPressed: () {
                    setState(() {
                      _settings.logoPosition = pos;
                      _settings.logoSize = size;
                    });
                    _save();
                    Navigator.pop(ctx);
                  },
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openCardSheet({required bool isOutro}) {
    bool enabled = isOutro ? _settings.outroEnabled : _settings.introEnabled;
    int secs = isOutro ? _settings.outroSeconds : _settings.introSeconds;
    final tCtrl = TextEditingController(text: isOutro ? _settings.outroTitle : _settings.introTitle);
    final sCtrl = TextEditingController(text: isOutro ? _settings.outroSubtitle : _settings.introSubtitle);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) => Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(isOutro ? 'Outro card' : 'Intro card', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(isOutro ? 'Show outro after the audio' : 'Show intro before the audio'),
                value: enabled,
                onChanged: (v) => setM(() => enabled = v),
              ),
              TextField(controller: tCtrl, decoration: const InputDecoration(hintText: 'Title')),
              const SizedBox(height: 10),
              TextField(controller: sCtrl, decoration: const InputDecoration(hintText: 'Subtitle')),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('Length'),
                  Expanded(
                    child: Slider(
                      value: secs.toDouble(),
                      min: 1,
                      max: 15,
                      divisions: 14,
                      onChanged: (v) => setM(() => secs = v.round()),
                    ),
                  ),
                  Text('${secs}s', style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  onPressed: () {
                    setState(() {
                      if (isOutro) {
                        _settings.outroEnabled = enabled;
                        _settings.outroSeconds = secs;
                        _settings.outroTitle = tCtrl.text;
                        _settings.outroSubtitle = sCtrl.text;
                      } else {
                        _settings.introEnabled = enabled;
                        _settings.introSeconds = secs;
                        _settings.introTitle = tCtrl.text;
                        _settings.introSubtitle = sCtrl.text;
                      }
                    });
                    _save();
                    Navigator.pop(ctx);
                  },
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openSlideshowSheet() {
    int secs = _settings.slideSeconds;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Slideshow timing', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('Seconds per image'),
                  const Spacer(),
                  Text('${secs}s', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF7C4DFF))),
                ],
              ),
              Slider(
                value: secs.toDouble().clamp(3, 120),
                min: 3,
                max: 120,
                divisions: 39,
                onChanged: (v) => setM(() => secs = v.round()),
              ),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  onPressed: () {
                    setState(() => _settings.slideSeconds = secs);
                    _save();
                    Navigator.pop(ctx);
                  },
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

extension on String {
  String ifEmpty(String fallback) => trim().isEmpty ? fallback : this;
}
