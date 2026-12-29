import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Open [url] in the browser or mail app, and say so if nothing can open it.
///
/// `canLaunchUrl` is deliberately not used: on Android 11+ it answers false
/// for apps the manifest does not list, which made these links do nothing.
Future<void> openLink(BuildContext context, String url) async {
  final messenger = ScaffoldMessenger.of(context);
  final uri = Uri.tryParse(url);
  var opened = false;
  if (uri != null && const {'http', 'https', 'mailto'}.contains(uri.scheme)) {
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // No app can open it
    }
  }
  if (!opened) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          uri?.scheme == 'mailto'
              ? 'No mail app found. Write to ${uri!.path}'
              : 'Could not open the link',
        ),
      ),
    );
  }
}
