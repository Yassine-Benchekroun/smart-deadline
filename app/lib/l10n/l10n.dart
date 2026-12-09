import 'package:flutter/material.dart';

import 'app_localizations.dart';

extension AppLocalizationContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}

const appLanguageNames = {'en': 'English', 'fr': 'Français', 'ar': 'العربية'};

class LanguageMenu extends StatelessWidget {
  const LanguageMenu({super.key, required this.onSelected});

  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: context.l10n.language,
    icon: const Icon(Icons.language),
    initialValue: Localizations.localeOf(context).languageCode,
    onSelected: onSelected,
    itemBuilder: (context) => [
      for (final MapEntry(key: language, value: name)
          in appLanguageNames.entries)
        PopupMenuItem(value: language, child: Text(name)),
    ],
  );
}

class LanguagePicker extends StatelessWidget {
  const LanguagePicker({super.key, required this.onChanged});

  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(
      labelText: context.l10n.preferredLanguage,
      border: const OutlineInputBorder(),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: Localizations.localeOf(context).languageCode,
        isExpanded: true,
        isDense: true,
        onChanged: onChanged == null
            ? null
            : (value) {
                if (value != null) onChanged!(value);
              },
        items: [
          for (final MapEntry(key: language, value: name)
              in appLanguageNames.entries)
            DropdownMenuItem(value: language, child: Text(name)),
        ],
      ),
    ),
  );
}
