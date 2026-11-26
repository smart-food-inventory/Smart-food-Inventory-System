import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/produce_reader.dart';
import '../theme/freshtrack.dart';
import 'freshtrack_chrome.dart';
import 'fullness_picker.dart';

// The answer cards for the produce scanner. Kept apart from the camera
// screen so they can be tested without any plugins.

/// Pill colours for how the produce looks.
({Color fg, Color bg}) conditionColors(ProduceCondition condition) =>
    switch (condition) {
      ProduceCondition.fresh => (fg: Ft.greenDark, bg: Ft.greenSoft),
      ProduceCondition.ripe => (fg: Ft.teal, bg: Ft.tealSoft),
      ProduceCondition.overripe => (fg: Ft.warn, bg: Ft.warnSoft),
      ProduceCondition.spoiling => (fg: Ft.danger, bg: Ft.dangerSoft),
      ProduceCondition.unknown => (fg: Ft.inkSoft, bg: Ft.borderSoft),
    };

IconData _conditionIcon(ProduceCondition condition) => switch (condition) {
  ProduceCondition.fresh => Icons.check_circle_rounded,
  ProduceCondition.ripe => Icons.check_circle_outline,
  ProduceCondition.overripe => Icons.schedule,
  ProduceCondition.spoiling => Icons.warning_amber_rounded,
  ProduceCondition.unknown => Icons.help_outline,
};

IconData _spotIcon(StorageSpot spot) => switch (spot) {
  StorageSpot.counter => Icons.countertops,
  StorageSpot.pantry => Icons.inventory_2_outlined,
  StorageSpot.fridge => Icons.kitchen_outlined,
  StorageSpot.freezer => Icons.ac_unit,
};

/// "on the counter", "in the fridge".
String placePhrase(StorageSpot spot) => switch (spot) {
  StorageSpot.counter => 'on the counter',
  StorageSpot.pantry => 'in the pantry',
  StorageSpot.fridge => 'in the fridge',
  StorageSpot.freezer => 'in the freezer',
};

String _categoryLabel(String category) => switch (category) {
  'fruit' => 'Fruit',
  'vegetable' => 'Vegetable',
  'herb' => 'Herb',
  _ => 'Produce',
};

