// FreshTrack fridge screen - settings.
//
// The Firebase web API key and database URL are public client identifiers
// (the same values the app commits in app/lib/firebase_options.dart), so this
// file is safe to commit. Nothing secret lives here: the screen signs in as
// its own anonymous device account and is linked to a household from the app.
#pragma once

// ---- Firebase (copied from app/lib/firebase_options.dart, "web") ----
#define FB_API_KEY  "AIzaSyAA-hTgcFBe89LT5eF8zbgttKWJoV9_uZY"
#define FB_DB_URL   "https://fridgeinventory-7a9b0-default-rtdb.firebaseio.com"

// What the QR code on the link screen contains. The app's "Link fridge"
// scanner looks for this prefix followed by the device id.
#define LINK_PREFIX "FRESHTRACK-LINK:"

// ---- Clock: used for "expires in N days". POSIX TZ string. ----
// US Central with daylight saving. Change if the fridge lives elsewhere.
#define TIMEZONE    "CST6CDT,M3.2.0,M11.1.0"

// ---- Timing ----
#define POLL_MS            4000UL   // how often the item list is refreshed
#define LINK_CHECK_MS      3000UL   // how often an unlinked screen checks for a link
#define OWNER_RECHECK_MS  60000UL   // how often a linked screen confirms it is still linked
#define UNDO_MS            5000UL   // how long "Eaten" can be undone

// Same threshold as the app (app/lib/utils/expiry.dart kExpiringSoonDays).
#define EXPIRING_SOON_DAYS 3
