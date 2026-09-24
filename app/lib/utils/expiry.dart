import 'package:flutter/material.dart';

/// Number of days before expiry at which an item counts as "expiring soon".
///
/// Before this was extracted, fridge_screen used 3 and calendar_screen used 2,
/// so the same item could show orange on one screen and green on another.
const int kExpiringSoonDays = 3;

/// Sort key used for items whose expiry date is missing or unreadable, so that
/// they sort *after* every dated item instead of jumping to the top.
const int kUnknownExpirySortKey = 1 << 30;

/// Whole days from today until [expiration], or null when the date is missing
/// or cannot be parsed.
///
/// Both sides are normalised to midnight, so the answer does not depend on the
/// time of day the app happens to be open. Pass [now] to make tests
/// deterministic.
int? daysUntilExpiry(String? expiration, {DateTime? now}) {
  if (expiration == null || expiration.isEmpty) return null;

  final exp = DateTime.tryParse(expiration);
  if (exp == null) return null;

  final today = now ?? DateTime.now();
  final midnightToday = DateTime(today.year, today.month, today.day);
  final midnightExpiry = DateTime(exp.year, exp.month, exp.day);

  return midnightExpiry.difference(midnightToday).inDays;
}

/// Sort key for ordering an inventory list soonest-expiry-first.
/// Items with no usable date sort last.
int expirySortKey(String? expiration, {DateTime? now}) =>
    daysUntilExpiry(expiration, now: now) ?? kUnknownExpirySortKey;

/// Status colour for a given day count. Null (unknown date) is neutral grey
/// rather than red, so a scan that failed to read a date does not masquerade
/// as spoiled food.
Color expiryColor(int? days) {
  if (days == null) return Colors.grey;
  if (days <= 0) return Colors.red;
  if (days <= kExpiringSoonDays) return Colors.orange;
  return Colors.green;
}

/// Human-readable expiry label, e.g. "expires in 10 days".
String expiryLabel(int? days) {
  if (days == null) return 'Needs date';
  if (days < 0) return 'Expired';
  if (days == 0) return 'Expires today';
  if (days == 1) return 'Expires in 1 day';
  return 'Expires in $days days';
}
