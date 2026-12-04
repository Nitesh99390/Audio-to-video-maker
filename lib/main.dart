import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/theme.dart';
import 'screens/convert_screen.dart';
import 'screens/license_screen.dart';
import 'screens/videos_screen.dart';
import 'services/license_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ChangeNotifierProvider(
      create: (_) => LicenseService()..init(),
      child: const AudioVideoMakerApp(),
    ),
  );
}

class AudioVideoMakerApp extends StatelessWidget {
  const AudioVideoMakerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Audio Video Maker Pro',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme(),
      home: const _HomeShell(),
    );
  }
}

class _HomeShell extends StatefulWidget {
  const _HomeShell();

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> {
  int _index = 0;
  final GlobalKey<VideosScreenState> _videosKey = GlobalKey<VideosScreenState>();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: IndexedStack(
        index: _index,
        children: [
          ConvertScreen(
            onVideoCreated: () => _videosKey.currentState?.reload(),
            onOpenLicense: () => setState(() => _index = 2),
          ),
          VideosScreen(key: _videosKey),
          const LicenseScreen(),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Container(
            height: 68,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(32),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF1A2238).withValues(alpha: 0.10),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _navItem(0, Icons.sync_rounded, 'Convert'),
                _navItem(1, Icons.play_circle_outline_rounded, 'Videos'),
                _navItem(2, Icons.verified_user_outlined, 'PRO'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(int idx, IconData icon, String label) {
    final active = _index == idx;
    return GestureDetector(
      onTap: () {
        setState(() => _index = idx);
        if (idx == 1) _videosKey.currentState?.reload();
      },
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: EdgeInsets.symmetric(horizontal: active ? 16 : 14, vertical: 8),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFFFEEF2) : Colors.transparent,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: active ? 32 : 26,
              height: active ? 32 : 26,
              decoration: active
                  ? BoxDecoration(
                      gradient: AppTheme.brandGradient,
                      borderRadius: BorderRadius.circular(11),
                    )
                  : null,
              child: Icon(
                icon,
                size: active ? 19 : 24,
                color: active ? Colors.white : AppTheme.textSecondary,
              ),
            ),
            if (active) ...[
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  color: AppTheme.accentPink,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
