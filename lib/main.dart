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
      theme: AppTheme.darkTheme(),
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
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) {
          setState(() => _index = i);
          if (i == 1) _videosKey.currentState?.reload();
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.auto_fix_high_outlined),
            selectedIcon: Icon(Icons.auto_fix_high_rounded),
            label: 'Convert',
          ),
          NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            selectedIcon: Icon(Icons.video_library_rounded),
            label: 'My Videos',
          ),
          NavigationDestination(
            icon: Icon(Icons.workspace_premium_outlined),
            selectedIcon: Icon(Icons.workspace_premium_rounded),
            label: 'PRO',
          ),
        ],
      ),
    );
  }
}
