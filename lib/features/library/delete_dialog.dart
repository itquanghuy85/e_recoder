import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';

/// Asks before a video is deleted for good. True only when the person confirmed.
Future<bool> confirmDelete(
  BuildContext context, {
  required String title,
  required String body,
}) async {
  final t = AppL10n.of(context);
  final c = Theme.of(context).colorScheme;
  final yes = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(t.cancel),
        ),
        // Destructive action stays outlined: it never reads as the primary choice.
        Semantics(
          identifier: 'delete_confirm',
          child: OutlinedButton(
            key: const ValueKey('delete_confirm'),
            style: OutlinedButton.styleFrom(
              foregroundColor: c.error,
              side: BorderSide(color: c.error),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t.menuDelete),
          ),
        ),
      ],
    ),
  );
  return yes == true;
}
