import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../services/engine_service.dart';
import '../services/license_service.dart';

class LicenseScreen extends StatefulWidget {
  const LicenseScreen({super.key});

  @override
  State<LicenseScreen> createState() => _LicenseScreenState();
}

class _LicenseScreenState extends State<LicenseScreen> {
  static const String _contactEmail = 'bhuimharniteshbhuimhar@gmail.com';
  final TextEditingController _keyCtrl = TextEditingController();
  bool _checking = false;

  Future<void> _activate() async {
    final key = _keyCtrl.text.trim();
    if (key.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Paste your license key first.')),
      );
      return;
    }
    setState(() => _checking = true);
    final ok = await context.read<LicenseService>().activate(key);
    if (!mounted) return;
    setState(() => _checking = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? 'License activated! PRO unlocked.' : 'Invalid or expired key for this device.',
        ),
      ),
    );
    if (ok) _keyCtrl.clear();
  }

  Future<void> _removeLicense() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('Remove license?', style: TextStyle(fontWeight: FontWeight.w800)),
        content: const Text('You can activate it again later with the same key.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirm == true && mounted) {
      await context.read<LicenseService>().removeLicense();
    }
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lic = context.watch<LicenseService>();
    final info = lic.info;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(20, MediaQuery.of(context).padding.top + 18, 20, 24),
            decoration: const BoxDecoration(
              gradient: AppTheme.brandGradient,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
            ),
            child: Column(
              children: [
                const Icon(Icons.workspace_premium_rounded, color: Colors.white, size: 36),
                const SizedBox(height: 8),
                Text(
                  lic.isPro ? 'PRO Active' : (lic.isExpired ? 'License Expired' : 'Audio Video Maker PRO'),
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(
                  lic.isPro && info != null
                      ? (info.isLifetime
                          ? 'Lifetime license • never expires'
                          : '${info.planName} • ${info.daysLeft} days left')
                      : 'Unlock unlimited length & branding',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 110),
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: AppTheme.softShadow,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Your Device Code', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                              decoration: BoxDecoration(
                                color: AppTheme.surfaceAlt,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                lic.deviceCode,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.4,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filledTonal(
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: lic.deviceCode));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Device code copied')),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded),
                          ),
                        ],
                      ),
                      if (lic.isPro) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _removeLicense,
                            child: const Text('Remove license', style: TextStyle(color: AppTheme.accentPink)),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: AppTheme.softShadow,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Activate License', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _keyCtrl,
                        decoration: const InputDecoration(hintText: 'AVM-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX'),
                      ),
                      const SizedBox(height: 12),
                      GestureDetector(
                        onTap: _checking ? null : _activate,
                        child: Container(
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            gradient: AppTheme.brandGradient,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Text(
                            _checking ? 'Checking…' : 'Activate',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: AppTheme.softShadow,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Get a License', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 6),
                      const Text(
                        'Free: unlimited videos, 10 min audio each. PRO: 10+ hour audio, Full HD 1080p, multi-audio merge, slideshows & custom branding.',
                        style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: () => EngineService.sendEmail(
                                to: _contactEmail,
                                subject: 'Audio Video Maker Pro License Request - ${lic.deviceCode}',
                                body: 'Hello,\n\nI want to buy a license for Audio Video Maker Pro.\n\nMy Device Code: ${lic.deviceCode}\nPlan wanted: (Monthly / Yearly / Lifetime)\n\nThank you.',
                              ),
                              icon: const Icon(Icons.email_rounded, size: 18),
                              label: const Text('Email Request'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filledTonal(
                            onPressed: () {
                              Clipboard.setData(const ClipboardData(text: _contactEmail));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Email copied')),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