/// "1 day", "5 days", "2 weeks", "3 months".
String keepsFor(int days) {
  if (days >= 60) {
    final months = (days / 30).round();
    return '$months months';
  }
  if (days >= 14 && days % 7 == 0) return '${days ~/ 7} weeks';
  return days == 1 ? '1 day' : '$days days';
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "Sat, Nov 22".
String shortDate(DateTime d) =>
    '${_weekdays[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}';

BoxDecoration _cardDecoration() => BoxDecoration(
  color: Ft.card,
  borderRadius: BorderRadius.circular(20),
  boxShadow: Ft.cardShadow,
);

/// Everything the scanner found out about one photo, with the buttons to
/// add it to the fridge or take the photo again.
class ProduceResultView extends StatelessWidget {
  const ProduceResultView({
    super.key,
    required this.result,
    required this.today,
    required this.onAdd,
    required this.onRetake,
    this.photo,
    this.saving = false,
    this.saved = false,
    this.fullness = '🌕 Full',
    this.onFullnessChanged,
    this.spot,
    this.cut,
    this.onSpotChanged,
    this.onCutChanged,
  });

  final ProduceResult result;
  final DateTime today;
  final VoidCallback onAdd;
  final VoidCallback onRetake;
  final Uint8List? photo;
  final bool saving;
  final bool saved;

  /// How full it is, saved with the item. The slider only shows when
  /// [onFullnessChanged] is set.
  final String fullness;
  final ValueChanged<String>? onFullnessChanged;

  /// Where it will be kept and whether it's whole or cut. Null means the
  /// server's pick. Tapping a place or the Whole / Cut switch calls the
  /// matching callback; without callbacks the card is read-only.
  final StorageSpot? spot;
  final ProduceCut? cut;
  final ValueChanged<StorageSpot>? onSpotChanged;
  final ValueChanged<ProduceCut>? onCutChanged;

  @override
  Widget build(BuildContext context) {
    final place = spot ?? result.defaultSpot;
    final state = cut ?? result.state;
    final days = result.daysFor(place, state);
    final useBy = result.useByFor(today, place, state);
    final confidence = result.confidence;
    final unsure = confidence != null && confidence < 0.6;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _IdentityCard(result: result, photo: photo),
        if (unsure) ...[
          const SizedBox(height: 12),
          _Note(
            key: const Key('produce_unsure'),
            icon: Icons.info_outline,
            text:
                'Not fully sure this is ${_article(result.name)} '
                '${result.name.toLowerCase()}. Check before adding.',
            color: Ft.warn,
            background: Ft.warnSoft,
          ),
        ],
        const SizedBox(height: 14),
        _UseWithinPanel(
          days: days,
          useBy: useBy,
          where: result.hasPlan ? place : null,
          cut: result.hasPlan ? state : null,
        ),
        const SizedBox(height: 14),
        _StorageCard(
          result: result,
          spot: place,
          cut: state,
          onSpotChanged: onSpotChanged,
          onCutChanged: onCutChanged,
        ),
        if (result.tips.isNotEmpty) ...[
          const SizedBox(height: 14),
          _TipsCard(tips: result.tips),
        ],
        const SizedBox(height: 14),
        _Footer(
          fromUsda: result.usdaFor(place),
          estimated: result.hasPlan && !result.usdaFor(place),
        ),
        if (onFullnessChanged != null) ...[
          const SizedBox(height: 14),
          Container(
            key: const Key('produce_fullness'),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            decoration: _cardDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('How full is it?', style: Ft.sectionTitle),
                const SizedBox(height: 6),
                FullnessPicker(
                  selected: fullness,
                  onChanged: onFullnessChanged!,
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        SizedBox(
          height: 52,
          child: ElevatedButton.icon(
            key: const Key('produce_add'),
            onPressed: saving || saved ? null : onAdd,
            icon: saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Icon(saved ? Icons.check_circle : Icons.add_circle_outline),
            label: Text(
              saved ? 'Added to fridge' : 'Add to fridge',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          useBy == null
              ? 'Saved without a date. You can add one from the Fridge.'
              : 'Saved with a use-by date of ${shortDate(useBy)}.',
          key: const Key('produce_add_hint'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, color: Ft.muted),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 48,
          child: OutlinedButton.icon(
            key: const Key('produce_retake'),
            onPressed: saving ? null : onRetake,
            style: OutlinedButton.styleFrom(
              backgroundColor: Ft.blueSoft,
              foregroundColor: Ft.ink,
              side: BorderSide.none,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Ft.radiusSmall),
              ),
            ),
            icon: const Icon(Icons.photo_camera_outlined),
            label: const Text(
              'Retake',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }
}

String _article(String name) =>
    'aeiou'.contains(name.isEmpty ? 'x' : name[0].toLowerCase()) ? 'an' : 'a';

/// Photo, name, category and how it looks.
class _IdentityCard extends StatelessWidget {
  const _IdentityCard({required this.result, required this.photo});

  final ProduceResult result;
  final Uint8List? photo;

  @override
  Widget build(BuildContext context) {
    final colors = conditionColors(result.condition);
    final spoiling = result.condition == ProduceCondition.spoiling;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _Thumb(photo: photo),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FtPill(
                      text: _categoryLabel(result.category),
                      icon: result.category == 'herb'
                          ? Icons.spa_outlined
                          : Icons.eco_outlined,
                      background: Ft.greenSoft,
                      foreground: Ft.greenDark,
                    ),
                    const SizedBox(height: 6),
                    Semantics(
                      header: true,
                      child: Text(
                        result.name,
                        key: const Key('produce_name'),
                        style: Ft.heading,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            key: const Key('produce_condition'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.bg,
              borderRadius: BorderRadius.circular(Ft.radiusSmall),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _conditionIcon(result.condition),
                      size: 18,
                      color: colors.fg,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        result.condition.label,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: colors.fg,
                        ),
                      ),
                    ),
                  ],
                ),
                if (result.conditionNote.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    result.conditionNote,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: colors.fg,
                    ),
                  ),
                ],
                if (spoiling) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Look it over closely. If you see mold or it smells '
                    'off, throw it out.',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: colors.fg,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.photo});

  final Uint8List? photo;

  @override
  Widget build(BuildContext context) {
    const size = 72.0;
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Ft.greenSoft,
        borderRadius: BorderRadius.circular(18),
      ),
      child: const Icon(Icons.eco_outlined, color: Ft.greenDark, size: 32),
    );
    final bytes = photo;
    if (bytes == null || bytes.isEmpty) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Image.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }
}

/// The dark headline panel: how many days to use it in.
class _UseWithinPanel extends StatelessWidget {
  const _UseWithinPanel({
    required this.days,
    required this.useBy,
    this.where,
    this.cut,
  });

  final int? days;
  final DateTime? useBy;

  /// Shown as "Whole, in the fridge." when set.
  final StorageSpot? where;
  final ProduceCut? cut;

