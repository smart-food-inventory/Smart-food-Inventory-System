import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';

import '../services/user_db.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  bool yearView = false;
  DateTime selectedDay = DateTime.now();
  DateTime focusedDay = DateTime.now();
  int viewYear = DateTime.now().year;

  Map<DateTime, List<Map>> buildEvents(Map data) {
    Map<DateTime, List<Map>> events = {};

    data.forEach((k, v) {
      final item = Map<String, dynamic>.from(v);
      final exp = DateTime.tryParse(item["expiration"] ?? "");

      if (exp != null) {
        final d = DateTime(exp.year, exp.month, exp.day);
        events.putIfAbsent(d, () => []).add(item);
      }
    });

    return events;
  }

  @override
  Widget build(BuildContext context) {
    final ref = userRef("fridge_items");

    return Scaffold(
      appBar: AppBar(
        title: const Text("📅 Calendar"),
        actions: [
          IconButton(
            icon: Icon(
              yearView ? Icons.calendar_today : Icons.calendar_view_month,
            ),
            onPressed: () => setState(() => yearView = !yearView),
          ),
        ],
      ),
      body: StreamBuilder(
        stream: ref.onValue,
        builder: (context, snapshot) {
          if (!snapshot.hasData)
            return const Center(child: CircularProgressIndicator());

          final data = snapshot.data!.snapshot.value;
          final map = data is Map
              ? Map<dynamic, dynamic>.from(data)
              : <dynamic, dynamic>{};
          final events = buildEvents(map);

          // *********** YEAR VIEW (With item "dots")
          if (yearView) {
            return Column(
              children: [
                // Year Navigation
                Padding(
                  padding: const EdgeInsets.all(15),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_left, size: 28),
                        onPressed: () {
                          setState(() => viewYear--);
                        },
                      ),
                      Text(
                        viewYear.toString(),
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.arrow_right, size: 28),
                        onPressed: () {
                          setState(() => viewYear++);
                        },
                      ),
                    ],
                  ),
                ),
                const Divider(),

                // 12 months grid
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.all(10),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3, // 3 months per row
                          childAspectRatio: 1,
                        ),
                    itemCount: 12,
                    itemBuilder: (context, monthIndex) {
                      final month = monthIndex + 1;
                      final monthName = [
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
                      ][monthIndex];

                      // Get days in this month that have events
                      final daysWithEvents = <int, List<Map>>{};
                      events.forEach((date, items) {
                        if (date.year == viewYear && date.month == month) {
                          daysWithEvents[date.day] = items;
                        }
                      });

                      // Get number of days in month
                      final daysInMonth = DateTime(viewYear, month + 1, 0).day;

                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            yearView = false;
                            focusedDay = DateTime(viewYear, month, 1);
                          });
                        },
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Month name
                                Text(
                                  monthName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 8),

                                // Days grid (7 columns for week)
                                Expanded(
                                  child: GridView.builder(
                                    gridDelegate:
                                        const SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: 7,
                                        ),
                                    itemCount: daysInMonth,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    itemBuilder: (context, dayIndex) {
                                      final day = dayIndex + 1;
                                      final hasEvent = daysWithEvents
                                          .containsKey(day);

                                      // Check if expired or expiring soon
                                      Color dotColor = Colors.transparent;
                                      if (hasEvent) {
                                        final now = DateTime.now();
                                        final expDate = DateTime(
                                          viewYear,
                                          month,
                                          day,
                                        );
                                        final daysLeft = expDate
                                            .difference(now)
                                            .inDays;

                                        if (daysLeft <= 0) {
                                          dotColor = Colors.red; // Expired
                                        } else if (daysLeft <= 2) {
                                          dotColor =
                                              Colors.orange; // Expiring soon
                                        } else {
                                          dotColor = Colors.green; // Safe
                                        }
                                      }

                                      return Center(
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Text(
                                              day.toString(),
                                              style: const TextStyle(
                                                fontSize: 10,
                                              ),
                                            ),
                                            if (hasEvent)
                                              Container(
                                                width: 6,
                                                height: 6,
                                                decoration: BoxDecoration(
                                                  color: dotColor,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),

                // Legend
                Padding(
                  padding: const EdgeInsets.all(15),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: Colors.green,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Text("Safe", style: TextStyle(fontSize: 12)),
                        ],
                      ),
                      Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: Colors.orange,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Text("Soon", style: TextStyle(fontSize: 12)),
                        ],
                      ),
                      Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Text("Expired", style: TextStyle(fontSize: 12)),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            );
          }

          // ********* Normal Month View *************
          final selectedEvents =
              events[DateTime(
                selectedDay.year,
                selectedDay.month,
                selectedDay.day,
              )] ??
              [];

          // Get only upcoming events (future dates)
          final now = DateTime.now();
          final upcoming =
              events.entries
                  .where(
                    (e) =>
                        e.key.isAfter(DateTime(now.year, now.month, now.day)),
                  )
                  .toList()
                ..sort((a, b) => a.key.compareTo(b.key));

          return Column(
            children: [
              TableCalendar(
                firstDay: DateTime.utc(2020),
                lastDay: DateTime.utc(2100),
                focusedDay: focusedDay,
                selectedDayPredicate: (day) => isSameDay(selectedDay, day),
                onDaySelected: (selected, focused) {
                  setState(() {
                    selectedDay = selected;
                    focusedDay = focused;
                  });
                },
                eventLoader: (day) =>
                    events[DateTime(day.year, day.month, day.day)] ?? [],
                calendarFormat: CalendarFormat.month,
                availableCalendarFormats: const {CalendarFormat.month: 'Month'},
              ),
              const SizedBox(height: 15),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 15),
                  children: [
                    const Text(
                      "Selected day:",
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    ...selectedEvents.map(
                      (item) => ListTile(
                        title: Text(item["name"]),
                        subtitle: Text(
                          "${item["fullness"]} | Exp: ${item["expiration"]}",
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      "Upcoming Expirations:",
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    ...upcoming.take(10).expand((entry) {
                      return entry.value.map(
                        (item) => ListTile(
                          title: Text(item["name"]),
                          subtitle: Text(
                            "${item["fullness"]} | Expires: ${entry.key.toString().split(' ')[0]}",
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
