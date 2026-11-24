import 'package:flutter/material.dart';

import '../theme/freshtrack.dart';

/// How full a container is. The stored values are unchanged.
const kFullnessOptions = ['🌕 Full', '🌔 3/4', '🌓 1/2', '🌒 1/4', '🌑 Empty'];

/// Labels under the slider, left (empty) to right (full).
const _stopLabels = ['Empty', '1/4', '1/2', '3/4', 'Full'];

/// Slider position (0 = empty, 4 = full) for a stored fullness value.
/// Anything unknown counts as full.
int fullnessStop(String value) {
  final i = kFullnessOptions.indexOf(value);
  return i < 0 ? 4 : 4 - i;
}

/// Stored fullness value for a slider position (0 = empty, 4 = full).
String fullnessAtStop(int stop) => kFullnessOptions[4 - stop.clamp(0, 4)];

/// Lines the end labels up with the ends of the track.
Alignment _labelAlignment(int i) {
  if (i == 0) return Alignment.centerLeft;
  if (i == _stopLabels.length - 1) return Alignment.centerRight;
  return Alignment.center;
}

/// "How full is it?" as a slider with five stops, used on the Add screen
/// and in the item's Edit sheet. Empty is on the left, Full on the right.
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
    final stop = fullnessStop(selected);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 8,
            activeTrackColor: Ft.green,
            inactiveTrackColor: Ft.field,
            thumbColor: Ft.greenDark,
            overlayColor: Ft.green.withValues(alpha: 0.12),
            activeTickMarkColor: Colors.white,
            inactiveTickMarkColor: Ft.border,
            valueIndicatorColor: Ft.greenDark,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 12),
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: Slider(
            key: const Key('fullness_picker'),
            value: stop.toDouble(),
            min: 0,
            max: 4,
            divisions: 4,
            semanticFormatterCallback: (v) => _stopLabels[v.round()],
            onChanged: (v) {
              final next = fullnessAtStop(v.round());
              if (next != selected) onChanged(next);
            },
          ),
        ),
        // Tapping a label jumps to that stop, for anyone who would rather
        // not drag.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              for (var i = 0; i < _stopLabels.length; i++)
                Expanded(
                  child: _StopLabel(
                    key: ValueKey('fullness_$i'),
                    label: _stopLabels[i],
                    selected: i == stop,
                    alignment: _labelAlignment(i),
                    onTap: () {
                      final next = fullnessAtStop(i);
                      if (next != selected) onChanged(next);
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StopLabel extends StatelessWidget {
  const _StopLabel({
    super.key,
    required this.label,
    required this.selected,
    required this.alignment,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Alignment alignment;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          height: 36,
          alignment: alignment,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 13,
                color: selected ? Ft.greenDark : Ft.muted,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
