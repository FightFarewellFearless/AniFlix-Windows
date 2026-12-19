import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_info.dart';

class JoinDiscordButton extends StatelessWidget {
  final Color? backgroundColor;
  final EdgeInsetsGeometry? padding;

  const JoinDiscordButton({
    super.key,
    this.backgroundColor,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FilledButton.tonalIcon(
      style: FilledButton.styleFrom(
        backgroundColor: backgroundColor ?? theme.colorScheme.surfaceContainerHighest,
        padding: padding ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      onPressed: () => launchUrl(
        Uri.parse('https://discord.gg/sbTwxHb9NM'),
        mode: LaunchMode.externalApplication,
      ),
      icon: const FaIcon(FontAwesomeIcons.discord, size: 18, color: Color(0xFF7289D9)),
      label: const Text('Join Discord'),
    );
  }
}

class GithubButton extends StatelessWidget {
  final Color? backgroundColor;
  final EdgeInsetsGeometry? padding;

  const GithubButton({
    super.key,
    this.backgroundColor,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FilledButton.tonalIcon(
      style: FilledButton.styleFrom(
        backgroundColor: backgroundColor ?? theme.colorScheme.surfaceContainerHighest,
        padding: padding ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      onPressed: () => launchUrl(
        Uri.parse(AppInfo.githubRepoUrl),
        mode: LaunchMode.externalApplication,
      ),
      icon: FaIcon(FontAwesomeIcons.github, size: 18, color: theme.colorScheme.onSurface),
      label: const Text('GitHub'),
    );
  }
}
