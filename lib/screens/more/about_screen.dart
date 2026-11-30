import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:keystone/config/app_config.dart';
import 'package:keystone/design/keystone_tokens.dart';
import 'package:keystone/widgets/keystone/keystone_mark.dart';
import 'package:keystone/widgets/keystone/ks_kit.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ks = context.ks;
    void web(String url) =>
        launchUrlString(url, mode: LaunchMode.externalApplication);

    return Scaffold(
      backgroundColor: ks.bg,
      appBar: AppBar(
        backgroundColor: ks.bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: ks.tx,
        titleSpacing: 0,
        title: Text('More', style: KeystoneType.body(ks.mu)),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          children: [
            const SizedBox(height: 8),
            const Align(
              alignment: Alignment.centerLeft,
              child: KeystoneMark(width: 56),
            ),
            const SizedBox(height: 12),
            Text('Keystone', style: KeystoneType.title(ks.tx)),
            FutureBuilder<PackageInfo>(
              future: PackageInfo.fromPlatform(),
              builder: (_, s) => Text(
                s.hasData ? 'Version ${s.data!.version}' : ' ',
                style: KeystoneType.secondary(ks.mu),
              ),
            ),
            const SizedBox(height: 16),
            Text('© 2026 Perz3us.', style: KeystoneType.secondary(ks.mu)),
            const SizedBox(height: 16),
            KsRow(
              leading: const Icon(LucideIcons.scrollText),
              title: 'Licences',
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'Keystone',
              ),
            ),
            KsRow(
              leading: const Icon(LucideIcons.codeXml),
              title: 'Perz3us on GitHub',
              onTap: () => web(AppConfig.githubRepositoryUrl),
            ),
            KsRow(
              leading: const Icon(LucideIcons.heart),
              title: 'Sponsor Keystone',
              onTap: () => web(AppConfig.sponsorUrl),
            ),
          ],
        ),
      ),
    );
  }
}
