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
          itemBuilder: (context, i) => _FullnessChip(
            key: ValueKey('fullness_$i'),
            label: kFullnessOptions[i],
            selected: kFullnessOptions[i] == selected,
            onTap: () => onChanged(kFullnessOptions[i]),
          ),
        ),
      ),
    );
  }
}

/// A small pill that is as wide as its label. The label never wraps or
/// gets cut off, so "🌔 3/4" stays whole even on a 375 px screen.
class _FullnessChip extends StatelessWidget {
  const _FullnessChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(Ft.radiusSmall);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: selected ? Ft.greenSoft : Ft.field,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: selected
              ? const BorderSide(color: Ft.green, width: 1.2)
              : BorderSide.none,
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    color: selected ? Ft.greenDark : Ft.inkSoft,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