  @override
  Widget build(BuildContext context) {
    final d = days;
    final w = where;
    final kept = w == null
        ? ''
        : '${cut == ProduceCut.cut ? 'Cut' : 'Whole'}, ${placePhrase(w)}. ';
    final String eyebrow;
    final String headline;
    final String detail;
    if (d == null) {
      eyebrow = 'HOW LONG IT KEEPS';
      headline = 'Check it by eye';
      detail = w != null && cut == ProduceCut.cut && w == StorageSpot.counter
          ? "Cut produce shouldn't sit out more than 2 hours. Keep it in "
                'the fridge.'
          : "We couldn't estimate how long this keeps.";
    } else if (d == 0) {
      eyebrow = 'USE WITHIN';
      headline = 'Use today';
      detail = 'Based on how it looks in the photo.';
    } else {
      eyebrow = 'USE WITHIN';
      headline = d == 1 ? '1 day' : '$d days';
      detail =
          '${kept}Best by ${shortDate(useBy!)}, based on how it looks '
          'today.';
    }

    return Container(
      key: const Key('produce_use_within'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      decoration: BoxDecoration(
        color: Ft.forest,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(eyebrow, style: Ft.eyebrow.copyWith(color: Ft.mint)),
                const SizedBox(height: 4),
                Text(
                  headline,
                  style: const TextStyle(
                    fontSize: 30,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: -0.8,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  detail,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: Color(0xCCFFFFFF),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
              color: Colors.white12,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.event_available_outlined,
              color: Ft.mint,
              size: 24,
            ),
          ),
        ],
      ),
    );
  }
}

/// Counter, fridge and freezer side by side, with the place the server
/// recommends marked. When [onSpotChanged] is set the places can be tapped
/// to say where it will actually go, and a Whole / Cut switch sits on top.
class _StorageCard extends StatelessWidget {
  const _StorageCard({
    required this.result,
    required this.spot,
    required this.cut,
    this.onSpotChanged,
    this.onCutChanged,
  });

  final ProduceResult result;
  final StorageSpot spot;
  final ProduceCut cut;
  final ValueChanged<StorageSpot>? onSpotChanged;
  final ValueChanged<ProduceCut>? onCutChanged;

  @override
  Widget build(BuildContext context) {
    final plan = result.hasPlan;
    final first = !plan && result.where == StorageSpot.pantry
        ? StorageSpot.pantry
        : StorageSpot.counter;
    final spots = [first, StorageSpot.fridge, StorageSpot.freezer];
    final best = plan ? result.defaultSpot : result.where;
    final pickable = plan && onSpotChanged != null;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            pickable ? 'Where will you keep it?' : 'Where to keep it',
            style: Ft.sectionTitle,
          ),
          if (best != null) ...[
            const SizedBox(height: 2),
            Text(
              'Best ${placePhrase(best)}',
              style: const TextStyle(fontSize: 12.5, color: Ft.muted),
            ),
          ],
          if (plan && onCutChanged != null) ...[
            const SizedBox(height: 12),
            SegmentedButton<ProduceCut>(
              key: const Key('produce_cut'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: ProduceCut.whole,
                  label: Text('Whole'),
                  icon: Icon(Icons.circle_outlined, size: 16),
                ),
                ButtonSegment(
                  value: ProduceCut.cut,
                  label: Text('Cut'),
                  icon: Icon(Icons.content_cut, size: 16),
                ),
              ],
              selected: {cut},
              onSelectionChanged: (picked) => onCutChanged!(picked.first),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < spots.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: _StorageTile(
                    spot: spots[i],
                    days: plan
                        ? result.daysFor(spots[i], cut)
                        : result.daysIn(spots[i]),
                    best: spots[i] == best,
                    selected: pickable && spots[i] == spot,
                    onTap: pickable ? () => onSpotChanged!(spots[i]) : null,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _StorageTile extends StatelessWidget {
  const _StorageTile({
    required this.spot,
    required this.days,
    required this.best,
    this.selected = false,
    this.onTap,
  });

  final StorageSpot spot;
  final int? days;
  final bool best;

  /// Picked as the place it will go. Without a pick, [best] is highlighted.
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = days;
    final value = d == null ? '–' : keepsFor(d);
    final on = onTap == null ? best : selected;
    final tile = Semantics(
      label:
          '${spot.label}: ${d == null ? 'not listed' : value}'
          '${best ? ', recommended' : ''}',
      button: onTap != null,
      selected: onTap != null && selected,
      excludeSemantics: true,
      child: Container(
        key: Key('produce_storage_${spot.name}'),
        padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
        decoration: BoxDecoration(
          color: on ? Ft.greenSoft : Ft.field,
          borderRadius: BorderRadius.circular(Ft.radiusSmall),
          border: Border.all(
            color: on ? Ft.green : Colors.transparent,
            width: 1.6,
          ),
        ),
        child: Column(
          children: [
            Icon(
              _spotIcon(spot),
              size: 22,
              color: on ? Ft.greenDark : Ft.inkSoft,
            ),
            const SizedBox(height: 6),
            Text(
              spot.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: on ? Ft.greenDark : Ft.muted,
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: on ? Ft.greenDark : Ft.ink,
                ),
              ),
            ),
            if (best) ...[
              const SizedBox(height: 4),
              Text('BEST', style: Ft.eyebrow.copyWith(fontSize: 9.5)),
            ],
          ],
        ),
      ),
    );
    final tap = onTap;
    if (tap == null) return tile;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('produce_pick_${spot.name}'),
        onTap: tap,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
        child: tile,
      ),
    );
  }
}

