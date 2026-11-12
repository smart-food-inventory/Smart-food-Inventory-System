import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';

import '../services/user_db.dart';
import '../theme/freshtrack.dart';
import '../utils/expiry.dart';
import '../utils/inventory.dart';
import '../widgets/freshtrack_chrome.dart';
import '../widgets/item_parts.dart';

/// Calendar of expiration dates. This widget only connects Firebase to
/// [CalendarView], which holds everything visible and is widget-tested
/// without a database.
class CalendarScreen extends StatelessWidget {
  const CalendarScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: StreamBuilder(
          stream: userRef('fridge_items').onValue,
          builder: (context, snapshot) {
            if (!snapshot.hasData && !snapshot.hasError) {
              return const Center(child: CircularProgressIndicator());
            }
            return CalendarView(
              items: itemsFromSnapshot(snapshot.data?.snapshot.value),
              imageFor: productPhoto,
            );
          },
        ),
      ),
    );
  }
}

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// "Thursday, November 12".
String longDate(DateTime d) =>
    '${_weekdays[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}';

/// "Nov 12".
String shortDate(DateTime d) =>
    '${_months[d.month - 1].substring(0, 3)} ${d.day}';

class CalendarView extends StatefulWidget {
  const CalendarView({super.key, required this.items, this.imageFor, this.now});

  final List<InventoryItem> items;
  final ItemImage? imageFor;
  final DateTime? now;

