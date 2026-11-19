import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/freshtrack.dart';

/// How full a container is. The stored values are unchanged.
const kFullnessOptions = ['🌕 Full', '🌔 3/4', '🌓 1/2', '🌒 1/4', '🌑 Empty'];

/// One row of fullness chips that scrolls sideways, used on the Add screen
/// and in the item's Edit sheet.
class FullnessPicker extends StatelessWidget {
  const FullnessPicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      // Mouse and trackpad drags scroll it too (the website version), not
      // just a finger.
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context)
            .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
        child: ListView.separated(
          key: const Key('fullness_picker'),
          scrollDirection: Axis.horizontal,
          // Let the row run to the screen edge so it's clear it scrolls.
          clipBehavior: Clip.none,
          itemCount: kFullnessOptions.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, i) {
            final option = kFullnessOptions[i];
            final isSelected = option == selected;
            return ChoiceChip(
              key: ValueKey('fullness_$i'),
              label: Text(option),
              selected: isSelected,
              onSelected: (_) => onChanged(option),
              showCheckmark: false,
              selectedColor: Ft.greenSoft,
              backgroundColor: Ft.field,
              side: isSelected
                  ? const BorderSide(color: Ft.green, width: 1.2)
                  : BorderSide.none,
              labelStyle: TextStyle(
                color: isSelected ? Ft.greenDark : Ft.inkSoft,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            );
          },
        ),
      ),
    );
  }
}