class _TipsCard extends StatelessWidget {
  const _TipsCard({required this.tips});

  final List<String> tips;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('produce_tips'),
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Storage tips', style: Ft.sectionTitle),
          const SizedBox(height: 10),
          for (var i = 0; i < tips.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: Ft.green,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tips[i],
                    style: const TextStyle(
                      fontSize: 13.5,
                      height: 1.35,
                      color: Ft.inkSoft,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Source tag and the honest small print.
class _Footer extends StatelessWidget {
  const _Footer({required this.fromUsda, this.estimated = false});

  final bool fromUsda;

  /// The days for the picked place are the model's estimate (USDA has none).
  final bool estimated;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (fromUsda) ...[
          const FtPill(
            key: Key('produce_source_usda'),
            text: 'Storage times: USDA FoodKeeper',
            icon: Icons.verified_outlined,
            background: Ft.blueSoft,
            foreground: Ft.inkSoft,
          ),
          const SizedBox(height: 8),
        ],
        if (estimated) ...[
          const FtPill(
            key: Key('produce_source_estimate'),
            text: 'Estimated from the photo (no USDA time)',
            icon: Icons.auto_awesome_outlined,
            background: Ft.warnSoft,
            foreground: Ft.warn,
          ),
          const SizedBox(height: 8),
        ],
        const Text(
          'An estimate from one photo. It can spot bruising or mold, but it '
          "can't promise food is still good. When in doubt, throw it out.",
          key: Key('produce_disclaimer'),
          style: TextStyle(fontSize: 11.5, height: 1.4, color: Ft.muted),
        ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({
    super.key,
    required this.icon,
    required this.text,
    required this.color,
    required this.background,
  });

  final IconData icon;
  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: color, fontSize: 13, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the scanner shows when it has no answer: a friendly reason and a
/// way forward.
class ProduceErrorView extends StatelessWidget {
  const ProduceErrorView({
    super.key,
    required this.error,
    required this.onRetake,
    this.onTryAgain,
    this.onAddByHand,
  });

  final ProduceError error;
  final VoidCallback onRetake;

  /// Sends the same photo again. Only offered when there was no real answer.
  final VoidCallback? onTryAgain;
  final VoidCallback? onAddByHand;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color fg, Color bg) = switch (error.kind) {
      ProduceErrorKind.notProduce => (
        Icons.image_not_supported_outlined,
        Ft.warn,
        Ft.warnSoft,
      ),
      ProduceErrorKind.unclear => (Icons.blur_on, Ft.warn, Ft.warnSoft),
      ProduceErrorKind.limit => (
        Icons.hourglass_empty,
        Ft.inkSoft,
        Ft.blueSoft,
      ),
      ProduceErrorKind.offline => (
        Icons.cloud_off_outlined,
        Ft.inkSoft,
        Ft.blueSoft,
      ),
      ProduceErrorKind.unavailable || ProduceErrorKind.badResponse => (
        Icons.error_outline,
        Ft.danger,
        Ft.dangerSoft,
      ),
    };
    final canRetry = error.retryable && onTryAgain != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
          decoration: _cardDecoration(),
          child: Semantics(
            liveRegion: true,
            child: Column(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                  child: Icon(icon, color: fg, size: 30),
                ),
                const SizedBox(height: 14),
                Text(
                  error.title,
                  key: const Key('produce_error_title'),
                  textAlign: TextAlign.center,
                  style: Ft.heading.copyWith(fontSize: 19),
                ),
                const SizedBox(height: 6),
                Text(
                  error.detail,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.4,
                    color: Ft.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        if (canRetry) ...[
          SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              key: const Key('produce_try_again'),
              onPressed: onTryAgain,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text(
                'Try again',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        SizedBox(
          height: canRetry ? 48 : 52,
          child: canRetry
              ? OutlinedButton.icon(
                  key: const Key('produce_error_retake'),
                  onPressed: onRetake,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Ft.blueSoft,
                    foregroundColor: Ft.ink,
                    side: BorderSide.none,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Ft.radiusSmall),
                    ),
                  ),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text(
                    'Retake',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                )
              : ElevatedButton.icon(
                  key: const Key('produce_error_retake'),
                  onPressed: onRetake,
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text(
                    'Retake',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
        ),
        if (onAddByHand != null)
          TextButton(
            key: const Key('produce_add_by_hand'),
            onPressed: onAddByHand,
            child: const Text('Add it by hand instead'),
          ),
      ],
    );
  }
}
