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
        backgroundColor: AppTheme.surface,
        title: const Text('Remove license?'),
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
      appBar: AppBar(title: const Text('License')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        lic.isPro ? Icons.verified_rounded : Icons.workspace_premium_outlined,
                        color: lic.isPro ? AppTheme.accentOrange : AppTheme.accentPink,
                        size: 28,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              lic.isPro
                                  ? 'PRO Active'
                                  : (lic.isExpired ? 'License Expired' : 'Free Version'),
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                            ),
                            Text(
                              lic.isPro
                                  ? (info.lifetime
                                      ? 'Lifetime license • never expires'
                                      : '${info.planName} • ${info.daysLeft} days left')
                                  : 'Free: unlimited videos, 10 min audio each. PRO: 10+ hour audio',
                              style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (lic.isPro) ...[
                    const SizedBox(height: 12),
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
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Your Device Code', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            lic.deviceCode,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.8,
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
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Activate License', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _keyCtrl,
                    decoration: const InputDecoration(
                      hintText: 'AVM-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX',
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton(
                      onPressed: _checking ? null : _activate,
                      child: Text(_checking ? 'Checking…' : 'Activate'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Get a License', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  const Text(
                    'Unlock 10+ hour audiobooks, Full HD 1080p, multi-audio merge, image slideshows, custom logo, watermark, and intro/outro cards.',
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
                      const SizedBox(width: 10),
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
          ),
        ],
      ),
    );
  }
}