  @override
  State<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends State<CalendarView> {
  late DateTime _today = _dateOnly(widget.now ?? DateTime.now());
  late DateTime _selected = _today;
  late DateTime _focused = _today;
  bool _yearView = false;

  /// Items by the day they expire.
  Map<DateTime, List<InventoryItem>> get _byDay {
    final map = <DateTime, List<InventoryItem>>{};
    for (final item in widget.items) {
      final exp = DateTime.tryParse(item.expiration);
      if (exp == null) continue;
      map.putIfAbsent(_dateOnly(exp), () => []).add(item);
    }
    return map;
  }

  Color _dayColor(DateTime day) {
    final days = _dateOnly(day).difference(_today).inDays;
    if (days < 0) return Ft.danger;
    if (days <= kExpiringSoonDays) return Ft.amber;
    return Ft.green;
  }

  @override
  Widget build(BuildContext context) {
    _today = _dateOnly(widget.now ?? DateTime.now());
    final byDay = _byDay;
    final onSelected = sortBySoonest(
      byDay[_dateOnly(_selected)] ?? const [],
      now: widget.now,
    );
    final upcoming = sortBySoonest(widget.items, now: widget.now).where((i) {
      final days = i.daysLeft(now: widget.now);
      return days != null && days >= 0;
    }).toList();
    final undated = widget.items
        .where((i) => i.daysLeft(now: widget.now) == null)
        .length;

    final String subtitle;
    if (widget.items.isEmpty) {
      subtitle = 'Nothing in your fridge yet';
    } else if (upcoming.isEmpty) {
      subtitle = 'Nothing coming up';
    } else {
      final next = upcoming.first.daysLeft(now: widget.now)!;
      subtitle = next == 0
          ? 'Next expiry: today'
          : next == 1
          ? 'Next expiry: tomorrow'
          : 'Next expiry: in $next days';
    }

    return ListView(
      key: const Key('calendar_list'),
      padding: const EdgeInsets.only(left: 16, top: 8, right: 16, bottom: 24),
      children: [
        const FreshTrackTopBar(),
        const SizedBox(height: 20),
        FtPageTitle(
          title: 'Calendar',
          subtitle: subtitle,
          trailing: IconButton(
            key: const Key('calendar_toggle'),
            tooltip: _yearView ? 'Show the month' : 'Show the year',
            onPressed: () => setState(() => _yearView = !_yearView),
            icon: Icon(
              _yearView
                  ? Icons.calendar_view_month_outlined
                  : Icons.calendar_view_week_outlined,
              color: Ft.inkSoft,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.only(left: 8, right: 8, bottom: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: Ft.cardShadow,
          ),
          child: _yearView
              ? _YearGrid(
                  year: _focused.year,
                  byDay: byDay,
                  colorFor: _dayColor,
                  onYear: (y) =>
                      setState(() => _focused = DateTime(y, _focused.month)),
                  onMonth: (m) => setState(() {
                    _focused = DateTime(_focused.year, m);
                    _yearView = false;
                  }),
                )
              : TableCalendar<InventoryItem>(
                  firstDay: DateTime.utc(2020),
                  lastDay: DateTime.utc(2100),
                  focusedDay: _focused,
                  currentDay: _today,
                  selectedDayPredicate: (day) => isSameDay(_selected, day),
                  onDaySelected: (selected, focused) => setState(() {
                    _selected = _dateOnly(selected);
                    _focused = focused;
                  }),
                  onPageChanged: (focused) => _focused = focused,
                  eventLoader: (day) => byDay[_dateOnly(day)] ?? const [],
                  calendarFormat: CalendarFormat.month,
                  availableCalendarFormats: const {
                    CalendarFormat.month: 'Month',
                  },
                  rowHeight: 46,
                  daysOfWeekHeight: 28,
                  headerStyle: const HeaderStyle(
                    titleCentered: true,
                    formatButtonVisible: false,
                    titleTextStyle: TextStyle(
                      fontFamily: Ft.fontFamily,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Ft.ink,
                      letterSpacing: -0.2,
                    ),
                    leftChevronIcon: Icon(
                      Icons.chevron_left,
                      color: Ft.inkSoft,
                    ),
                    rightChevronIcon: Icon(
                      Icons.chevron_right,
                      color: Ft.inkSoft,
                    ),
                  ),
                  daysOfWeekStyle: const DaysOfWeekStyle(
                    weekdayStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Ft.muted,
                    ),
                    weekendStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Ft.muted,
                    ),
                  ),
                  calendarStyle: const CalendarStyle(
                    outsideDaysVisible: false,
                    defaultTextStyle: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Ft.ink,
                    ),
                    weekendTextStyle: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Ft.ink,
                    ),
                    selectedDecoration: BoxDecoration(
                      color: Ft.forest,
                      shape: BoxShape.circle,
                    ),
                    selectedTextStyle: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                    todayDecoration: BoxDecoration(
                      color: Ft.greenSoft,
                      shape: BoxShape.circle,
                    ),
                    todayTextStyle: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: Ft.greenDark,
                    ),
                  ),
                  calendarBuilders: CalendarBuilders(
                    markerBuilder: (context, day, events) {
                      if (events.isEmpty) return null;
                      return Positioned(
                        bottom: 3,
                        child: Container(
                          width: events.length > 1 ? 14 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: _dayColor(day),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
        const SizedBox(height: 10),
        const _Legend(),
        const SizedBox(height: 12),
        FtSectionTitle(
          title: isSameDay(_selected, _today)
              ? 'Today, ${shortDate(_selected)}'
              : longDate(_selected),
        ),
        if (onSelected.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Nothing expires on this day.',
              style: TextStyle(fontSize: 14, color: Ft.muted),
            ),
          )
        else
          for (final item in onSelected)
            ItemRow(
              key: ValueKey('day_${item.key}'),
              item: item,
              detail: '${typeLabel(item.type)} · ${item.fullnessText}',
              now: widget.now,
              imageFor: widget.imageFor,
            ),
        const SizedBox(height: 8),
        FtSectionTitle(
          title: 'Coming up',
          trailing: undated == 0
              ? null
              : Text(
                  '$undated without a date',
                  style: const TextStyle(fontSize: 12.5, color: Ft.muted),
                ),
        ),
        if (upcoming.isEmpty)
          const FtEmptyState(
            icon: Icons.event_available_outlined,
            title: 'Nothing coming up',
            message:
                'Items with an expiration date show up here, soonest first.',
          )
        else
          for (final item in upcoming.take(10))
            ItemRow(
              key: ValueKey('upcoming_${item.key}'),
              item: item,
              detail: longDate(DateTime.parse(item.expiration)),
              now: widget.now,
              imageFor: widget.imageFor,
            ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    Widget dot(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: Ft.muted,
          ),
        ),
      ],
    );
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 16,
      runSpacing: 4,
      children: [
        dot(Ft.danger, 'Expired'),
        dot(Ft.amber, 'Within $kExpiringSoonDays days'),
        dot(Ft.green, 'Later'),
      ],
    );
  }
}

/// The whole year at a glance: twelve months, each with one dot per day
/// that has something expiring. Tap a month to open it.
class _YearGrid extends StatelessWidget {
  const _YearGrid({
    required this.year,
    required this.byDay,
    required this.colorFor,
    required this.onYear,
    required this.onMonth,
  });

  final int year;
  final Map<DateTime, List<InventoryItem>> byDay;
  final Color Function(DateTime day) colorFor;
  final ValueChanged<int> onYear;
  final ValueChanged<int> onMonth;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              tooltip: 'Previous year',
              onPressed: () => onYear(year - 1),
              icon: const Icon(Icons.chevron_left, color: Ft.inkSoft),
            ),
            Text(
              '$year',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: Ft.ink,
              ),
            ),
            IconButton(
              tooltip: 'Next year',
              onPressed: () => onYear(year + 1),
              icon: const Icon(Icons.chevron_right, color: Ft.inkSoft),
            ),
          ],
        ),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 1.25,
          children: [
            for (var month = 1; month <= 12; month++)
              _MonthTile(
                key: ValueKey('month_$month'),
                name: _months[month - 1].substring(0, 3),
                days: [
                  for (final day in byDay.keys)
                    if (day.year == year && day.month == month) day,
                ]..sort(),
                colorFor: colorFor,
                onTap: () => onMonth(month),
              ),
          ],
        ),
      ],
    );
  }
}

class _MonthTile extends StatelessWidget {
  const _MonthTile({
    super.key,
    required this.name,
    required this.days,
    required this.colorFor,
    required this.onTap,
  });

  final String name;
  final List<DateTime> days;
  final Color Function(DateTime day) colorFor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label:
          '$name, ${days.isEmpty ? 'nothing expires' : '${days.length} '
                    '${days.length == 1 ? 'day' : 'days'} with expirations'}',
      excludeSemantics: true,
      child: Material(
        color: Ft.field,
        borderRadius: BorderRadius.circular(Ft.radiusSmall),
        child: InkWell(
          borderRadius: BorderRadius.circular(Ft.radiusSmall),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Ft.ink,
                  ),
                ),
                const Spacer(),
                Wrap(
                  spacing: 3,
                  runSpacing: 3,
                  children: [
                    for (final day in days.take(12))
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: colorFor(day),
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
