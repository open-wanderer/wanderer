import 'package:flutter/material.dart';
import 'package:wanderer/i18n/app_localizations.dart';

/// The four things a block does, as listed in the block dialog.
class BlockEffectsList extends StatelessWidget {
  const BlockEffectsList({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final style = Theme.of(context).textTheme.bodyLarge;
    final effects = [
      l10n.block_effect_hidden,
      l10n.block_effect_follows,
      l10n.block_effect_shares,
      l10n.block_effect_private,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < effects.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                // Centres the bullet on the first line of the text.
                padding: EdgeInsets.only(
                  top: ((style?.fontSize ?? 16) * 1.5 - 8) / 2,
                ),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.onSurface,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(effects[i], style: style)),
            ],
          ),
        ],
      ],
    );
  }
}
