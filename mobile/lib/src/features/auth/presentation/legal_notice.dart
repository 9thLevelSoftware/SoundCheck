import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/utils/open_link.dart';

/// Shown wherever an account can be created, as the app stores require for
/// apps with content from users.
class LegalNotice extends StatelessWidget {
  const LegalNotice({required this.action, super.key});

  /// Completes "By ..., you agree".
  final String action;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: AppTheme.textSecondary);
    Widget link(String label, String page) => TextButton(
      onPressed: () => openLink(context, 'https://getsoundcheck.app/$page'),
      child: Text(label),
    );

    return Column(
      children: [
        Text(
          'By $action, you agree to the Terms of Service, which do not '
          'allow abusive content or behavior, and to the Privacy Policy.',
          style: style,
          textAlign: TextAlign.center,
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            link('Terms of Service', 'terms'),
            link('Privacy Policy', 'privacy'),
          ],
        ),
      ],
    );
  }
}
