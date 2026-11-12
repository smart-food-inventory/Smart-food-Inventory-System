import 'dart:math';

/// Letters and digits that can't be mixed up when read aloud or typed:
/// no 0/O and no 1/I/L.
const kInviteAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const kInviteLength = 6;

/// How long an invite code works.
const kInviteLifetime = Duration(hours: 24);

/// A fresh random invite code, e.g. "K7RM2Q".
String generateInviteCode([Random? random]) {
  final r = random ?? Random.secure();
  return List.generate(
    kInviteLength,
    (_) => kInviteAlphabet[r.nextInt(kInviteAlphabet.length)],
  ).join();
}

/// Cleans up what someone typed: case, spaces and dashes don't matter.
/// Returns null if it can't be a valid code.
String? normalizeInviteCode(String raw) {
  final code = raw.toUpperCase().replaceAll(RegExp(r'[\s\-]'), '');
  if (code.length != kInviteLength) return null;
  for (final ch in code.split('')) {
    if (!kInviteAlphabet.contains(ch)) return null;
  }
  return code;
}

/// "K7RM2Q" -> "K7R M2Q", easier to read out.
String formatInviteCode(String code) => code.length == kInviteLength
    ? '${code.substring(0, 3)} ${code.substring(3)}'
    : code;
