// =====================================================================
//  FreshTrack fridge screen  (CrowPanel 7" ESP32-S3, 800x480)
//
//  Runs on its own - no PC, no display_server.py.
//    1. Joins WiFi (on-screen picker + keyboard, remembers up to 5 networks)
//    2. Signs in to Firebase as its own anonymous device account
//    3. Shows a QR code until a phone links it from the FreshTrack app
//    4. Shows that household's fridge_items, sorted by soonest expiry,
//       and lets you mark items Eaten or change how full they are
//
//  Arduino IDE settings (same as before):
//    Board: ESP32S3 Dev Module   PSRAM: OPI PSRAM   Partition: Huge APP
//    Flash: QIO 80MHz, 4MB       CPU: 240MHz         USB CDC on boot: Disabled
//  Libraries: LovyanGFX, ArduinoJson (v7)
//
//  Display, touch and WiFi-setup code comes from the EE team's
//  crowpanel_display sketch (unchanged where marked).
//
//  Settings menu: tap "Settings" (top right) or hold the top-left corner 2 s.
// =====================================================================

#include <Arduino.h>
#include <Wire.h>
#include <WiFi.h>
#include <HTTPClient.h>
#include <WiFiClientSecure.h>
#include <Preferences.h>
#include <LittleFS.h>
#include <ArduinoJson.h>
#include <time.h>
#include <vector>
#include <algorithm>
#include <LovyanGFX.hpp>
#include <lgfx/v1/platforms/esp32s3/Panel_RGB.hpp>
#include <lgfx/v1/platforms/esp32s3/Bus_RGB.hpp>

#include "config.h"

// ----------------------------------------------------------------- types
struct Key
{
  char label[8];
  int code;
  uint8_t w;
};

struct Item
{
  String key;
  String name;
  String expiration;   // "YYYY-MM-DD", "PENDING" or empty
  String fullness;     // e.g. "🌔 3/4"
  String type;         // "barcode", "produce", "leftovers"
  bool   hasDays;
  int    days;         // days until expiry (valid when hasDays)
};

// One 30-minute climate window kept for the header and the warm warning.
// Declared up here because the Arduino builder puts function prototypes
// (latestClimate() returns one) above the first function.
struct ClimPt
{
  uint32_t ts;
  float t;
  float h;
};

struct Hit
{
  int16_t x, y, w, h;
  uint8_t kind;
  int16_t idx;
};

struct Act
{
  uint8_t type;
  char key[48];
  char value[24];
  char body[320];
};

// ----------------------------------------------------------------- hardware
#define SCREEN_WIDTH  800
#define SCREEN_HEIGHT 480
#define TFT_BL 2

#define KB_Y 260
#define KB_H 220

#define TOUCH_SDA 19
#define TOUCH_SCL 20
#define TOUCH_RESET_GPIO 38

#define PCA9557_ADDR 0x18
#define PCA_OUTPUT   0x01
#define PCA_CONFIG   0x03

#define GT911_ADDR    0x5D
#define GT911_STATUS  0x814E
#define GT911_POINT_0 0x814F

// UART to the main terminal (kept alive for the next step: scans via the screen)
HardwareSerial MainESP32Serial(2);
#define MAIN_ESP32_RX 44
#define MAIN_ESP32_TX 43
String uartMessage = "";
uint32_t lastHeartbeatReceived = 0;
String pendingScan = "";          // barcode received from the main terminal, not handled yet
String pendingDate = "";      // "YYYY-MM-DD" or "NONE" from the camera, not handled yet
String pendingDateCode = "";  // barcode that date belongs to
String pendingProduce = "";   // PRODUCE:<json> from the main terminal, not handled yet
bool addCheckingProduce = false;  // waiting for the produce check
uint32_t produceAskedAt = 0;
#define PRODUCE_TIMEOUT_MS 30000UL  // without a PRODUCE_BUSY from the main terminal
bool dateBusySeen = false;    // main terminal started reading a date
volatile uint8_t snapReply = 0;  // camera page: 1 = SNAP_OK, 2 = SNAP_FAIL
bool addReadingDate = false;  // waiting for the main terminal's camera
uint32_t dateAskedAt = 0;
#define DATE_TIMEOUT_MS 80000UL
#define SNAP_TIMEOUT_MS 20000UL       // Take photo: SNAP_OK and the download

// ----------------------------------------------------------------- colours
// FreshTrack palette (app/lib/theme/freshtrack.dart)
static const uint32_t C_BG         = 0xF3F5FB;
static const uint32_t C_CARD       = 0xFFFFFF;
static const uint32_t C_GREEN      = 0x12A45C;
static const uint32_t C_GREEN_DARK = 0x0E7A45;
static const uint32_t C_GREEN_SOFT = 0xE3F1EA;
static const uint32_t C_INK        = 0x0F172A;
static const uint32_t C_INK_SOFT   = 0x475467;
static const uint32_t C_MUTED      = 0x7B8598;
static const uint32_t C_MUTED_LT   = 0xAAB2C2;
static const uint32_t C_BORDER     = 0xE3E8F2;
static const uint32_t C_BORDER_SFT = 0xEDF0F7;
static const uint32_t C_FIELD      = 0xF1F4FA;
static const uint32_t C_WARN       = 0xB4541A;
static const uint32_t C_WARN_SOFT  = 0xFCEAD8;
static const uint32_t C_DANGER     = 0xD92D20;
static const uint32_t C_DANGER_SFT = 0xFDE7E5;

// ================================================================= display
// (unchanged from crowpanel_display - LEAVE the timings alone)
class LGFX : public lgfx::LGFX_Device
{
public:
  lgfx::Bus_RGB _bus;
  lgfx::Panel_RGB _panel;

  LGFX()
  {
    auto busConfig = _bus.config();
    busConfig.panel = &_panel;

    const int8_t dataPins[16] =
    {
      15, 7, 6, 5, 4, 9, 46, 3,
      8, 16, 1, 14, 21, 47, 48, 45
    };
    memcpy(busConfig.pin_data, dataPins, sizeof(dataPins));

    busConfig.pin_henable = 41;
    busConfig.pin_vsync = 40;
    busConfig.pin_hsync = 39;
    busConfig.pin_pclk = 0;

    busConfig.freq_write = 14000000;

    busConfig.hsync_polarity = 0;
    busConfig.hsync_front_porch = 40;
    busConfig.hsync_pulse_width = 48;
    busConfig.hsync_back_porch = 40;

    busConfig.vsync_polarity = 0;
    busConfig.vsync_front_porch = 1;
    busConfig.vsync_pulse_width = 31;
    busConfig.vsync_back_porch = 13;

    busConfig.pclk_active_neg = 1;
    busConfig.de_idle_high = 0;
    busConfig.pclk_idle_high = 0;

    _bus.config(busConfig);

    auto panelConfig = _panel.config();
    panelConfig.memory_width = SCREEN_WIDTH;
    panelConfig.memory_height = SCREEN_HEIGHT;
    panelConfig.panel_width = SCREEN_WIDTH;
    panelConfig.panel_height = SCREEN_HEIGHT;
    _panel.config(panelConfig);
    _panel.setBus(&_bus);

    setPanel(&_panel);
  }
};

LGFX lcd;
LGFX_Sprite canvas(&lcd);   // full-screen back buffer in PSRAM (no flicker)

// ================================================================= touch
// (unchanged from crowpanel_display)
uint8_t pcaOutputState = 0xFF;

bool i2cWrite8(uint8_t address, uint8_t reg, uint8_t value)
{
  Wire.beginTransmission(address);
  Wire.write(reg);
  Wire.write(value);
  return Wire.endTransmission() == 0;
}

bool i2cWrite16(uint8_t address, uint16_t reg, uint8_t value)
{
  Wire.beginTransmission(address);
  Wire.write((uint8_t)(reg >> 8));
  Wire.write((uint8_t)(reg & 0xFF));
  Wire.write(value);
  return Wire.endTransmission() == 0;
}

bool i2cReadBlock(uint8_t address, uint16_t reg, uint8_t *buffer, uint8_t length)
{
  Wire.beginTransmission(address);
  Wire.write((uint8_t)(reg >> 8));
  Wire.write((uint8_t)(reg & 0xFF));
  if (Wire.endTransmission(false) != 0) return false;

  uint8_t received = Wire.requestFrom(address, length);
  if (received != length) {
    while (Wire.available()) Wire.read();
    return false;
  }
  for (uint8_t i = 0; i < length; i++) buffer[i] = Wire.read();
  return true;
}

bool pcaWriteOutput(uint8_t value)
{
  pcaOutputState = value;
  return i2cWrite8(PCA9557_ADDR, PCA_OUTPUT, value);
}

bool pcaSetIO(uint8_t io, bool high)
{
  if (high) pcaOutputState |= (uint8_t)(1U << io);
  else      pcaOutputState &= (uint8_t)~(1U << io);
  return pcaWriteOutput(pcaOutputState);
}

bool pcaSetInput(uint8_t io)
{
  uint8_t config = 0xFC;
  if (io == 0) config |= 0x01;
  if (io == 1) config |= 0x02;
  return i2cWrite8(PCA9557_ADDR, PCA_CONFIG, config);
}

bool initializeTouchHardware()
{
  Wire.beginTransmission(PCA9557_ADDR);
  if (Wire.endTransmission() != 0) { Serial.println("ERROR: PCA9557 not found"); return false; }
  if (!i2cWrite8(PCA9557_ADDR, PCA_CONFIG, 0xFC)) return false;
  if (!pcaWriteOutput(0xFC)) return false;
  delay(30);
  if (!pcaSetIO(0, true)) return false;
  delay(100);
  if (!pcaSetInput(1)) return false;

  pinMode(TOUCH_RESET_GPIO, OUTPUT);
  digitalWrite(TOUCH_RESET_GPIO, LOW);
  delay(30);
  digitalWrite(TOUCH_RESET_GPIO, HIGH);
  delay(1000);
  return true;
}

bool gt911Present()
{
  Wire.beginTransmission(GT911_ADDR);
  return Wire.endTransmission() == 0;
}

bool readTouch(uint16_t &x, uint16_t &y, uint8_t &contacts, uint8_t &status)
{
  uint8_t data[7];

  if (!i2cReadBlock(GT911_ADDR, GT911_STATUS, &status, 1)) return false;

  if ((status & 0x80) == 0) { contacts = 0; return false; }

  contacts = status & 0x0F;
  if (contacts == 0 || contacts > 5) {
    i2cWrite16(GT911_ADDR, GT911_STATUS, 0);
    return false;
  }

  if (!i2cReadBlock(GT911_ADDR, GT911_POINT_0, data, 7)) {
    i2cWrite16(GT911_ADDR, GT911_STATUS, 0);
    return false;
  }

  x = data[1] | ((uint16_t)data[2] << 8);
  y = data[3] | ((uint16_t)data[4] << 8);

  i2cWrite16(GT911_ADDR, GT911_STATUS, 0);

  if (x >= SCREEN_WIDTH || y >= SCREEN_HEIGHT) return false;
  return true;
}

bool touchNow(uint16_t &x, uint16_t &y)
{
  uint8_t c = 0, s = 0;
  return readTouch(x, y, c, s);
}

// ================================================================= UART
// Climate windows from the main terminal ("CLIMATE:<csv>"). One slot: the
// terminal sends the next window only after we answer CLIMATE_OK.
#define CLIMATE_KEEP_SEC (14UL * 24UL * 3600UL)   // older windows are deleted
String climateJson = "";               // window waiting to be saved (guarded by dataMutex)
uint32_t climateTs = 0;                // its window start, 0 = slot empty
volatile uint32_t climateAckTs = 0;    // saved: tell the terminal from the UI loop

void queueClimate(const String &csv);

// System 2's battery, forwarded by the main terminal ("BATT:<volts>") after
// each sensor packet. Shown in the header and saved for the app.
extern bool needRedraw;
bool statsOpen = false;                // Stats page instead of the home page
int  statsTab = 0;                     // 0 Fridge, 1 Food
int  statsPage = 0;                    // Food tab: page of the days-left bars
volatile float battVolts = -1;         // -1 = never heard
volatile uint32_t battAtMs = 0;        // millis() of the last report
#define BATT_STALE_MS (15UL * 60UL * 1000UL)   // hide it after 15 min of silence
#define BATT_LOW_PCT 20

// Rough charge of one Li-ion cell from its voltage (resting, no load).
int battPercent(float v)
{
  static const float V[] = {3.30f, 3.40f, 3.50f, 3.60f, 3.70f, 3.80f, 3.90f, 4.00f, 4.10f, 4.20f};
  static const int   P[] = {0,     5,     10,    20,    35,    50,    65,    80,    90,    100};
  if (v <= V[0]) return 0;
  for (int i = 1; i < 10; i++)
    if (v <= V[i]) return P[i - 1] + (int)lroundf((v - V[i - 1]) / (V[i] - V[i - 1]) * (P[i] - P[i - 1]));
  return 100;
}

bool battKnown() { return battVolts >= 0 && millis() - battAtMs < BATT_STALE_MS; }

// System 2's latest single reading ("LIVE:t,h,p,g": C, %, hPa, kOhm), sent by
// the main terminal after every packet. The 30-minute averages are separate.
float liveT = 0, liveH = 0, liveP = 0, liveG = 0;
uint32_t liveAtMs = 0;                 // 0 = never
#define LIVE_STALE_MS (15UL * 60UL * 1000UL)
bool liveKnown() { return liveAtMs && millis() - liveAtMs < LIVE_STALE_MS; }

void handleUART()
{
  if (climateAckTs) {
    uint32_t ts = climateAckTs;
    climateAckTs = 0;
    MainESP32Serial.println("CLIMATE_OK:" + String((unsigned long)ts));
  }
  while (MainESP32Serial.available()) {
    char c = MainESP32Serial.read();
    if (c == '\n' || c == '\r') {
      if (uartMessage.length() > 0) {
        if (uartMessage == "MAIN_HEARTBEAT" || uartMessage == "ACK") {
          lastHeartbeatReceived = millis();
        } else if (uartMessage == "DATE_BUSY") {
          lastHeartbeatReceived = millis();
          dateBusySeen = true;
          dateAskedAt = millis();   // still working on it
        } else if (uartMessage.startsWith("DATE:")) {
          int sep = uartMessage.indexOf(':', 5);
          if (sep > 0) {
            pendingDateCode = uartMessage.substring(5, sep);
            pendingDate = uartMessage.substring(sep + 1);
            pendingDate.trim();
          }
          lastHeartbeatReceived = millis();
        } else if (uartMessage == "PRODUCE_BUSY") {
          lastHeartbeatReceived = millis();
          produceAskedAt = millis();          // still working on it
        } else if (uartMessage.startsWith("PRODUCE:")) {
          lastHeartbeatReceived = millis();
          pendingProduce = uartMessage.substring(8);
        } else if (uartMessage == "SNAP_OK" || uartMessage == "SNAP_FAIL") {
          lastHeartbeatReceived = millis();
          snapReply = (uartMessage == "SNAP_OK") ? 1 : 2;
        } else if (uartMessage.startsWith("MAINIP:")) {
          lastHeartbeatReceived = millis();
          setMainIp(uartMessage.substring(7));
        } else if (uartMessage.startsWith("CLIMATE:")) {
          lastHeartbeatReceived = millis();
          queueClimate(uartMessage.substring(8));
        } else if (uartMessage.startsWith("LIVE:")) {
          lastHeartbeatReceived = millis();
          float v[4];
          int n = 0, from = 5;
          while (n < 4) {
            int c = uartMessage.indexOf(',', from);
            v[n++] = (c < 0 ? uartMessage.substring(from) : uartMessage.substring(from, c)).toFloat();
            if (c < 0) break;
            from = c + 1;
          }
          if (n == 4 && v[0] > -40 && v[0] < 85) {
            liveT = v[0]; liveH = v[1]; liveP = v[2]; liveG = v[3];
            bool first = !liveKnown();
            liveAtMs = millis();
            if (first || statsOpen) needRedraw = true;
          }
        } else if (uartMessage.startsWith("BATT:")) {
          lastHeartbeatReceived = millis();
          float v = uartMessage.substring(5).toFloat();
          if (v > 2.5f && v < 4.6f) {
            int before = battKnown() ? battPercent(battVolts) : -1;
            battVolts = v;
            battAtMs = millis();
            if (battPercent(v) != before) needRedraw = true;
          }
        } else if (uartMessage == "WIFI?") {
          // The main terminal has no Wi-Fi: hand it the network this screen is on.
          lastHeartbeatReceived = millis();
          if (WiFi.status() == WL_CONNECTED) {
            auto hex = [](const String &v) {
              static const char *d = "0123456789abcdef";
              String o;
              for (unsigned i = 0; i < v.length(); i++) {
                uint8_t b = (uint8_t)v[i];
                o += d[b >> 4];
                o += d[b & 15];
              }
              return o;
            };
            MainESP32Serial.println("WIFI:" + hex(WiFi.SSID()) + ":" + hex(WiFi.psk()));
          }
        } else if (uartMessage.startsWith("SCAN:")) {
          String code = uartMessage.substring(5);
          code.trim();
          bool digits = code.length() >= 6 && code.length() <= 14;
          for (unsigned i = 0; i < code.length() && digits; i++) digits = isDigit(code[i]);
          if (digits) {
            pendingScan = code;
            lastHeartbeatReceived = millis();
            MainESP32Serial.println("SCAN_OK");
          }
        }
        uartMessage = "";
      }
    } else if (c >= 32 && c <= 126) {
      uartMessage += c;
      // Only the produce answer (JSON) is long.
      if (uartMessage.length() > (uartMessage.startsWith("PRODUCE:") ? 2500u : 100u)) uartMessage = "";
    }
  }
}

// ================================================================= shared state
// The network task (core 0) owns Firebase; the UI (loop, core 1) owns the screen.
// They only share the variables below.
enum NetState : uint8_t {
  NS_STARTING = 0,   // nothing yet
  NS_NO_WIFI,        // WiFi down
  NS_AUTH_ERROR,     // could not sign in (netMessage says why)
  NS_UNLINKED,       // signed in, waiting for the app to link this fridge
  NS_LINKED          // showing a household's items
};

#define ACT_DELETE   1
#define ACT_FULLNESS 2
#define ACT_UNLINK   3
#define ACT_ADD      4
#define ACT_LOOKUP   5

volatile NetState netState = NS_STARTING;
volatile bool     netPaused = false;
volatile bool     netIdle   = false;
volatile uint32_t dataVersion = 0;     // bumps whenever items or state change
volatile uint32_t lastSyncMs = 0;
volatile bool     lastSyncOk = false;

SemaphoreHandle_t dataMutex;
QueueHandle_t     actQueue;

String deviceUid = "";                 // this screen's anonymous Firebase uid
String ownerUid  = "";                 // the household it is linked to
String netMessage = "";
std::vector<Item> sharedItems;         // guarded by dataMutex
String lookupCode = "";                // barcode of the last product lookup (guarded)
String lookupName = "";                // "" = not found
uint8_t *lookupImg = nullptr;          // product photo (JPEG, PSRAM), handed to the UI
size_t   lookupImgLen = 0;
bool   lookupDone = false;
String addError = "";                  // last "could not save" message (guarded)

Preferences prefs;

void bumpVersion() { dataVersion = dataVersion + 1; }

void setNetState(NetState s, const String &msg = "")
{
  xSemaphoreTake(dataMutex, portMAX_DELAY);
  bool changed = (netState != s) || (netMessage != msg);
  netState = s;
  netMessage = msg;
  xSemaphoreGive(dataMutex);
  if (changed) bumpVersion();
}

void postAct(uint8_t type, const String &key, const String &value, const String &body = "")
{
  static Act a;                       // big: keep it off the stack
  memset(&a, 0, sizeof(a));
  a.type = type;
  strncpy(a.key, key.c_str(), sizeof(a.key) - 1);
  strncpy(a.value, value.c_str(), sizeof(a.value) - 1);
  strncpy(a.body, body.c_str(), sizeof(a.body) - 1);
  xQueueSend(actQueue, &a, 0);
}

// ================================================================= dates
long daysFromCivil(int y, unsigned m, unsigned d)
{
  y -= m <= 2;
  const long era = (y >= 0 ? y : y - 399) / 400;
  const unsigned yoe = (unsigned)(y - era * 400);
  const unsigned doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  const unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  return era * 146097 + (long)doe - 719468;
}

// inverse of daysFromCivil
void civilFromDays(long z, int &y, unsigned &m, unsigned &d)
{
  z += 719468;
  const long era = (z >= 0 ? z : z - 146096) / 146097;
  const unsigned doe = (unsigned)(z - era * 146097);
  const unsigned yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
  y = (int)yoe + era * 400;
  const unsigned doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
  const unsigned mp = (5 * doy + 2) / 153;
  d = doy - (153 * mp + 2) / 5 + 1;
  m = mp < 10 ? mp + 3 : mp - 9;
  y += (m <= 2);
}

bool clockReady()
{
  time_t now = time(nullptr);
  struct tm t;
  localtime_r(&now, &t);
  return t.tm_year + 1900 >= 2024;
}

long todayDayNumber()
{
  time_t now = time(nullptr);
  struct tm t;
  localtime_r(&now, &t);
  return daysFromCivil(t.tm_year + 1900, t.tm_mon + 1, t.tm_mday);
}

// Same rules as the app's daysUntilExpiry(): "YYYY-MM-DD", anything else is unknown.
bool daysUntil(const String &iso, int &days)
{
  if (iso.length() < 10) return false;
  for (int i = 0; i < 10; i++) {
    char c = iso[i];
    if (i == 4 || i == 7) { if (c != '-') return false; }
    else if (c < '0' || c > '9') return false;
  }
  int y = iso.substring(0, 4).toInt();
  int m = iso.substring(5, 7).toInt();
  int d = iso.substring(8, 10).toInt();
  if (m < 1 || m > 12 || d < 1 || d > 31) return false;
  if (!clockReady()) return false;
  days = (int)(daysFromCivil(y, m, d) - todayDayNumber());
  return true;
}

// ---- wording copied from app/lib/utils/inventory.dart and expiry.dart ----
String pillText(const Item &it)
{
  if (!it.hasDays) return "No date";
  if (it.days < 0) return "Expired";
  if (it.days == 0) return "Today!";
  if (it.days == 1) return "Tomorrow";
  return String(it.days) + " days";
}

String expiryLabel(const Item &it)
{
  if (!it.hasDays) return "Needs date";
  if (it.days < 0) return "Expired";
  if (it.days == 0) return "Expires today";
  if (it.days == 1) return "Expires in 1 day";
  return "Expires in " + String(it.days) + " days";
}

// "YYYY-MM-DD" for today + offset days
String isoInDays(int offset)
{
  int y; unsigned m, d;
  civilFromDays(todayDayNumber() + offset, y, m, d);
  char buf[12];
  snprintf(buf, sizeof(buf), "%04d-%02u-%02u", y, m, d);
  return String(buf);
}

// "Sat, Oct 17" for today + offset days
String prettyInDays(int offset)
{
  static const char *DAYS[] = {"Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"};   // day 0 = 1970-01-01 (Thu)
  static const char *MONTHS[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                 "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
  long n = todayDayNumber() + offset;
  int y; unsigned m, d;
  civilFromDays(n, y, m, d);
  long wd = ((n % 7) + 7) % 7;
  return String(DAYS[wd]) + ", " + MONTHS[m - 1] + " " + String((int)d);
}

bool needsAttention(const Item &it)
{
  return !it.hasDays || it.days <= EXPIRING_SOON_DAYS;
}

void statusColors(const Item &it, uint32_t &fg, uint32_t &bg)
{
  if (!it.hasDays)                       { fg = C_MUTED;      bg = C_BORDER_SFT; }
  else if (it.days <= 0)                 { fg = C_DANGER;     bg = C_DANGER_SFT; }
  else if (it.days <= EXPIRING_SOON_DAYS){ fg = C_WARN;       bg = C_WARN_SOFT;  }
  else                                   { fg = C_GREEN_DARK; bg = C_GREEN_SOFT; }
}

String typeLabel(const String &type)
{
  if (type == "produce")   return "Produce";
  if (type == "leftovers") return "Leftovers";
  if (type == "barcode")   return "Packaged";
  return "Item";
}

// "🌔 3/4" -> "3/4"
String fullnessText(const String &f)
{
  int sp = f.indexOf(' ');
  return sp >= 0 ? f.substring(sp + 1) : f;
}

float fullnessLevel(const String &f)
{
  if (f.indexOf("3/4") >= 0) return 0.75f;
  if (f.indexOf("1/2") >= 0) return 0.5f;
  if (f.indexOf("1/4") >= 0) return 0.25f;
  if (f.indexOf("Empty") >= 0 || f.indexOf("Expired") >= 0) return 0.05f;
  return 1.0f;
}

// Same five values the app stores (app/lib/screens/fridge_screen.dart).
const char *FULLNESS_VALUES[5] = {"\xF0\x9F\x8C\x95 Full", "\xF0\x9F\x8C\x94 3/4", "\xF0\x9F\x8C\x93 1/2", "\xF0\x9F\x8C\x92 1/4", "\xF0\x9F\x8C\x91 Empty"};
const char *FULLNESS_LABELS[5] = {"Full", "3/4", "1/2", "1/4", "Empty"};

void computeDays(std::vector<Item> &items)
{
  for (auto &it : items) it.hasDays = daysUntil(it.expiration, it.days);
}

// Soonest first, unknown dates last, then by name (app: sortBySoonest).
void sortBySoonest(std::vector<Item> &items)
{
  std::sort(items.begin(), items.end(), [](const Item &a, const Item &b) {
    long ka = a.hasDays ? a.days : (1L << 30);
    long kb = b.hasDays ? b.days : (1L << 30);
    if (ka != kb) return ka < kb;
    String na = a.name; na.toLowerCase();
    String nb = b.name; nb.toLowerCase();
    return na < nb;
  });
}

// ================================================================= Firebase (network task only)
WiFiClientSecure dbClient;
HTTPClient dbHttp;
bool dbClientReady = false;
int  lastDbCode = 0;

String idToken = "";
String refreshToken = "";
uint32_t idTokenTime = 0;

void saveAuth()
{
  prefs.begin("fb", false);
  prefs.putString("rt", refreshToken);
  prefs.putString("uid", deviceUid);
  prefs.end();
}

void loadAuth()
{
  prefs.begin("fb", true);
  refreshToken = prefs.getString("rt", "");
  deviceUid = prefs.getString("uid", "");
  prefs.end();
}

void wipeAuth()
{
  prefs.begin("fb", false);
  prefs.remove("rt");
  prefs.remove("uid");
  prefs.end();
  refreshToken = "";
  idToken = "";
  deviceUid = "";
}

// POST to a Google auth endpoint. Returns the HTTP code (<=0 on network error).
int authPost(const String &url, const String &body, const char *contentType, String &resp)
{
  WiFiClientSecure c;
  c.setInsecure();
  HTTPClient h;
  if (!h.begin(c, url)) return -1;
  h.setTimeout(10000);
  h.addHeader("Content-Type", contentType);
  int code = h.POST(body);
  resp = (code > 0) ? h.getString() : "";
  h.end();
  return code;
}

String jsonErrorMessage(const String &resp)
{
  JsonDocument d;
  if (deserializeJson(d, resp)) return "";
  const char *m = d["error"]["message"] | "";
  return String(m);
}

// Creates a brand-new anonymous device account.
// 1 = ok, 0 = network problem (retry), -1 = Firebase refused (message set)
int signUpAnonymous()
{
  String resp;
  int code = authPost(String("https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=") + FB_API_KEY,
                      "{\"returnSecureToken\":true}", "application/json", resp);
  if (code <= 0) return 0;
  if (code != 200) {
    String err = jsonErrorMessage(resp);
    Serial.printf("[AUTH] signUp HTTP %d %s\n", code, err.c_str());
    if (err == "ADMIN_ONLY_OPERATION" || err.startsWith("OPERATION_NOT_ALLOWED"))
      setNetState(NS_AUTH_ERROR, "Turn on Anonymous sign-in in the Firebase console");
    else
      setNetState(NS_AUTH_ERROR, "Firebase sign-in failed: " + (err.length() ? err : String(code)));
    return -1;
  }
  JsonDocument d;
  if (deserializeJson(d, resp)) return 0;
  idToken      = (const char *)(d["idToken"] | "");
  refreshToken = (const char *)(d["refreshToken"] | "");
  deviceUid    = (const char *)(d["localId"] | "");
  if (!idToken.length() || !refreshToken.length() || !deviceUid.length()) return 0;
  idTokenTime = millis();
  saveAuth();
  Serial.printf("[AUTH] new device account %s\n", deviceUid.c_str());
  return 1;
}

// Swaps the saved refresh token for a fresh id token.
// 1 = ok, 0 = network problem, -1 = token no longer valid
int refreshIdToken()
{
  String resp;
  int code = authPost(String("https://securetoken.googleapis.com/v1/token?key=") + FB_API_KEY,
                      "grant_type=refresh_token&refresh_token=" + refreshToken,
                      "application/x-www-form-urlencoded", resp);
  if (code <= 0) return 0;
  if (code != 200) {
    String err = jsonErrorMessage(resp);
    Serial.printf("[AUTH] refresh HTTP %d %s\n", code, err.c_str());
    if (code == 400 || code == 401 || code == 403) return -1;
    return 0;
  }
  JsonDocument d;
  if (deserializeJson(d, resp)) return 0;
  idToken = (const char *)(d["id_token"] | "");
  String rt = (const char *)(d["refresh_token"] | "");
  String uid = (const char *)(d["user_id"] | "");
  if (!idToken.length()) return 0;
  if (rt.length() && rt != refreshToken) { refreshToken = rt; saveAuth(); }
  if (uid.length() && uid != deviceUid)  { deviceUid = uid;   saveAuth(); }
  idTokenTime = millis();
  return 1;
}

// Makes sure we hold a valid id token (refreshes every 50 min).
bool ensureSignedIn()
{
  if (idToken.length() && millis() - idTokenTime < 50UL * 60UL * 1000UL) return true;

  if (refreshToken.length()) {
    int r = refreshIdToken();
    if (r == 1) return true;
    if (r == 0) return false;
    Serial.println("[AUTH] saved device account is gone - creating a new one");
    wipeAuth();
  }
  return signUpAnonymous() == 1;
}

// One request to the Realtime Database. path like "/users/x/fridge_items".
int dbRequest(const char *method, const String &path, const String &body, String *out)
{
  if (!dbClientReady) { dbClient.setInsecure(); dbClientReady = true; }
  String url = String(FB_DB_URL) + path + ".json?auth=" + idToken;
  if (!dbHttp.begin(dbClient, url)) return -2;
  dbHttp.setReuse(true);
  dbHttp.setTimeout(8000);
  if (body.length()) dbHttp.addHeader("Content-Type", "application/json");
  int code = dbHttp.sendRequest(method, body);
  lastDbCode = code;
  String resp = (code > 0) ? dbHttp.getString() : "";
  dbHttp.end();
  if (out) *out = resp;
  if (code == 401) idToken = "";          // expired or not allowed: refresh next time
  return code;
}

// Is this screen linked? Reads devices/<me>/owner. 1 = yes, 0 = no, -1 = error
int readOwner(String &owner)
{
  String resp;
  int code = dbRequest("GET", "/devices/" + deviceUid + "/owner", "", &resp);
  if (code != 200) return -1;
  resp.trim();
  if (resp == "null" || resp.length() < 3) { owner = ""; return 0; }
  JsonDocument d;
  if (deserializeJson(d, resp)) return -1;
  owner = (const char *)(d.as<const char *>() ? d.as<const char *>() : "");
  return owner.length() ? 1 : 0;
}

// Takes one climate window from the terminal: ts,t,tx,tn,h,hx,p,g,n
// ---- fridge conditions shown on the screen ----
// The last few 30-minute windows (newest last), kept on the screen so the
// header can show the temperature and the home page can warn when it runs warm.
// UI thread only (filled from handleUART).
#define FRIDGE_SAFE_MAX_C 4.4f            // 40 F, the USDA limit (same as the app)
#define CLIM_KEEP 48                       // 24 h of 30-minute windows
ClimPt climPts[CLIM_KEEP];
int    climN = 0;
extern bool needRedraw;

void rememberClimate(uint32_t ts, float t, float h)
{
  for (int i = 0; i < climN; i++) if (climPts[i].ts == ts) return;   // sent again
  if (climN == CLIM_KEEP) {
    if (ts < climPts[0].ts) return;                                  // older than all
    for (int i = 1; i < climN; i++) climPts[i - 1] = climPts[i];
    climN--;
  }
  int at = climN;
  while (at > 0 && climPts[at - 1].ts > ts) { climPts[at] = climPts[at - 1]; at--; }
  climPts[at] = {ts, t, h};
  climN++;
  needRedraw = true;
}

// The newest window, if it is from the last 2 hours.
const ClimPt *latestClimate()
{
  if (!climN) return nullptr;
  time_t now = time(nullptr);
  if (now > 1700000000 && (uint32_t)now - climPts[climN - 1].ts > 2 * 3600) return nullptr;
  return &climPts[climN - 1];
}

// Minutes the fridge has been above 40 F, counting back from the newest
// window over back-to-back warm windows. 0 when it is fine now.
int warmMinutes()
{
  if (!latestClimate()) return 0;
  int n = 0;
  for (int i = climN - 1; i >= 0; i--) {
    if (climPts[i].t <= FRIDGE_SAFE_MAX_C) break;
    if (i < climN - 1 && climPts[i + 1].ts - climPts[i].ts > 1800 + 300) break;   // a gap
    n++;
  }
  return n * 30;
}

int toF(float c) { return (int)lroundf(c * 9.0f / 5.0f + 32.0f); }

void queueClimate(const String &csv)
{
  float v[9];
  int n = 0, from = 0;
  while (n < 9) {
    int c = csv.indexOf(',', from);
    String part = (c < 0) ? csv.substring(from) : csv.substring(from, c);
    if (!part.length()) return;
    v[n++] = part.toFloat();
    if (c < 0) break;
    from = c + 1;
  }
  if (n != 9) return;
  uint32_t ts = (uint32_t)strtoul(csv.c_str(), nullptr, 10);
  if (ts < 1700000000UL) return;
  rememberClimate(ts, v[1], v[4]);

  char buf[160];
  snprintf(buf, sizeof(buf),
           "{\"ts\":%lu,\"t\":%.2f,\"tx\":%.2f,\"tn\":%.2f,\"h\":%.1f,\"hx\":%.1f,\"p\":%.1f,\"g\":%.1f,\"n\":%d}",
           (unsigned long)ts, v[1], v[2], v[3], v[4], v[5], v[6], v[7], (int)v[8]);

  xSemaphoreTake(dataMutex, portMAX_DELAY);
  if (climateTs == 0) {                // slot busy: the terminal sends it again
    climateJson = String(buf);
    climateTs = ts;
  }
  xSemaphoreGive(dataMutex);
}

// Last 24 h of windows, read from Firebase when the screen links (so the
// graph isn't empty after a restart). Net task fills it, UI thread takes it.
struct ClimLoad { uint32_t ts; float t, h; };
ClimLoad climLoad[CLIM_KEEP];
int climLoadN = 0;                     // guarded by dataMutex
bool climLoadReady = false;

void loadClimateHistory()
{
  static uint32_t lastLoad = 0;
  if (lastLoad && millis() - lastLoad < 6UL * 3600UL * 1000UL) return;   // once, then every 6 h
  if (!dbClientReady) { dbClient.setInsecure(); dbClientReady = true; }
  String url = String(FB_DB_URL) + "/users/" + ownerUid +
               "/climate/history.json?orderBy=%22%24key%22&limitToLast=48&auth=" + idToken;
  if (!dbHttp.begin(dbClient, url)) return;
  dbHttp.setReuse(true);
  dbHttp.setTimeout(8000);
  int code = dbHttp.GET();
  String resp = code == 200 ? dbHttp.getString() : "";
  dbHttp.end();
  lastLoad = millis();
  Serial.printf("[CLIMATE] history load -> %d\n", code);
  if (code != 200) {
    if (code == 401) idToken = "";
    lastLoad = millis() - 6UL * 3600UL * 1000UL + 60000UL;   // try again in a minute
    return;
  }
  JsonDocument d;
  if (deserializeJson(d, resp) || !d.is<JsonObject>()) return;
  xSemaphoreTake(dataMutex, portMAX_DELAY);
  climLoadN = 0;
  for (JsonPair kv : d.as<JsonObject>()) {
    if (climLoadN >= CLIM_KEEP) break;
    JsonObject w = kv.value().as<JsonObject>();
    if (w.isNull() || !w["t"].is<float>()) continue;
    climLoad[climLoadN++] = {(uint32_t)strtoul(kv.key().c_str(), nullptr, 10),
                             w["t"].as<float>(), w["h"] | 0.0f};
  }
  climLoadReady = true;
  xSemaphoreGive(dataMutex);
}

// Saves the waiting window to users/<household>/climate/history. Net task only,
// while linked. The answer goes back to the terminal from handleUART().
void climateFlush()
{
  static uint32_t lastTry = 0;
  String body;
  uint32_t ts;
  xSemaphoreTake(dataMutex, portMAX_DELAY);
  body = climateJson;
  ts = climateTs;
  xSemaphoreGive(dataMutex);
  if (!ts) return;
  if (lastTry && millis() - lastTry < 5000) return;
  lastTry = millis();

  String base = "/users/" + ownerUid + "/climate/history/";
  int code = dbRequest("PUT", base + String((unsigned long)ts), body, nullptr);
  Serial.printf("[CLIMATE] %lu -> %d\n", (unsigned long)ts, code);
  // 401 = token expired, 408/429/5xx/negative = network or server trouble: keep it.
  bool refused = code >= 400 && code < 500 && code != 401 && code != 408 && code != 429;
  if (code != 200 && !refused) return;
  if (code == 200) {
    dbRequest("DELETE", base + String((unsigned long)(ts - CLIMATE_KEEP_SEC)), "", nullptr);
  }
  // Ack refused windows too, so the main terminal drops them instead of
  // resending the same one forever and blocking the rest.
  climateAckTs = ts;
  xSemaphoreTake(dataMutex, portMAX_DELAY);
  climateJson = "";
  climateTs = 0;
  xSemaphoreGive(dataMutex);
}

// Saves System 2's battery to users/<household>/climate/battery for the app:
// when the percentage moves by 2 or more, and at least every 10 minutes.
void batteryFlush()
{
  static uint32_t lastSave = 0;
  static int lastPct = -100;
  if (!battKnown() || !clockReady()) return;
  float v = battVolts;
  int pct = battPercent(v);
  if (abs(pct - lastPct) < 2 && lastSave && millis() - lastSave < 10UL * 60UL * 1000UL) return;
  char body[80];
  snprintf(body, sizeof(body), "{\"v\":%.2f,\"pct\":%d,\"ts\":%lu}", v, pct,
           (unsigned long)time(nullptr));
  int code = dbRequest("PUT", "/users/" + ownerUid + "/climate/battery", String(body), nullptr);
  Serial.printf("[BATTERY] %.2f V %d%% -> %d\n", v, pct, code);
  lastSave = millis();
  if (code == 200) lastPct = pct;
}

// Loads users/<owner>/fridge_items. Returns HTTP code.
int fetchItems()
{
  String resp;
  int code = dbRequest("GET", "/users/" + ownerUid + "/fridge_items", "", &resp);
  if (code != 200) return code;

  JsonDocument d;
  if (deserializeJson(d, resp)) return -3;

  std::vector<Item> items;
  if (d.is<JsonObject>()) {
    for (JsonPair kv : d.as<JsonObject>()) {
      if (!kv.value().is<JsonObject>()) continue;
      JsonObject o = kv.value().as<JsonObject>();
      Item it;
      it.key        = kv.key().c_str();
      it.name       = (const char *)(o["name"] | "");
      if (!it.name.length()) it.name = "Unnamed item";
      it.expiration = o["expiration"].is<const char *>() ? (const char *)o["expiration"] : "";
      it.fullness   = (const char *)(o["fullness"] | "");
      if (!it.fullness.length()) it.fullness = FULLNESS_VALUES[0];
      it.type       = (const char *)(o["type"] | "");
      it.hasDays    = false;
      it.days       = 0;
      items.push_back(it);
    }
  }

  // Only wake the UI when something actually changed.
  bool same = false;
  xSemaphoreTake(dataMutex, portMAX_DELAY);
  if (items.size() == sharedItems.size()) {
    same = true;
    for (size_t i = 0; i < items.size() && same; i++) {
      const Item &a = items[i], &b = sharedItems[i];
      same = a.key == b.key && a.name == b.name && a.expiration == b.expiration &&
             a.fullness == b.fullness && a.type == b.type;
    }
  }
  if (!same) sharedItems = items;
  xSemaphoreGive(dataMutex);
  if (!same) bumpVersion();
  return 200;
}

// Open Food Facts, same source and fields as the app (app/lib/services/product_lookup.dart).
// Downloads a small JPEG into PSRAM. Returns nullptr on failure.
uint8_t *downloadImage(const String &url, size_t &len)
{
  len = 0;
  if (!url.startsWith("http")) return nullptr;
  WiFiClientSecure c;
  c.setInsecure();
  HTTPClient h;
  if (!h.begin(c, url)) return nullptr;
  h.setTimeout(8000);
  h.useHTTP10(true);
  h.setFollowRedirects(HTTPC_STRICT_FOLLOW_REDIRECTS);
  h.setUserAgent("FreshTrack-FridgeScreen/1.0 (senior design project)");
  int code = h.GET();
  if (code != 200) { Serial.printf("[IMG] %s -> %d\n", url.c_str(), code); h.end(); return nullptr; }
  const size_t MAX_IMG = 120000;
  int size = h.getSize();
  size_t cap = (size > 0 && size <= (int)MAX_IMG) ? (size_t)size : MAX_IMG;
  uint8_t *buf = (uint8_t *)ps_malloc(cap);
  if (!buf) { h.end(); return nullptr; }
  WiFiClient *st = h.getStreamPtr();
  uint32_t deadline = millis() + 10000;
  while (len < cap && (int32_t)(deadline - millis()) > 0 && (h.connected() || st->available())) {
    int n = st->available();
    if (n > 0) {
      len += st->readBytes(buf + len, std::min((size_t)n, cap - len));
    } else {
      delay(5);
    }
    if (size > 0 && len >= (size_t)size) break;
  }
  h.end();
  if (len < 100 || buf[0] != 0xFF || buf[1] != 0xD8) {   // not a JPEG
    Serial.printf("[IMG] bad image (%u bytes)\n", (unsigned)len);
    free(buf);
    len = 0;
    return nullptr;
  }
  Serial.printf("[IMG] %u bytes\n", (unsigned)len);
  return buf;
}

// ============================================================ product memory (FR-04)
// Products looked up before are kept in flash, one small file per barcode
// ("/p/<barcode>": name, photo URL, when it was saved). A repeat scan shows
// the name straight away, with no Wi-Fi needed; entries older than 30 days
// are refreshed when online, and if that fails the saved name is used.
// Same rules as the app's lookupProductCached().
const uint32_t PRODUCT_TTL_S = 30UL * 24 * 3600;
bool productCacheOk = false;

void productCacheBegin()
{
  productCacheOk = LittleFS.begin(true);   // formats the partition the first time
  if (productCacheOk && !LittleFS.exists("/p")) LittleFS.mkdir("/p");
  Serial.printf("[CACHE] product memory %s\n", productCacheOk ? "ready" : "unavailable");
}

// Only plain barcodes become file names.
bool cacheableCode(const String &code)
{
  if (code.length() < 6 || code.length() > 14) return false;
  for (size_t i = 0; i < code.length(); i++) if (!isDigit(code[i])) return false;
  return true;
}

bool productCacheRead(const String &code, String &name, String &imageUrl, uint32_t &savedAt)
{
  if (!productCacheOk || !cacheableCode(code)) return false;
  File f = LittleFS.open("/p/" + code, "r");
  if (!f) return false;
  name = f.readStringUntil('\n');
  imageUrl = f.readStringUntil('\n');
  savedAt = (uint32_t)f.readStringUntil('\n').toInt();
  f.close();
  name.trim();
  imageUrl.trim();
  return name.length() > 0;
}

void productCacheWrite(const String &code, const String &name, const String &imageUrl)
{
  if (!productCacheOk || !cacheableCode(code) || !name.length()) return;
  String clean = name;
  clean.replace('\n', ' ');
  File f = LittleFS.open("/p/" + code, "w");
  if (!f) return;
  f.print(clean + "\n" + imageUrl + "\n" + String(clockReady() ? (uint32_t)time(nullptr) : 0) + "\n");
  f.close();
}

void lookupProduct(const String &code)
{
  String name = "", imageUrl = "";
  String cachedName, cachedUrl;
  uint32_t savedAt = 0;
  bool cached = productCacheRead(code, cachedName, cachedUrl, savedAt);
  // Fresh enough, or no clock to tell: use it and skip the network.
  // Saved before the clock was set (savedAt 0): refresh once it is.
  bool fresh = cached && (!clockReady() ||
                          (savedAt && (uint32_t)time(nullptr) - savedAt < PRODUCT_TTL_S));
  if (fresh) {
    name = cachedName;
    imageUrl = cachedUrl;
    Serial.printf("[CACHE] %s -> '%s'\n", code.c_str(), name.c_str());
  }
  String url = "https://world.openfoodfacts.org/api/v2/product/" + code +
               ".json?fields=product_name_en,product_name,brands,image_front_small_url,image_front_url";
  for (int attempt = 0; attempt < 2 && !name.length() && WiFi.status() == WL_CONNECTED; attempt++) {
    WiFiClientSecure c;
    c.setInsecure();
    HTTPClient h;
    if (!h.begin(c, url)) continue;
    h.setTimeout(10000);
    h.useHTTP10(true);   // no chunked replies, so the JSON parses cleanly
    h.setFollowRedirects(HTTPC_STRICT_FOLLOW_REDIRECTS);
    h.setUserAgent("FreshTrack-FridgeScreen/1.0 (senior design project)");
    int status = h.GET();
    String body = status == 200 ? h.getString() : String("");
    h.end();
    Serial.printf("[OFF] %s try %d -> HTTP %d, %u bytes\n", code.c_str(), attempt + 1, status, (unsigned)body.length());
    if (status != 200) { delay(500); continue; }
    JsonDocument d;
    DeserializationError e = deserializeJson(d, body);
    if (e) { Serial.printf("[OFF] JSON error: %s\n", e.c_str()); continue; }
    if ((int)(d["status"] | 0) != 1) break;   // product not in the database
    JsonVariant p = d["product"];
    for (const char *f : {"product_name_en", "product_name", "brands"}) {
      name = (const char *)(p[f] | "");
      name.trim();
      if (name.length()) break;
    }
    if (name.indexOf(',') > 0 && !String((const char *)(p["product_name_en"] | "")).length() &&
        !String((const char *)(p["product_name"] | "")).length()) {
      name = name.substring(0, name.indexOf(','));   // "brands" can be a list
    }
    for (const char *f : {"image_front_small_url", "image_front_url"}) {
      imageUrl = (const char *)(p[f] | "");
      if (imageUrl.length()) break;
    }
  }
  Serial.printf("[OFF] %s -> '%s'\n", code.c_str(), name.c_str());
  if (!fresh && name.length()) {
    productCacheWrite(code, name, imageUrl);
  } else if (!name.length() && cached) {
    name = cachedName;             // offline or Open Food Facts down: old name beats none
    imageUrl = cachedUrl;
  }

  // Tell the UI the name first, then fetch the photo.
  xSemaphoreTake(dataMutex, portMAX_DELAY);
  lookupCode = code;
  lookupName = name;
  lookupDone = true;
  xSemaphoreGive(dataMutex);
  bumpVersion();

  if (imageUrl.length() && WiFi.status() == WL_CONNECTED) {
    size_t len = 0;
    uint8_t *img = downloadImage(imageUrl, len);
    if (img) {
      xSemaphoreTake(dataMutex, portMAX_DELAY);
      if (lookupImg) free(lookupImg);
      lookupImg = img;
      lookupImgLen = len;
      lookupCode = code;
      xSemaphoreGive(dataMutex);
      bumpVersion();
    }
  }
}

// ============================================================ offline outbox (#18)
// A new item is written to flash first and sent from there. If Wi-Fi is down,
// the database is unreachable, or the screen reboots, the item waits here and
// is sent as soon as the screen is linked and online again.
#define OUTBOX_MAX 20

Preferences outboxPrefs;               // own handle: prefs is used by the net task
SemaphoreHandle_t outboxMutex;
volatile uint8_t outboxCount = 0;      // items waiting, for the status line

String outboxKey(uint8_t slot) { return "i" + String(slot); }

void outboxBegin()
{
  outboxMutex = xSemaphoreCreateMutex();
  outboxPrefs.begin("outbox", true);
  outboxCount = outboxPrefs.getUChar("n", 0);
  outboxPrefs.end();
  if (outboxCount) Serial.printf("[OUTBOX] %u item(s) waiting from before\n", outboxCount);
}

// false = the outbox is full
bool outboxPush(const String &body)
{
  bool ok = false;
  xSemaphoreTake(outboxMutex, portMAX_DELAY);
  outboxPrefs.begin("outbox", false);
  uint8_t head = outboxPrefs.getUChar("h", 0);
  uint8_t n = outboxPrefs.getUChar("n", 0);
  if (n < OUTBOX_MAX) {
    outboxPrefs.putString(outboxKey((head + n) % OUTBOX_MAX).c_str(), body);
    outboxPrefs.putUChar("n", n + 1);
    outboxCount = n + 1;
    ok = true;
  }
  outboxPrefs.end();
  xSemaphoreGive(outboxMutex);
  if (ok) bumpVersion();
  return ok;
}

void outboxPop()
{
  xSemaphoreTake(outboxMutex, portMAX_DELAY);
  outboxPrefs.begin("outbox", false);
  uint8_t head = outboxPrefs.getUChar("h", 0);
  uint8_t n = outboxPrefs.getUChar("n", 0);
  if (n) {
    outboxPrefs.remove(outboxKey(head).c_str());
    outboxPrefs.putUChar("h", (head + 1) % OUTBOX_MAX);
    outboxPrefs.putUChar("n", n - 1);
    outboxCount = n - 1;
  }
  outboxPrefs.end();
  xSemaphoreGive(outboxMutex);
  bumpVersion();
}

// Sends waiting items, oldest first. Net task only, while linked and online.
// Returns true if anything was sent.
bool outboxFlush()
{
  bool sentAny = false;
  for (int i = 0; i < 5 && outboxCount > 0; i++) {
    String body;
    xSemaphoreTake(outboxMutex, portMAX_DELAY);
    outboxPrefs.begin("outbox", true);
    uint8_t head = outboxPrefs.getUChar("h", 0);
    uint8_t n = outboxPrefs.getUChar("n", 0);
    if (n) body = outboxPrefs.getString(outboxKey(head).c_str(), "");
    outboxPrefs.end();
    xSemaphoreGive(outboxMutex);
    if (!n) { outboxCount = 0; break; }

    int code = body.length()
      ? dbRequest("POST", "/users/" + ownerUid + "/fridge_items", body, nullptr)
      : 200;                                 // empty slot: just drop it
    // 401 = token expired, 408/429/5xx/negative = network or server trouble: keep it.
    bool refused = code >= 400 && code < 500 && code != 401 && code != 408 && code != 429;
    Serial.printf("[OUTBOX] send -> %d\n", code);
    if (code != 200 && !refused) break;
    if (refused) {
      xSemaphoreTake(dataMutex, portMAX_DELAY);
      addError = "The database refused an item, so it was not saved";
      xSemaphoreGive(dataMutex);
    }
    outboxPop();
    sentAny = true;
  }
  return sentAny;
}

void doAction(const Act &a)
{
  if (a.type == ACT_LOOKUP) { lookupProduct(a.key); return; }
  if (!ownerUid.length() && a.type != ACT_UNLINK) return;
  String base = "/users/" + ownerUid + "/fridge_items/" + String(a.key);
  int code = 0;
  if (a.type == ACT_DELETE) {
    code = dbRequest("DELETE", base, "", nullptr);
  } else if (a.type == ACT_FULLNESS) {
    JsonDocument d;
    d["fullness"] = a.value;
    String body;
    serializeJson(d, body);
    code = dbRequest("PATCH", base, body, nullptr);
  } else if (a.type == ACT_ADD) {
    code = dbRequest("POST", "/users/" + ownerUid + "/fridge_items", a.body, nullptr);
    xSemaphoreTake(dataMutex, portMAX_DELAY);
    addError = (code == 200) ? "" : "Could not save. Check your connection and try again";
    xSemaphoreGive(dataMutex);
  } else if (a.type == ACT_UNLINK) {
    if (ownerUid.length()) dbRequest("DELETE", "/users/" + ownerUid + "/devices/" + deviceUid, "", nullptr);
    code = dbRequest("DELETE", "/devices/" + deviceUid + "/owner", "", nullptr);
    if (code == 200) {
      ownerUid = "";
      xSemaphoreTake(dataMutex, portMAX_DELAY);
      sharedItems.clear();
      xSemaphoreGive(dataMutex);
      setNetState(NS_UNLINKED);
    }
  }
  Serial.printf("[DB] action %d %s -> %d\n", a.type, a.key, code);
}

void netTask(void *)
{
  uint32_t lastPoll = 0, lastOwnerCheck = 0, lastAuthTry = 0;
  bool authBackoff = false;
  int  denied = 0;          // 401s in a row after a fresh token = rules say no

  for (;;) {
    if (netPaused) { netIdle = true; vTaskDelay(pdMS_TO_TICKS(50)); continue; }
    netIdle = false;

    if (WiFi.status() != WL_CONNECTED) {
      if (netState != NS_NO_WIFI) setNetState(NS_NO_WIFI);
      lastSyncOk = false;
      vTaskDelay(pdMS_TO_TICKS(500));
      continue;
    }

    // --- signed in? ---
    if (!idToken.length() || millis() - idTokenTime > 50UL * 60UL * 1000UL) {
      if (authBackoff && millis() - lastAuthTry < 15000) { vTaskDelay(pdMS_TO_TICKS(200)); continue; }
      lastAuthTry = millis();
      if (!ensureSignedIn()) {
        authBackoff = true;
        if (netState != NS_AUTH_ERROR) setNetState(NS_STARTING, "Connecting to Firebase...");
        continue;
      }
      authBackoff = false;
      lastOwnerCheck = 0;                  // re-check the link with the new token
    }

    // --- queued taps (Eaten, fullness, unlink) ---
    static Act a;
    bool acted = false;
    while (xQueueReceive(actQueue, &a, 0) == pdTRUE) { doAction(a); acted = true; }
    if (acted) lastPoll = 0;               // show the change right away

    // --- linked to a household? ---
    uint32_t ownerEvery = (netState == NS_LINKED) ? OWNER_RECHECK_MS : LINK_CHECK_MS;
    if (lastOwnerCheck == 0 || millis() - lastOwnerCheck > ownerEvery) {
      lastOwnerCheck = millis();
      String owner;
      int r = readOwner(owner);
      if (r == 1) {
        if (owner != ownerUid) {
          ownerUid = owner;
          prefs.begin("fb", false); prefs.putString("owner", ownerUid); prefs.end();
          lastPoll = 0;
        }
        if (netState != NS_LINKED) setNetState(NS_LINKED);
      } else if (r == 0) {
        ownerUid = "";
        if (netState != NS_UNLINKED) {
          xSemaphoreTake(dataMutex, portMAX_DELAY); sharedItems.clear(); xSemaphoreGive(dataMutex);
          setNetState(NS_UNLINKED);
        }
      } else if (lastDbCode == 401) {
        if (++denied >= 2) {
          // A fresh token was refused too: the database rules don't allow devices yet.
          setNetState(NS_AUTH_ERROR, "The database refused this screen. Publish the new database.rules.json (devices section), then wait a moment.");
          denied = 0;
          vTaskDelay(pdMS_TO_TICKS(15000));
        }
        lastOwnerCheck = 0;
        continue;                          // refresh the token, then try again
      }
      if (r >= 0) denied = 0;
    }

    // --- items added while offline (#18) ---
    if (netState == NS_LINKED && outboxCount > 0 && outboxFlush()) lastPoll = 0;

    // --- climate window from the main terminal ---
    if (netState == NS_LINKED) climateFlush();
    if (netState == NS_LINKED) batteryFlush();
    if (netState == NS_LINKED && idToken.length()) loadClimateHistory();

    // --- items ---
    if (netState == NS_LINKED && (lastPoll == 0 || millis() - lastPoll > POLL_MS)) {
      lastPoll = millis();
      int code = fetchItems();
      bool ok = (code == 200);
      if (ok) lastSyncMs = millis();
      else {
        Serial.printf("[DB] items -> %d\n", code);
        if (code == 401) lastOwnerCheck = 0;   // maybe unlinked from the app
      }
      if (ok != lastSyncOk) { lastSyncOk = ok; bumpVersion(); }
    }

    vTaskDelay(pdMS_TO_TICKS(50));
  }
}

void pauseNet()
{
  netPaused = true;
  uint32_t t = millis();
  while (!netIdle && millis() - t < 15000) delay(20);
}

// ================================================================= WiFi setup screens
// (from crowpanel_display, restyled to the FreshTrack colours)
const char *KB_ROWS[3][3] = {
  {"qwertyuiop", "asdfghjkl", "zxcvbnm"},
  {"QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"},
  {"1234567890", "-/:;()$&@",  "_.,?!'\"#"}
};
int kbLayer = 0;

int buildRow(int r, Key *k)
{
  int n = 0;
  if (r < 2) {
    for (const char *s = KB_ROWS[kbLayer][r]; *s; s++) {
      k[n].label[0] = *s; k[n].label[1] = 0; k[n].code = *s; k[n].w = 10; n++;
    }
  } else if (r == 2) {
    strcpy(k[n].label, kbLayer == 2 ? "abc" : "SHIFT");
    k[n].code = (kbLayer == 2) ? 1001 : 1000; k[n].w = 15; n++;
    for (const char *s = KB_ROWS[kbLayer][2]; *s; s++) {
      k[n].label[0] = *s; k[n].label[1] = 0; k[n].code = *s; k[n].w = 10; n++;
    }
    strcpy(k[n].label, "DEL"); k[n].code = 8; k[n].w = 15; n++;
  } else {
    strcpy(k[n].label, kbLayer == 2 ? "abc" : "123"); k[n].code = 1001; k[n].w = 15; n++;
    strcpy(k[n].label, ",");     k[n].code = ',';  k[n].w = 10; n++;
    strcpy(k[n].label, "SPACE"); k[n].code = ' ';  k[n].w = 40; n++;
    strcpy(k[n].label, ".");     k[n].code = '.';  k[n].w = 10; n++;
    strcpy(k[n].label, "GO");    k[n].code = 13;   k[n].w = 15; n++;
    strcpy(k[n].label, "HIDE");  k[n].code = 27;   k[n].w = 15; n++;
  }
  return n;
}

void drawKeyboard()
{
  lcd.fillRect(0, KB_Y, SCREEN_WIDTH, KB_H, (uint32_t)0x1C1C1C);
  lcd.setFont(&fonts::Font4);
  lcd.setTextSize(1);
  lcd.setTextDatum(textdatum_t::top_left);

  for (int r = 0; r < 4; r++) {
    Key ks[12];
    int n = buildRow(r, ks);
    int total = 0;
    for (int i = 0; i < n; i++) total += ks[i].w;

    int acc = 0;
    int y0 = KB_Y + 4 + r * 55;
    for (int i = 0; i < n; i++) {
      int x0 = 4 + acc * 792 / total;
      int x1 = 4 + (acc + ks[i].w) * 792 / total;
      acc += ks[i].w;

      bool special = ks[i].code >= 1000 || ks[i].code == 8 || ks[i].code == 13 || ks[i].code == 27;
      uint32_t color = special ? (uint32_t)0x4A4A7A : (uint32_t)0x404040;

      lcd.fillRoundRect(x0 + 2, y0, x1 - x0 - 4, 51, 6, color);
      lcd.setTextColor((uint32_t)0xFFFFFF, color);
      int tw = lcd.textWidth(ks[i].label);
      int th = lcd.fontHeight();
      lcd.drawString(ks[i].label, x0 + (x1 - x0 - tw) / 2, y0 + (51 - th) / 2);
    }
  }
}

int keyAt(uint16_t x, uint16_t y)
{
  if (y < KB_Y + 4) return 0;
  int r = (y - KB_Y - 4) / 55;
  if (r < 0 || r > 3) return 0;

  Key ks[12];
  int n = buildRow(r, ks);
  int total = 0;
  for (int i = 0; i < n; i++) total += ks[i].w;

  int acc = 0;
  for (int i = 0; i < n; i++) {
    int x0 = 4 + acc * 792 / total;
    int x1 = 4 + (acc + ks[i].w) * 792 / total;
    acc += ks[i].w;
    if (x >= x0 && x < x1) return ks[i].code;
  }
  return 0;
}

#define MAX_SAVED 5
#define MAX_SCAN  16

String savedSsid[MAX_SAVED];
String savedPass[MAX_SAVED];
int    savedN = 0;

String scanSsid[MAX_SCAN];
int    scanRssi[MAX_SCAN];
bool   scanOpen[MAX_SCAN];
int    scanN = 0;

void loadNets()
{
  prefs.begin("wifi", false);
  savedN = prefs.getUChar("n", 0);
  if (savedN > MAX_SAVED) savedN = MAX_SAVED;
  for (int i = 0; i < savedN; i++) {
    savedSsid[i] = prefs.getString((String("s") + i).c_str(), "");
    savedPass[i] = prefs.getString((String("p") + i).c_str(), "");
  }
  prefs.end();
}

void saveNets()
{
  prefs.begin("wifi", false);
  prefs.putUChar("n", savedN);
  for (int i = 0; i < savedN; i++) {
    prefs.putString((String("s") + i).c_str(), savedSsid[i]);
    prefs.putString((String("p") + i).c_str(), savedPass[i]);
  }
  prefs.end();
}

void rememberNet(const String &ssid, const String &pass)
{
  int idx = -1;
  for (int i = 0; i < savedN; i++) if (savedSsid[i] == ssid) idx = i;
  if (idx < 0) {
    if (savedN < MAX_SAVED) savedN++;
    idx = savedN - 1;
  }
  for (int i = idx; i > 0; i--) {
    savedSsid[i] = savedSsid[i - 1];
    savedPass[i] = savedPass[i - 1];
  }
  savedSsid[0] = ssid;
  savedPass[0] = pass;
  saveNets();
}

// Wait for one tap (finger down, then up). timeoutMs = 0 means wait forever.
bool waitTap(int &tx, int &ty, uint32_t timeoutMs)
{
  uint32_t start = millis();
  bool isDown = false;
  uint32_t lastSeen = 0;
  uint16_t x = 0, y = 0;
  int fx = 0, fy = 0;
  while (true) {
    if (touchNow(x, y)) {
      lastSeen = millis();
      if (!isDown) { isDown = true; fx = x; fy = y; }
    } else if (isDown && millis() - lastSeen > 80) {
      tx = fx;
      ty = fy;
      return true;
    }
    if (timeoutMs && millis() - start > timeoutMs) return false;
    handleUART();
    delay(5);
  }
}

bool inRect(int x, int y, int rx, int ry, int rw, int rh)
{
  return x >= rx && x < rx + rw && y >= ry && y < ry + rh;
}

void drawBtn(int x, int y, int w, int h, const char *label, uint32_t color, uint32_t text = (uint32_t)0xFFFFFF)
{
  lcd.fillSmoothRoundRect(x, y, w, h, 12, color);
  lcd.setFont(&fonts::FreeSansBold12pt7b);
  lcd.setTextColor(text);
  lcd.setTextDatum(textdatum_t::middle_center);
  lcd.drawString(label, x + w / 2, y + h / 2);
  lcd.setTextDatum(textdatum_t::top_left);
}

void showMessage(const char *msg)
{
  lcd.fillScreen(C_BG);
  lcd.setFont(&fonts::FreeSansBold12pt7b);
  lcd.setTextColor(C_INK);
  lcd.setTextDatum(textdatum_t::middle_center);
  lcd.drawString(msg, SCREEN_WIDTH / 2, SCREEN_HEIGHT / 2);
  lcd.setTextDatum(textdatum_t::top_left);
}

void drawLogo(LovyanGFX &g, int x, int y, int size)
{
  g.fillSmoothRoundRect(x, y, size, size, size / 4, C_GREEN);
  // a little leaf
  int cx = x + size / 2, cy = y + size / 2;
  g.fillEllipse(cx, cy, size / 5, size / 3, (uint32_t)0xFFFFFF);
  g.drawLine(cx, cy - size / 3 + 2, cx, cy + size / 3, C_GREEN);
}

void splash(const char *l1, const char *l2)
{
  lcd.fillScreen(C_BG);
  drawLogo(lcd, 30, 120, 56);
  lcd.setTextDatum(textdatum_t::middle_left);
  lcd.setFont(&fonts::FreeSansBold18pt7b);
  lcd.setTextColor(C_INK);
  lcd.drawString("FreshTrack", 100, 150);
  lcd.setFont(&fonts::FreeSansBold12pt7b);
  lcd.drawString(l1, 30, 230);
  lcd.setFont(&fonts::FreeSans12pt7b);
  lcd.setTextColor(C_MUTED);
  lcd.drawString(l2, 30, 270);
  lcd.setTextDatum(textdatum_t::top_left);
}

void drawField(const String &value, bool show)
{
  lcd.fillSmoothRoundRect(20, 60, 630, 70, 12, C_CARD);
  String disp = "";
  if (show) disp = value;
  else for (unsigned i = 0; i < value.length(); i++) disp += '*';
  lcd.setFont(&fonts::FreeSansBold12pt7b);
  while (disp.length() > 1 && lcd.textWidth((disp + "_").c_str()) > 590) disp.remove(0, 1);
  lcd.setTextColor(C_INK);
  lcd.setTextDatum(textdatum_t::middle_left);
  lcd.drawString((disp + "_").c_str(), 34, 95);
  lcd.setTextDatum(textdatum_t::top_left);
}

// Full-screen text entry with the on-screen keyboard. GO = OK, HIDE = cancel.
bool textInput(const char *title, String &value, bool secret, int startLayer)
{
  bool show = !secret;
  kbLayer = startLayer;

  lcd.fillScreen(C_BG);
  lcd.setFont(&fonts::FreeSansBold12pt7b);
  lcd.setTextColor(C_INK);
  lcd.setTextDatum(textdatum_t::top_left);
  lcd.drawString(title, 20, 20);
  lcd.setFont(&fonts::FreeSans9pt7b);
  lcd.setTextColor(C_MUTED);
  lcd.drawString("GO = OK          HIDE = back", 20, 200);
  if (secret) drawBtn(660, 60, 120, 70, "Show", C_INK_SOFT);
  drawKeyboard();
  drawField(value, show);

  while (true) {
    int tx, ty;
    waitTap(tx, ty, 0);
    if (secret && inRect(tx, ty, 660, 60, 120, 70)) {
      show = !show;
      drawBtn(660, 60, 120, 70, show ? "Hide" : "Show", C_INK_SOFT);
      drawField(value, show);
      continue;
    }
    if (ty >= KB_Y) {
      int code = keyAt(tx, ty);
      if (code == 0) continue;
      if (code == 1000) { kbLayer = (kbLayer == 1) ? 0 : 1; drawKeyboard(); continue; }
      if (code == 1001) { kbLayer = (kbLayer == 2) ? 0 : 2; drawKeyboard(); continue; }
      if (code == 13) { kbLayer = 0; return true; }
      if (code == 27) { kbLayer = 0; return false; }
      if (code == 8) {
        if (value.length()) value.remove(value.length() - 1);
      } else if (value.length() < 63) {
        value += (char)code;
      }
      if (kbLayer == 1 && code >= 'A' && code <= 'Z') { kbLayer = 0; drawKeyboard(); }
      drawField(value, show);
    }
  }
}

void scanNets()
{
  showMessage("Scanning for WiFi networks...");
  WiFi.mode(WIFI_STA);
  int n = WiFi.scanNetworks();
  scanN = 0;
  for (int i = 0; i < n && scanN < MAX_SCAN; i++) {
    String s = WiFi.SSID(i);
    if (s.length() == 0) continue;
    bool dup = false;
    for (int j = 0; j < scanN; j++) if (scanSsid[j] == s) dup = true;
    if (dup) continue;
    scanSsid[scanN] = s;
    scanRssi[scanN] = WiFi.RSSI(i);
    scanOpen[scanN] = (WiFi.encryptionType(i) == WIFI_AUTH_OPEN);
    scanN++;
  }
  WiFi.scanDelete();
}

// returns: index of the chosen network, -1 = type the name, -2 = back, -3 = rescan
int pickNetwork(bool allowCancel)
{
  int page = 0;
  const int perPage = 5;
  while (true) {
    lcd.fillScreen(C_BG);
    lcd.setFont(&fonts::FreeSansBold12pt7b);
    lcd.setTextColor(C_INK);
    lcd.setTextDatum(textdatum_t::top_left);
    lcd.drawString("Choose a WiFi network", 20, 16);

    for (int i = 0; i < perPage; i++) {
      int idx = page * perPage + i;
      if (idx >= scanN) break;
      int y = 60 + i * 60;
      lcd.fillSmoothRoundRect(20, y, 760, 52, 12, C_CARD);
      lcd.setTextDatum(textdatum_t::middle_left);
      lcd.setFont(&fonts::FreeSansBold12pt7b);
      lcd.setTextColor(C_INK);
      lcd.drawString(scanSsid[idx].c_str(), 36, y + 26);
      char info[32];
      snprintf(info, sizeof(info), "%s  %ddBm", scanOpen[idx] ? "open" : "locked", scanRssi[idx]);
      lcd.setFont(&fonts::FreeSans9pt7b);
      lcd.setTextColor(C_MUTED);
      lcd.drawString(info, 600, y + 26);
    }
    lcd.setTextDatum(textdatum_t::top_left);
    if (scanN == 0) {
      lcd.setFont(&fonts::FreeSans12pt7b);
      lcd.setTextColor(C_MUTED);
      lcd.drawString("No networks found - try Rescan", 36, 120);
    }

    drawBtn(20, 400, 70, 60, "<", C_INK_SOFT);
    drawBtn(100, 400, 70, 60, ">", C_INK_SOFT);
    drawBtn(190, 400, 190, 60, "Type name", C_INK_SOFT);
    drawBtn(390, 400, 150, 60, "Rescan", C_GREEN);
    if (allowCancel) drawBtn(550, 400, 230, 60, "Back", C_MUTED);

    int tx, ty;
    waitTap(tx, ty, 0);

    if (ty >= 60 && ty < 360) {
      int row = (ty - 60) / 60;
      int within = (ty - 60) % 60;
      int idx = page * perPage + row;
      if (within < 52 && idx < scanN) return idx;
    } else if (inRect(tx, ty, 20, 400, 70, 60)) {
      if (page > 0) page--;
    } else if (inRect(tx, ty, 100, 400, 70, 60)) {
      if ((page + 1) * perPage < scanN) page++;
    } else if (inRect(tx, ty, 190, 400, 190, 60)) {
      return -1;
    } else if (inRect(tx, ty, 390, 400, 150, 60)) {
      return -3;
    } else if (allowCancel && inRect(tx, ty, 550, 400, 230, 60)) {
      return -2;
    }
  }
}

bool connectTo(const String &ssid, const String &pass, uint32_t timeoutMs)
{
  showMessage((String("Connecting to ") + ssid + "...").c_str());
  WiFi.disconnect(true);
  delay(200);
  WiFi.mode(WIFI_STA);
  WiFi.setSleep(false);
  WiFi.begin(ssid.c_str(), pass.length() ? pass.c_str() : nullptr);
  uint32_t t = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - t < timeoutMs) delay(250);
  return WiFi.status() == WL_CONNECTED;
}

bool wifiSetupFlow(bool allowCancel)
{
  scanNets();
  while (true) {
    int c = pickNetwork(allowCancel);
    if (c == -2) return false;
    if (c == -3) { scanNets(); continue; }

    String ssid = "";
    String pass = "";
    bool open = false;

    if (c == -1) {
      if (!textInput("Network name (SSID)", ssid, false, 0)) continue;
    } else {
      ssid = scanSsid[c];
      open = scanOpen[c];
    }
    if (!open) {
      String title = String("Password for ") + ssid;
      if (!textInput(title.c_str(), pass, true, 0)) continue;
    }
    if (connectTo(ssid, pass, 15000)) {
      rememberNet(ssid, pass);
      Serial.print("WiFi OK: ");
      Serial.println(WiFi.localIP());
      return true;
    }
    showMessage("Could not connect - check the password");
    delay(2000);
  }
}

// 1 = connected, 0 = nothing worked, -1 = screen tapped (wants setup)
int connectSaved()
{
  if (savedN == 0) return 0;

  splash("Looking for a known WiFi...", "Tap the screen to change WiFi");
  WiFi.mode(WIFI_STA);
  WiFi.setSleep(false);
  int n = WiFi.scanNetworks();
  bool vis[MAX_SAVED] = {false, false, false, false, false};
  for (int i = 0; i < n; i++) {
    String s = WiFi.SSID(i);
    for (int j = 0; j < savedN; j++) if (savedSsid[j] == s) vis[j] = true;
  }
  WiFi.scanDelete();

  for (int j = 0; j < savedN; j++) {
    if (!vis[j]) continue;
    String l1 = String("Connecting to ") + savedSsid[j];
    splash(l1.c_str(), "Tap the screen to change WiFi");
    WiFi.disconnect(true);
    delay(150);
    WiFi.mode(WIFI_STA);
    WiFi.setSleep(false);
    WiFi.begin(savedSsid[j].c_str(), savedPass[j].length() ? savedPass[j].c_str() : nullptr);
    uint32_t t = millis();
    while (WiFi.status() != WL_CONNECTED && millis() - t < 12000) {
      uint16_t x, y;
      if (touchNow(x, y)) return -1;
      delay(100);
    }
    if (WiFi.status() == WL_CONNECTED) {
      Serial.print("WiFi OK: ");
      Serial.println(WiFi.localIP());
      return 1;
    }
  }
  return 0;
}

// ================================================================= UI state
#define HIT_CARD    1
#define HIT_EATEN   2
#define HIT_CHIP    3
#define HIT_PREV    4
#define HIT_NEXT    5
#define HIT_UNDO    6
#define HIT_SETTINGS 7
#define HIT_FULL    8
#define HIT_D_EATEN 9
#define HIT_D_CLOSE 10
#define HIT_ADD      11
#define HIT_A_TYPE   12
#define HIT_A_PROD   13
#define HIT_A_NAME   14
#define HIT_A_FULL   15
#define HIT_A_QUICK  16
#define HIT_A_MINUS  17
#define HIT_A_PLUS   18
#define HIT_A_SAVE   19
#define HIT_A_CANCEL 20
#define HIT_SWALLOW  21
#define HIT_A_READ 22
#define HIT_C_CAPTURE 23
#define HIT_C_BACK    24
#define HIT_C_SUBMIT  25
#define HIT_A_SCANPROD 26
#define HIT_C_USE     27
#define HIT_A_PMENU   28   // produce drop-down: open / close
#define HIT_CHART     29   // home: open the Stats page
#define HIT_S_BACK    30
#define HIT_S_TAB     31
#define HIT_S_PREV    32
#define HIT_S_NEXT    33

#define MAX_HITS 64
Hit hits[MAX_HITS];
int nHits = 0;

void addHit(int x, int y, int w, int h, uint8_t kind, int idx)
{
  if (nHits >= MAX_HITS) return;
  hits[nHits++] = {(int16_t)x, (int16_t)y, (int16_t)w, (int16_t)h, kind, (int16_t)idx};
}

const Hit *hitAt(int x, int y)
{
  for (int i = nHits - 1; i >= 0; i--)          // last drawn = on top
    if (inRect(x, y, hits[i].x, hits[i].y, hits[i].w, hits[i].h)) return &hits[i];
  return nullptr;
}

std::vector<Item> uiItems;       // copy of sharedItems, with days filled in
std::vector<int>  visible;       // indexes into uiItems after filter
int    filterIdx = 0;            // 0 All, 1 Produce, 2 Packaged, 3 Leftovers
bool   chartMode = false;        // Produce filter shown as a days-left chart
#define CHART_ROWS 8
int    page = 0;
int    detailIdx = -1;           // index into uiItems, -1 = no sheet open
String detailKey = "";
uint32_t seenVersion = 0xFFFFFFFF;
bool   needRedraw = true;
int    lastMinute = -1;

// "Eaten" waits UNDO_MS before it is sent, so a wrong tap can be undone.
// Items already sent as Eaten stay hidden until the next list no longer has them.
std::vector<std::pair<String, uint32_t>> hiddenKeys;

bool isHidden(const String &key)
{
  for (auto &h : hiddenKeys) if (h.first == key) return true;
  return false;
}

String   undoKey = "";
String   undoName = "";
uint32_t undoDeadline = 0;

const char *FILTER_LABELS[4] = {"All", "Produce", "Packaged", "Leftovers"};

// ---- "Add to fridge" sheet (app: AddItemScreen) ----
// Produce drop-down. The first 12 are the app's shortcuts
// (app/lib/screens/add_item_screen.dart); the rest are common extras.
const int   PRODUCE_N = 19;
const char *PRODUCE[PRODUCE_N] = {"Apples", "Bananas", "Oranges", "Lettuce", "Tomatoes", "Spinach",
                                  "Avocados", "Carrots", "Strawberries", "Broccoli", "Onions", "Grapes",
                                  "Potatoes", "Cucumbers", "Peppers", "Lemons", "Blueberries",
                                  "Celery", "Mushrooms"};
const char *ADD_TYPES[3]  = {"barcode", "produce", "leftovers"};
const char *ADD_TABS[3]   = {"Packaged", "Produce", "Leftovers"};
const int   QUICK_DAYS[5] = {3, 7, 14, 30, -1};          // -1 = no date (set it later in the app)
const char *QUICK_LABELS[5] = {"3 days", "1 week", "2 weeks", "1 month", "No date"};

bool   addOpen = false;
bool   addProdMenu = false;      // produce drop-down list is open
int    addType = 0;              // index into ADD_TYPES
String addName = "";
String addBarcode = "";
bool   addLookingUp = false;
bool   addNotFound = false;
uint8_t *addImg = nullptr;     // product photo shown on the sheet (JPEG in PSRAM)
size_t   addImgLen = 0;
void clearAddImg() { if (addImg) free(addImg); addImg = nullptr; addImgLen = 0; }

// ---- camera page (for reading the date) ----
// No live video: the panel redraws too slowly for it to look right. Take photo
// sends SNAP; the main terminal takes one 1280x720 photo and answers SNAP_OK,
// then previewTask fetches it once from http://<ip>/photo. The page shows the
// still with Retake (SNAP again) and Submit (PHOTO_LAST:<barcode>, which reads
// that same photo). The main terminal tells us its IP as MAINIP:x.x.x.x.
bool     camOpen = false;
bool     camSnapping = false;            // waiting for SNAP_OK and the photo
uint8_t  camPurpose = 0;                 // 0 = read the date, 1 = scan produce
// The produce check's answer, shown in the pop-up until Use this / Retake.
bool   prodShown = false;
String prodName, prodCond, prodNote, prodWhere, prodTip;
int    prodUse = -1, prodFridge = -1;
uint32_t snapAskedAt = 0;
volatile bool photoFetchFailed = false;
volatile bool previewWanted = false;     // fetch /photo once
char     mainIpBuf[20] = "";             // guarded by dataMutex
uint8_t *previewNew = nullptr;           // newest frame from previewTask (guarded)
size_t   previewNewLen = 0;
uint8_t *previewImg = nullptr;           // frame being shown (UI only)
size_t   previewLen = 0;
uint32_t previewShownAt = 0;

// The main terminal's IP, sent as MAINIP:<ip> (used for the camera view).
void setMainIp(String ip)
{
  ip.trim();
  if (!ip.length() || ip.length() >= sizeof(mainIpBuf)) return;
  xSemaphoreTake(dataMutex, portMAX_DELAY);
  strncpy(mainIpBuf, ip.c_str(), sizeof(mainIpBuf) - 1);
  xSemaphoreGive(dataMutex);
}

void clearCamPhoto()
{
  if (previewImg) free(previewImg);
  previewImg = nullptr;
  previewLen = 0;
}

void closeCamView()
{
  camOpen = false;
  camSnapping = false;
  prodShown = false;
  addCheckingProduce = false;               // an answer that comes later is ignored
  previewWanted = false;
  clearCamPhoto();
}

// Asks the main terminal for a new photo (Take photo / Retake).
void askForPhoto()
{
  clearCamPhoto();
  xSemaphoreTake(dataMutex, portMAX_DELAY);
  if (previewNew) { free(previewNew); previewNew = nullptr; previewNewLen = 0; }
  xSemaphoreGive(dataMutex);
  snapReply = 0;
  photoFetchFailed = false;
  prodShown = false;
  camSnapping = true;
  snapAskedAt = millis();
  MainESP32Serial.println("SNAP");
}

void previewTask(void *)
{
  for (;;) {
    char ip[20];
    xSemaphoreTake(dataMutex, portMAX_DELAY);
    memcpy(ip, mainIpBuf, sizeof(ip));
    xSemaphoreGive(dataMutex);
    if (!previewWanted || !ip[0] || WiFi.status() != WL_CONNECTED) {
      vTaskDelay(pdMS_TO_TICKS(150));
      continue;
    }
    WiFiClient c;
    HTTPClient h;
    bool ok = false;
    if (h.begin(c, String("http://") + ip + "/photo")) {
      h.setTimeout(6000);
      int code = h.GET();
      int size = h.getSize();
      if (code == 200 && size > 100 && size < 600000) {
        uint8_t *buf = (uint8_t *)ps_malloc(size);
        if (buf) {
          WiFiClient *st = h.getStreamPtr();
          size_t got = 0;
          uint32_t until = millis() + 8000;
          while (got < (size_t)size && (int32_t)(until - millis()) > 0) {
            int n = st->available();
            if (n > 0) got += st->readBytes(buf + got, std::min((size_t)n, (size_t)size - got));
            else delay(2);
          }
          if (got == (size_t)size && buf[0] == 0xFF && buf[1] == 0xD8) {
            xSemaphoreTake(dataMutex, portMAX_DELAY);
            if (previewNew) free(previewNew);
            previewNew = buf;
            previewNewLen = got;
            xSemaphoreGive(dataMutex);
            ok = true;
          } else {
            free(buf);
          }
        }
      }
      h.end();
    }
    previewWanted = false;                 // one photo, not a stream
    if (!ok) photoFetchFailed = true;
  }
}
int    addFull = 0;              // index into FULLNESS_VALUES
int    addDays = -2;             // -2 = not chosen yet, -1 = no date, >=0 days from today
String addMsg = "";              // validation message
String toast = "";               // short confirmation at the bottom
uint32_t toastUntil = 0;

void openAdd(int type)
{
  addOpen = true;
  addProdMenu = false;
  addType = type;
  addName = "";
  addBarcode = "";
  addLookingUp = false;
  addNotFound = false;
  clearAddImg();
  closeCamView();
  addFull = 0;
  addDays = -2;
  addReadingDate = false;
  addMsg = "";
  detailIdx = -1;
}

// A barcode arrived from the scanner: open the sheet and look the product up.
void startScan(const String &code)
{
  if (!addOpen || addType != 0) openAdd(0);
  addBarcode = code;
  addName = "";
  addNotFound = false;
  addLookingUp = true;
  clearAddImg();
  closeCamView();
  addMsg = "";
  xSemaphoreTake(dataMutex, portMAX_DELAY);
  lookupDone = false;
  xSemaphoreGive(dataMutex);
  postAct(ACT_LOOKUP, code, "");
}

// Validates like the app (app/lib/utils/item_validation.dart) and saves.
void saveAdd()
{
  String name = addName;
  name.trim();
  if (!name.length()) { addMsg = "Please enter an item name"; return; }
  if (addDays == -2)  { addMsg = "Please select an expiration date"; return; }
  if (addDays >= 0 && !clockReady()) { addMsg = "Clock not set yet - try again in a moment"; return; }

  String exp = addDays >= 0 ? isoInDays(addDays) : String("");   // keep alive until serialized
  JsonDocument d;
  d["name"] = name.c_str();
  d["fullness"] = FULLNESS_VALUES[addFull];
  d["expiration"] = exp.c_str();
  d["type"] = ADD_TYPES[addType];
  d["barcode"] = addType == 0 ? addBarcode.c_str() : "";
  std::string body;
  serializeJson(d, body);
  if (!outboxPush(String(body.c_str()))) {
    addMsg = "Too many items are waiting to sync. Connect to Wi-Fi, then try again.";
    return;
  }

  bool online = (WiFi.status() == WL_CONNECTED) && netState == NS_LINKED && lastSyncOk;
  toast = online ? name + " added to your fridge"
                 : name + " saved here. It will sync when the screen is back online.";
  toastUntil = millis() + 4000;
  addOpen = false;
}

bool filterMatches(int f, const Item &it)
{
  switch (f) {
    case 1: return it.type == "produce";
    case 2: return it.type == "barcode";
    case 3: return it.type == "leftovers";
    default: return true;
  }
}

void commitUndo()
{
  if (undoKey.length()) {
    postAct(ACT_DELETE, undoKey, "");
    hiddenKeys.push_back({undoKey, millis()});
  }
  undoKey = "";
  undoName = "";
}

void refreshFromNet()
{
  xSemaphoreTake(dataMutex, portMAX_DELAY);
  uiItems = sharedItems;
  xSemaphoreGive(dataMutex);
  computeDays(uiItems);
  sortBySoonest(uiItems);

  // forget hidden keys once Firebase no longer lists them (or after 30 s)
  hiddenKeys.erase(std::remove_if(hiddenKeys.begin(), hiddenKeys.end(), [](const std::pair<String, uint32_t> &h) {
    if (millis() - h.second > 30000) return true;
    for (auto &it : uiItems) if (it.key == h.first) return false;
    return true;
  }), hiddenKeys.end());

  // keep the open sheet pointing at the same item
  if (detailIdx >= 0) {
    detailIdx = -1;
    for (size_t i = 0; i < uiItems.size(); i++) if (uiItems[i].key == detailKey) detailIdx = i;
  }
}

void rebuildVisible()
{
  visible.clear();
  for (size_t i = 0; i < uiItems.size(); i++) {
    if (uiItems[i].key == undoKey || isHidden(uiItems[i].key)) continue;   // eaten
    if (filterMatches(filterIdx, uiItems[i])) visible.push_back(i);
  }
}

// ================================================================= drawing helpers
String ellipsize(LovyanGFX &g, const String &s, int maxW)
{
  if (g.textWidth(s.c_str()) <= maxW) return s;
  String t = s;
  while (t.length() > 1 && g.textWidth((t + "...").c_str()) > maxW) t.remove(t.length() - 1);
  return t + "...";
}

void pill(LovyanGFX &g, int xRight, int cy, const String &text, uint32_t fg, uint32_t bg, const lgfx::IFont *font)
{
  g.setFont(font);
  int w = g.textWidth(text.c_str()) + 20;
  int h = 26;
  g.fillSmoothRoundRect(xRight - w, cy - h / 2, w, h, h / 2, bg);
  g.setTextColor(fg);
  g.setTextDatum(textdatum_t::middle_center);
  g.drawString(text.c_str(), xRight - w / 2, cy + 1);
}

void typeIcon(LovyanGFX &g, const String &type, int cx, int cy, uint32_t fg)
{
  if (type == "produce") {                       // leaf
    g.fillEllipse(cx, cy, 8, 13, fg);
    g.drawLine(cx, cy - 12, cx, cy + 13, (uint32_t)0xFFFFFF);
  } else if (type == "leftovers") {              // bowl
    g.fillArc(cx, cy - 2, 0, 14, 0, 180, fg);
    g.fillRect(cx - 16, cy - 4, 32, 3, fg);
  } else {                                        // box
    g.drawRect(cx - 12, cy - 9, 24, 20, fg);
    g.drawRect(cx - 11, cy - 8, 22, 18, fg);
    g.fillRect(cx - 12, cy - 9, 24, 6, fg);
  }
}

// ================================================================= screens
// Draws "<before><n>°F<after>" with middle-left datum (the fonts have no ° sign,
// so it is a small circle). Returns the x after the text.
int drawTempF(LovyanGFX &g, const String &before, int f, const String &after, int x, int y,
              uint32_t color)
{
  g.setTextColor(color);
  g.setTextDatum(textdatum_t::middle_left);
  String a = before + String(f);
  g.drawString(a.c_str(), x, y);
  x += g.textWidth(a.c_str());
  int r = g.fontHeight() >= 24 ? 4 : 3;
  g.drawCircle(x + r + 1, y - g.fontHeight() / 3, r, color);
  g.drawCircle(x + r + 1, y - g.fontHeight() / 3, r - 1, color);
  x += 2 * r + 4;
  String b = "F" + after;
  g.drawString(b.c_str(), x, y);
  return x + g.textWidth(b.c_str());
}

void drawHeader(LovyanGFX &g, bool showSettings)
{
  drawLogo(g, 20, 14, 40);
  g.setTextDatum(textdatum_t::middle_left);
  g.setFont(&fonts::FreeSansBold18pt7b);
  g.setTextColor(C_INK);
  g.drawString("FreshTrack", 70, 34);

  // date + time
  if (clockReady()) {
    time_t now = time(nullptr);
    struct tm t;
    localtime_r(&now, &t);
    static const char *DAYS[] = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"};
    static const char *MONTHS[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                   "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
    int h12 = t.tm_hour % 12; if (h12 == 0) h12 = 12;
    char buf[40];
    if (battKnown())                     // shorter, to make room for the battery
      snprintf(buf, sizeof(buf), "%s %d  %d:%02d %s", MONTHS[t.tm_mon],
               t.tm_mday, h12, t.tm_min, t.tm_hour < 12 ? "AM" : "PM");
    else
      snprintf(buf, sizeof(buf), "%s, %s %d   %d:%02d %s", DAYS[t.tm_wday], MONTHS[t.tm_mon],
               t.tm_mday, h12, t.tm_min, t.tm_hour < 12 ? "AM" : "PM");
    g.setFont(battKnown() ? &fonts::FreeSansBold9pt7b : &fonts::FreeSans12pt7b);
    g.setTextColor(C_INK_SOFT);
    g.setTextDatum(textdatum_t::middle_right);
    g.drawString(buf, showSettings ? 640 : 780, 34);
  }

  // fridge temperature (the last 30-minute average from the sensor)
  if (const ClimPt *c = latestClimate()) {
    bool warm = c->t > FRIDGE_SAFE_MAX_C;
    g.fillSmoothRoundRect(256, 14, 150, 40, 20, warm ? C_WARN_SOFT : C_GREEN_SOFT);
    g.setFont(&fonts::FreeSansBold12pt7b);
    drawTempF(g, "", toF(c->t), "  " + String((int)lroundf(c->h)) + "%", 272, 35,
              warm ? C_WARN : C_GREEN_DARK);
  }

  // System 2 battery: outline with a fill bar, then the percentage
  if (battKnown()) {
    int pct = battPercent(battVolts);
    bool low = pct <= BATT_LOW_PCT;
    uint32_t fg = low ? C_DANGER : C_GREEN_DARK;
    g.fillSmoothRoundRect(414, 14, 92, 40, 20, low ? C_DANGER_SFT : C_GREEN_SOFT);
    g.drawRoundRect(426, 26, 26, 16, 3, fg);
    g.fillRect(452, 30, 3, 8, fg);
    int fw = (22 * pct + 50) / 100;
    if (fw > 0) g.fillRect(428, 28, fw, 12, fg);
    g.setFont(&fonts::FreeSansBold9pt7b);
    g.setTextColor(fg);
    g.setTextDatum(textdatum_t::middle_left);
    g.drawString((String(pct) + "%").c_str(), 460, 35);
  }

  if (showSettings) {
    g.fillSmoothRoundRect(656, 14, 124, 40, 20, C_CARD);
    g.setFont(&fonts::FreeSansBold9pt7b);
    g.setTextColor(C_INK_SOFT);
    g.setTextDatum(textdatum_t::middle_center);
    g.drawString("Settings", 718, 35);
    addHit(656, 8, 144, 52, HIT_SETTINGS, 0);
  }
  g.setTextDatum(textdatum_t::top_left);
}

void statCard(LovyanGFX &g, int x, int y, int w, int h, const String &value, const char *label,
              uint32_t bg, uint32_t fg, uint32_t accent)
{
  g.fillSmoothRoundRect(x, y, w, h, 16, bg);
  if (bg == C_CARD) g.drawRoundRect(x, y, w, h, 16, C_BORDER_SFT);
  g.fillSmoothRoundRect(x + 14, y + h / 2 - 12, 6, 24, 3, accent);
  g.setTextDatum(textdatum_t::middle_left);
  g.setFont(&fonts::FreeSansBold18pt7b);
  g.setTextColor(fg);
  g.drawString(value.c_str(), x + 30, y + h / 2 - 1);
  g.setFont(&fonts::FreeSansBold9pt7b);
  g.setTextDatum(textdatum_t::middle_right);
  g.drawString(label, x + w - 16, y + h / 2);
  g.setTextDatum(textdatum_t::top_left);
}

#define CARD_W   376
#define CARD_H   76
#define GRID_X   16
#define GRID_Y   176
#define GRID_GAP 16
#define ROW_GAP  8
#define PER_PAGE 6

void drawCard(LovyanGFX &g, const Item &it, int idx, int x, int y)
{
  uint32_t fg, bg;
  statusColors(it, fg, bg);

  g.fillSmoothRoundRect(x, y, CARD_W, CARD_H, 16, C_CARD);
  g.drawRoundRect(x, y, CARD_W, CARD_H, 16, C_BORDER_SFT);

  // icon tile
  g.fillSmoothRoundRect(x + 12, y + 15, 46, 46, 12, bg);
  typeIcon(g, it.type, x + 35, y + 38, fg);

  // Eaten button
  int bx = x + CARD_W - 86, by = y + 20, bw = 74, bh = 36;
  g.fillSmoothRoundRect(bx, by, bw, bh, 10, C_BORDER);
  g.fillSmoothRoundRect(bx + 1, by + 1, bw - 2, bh - 2, 9, C_CARD);
  g.setFont(&fonts::FreeSansBold9pt7b);
  g.setTextColor(C_GREEN_DARK);
  g.setTextDatum(textdatum_t::middle_center);
  g.drawString("Eaten", bx + bw / 2, by + bh / 2);

  int textX = x + 70;
  int textW = bx - 10 - textX;

  // name
  g.setFont(&fonts::FreeSansBold12pt7b);
  g.setTextColor(C_INK);
  g.setTextDatum(textdatum_t::middle_left);
  g.drawString(ellipsize(g, it.name, textW).c_str(), textX, y + 19);

  // status pill + type / fullness
  String pt = pillText(it);
  g.setFont(&fonts::FreeSansBold9pt7b);
  int pillW = g.textWidth(pt.c_str()) + 20;
  pill(g, textX + pillW, y + 45, pt, fg, bg, &fonts::FreeSansBold9pt7b);
  String fl = fullnessText(it.fullness);
  String sub = (fl == "Full" || fl == "Empty") ? fl : fl + " full";
  g.setFont(&fonts::FreeSans9pt7b);
  g.setTextColor(C_MUTED);
  g.setTextDatum(textdatum_t::middle_left);
  g.drawString(ellipsize(g, sub, textW - pillW - 10).c_str(), textX + pillW + 10, y + 46);

  // fullness bar
  g.fillSmoothRoundRect(textX, y + 64, textW, 5, 2, C_BORDER_SFT);
  int fw = (int)(textW * fullnessLevel(it.fullness));
  if (fw > 4) g.fillSmoothRoundRect(textX, y + 64, fw, 5, 2, fg);
  g.setTextDatum(textdatum_t::top_left);

  addHit(x, y, CARD_W - 92, CARD_H, HIT_CARD, idx);
  addHit(bx - 6, y, bw + 18, CARD_H, HIT_EATEN, idx);
}

// "How full is it?" slider: Empty on the left, Full on the right, five stops.
// idx is the FULLNESS_VALUES index (0 = Full ... 4 = Empty). The track's
// touch area is registered as one hit; slideStop() turns a finger x into a stop.
#define SLIDE_PAD 18                              // track inset from the hit edges

void fullSlider(LovyanGFX &g, int x, int y, int w, int idx, uint8_t hitKind)
{
  int stop = 4 - idx;                             // 0 = empty ... 4 = full
  int tx = x + SLIDE_PAD, tw = w - 2 * SLIDE_PAD, ty = y + 14;
  g.fillSmoothRoundRect(tx, ty - 5, tw, 10, 5, C_FIELD);
  int kx = tx + tw * stop / 4;
  if (stop > 0) g.fillSmoothRoundRect(tx, ty - 5, kx - tx, 10, 5, C_GREEN);
  for (int s = 0; s < 5; s++) {
    int px = tx + tw * s / 4;
    g.fillSmoothCircle(px, ty, 3, s <= stop ? (uint32_t)0xFFFFFF : C_BORDER);
  }
  g.fillSmoothCircle(kx, ty, 15, C_GREEN_DARK);
  g.fillSmoothCircle(kx, ty, 6, (uint32_t)0xFFFFFF);

  g.setTextDatum(textdatum_t::top_center);
  for (int s = 0; s < 5; s++) {
    bool sel = (s == stop);
    g.setFont(sel ? &fonts::FreeSansBold12pt7b : &fonts::FreeSans12pt7b);
    g.setTextColor(sel ? C_GREEN_DARK : C_MUTED);
    g.drawString(FULLNESS_LABELS[4 - s], tx + tw * s / 4, ty + 22);
  }
  g.setTextDatum(textdatum_t::top_left);
  addHit(x, y - 8, w, 66, hitKind, 0);
}

// FULLNESS_VALUES index for a finger at fx on a slider hit area.
int slideStop(const Hit *h, int fx)
{
  int tx = h->x + SLIDE_PAD, tw = h->w - 2 * SLIDE_PAD;
  int stop = ((fx - tx) * 4 + tw / 2) / tw;       // nearest stop
  if (stop < 0) stop = 0;
  if (stop > 4) stop = 4;
  return 4 - stop;
}

void chip(LovyanGFX &g, int x, int y, int w, int h, const char *label, bool sel,
          const lgfx::IFont *font = &fonts::FreeSansBold9pt7b)
{
  g.fillSmoothRoundRect(x, y, w, h, h / 2 < 14 ? h / 2 : 14, sel ? C_GREEN_SOFT : C_FIELD);
  if (sel) g.drawRoundRect(x, y, w, h, h / 2 < 14 ? h / 2 : 14, C_GREEN);
  g.setFont(font);
  g.setTextColor(sel ? C_GREEN_DARK : C_INK_SOFT);
  g.setTextDatum(textdatum_t::middle_center);
  g.drawString(label, x + w / 2, y + h / 2 + 1);
  g.setTextDatum(textdatum_t::top_left);
}

// Camera pop-up for reading the date: a white card over the Add page with one
// still photo and big buttons. No live video (the panel redraws too slowly
// for it to look right).
// Draws text wrapped at about `chars` characters, up to `maxLines` lines.
// Returns how many lines it used. Font and colour are set by the caller.
int wrapText(LovyanGFX &g, const String &text, int x, int y, int chars, int maxLines, int lineH)
{
  String rest = text;
  rest.trim();
  int line = 0;
  for (; line < maxLines && rest.length(); line++) {
    int cut = (int)rest.length() <= chars ? rest.length() : rest.lastIndexOf(' ', chars);
    if (cut <= 0) cut = std::min((int)rest.length(), chars);
    String part = rest.substring(0, cut);
    rest = rest.substring(cut);
    rest.trim();
    if (line == maxLines - 1 && rest.length()) part += "...";
    g.drawString(part.c_str(), x, y + line * lineH);
  }
  return line;
}

// "1 day", "5 days", "3 weeks", "2 months"
String daysText(int d)
{
  if (d >= 60) return String((d + 15) / 30) + " months";
  if (d >= 14 && d % 7 == 0) return String(d / 7) + " weeks";
  return d == 1 ? String("1 day") : String(d) + " days";
}

void popBtn(LovyanGFX &g, int x, int y, int w, int h, const char *label, uint32_t bg,
            uint32_t fg, const lgfx::IFont *font, uint8_t hit)
{
  g.fillSmoothRoundRect(x, y, w, h, 14, bg);
  g.setFont(font);
  g.setTextColor(fg);
  g.setTextDatum(textdatum_t::middle_center);
  g.drawString(label, x + w / 2, y + h / 2 + 1);
  g.setTextDatum(textdatum_t::top_left);
  if (hit) addHit(x - 6, y - 6, w + 12, h + 12, hit, 0);
}

void drawCamPopup(LovyanGFX &g)
{
  g.fillRectAlpha(0, 0, SCREEN_WIDTH, SCREEN_HEIGHT, 110, C_INK);   // dim the Add page
  addHit(0, 0, SCREEN_WIDTH, SCREEN_HEIGHT, HIT_SWALLOW, 0);       // nothing behind is tappable

  const int cx = 72, cy = 55, cw = 656, ch = 370;
  g.fillSmoothRoundRect(cx, cy, cw, ch, 24, C_CARD);

  // header + close
  g.setFont(&fonts::FreeSansBold18pt7b);
  g.setTextColor(C_INK);
  g.setTextDatum(textdatum_t::middle_left);
  g.drawString(camPurpose ? "Scan produce" : "Read the date", cx + 24, cy + 38);
  g.fillSmoothCircle(cx + cw - 40, cy + 38, 20, C_FIELD);
  g.setFont(&fonts::FreeSansBold12pt7b);
  g.setTextColor(C_INK_SOFT);
  g.setTextDatum(textdatum_t::middle_center);
  g.drawString("X", cx + cw - 40, cy + 39);
  g.setTextDatum(textdatum_t::top_left);
  addHit(cx + cw - 76, cy, 76, 76, HIT_C_BACK, 0);

  // photo: 1280x720 at 0.3 = 384x216
  const int px = cx + 24, py = cy + 76, pw = 384, ph = 216;
  bool havePhoto = previewImg && previewLen;
  g.fillSmoothRoundRect(px, py, pw, ph, 14, C_FIELD);
  if (havePhoto) {
    g.setClipRect(px, py, pw, ph);
    g.drawJpg(previewImg, previewLen, px, py, pw, ph, 0, 0, 0.3f, 0.3f);
    g.clearClipRect();
    g.drawRoundRect(px, py, pw, ph, 14, C_BORDER);
  } else {
    g.setTextDatum(textdatum_t::middle_center);
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextColor(C_INK_SOFT);
    g.drawString(camSnapping ? "Taking the photo..." : "No photo yet", px + pw / 2, py + ph / 2 - 12);
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_MUTED);
    g.drawString(camSnapping ? "Hold the item still" : "It will show up here", px + pw / 2, py + ph / 2 + 18);
    g.setTextDatum(textdatum_t::top_left);
  }

  bool busy = camPurpose ? addCheckingProduce : addReadingDate;

  // under the photo: what went wrong, the produce answer, or a tip
  int ty = py + ph + 14;
  if (addMsg.length()) {
    g.setFont(&fonts::FreeSansBold9pt7b);
    g.setTextColor(C_DANGER);
    wrapText(g, addMsg, px, ty, 44, 3, 22);
  } else if (prodShown) {
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_INK_SOFT);
    int used = wrapText(g, prodNote.length() ? prodNote : prodTip, px, ty, 46, 2, 20);
    String keep = "Keep it in the " + prodWhere;
    if (prodFridge >= 0) keep += "  -  fridge: " + daysText(prodFridge);
    g.setFont(&fonts::FreeSansBold9pt7b);
    g.setTextColor(C_GREEN_DARK);
    g.drawString(ellipsize(g, keep, pw).c_str(), px, ty + used * 20 + 4);
  } else {
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_MUTED);
    if (camPurpose) {
      g.drawString("Hold the fruit or vegetable 20-30 cm from", px, ty);
      g.drawString("the camera, in the middle of the picture.", px, ty + 22);
    } else {
      g.drawString("Hold the printed date 10-15 cm from the camera,", px, ty);
      g.drawString("in the middle of the picture.", px, ty + 22);
    }
  }

  // right column
  const int rx = px + pw + 20, rw = cx + cw - 24 - rx;
  const int by = py + 110;
  if (prodShown) {
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextColor(C_INK);
    g.drawString(ellipsize(g, prodName, rw).c_str(), rx, py + 4);
    uint32_t cfg = C_GREEN_DARK;
    if (prodCond == "overripe") cfg = C_WARN;
    if (prodCond == "spoiling") cfg = C_DANGER;
    if (prodCond == "unknown" || !prodCond.length()) cfg = C_MUTED;
    String cond = prodCond.length() ? prodCond : String("unknown");
    cond.setCharAt(0, toupper(cond[0]));
    g.setFont(&fonts::FreeSansBold9pt7b);
    g.setTextColor(cfg);
    g.drawString(cond.c_str(), rx, py + 34);
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_MUTED);
    g.drawString("Use within", rx, py + 60);
    g.setFont(&fonts::FreeSansBold18pt7b);
    g.setTextColor(prodUse == 0 ? C_DANGER : C_GREEN_DARK);
    String use = prodUse < 0 ? String("Check it") : prodUse == 0 ? String("Today") : daysText(prodUse);
    g.drawString(ellipsize(g, use, rw).c_str(), rx, py + 78);
    popBtn(g, rx, py + 122, rw, 56, "Use this", C_GREEN, (uint32_t)0xFFFFFF, &fonts::FreeSansBold12pt7b, HIT_C_USE);
    popBtn(g, rx, py + 188, rw, 44, "Retake", C_FIELD, C_INK_SOFT, &fonts::FreeSansBold9pt7b, HIT_C_CAPTURE);
    return;
  }

  const char *title = busy      ? (camPurpose ? "Checking it" : "Reading the date")
                    : havePhoto ? (camPurpose ? "Is it clear?" : "Is the date clear?")
                    : camSnapping ? "One moment"
                                  : "Take a photo";
  g.setFont(&fonts::FreeSansBold12pt7b);
  g.setTextColor(C_INK);
  g.drawString(title, rx, py + 4);
  g.setFont(&fonts::FreeSans9pt7b);
  g.setTextColor(C_MUTED);
  if (busy) {
    g.drawString("This takes a few", rx, py + 38);
    g.drawString("seconds.", rx, py + 58);
  } else if (havePhoto) {
    g.drawString(camPurpose ? "Submit to check it, or" : "Submit to read it, or", rx, py + 38);
    g.drawString("Retake if it's blurry.", rx, py + 58);
  } else if (!camSnapping) {
    g.drawString(camPurpose ? "Point the food at" : "Point the date at", rx, py + 38);
    g.drawString("the camera first.", rx, py + 58);
  }

  if (busy) {
    popBtn(g, rx, by, rw, 68, camPurpose ? "Checking..." : "Reading...", C_FIELD, C_MUTED, &fonts::FreeSansBold12pt7b, 0);
  } else if (havePhoto) {
    popBtn(g, rx, by, rw, 68, "Submit", C_GREEN, (uint32_t)0xFFFFFF, &fonts::FreeSansBold18pt7b, HIT_C_SUBMIT);
    popBtn(g, rx, by + 80, rw, 56, "Retake", C_FIELD, C_INK_SOFT, &fonts::FreeSansBold12pt7b, HIT_C_CAPTURE);
  } else if (camSnapping) {
    popBtn(g, rx, by, rw, 68, "Taking...", C_FIELD, C_MUTED, &fonts::FreeSansBold12pt7b, 0);
  } else {
    popBtn(g, rx, by, rw, 68, "Take photo", C_GREEN, (uint32_t)0xFFFFFF, &fonts::FreeSansBold12pt7b, HIT_C_CAPTURE);
  }
}

// Produce drop-down list, opened from the box under "Add to fridge".
// 4 x 5 big buttons over the rest of the page; the last one types a name.
void drawProduceMenu(LovyanGFX &g)
{
  const int px = 24, py = 172, pw = 752, ph = 304;
  addHit(0, py - 4, SCREEN_WIDTH, SCREEN_HEIGHT - py + 4, HIT_SWALLOW, 0);   // nothing under it
  g.fillSmoothRoundRect(px + 2, py + 3, pw, ph, 16, C_BORDER);               // shadow
  g.fillSmoothRoundRect(px, py, pw, ph, 16, C_CARD);
  g.drawRoundRect(px, py, pw, ph, 16, C_BORDER);
  const int cw = 178, ch = 52, gap = 8;
  for (int i = 0; i < 20; i++) {
    int x = px + 8 + (i % 4) * (cw + gap), y = py + 8 + (i / 4) * (ch + 7);
    if (i < PRODUCE_N) {
      chip(g, x, y, cw, ch, PRODUCE[i], addName == PRODUCE[i], &fonts::FreeSansBold12pt7b);
      addHit(x, y, cw, ch, HIT_A_PROD, i);
    } else {
      chip(g, x, y, cw, ch, "Other... type it", false, &fonts::FreeSansBold9pt7b);
      addHit(x, y, cw, ch, HIT_A_NAME, 0);
    }
  }
}

// Add-to-fridge page: uses the whole screen so every button is big enough.
void drawAddSheet(LovyanGFX &g)
{

  g.fillScreen(C_CARD);
  addHit(0, 0, SCREEN_WIDTH, SCREEN_HEIGHT, HIT_SWALLOW, 0);     // nothing behind is tappable

  // ---- header: y 0..60 ----
  g.setFont(&fonts::FreeSansBold18pt7b);
  g.setTextColor(C_INK);
  g.setTextDatum(textdatum_t::middle_left);
  g.drawString("Add to fridge", 24, 31);
  g.fillSmoothRoundRect(432, 8, 344, 48, 14, C_FIELD);
  for (int t = 0; t < 3; t++) {
    int tx = 436 + t * 113;
    bool sel = (t == addType);
    if (sel) g.fillSmoothRoundRect(tx, 12, 110, 40, 11, C_CARD);
    g.setFont(&fonts::FreeSansBold9pt7b);
    g.setTextColor(sel ? C_GREEN_DARK : C_MUTED);
    g.setTextDatum(textdatum_t::middle_center);
    g.drawString(ADD_TABS[t], tx + 55, 33);
    addHit(tx, 2, 110, 60, HIT_A_TYPE, t);
  }
  g.setTextDatum(textdatum_t::top_left);

  // ---- name: y 68..168 ----
  const int ny = 68;
  if (addType == 0) {                                          // Packaged
    g.fillSmoothRoundRect(24, ny, 752, 100, 16, C_FIELD);
    g.setTextDatum(textdatum_t::middle_left);
    if (addLookingUp) {
      g.setFont(&fonts::FreeSansBold12pt7b);
      g.setTextColor(C_INK_SOFT);
      g.drawString(("Looking up " + addBarcode + " ...").c_str(), 48, ny + 50);
    } else if (!addBarcode.length() && !addName.length()) {
      g.setFont(&fonts::FreeSansBold12pt7b);
      g.setTextColor(C_INK);
      g.drawString("Scan a barcode with the scanner", 48, ny + 36);
      g.setFont(&fonts::FreeSans12pt7b);
      g.setTextColor(C_MUTED);
      g.drawString("or tap here to type the name", 48, ny + 68);
      addHit(24, ny, 752, 100, HIT_A_NAME, 0);
    } else {
      int tx = 48, tw = 520;
      if (addImg && addImgLen) {                               // product photo
        g.fillSmoothRoundRect(36, ny + 10, 80, 80, 12, (uint32_t)0xFFFFFF);
        g.setClipRect(36, ny + 10, 80, 80);
        g.drawJpg(addImg, addImgLen, 36, ny + 10, 80, 80, 0, 0, 0.40f, 0.40f);
        g.clearClipRect();
        tx = 132; tw = 440;
      }
      g.setFont(&fonts::FreeSansBold18pt7b);
      g.setTextColor(addName.length() ? C_INK : C_MUTED);
      String shown = addName.length() ? addName : String("Name not found");
      g.drawString(ellipsize(g, shown, tw).c_str(), tx, ny + 36);
      g.setFont(&fonts::FreeSans9pt7b);
      g.setTextColor(addNotFound && !addName.length() ? C_WARN : C_MUTED);
      String info = addBarcode.length() ? "UPC " + addBarcode : String("Typed by hand");
      if (addNotFound && !addName.length()) info = "Not in the food database - tap Type name.";
      g.drawString(ellipsize(g, info, tw + 10).c_str(), tx, ny + 72);
      g.fillSmoothRoundRect(604, ny + 28, 152, 44, 22, C_CARD);
      g.setFont(&fonts::FreeSansBold9pt7b);
      g.setTextColor(C_GREEN_DARK);
      g.setTextDatum(textdatum_t::middle_center);
      g.drawString(addName.length() ? "Edit name" : "Type name", 680, ny + 50);
      addHit(24, ny, 752, 100, HIT_A_NAME, 0);
    }
    g.setTextDatum(textdatum_t::top_left);
  } else if (addType == 1) {                                   // Produce
    // Drop-down (left) and a big Scan produce button (right), both 100 px tall.
    g.fillSmoothRoundRect(24, ny, 464, 100, 16, addProdMenu ? C_GREEN_SOFT : C_FIELD);
    if (addProdMenu) g.drawRoundRect(24, ny, 464, 100, 16, C_GREEN);
    g.setTextDatum(textdatum_t::middle_left);
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_MUTED);
    g.drawString("Produce", 48, ny + 26);
    g.setFont(addName.length() ? &fonts::FreeSansBold18pt7b : &fonts::FreeSansBold12pt7b);
    g.setTextColor(addName.length() ? C_INK : C_INK_SOFT);
    g.drawString(ellipsize(g, addName.length() ? addName : String("Tap to choose"), 360).c_str(), 48, ny + 62);
    // chevron: down when closed, up when open
    int cx = 448, cy = ny + 50;
    if (addProdMenu) g.fillTriangle(cx - 12, cy + 6, cx + 12, cy + 6, cx, cy - 8, C_GREEN_DARK);
    else             g.fillTriangle(cx - 12, cy - 6, cx + 12, cy - 6, cx, cy + 8, C_INK_SOFT);
    addHit(24, ny, 464, 100, HIT_A_PMENU, 0);

    // Scan produce: photo -> check (name, how ripe, how long it keeps)
    g.fillSmoothRoundRect(500, ny, 276, 100, 16, C_GREEN);
    g.setTextDatum(textdatum_t::middle_center);
    g.setFont(&fonts::FreeSansBold18pt7b);
    g.setTextColor((uint32_t)0xFFFFFF);
    g.drawString("Scan produce", 638, ny + 40);
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_GREEN_SOFT);
    g.drawString("Photo: name + ripeness", 638, ny + 74);
    g.setTextDatum(textdatum_t::top_left);
    addHit(496, ny - 4, 284, 108, HIT_A_SCANPROD, 0);
  } else {                                                     // Leftovers
    g.fillSmoothRoundRect(24, ny, 752, 100, 16, C_FIELD);
    g.setTextDatum(textdatum_t::middle_left);
    g.setFont(addName.length() ? &fonts::FreeSansBold18pt7b : &fonts::FreeSans12pt7b);
    g.setTextColor(addName.length() ? C_INK : C_MUTED_LT);
    g.drawString(addName.length() ? ellipsize(g, addName, 700).c_str() : "Tap to type a name, e.g. Pizza, Rice, Pasta", 48, ny + 50);
    g.setTextDatum(textdatum_t::top_left);
    addHit(24, ny, 752, 100, HIT_A_NAME, 0);
  }

  // ---- fullness: label y 178, slider y 198..250 ----
  g.setFont(&fonts::FreeSansBold9pt7b);
  g.setTextColor(C_INK_SOFT);
  g.drawString("How full is it?", 24, 178);
  fullSlider(g, 24, 198, 752, addFull, HIT_A_FULL);

  // ---- expiration: label y 258, row y 280..336, quick chips y 346..390 ----
  g.setFont(&fonts::FreeSansBold9pt7b);
  g.setTextColor(C_INK_SOFT);
  g.drawString("Expiration date", 24, 256);

  String when;
  uint32_t whenColor = C_INK;
  if (addDays == -2)      { when = "Not set yet";              whenColor = C_MUTED; }
  else if (addDays == -1) { when = "No date (set it later)";   whenColor = C_WARN; }
  else if (addDays == 0)  when = prettyInDays(0) + " (today)";
  else if (addDays == 1)  when = prettyInDays(1) + " (tomorrow)";
  else                    when = prettyInDays(addDays) + " (" + String(addDays) + " days)";
  if (addReadingDate) { when = "Reading the date..."; whenColor = C_INK_SOFT; }

  bool canRead = (addType == 0);
  int boxW = canRead ? 352 : 600;
  // [-] [ date ] [+]
  g.fillSmoothRoundRect(24, 280, 64, 56, 14, C_FIELD);
  g.fillSmoothRoundRect(96, 280, boxW, 56, 14, C_FIELD);
  g.fillSmoothRoundRect(96 + boxW + 8, 280, 64, 56, 14, C_FIELD);
  g.setFont(&fonts::FreeSansBold18pt7b);
  g.setTextColor(C_INK);
  g.setTextDatum(textdatum_t::middle_center);
  g.drawString("-", 56, 306);
  g.drawString("+", 96 + boxW + 40, 308);
  g.setFont(&fonts::FreeSansBold12pt7b);
  g.setTextColor(whenColor);
  g.drawString(ellipsize(g, when, boxW - 20).c_str(), 96 + boxW / 2, 309);
  addHit(20, 274, 72, 68, HIT_A_MINUS, 0);
  addHit(96 + boxW + 4, 274, 72, 68, HIT_A_PLUS, 0);
  if (canRead) {                                               // big "Read date" button
    int bx = 96 + boxW + 80;                                   // 528
    g.fillSmoothRoundRect(bx, 280, 776 - bx, 56, 14, addReadingDate ? C_FIELD : C_GREEN);
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextColor(addReadingDate ? C_MUTED : (uint32_t)0xFFFFFF);
    g.drawString(addReadingDate ? "Reading..." : "Read date", bx + (776 - bx) / 2, 309);
    addHit(bx - 4, 272, 776 - bx + 12, 72, HIT_A_READ, 0);
  }
  g.setTextDatum(textdatum_t::top_left);

  for (int q = 0; q < 5; q++) {
    int w = 146, x = 24 + q * (w + 5);
    chip(g, x, 346, w, 44, QUICK_LABELS[q], addDays == QUICK_DAYS[q]);
    addHit(x, 342, w, 52, HIT_A_QUICK, q);
  }

  // ---- message + buttons: y 400..472 ----
  if (addMsg.length()) {
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_DANGER);
    g.setTextDatum(textdatum_t::middle_left);
    g.drawString(ellipsize(g, addMsg, 750).c_str(), 24, 404);
    g.setTextDatum(textdatum_t::top_left);
  }
  g.fillSmoothRoundRect(24, 416, 220, 56, 14, C_FIELD);
  g.fillSmoothRoundRect(256, 416, 520, 56, 14, C_GREEN);
  g.setFont(&fonts::FreeSansBold12pt7b);
  g.setTextDatum(textdatum_t::middle_center);
  g.setTextColor(C_INK_SOFT);
  g.drawString("Cancel", 134, 444);
  g.setTextColor((uint32_t)0xFFFFFF);
  g.drawString("Save", 516, 444);
  g.setTextDatum(textdatum_t::top_left);
  addHit(20, 412, 228, 68, HIT_A_CANCEL, 0);
  addHit(252, 412, 528, 68, HIT_A_SAVE, 0);

  if (addType == 1 && addProdMenu && !camOpen) drawProduceMenu(g);
  if (camOpen) drawCamPopup(g);
}

// Produce as a bar chart: one row per item, soonest first, bar length =
// days left (up to 14), colored like the cards. Tap a row for its sheet.
void drawProduceChart(LovyanGFX &g, int start)
{
  const int top = 176, x0 = 210, bw = 480, maxDays = 14;
  g.fillSmoothRoundRect(16, top, 768, 252, 16, C_CARD);
  g.drawRoundRect(16, top, 768, 252, 16, C_BORDER_SFT);

  int fresh = 0, soon = 0, gone = 0;
  for (int i : visible) {
    const Item &it = uiItems[i];
    if (!it.hasDays) continue;
    if (it.days <= 0) gone++;
    else if (it.days <= EXPIRING_SOON_DAYS) soon++;
    else fresh++;
  }
  g.setFont(&fonts::FreeSansBold9pt7b);
  g.setTextDatum(textdatum_t::middle_left);
  g.setTextColor(C_INK);
  g.drawString("Days left", 32, top + 18);
  g.setTextDatum(textdatum_t::middle_right);
  g.setTextColor(C_INK_SOFT);
  g.drawString((String("Fresh ") + fresh + "   Use soon " + soon + "   Expired " + gone).c_str(), 768, top + 18);
  // scale: 0, 1 week, 2 weeks
  g.setFont(&fonts::FreeSans9pt7b);
  g.setTextColor(C_MUTED);
  g.setTextDatum(textdatum_t::middle_center);
  for (int d = 0; d <= maxDays; d += 7) {
    int x = x0 + bw * d / maxDays;
    g.drawFastVLine(x, top + 34, 8 * 26, C_BORDER_SFT);
    g.drawString(d == 0 ? "0" : d == 7 ? "1 wk" : "2 wk+", x, top + 244);
  }

  for (int r = 0; r < CHART_ROWS && start + r < (int)visible.size(); r++) {
    int idx = visible[start + r];
    const Item &it = uiItems[idx];
    int y = top + 36 + r * 26;
    uint32_t fg, bg;
    statusColors(it, fg, bg);
    g.setFont(&fonts::FreeSansBold9pt7b);
    g.setTextColor(C_INK);
    g.setTextDatum(textdatum_t::middle_left);
    g.drawString(ellipsize(g, it.name, 165).c_str(), 32, y + 10);
    g.fillSmoothRoundRect(x0, y + 3, bw, 14, 7, C_BORDER_SFT);
    String label;
    if (!it.hasDays) label = "No date";
    else if (it.days < 0) label = "Expired";
    else if (it.days == 0) label = "Today";
    else label = String(it.days) + (it.days == 1 ? " day" : " days");
    if (it.hasDays) {
      int d = it.days < 0 ? 0 : (it.days > maxDays ? maxDays : it.days);
      int w = bw * d / maxDays;
      if (w < 14) w = 14;                 // expired / today still shows a stub
      g.fillSmoothRoundRect(x0, y + 3, w, 14, 7, fg);
    }
    g.setTextColor(fg);
    g.drawString(label.c_str(), x0 + bw + 12, y + 10);
    addHit(16, y - 1, 768, 26, HIT_CARD, idx);
  }
  g.setTextDatum(textdatum_t::top_left);
}

// ================================================================= stats page
// Two tabs: Fridge (System 2: temperature, humidity, pressure, gas, battery,
// and 24 h graphs) and Food (fresh / use soon / expired for everything, plus
// days left per item).

String agoText(uint32_t ms)
{
  uint32_t s = ms / 1000;
  if (s < 60) return String(s) + " s ago";
  if (s < 3600) return String(s / 60) + " min ago";
  return String(s / 3600) + " h ago";
}

void statsCard(LovyanGFX &g, int x, int y, int w, int h, const char *title)
{
  g.fillSmoothRoundRect(x, y, w, h, 16, C_CARD);
  g.drawRoundRect(x, y, w, h, 16, C_BORDER_SFT);
  g.setFont(&fonts::FreeSansBold9pt7b);
  g.setTextColor(C_INK_SOFT);
  g.setTextDatum(textdatum_t::top_left);
  g.drawString(title, x + 16, y + 12);
}

// A line graph of the 30-minute windows over the last 24 h.
// which: 0 = temperature (F, with the 40 F line), 1 = humidity (%).
void climateGraph(LovyanGFX &g, int x, int y, int w, int h, int which)
{
  statsCard(g, x, y, w, h, which == 0 ? "Temperature, last 24 h" : "Humidity, last 24 h");
  int gx = x + 46, gy = y + 40, gw = w - 62, gh = h - 74;
  time_t now = time(nullptr);
  bool clock = now > 1700000000;
  uint32_t t1 = clock ? (uint32_t)now : (climN ? climPts[climN - 1].ts : 0);
  uint32_t t0 = t1 - 24UL * 3600UL;

  float vals[CLIM_KEEP];
  uint32_t tss[CLIM_KEEP];
  int n = 0;
  for (int i = 0; i < climN; i++) {
    if (climPts[i].ts < t0) continue;
    tss[n] = climPts[i].ts;
    vals[n] = which == 0 ? climPts[i].t * 9.0f / 5.0f + 32.0f : climPts[i].h;
    n++;
  }
  if (n < 2) {
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_MUTED);
    g.setTextDatum(textdatum_t::middle_center);
    g.drawString("Collecting data...", x + w / 2, y + h / 2 - 8);
    g.drawString("One point every 30 minutes", x + w / 2, y + h / 2 + 14);
    g.setTextDatum(textdatum_t::top_left);
    return;
  }
  float lo = vals[0], hi = vals[0];
  for (int i = 1; i < n; i++) { lo = std::min(lo, vals[i]); hi = std::max(hi, vals[i]); }
  if (which == 0) { lo = std::min(lo, 33.0f); hi = std::max(hi, 42.0f); }   // keep 40 F in view
  else            { lo = std::max(0.0f, lo - 5); hi = std::min(100.0f, hi + 5); }
  if (hi - lo < 4) { hi += 2; lo -= 2; }
  auto px = [&](uint32_t ts) { return gx + (int)((int64_t)(ts - t0) * gw / (int64_t)(t1 - t0)); };
  auto py = [&](float v) { return gy + gh - (int)((v - lo) * gh / (hi - lo)); };

  // grid + labels
  g.setFont(&fonts::FreeSans9pt7b);
  g.setTextColor(C_MUTED);
  g.setTextDatum(textdatum_t::middle_right);
  for (int k = 0; k <= 2; k++) {
    float v = lo + (hi - lo) * k / 2;
    int yy = py(v);
    g.drawFastHLine(gx, yy, gw, C_BORDER_SFT);
    g.drawString(String((int)lroundf(v)).c_str(), gx - 6, yy);
  }
  g.setTextDatum(textdatum_t::top_center);
  g.drawString("24 h ago", gx + 24, gy + gh + 6);
  g.drawString("12 h", gx + gw / 2, gy + gh + 6);
  g.drawString("now", gx + gw - 14, gy + gh + 6);
  if (which == 0) {                                    // USDA 40 F limit, dashed
    int yy = py(40.0f);
    for (int xx = gx; xx < gx + gw; xx += 10) g.drawFastHLine(xx, yy, 5, C_DANGER);
    g.setTextColor(C_DANGER);
    g.setTextDatum(textdatum_t::bottom_right);
    g.drawString("40 limit", gx + gw, yy - 2);
  }

  // line: a gap of more than 1 h between windows breaks it
  uint32_t col = which == 0 ? C_GREEN_DARK : (uint32_t)0x2F6FDB;
  for (int i = 1; i < n; i++) {
    if (tss[i] - tss[i - 1] > 3600) continue;
    int x0 = px(tss[i - 1]), y0 = py(vals[i - 1]), x1 = px(tss[i]), y1 = py(vals[i]);
    g.drawLine(x0, y0, x1, y1, col);
    g.drawLine(x0, y0 + 1, x1, y1 + 1, col);
  }
  g.fillSmoothCircle(px(tss[n - 1]), py(vals[n - 1]), 4,
                     which == 0 && vals[n - 1] > 40.0f ? C_DANGER : col);
  g.setTextDatum(textdatum_t::top_left);
}

void drawStatsFridge(LovyanGFX &g)
{
  // ---- now: temperature, humidity, pressure, gas ----
  statsCard(g, 16, 70, 520, 124, "Inside the fridge now");
  bool live = liveKnown();
  const ClimPt *c = latestClimate();
  if (live || c) {
    float t = live ? liveT : c->t, hum = live ? liveH : c->h;
    bool warm = t > FRIDGE_SAFE_MAX_C;
    g.setFont(&fonts::FreeSansBold24pt7b);
    int end = drawTempF(g, "", toF(t), "", 32, 128, warm ? C_DANGER : C_GREEN_DARK);
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextColor(C_INK);
    g.setTextDatum(textdatum_t::middle_left);
    int cx = std::max(end + 24, 170);
    g.drawString((String((int)lroundf(hum)) + "% humidity").c_str(), cx, 110);
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_INK_SOFT);
    if (live) {
      g.drawString((String(liveP, 0) + " hPa   gas " + String(liveG, 1) + " kOhm").c_str(), cx, 140);
      g.setTextColor(C_MUTED);
      g.drawString(("Live reading, " + agoText(millis() - liveAtMs)).c_str(), 32, 176);
    } else {
      g.setTextColor(C_MUTED);
      g.drawString("30-minute average (waiting for a live reading)", 32, 176);
    }
    if (warm) {
      g.setFont(&fonts::FreeSansBold9pt7b);
      g.setTextColor(C_DANGER);
      g.setTextDatum(textdatum_t::middle_right);
      g.drawString("Above 40 F", 520, 176);
    }
  } else {
    g.setFont(&fonts::FreeSans12pt7b);
    g.setTextColor(C_MUTED);
    g.setTextDatum(textdatum_t::middle_left);
    g.drawString("No reading from System 2 yet", 32, 124);
    g.setFont(&fonts::FreeSans9pt7b);
    g.drawString("Check System 2 is on and the main board is running.", 32, 156);
  }

  // ---- System 2 battery ----
  statsCard(g, 548, 70, 236, 124, "System 2 battery");
  if (battKnown()) {
    int pct = battPercent(battVolts);
    bool low = pct <= BATT_LOW_PCT;
    uint32_t fg = low ? C_DANGER : C_GREEN_DARK;
    int bx = 566, by = 104, bw = 70, bh = 36;
    g.drawRoundRect(bx, by, bw, bh, 6, fg);
    g.drawRoundRect(bx + 1, by + 1, bw - 2, bh - 2, 5, fg);
    g.fillRect(bx + bw, by + 11, 5, 14, fg);
    int fw = (bw - 8) * pct / 100;
    if (fw > 0) g.fillRect(bx + 4, by + 4, fw, bh - 8, fg);
    g.setFont(&fonts::FreeSansBold18pt7b);
    g.setTextColor(fg);
    g.setTextDatum(textdatum_t::middle_left);
    g.drawString((String(pct) + "%").c_str(), 650, by + bh / 2);
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(low ? C_DANGER : C_MUTED);
    g.drawString(low ? "Low - charge it soon" : (String(battVolts, 2) + " V   " + agoText(millis() - battAtMs)).c_str(),
                 566, 172);
  } else {
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_MUTED);
    g.setTextDatum(textdatum_t::middle_left);
    g.drawString("No report yet", 566, 124);
    g.drawString("It sends every 45 s", 566, 150);
  }
  g.setTextDatum(textdatum_t::top_left);

  // ---- graphs ----
  climateGraph(g, 16, 206, 380, 264, 0);
  climateGraph(g, 404, 206, 380, 264, 1);
}

void drawStatsFood(LovyanGFX &g)
{
  std::vector<int> all;
  for (size_t i = 0; i < uiItems.size(); i++) {
    if (uiItems[i].key == undoKey || isHidden(uiItems[i].key)) continue;
    all.push_back(i);
  }
  int fresh = 0, soon = 0, gone = 0, none = 0;
  int byType[3] = {0, 0, 0};                        // produce, packaged, leftovers
  for (int i : all) {
    const Item &it = uiItems[i];
    if (!it.hasDays) none++;
    else if (it.days <= 0) gone++;
    else if (it.days <= EXPIRING_SOON_DAYS) soon++;
    else fresh++;
    if (it.type == "produce") byType[0]++;
    else if (it.type == "leftovers") byType[2]++;
    else byType[1]++;
  }
  int total = all.size();

  // ---- split bar + counts ----
  statsCard(g, 16, 70, 768, 96, "Everything in the fridge");
  int bx = 32, by = 98, bw = 736, bh = 22;
  g.fillSmoothRoundRect(bx, by, bw, bh, 11, C_BORDER_SFT);
  if (total) {
    int counts[4] = {fresh, soon, gone, none};
    uint32_t cols[4] = {C_GREEN, (uint32_t)0xF59E0B, C_DANGER, C_MUTED_LT};
    int x = bx;
    for (int k = 0; k < 4; k++) {
      if (!counts[k]) continue;
      int w = (k == 3 || x + bw * counts[k] / total > bx + bw) ? bx + bw - x : bw * counts[k] / total;
      bool last = true;
      for (int j = k + 1; j < 4; j++) if (counts[j]) last = false;
      if (last) w = bx + bw - x;
      g.fillRect(x, by, w, bh, cols[k]);
      x += w;
    }
  }
  g.setFont(&fonts::FreeSansBold9pt7b);
  g.setTextDatum(textdatum_t::middle_left);
  struct { const char *l; int n; uint32_t c; } leg[4] = {
    {"Fresh", fresh, C_GREEN_DARK}, {"Use soon", soon, C_WARN}, {"Expired", gone, C_DANGER}, {"No date", none, C_MUTED}};
  int lx = 32;
  for (int k = 0; k < 4; k++) {
    g.fillRect(lx, 141, 10, 10, leg[k].c);
    g.setTextColor(leg[k].c);
    String t = String(leg[k].l) + " " + leg[k].n;
    g.drawString(t.c_str(), lx + 16, 146);
    lx += g.textWidth(t.c_str()) + 40;
  }
  g.setTextColor(C_INK_SOFT);
  g.setTextDatum(textdatum_t::middle_right);
  g.drawString((String("Produce ") + byType[0] + "   Packaged " + byType[1] + "   Leftovers " + byType[2]).c_str(),
               768, 146);

  // ---- days left per item, soonest first ----
  const int top = 176, rows = 8, x0 = 210, barW = 470, maxDays = 14;
  statsCard(g, 16, top, 768, 252, "Days left (soonest first) - tap an item");
  int pages = std::max(1, (total + rows - 1) / rows);
  if (statsPage >= pages) statsPage = pages - 1;
  for (int d = 0; d <= maxDays; d += 7) {
    int x = x0 + barW * d / maxDays;
    g.drawFastVLine(x, top + 38, rows * 24, C_BORDER_SFT);
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_MUTED);
    g.setTextDatum(textdatum_t::top_center);
    g.drawString(d == 0 ? "0" : d == 7 ? "1 wk" : "2 wk+", x, top + 38 + rows * 24 + 2);
  }
  for (int r = 0; r < rows && statsPage * rows + r < total; r++) {
    int idx = all[statsPage * rows + r];
    const Item &it = uiItems[idx];
    int y = top + 38 + r * 24;
    uint32_t fg, bg;
    statusColors(it, fg, bg);
    g.setFont(&fonts::FreeSansBold9pt7b);
    g.setTextColor(C_INK);
    g.setTextDatum(textdatum_t::middle_left);
    g.drawString(ellipsize(g, it.name, 165).c_str(), 32, y + 11);
    g.fillSmoothRoundRect(x0, y + 5, barW, 12, 6, C_BORDER_SFT);
    String label;
    if (!it.hasDays) label = "No date";
    else if (it.days < 0) label = "Expired";
    else if (it.days == 0) label = "Today";
    else label = String(it.days) + (it.days == 1 ? " day" : " days");
    if (it.hasDays) {
      int dd = it.days < 0 ? 0 : (it.days > maxDays ? maxDays : it.days);
      int w = std::max(12, barW * dd / maxDays);
      g.fillSmoothRoundRect(x0, y + 5, w, 12, 6, fg);
    }
    g.setTextColor(fg);
    g.drawString(label.c_str(), x0 + barW + 12, y + 11);
    addHit(16, y, 768, 24, HIT_CARD, idx);
  }
  if (!total) {
    g.setFont(&fonts::FreeSans12pt7b);
    g.setTextColor(C_MUTED);
    g.setTextDatum(textdatum_t::middle_center);
    g.drawString("Your fridge is empty", 400, top + 130);
  }

  // ---- pages ----
  if (pages > 1) {
    int fy = 450;
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextDatum(textdatum_t::middle_center);
    g.setTextColor(statsPage > 0 ? C_INK : C_MUTED_LT);
    g.drawString("<", 280, fy);
    g.setTextColor(statsPage < pages - 1 ? C_INK : C_MUTED_LT);
    g.drawString(">", 520, fy);
    g.setFont(&fonts::FreeSans12pt7b);
    g.setTextColor(C_INK_SOFT);
    g.drawString((String("Page ") + (statsPage + 1) + " of " + pages).c_str(), 400, fy);
    addHit(230, fy - 26, 100, 52, HIT_S_PREV, 0);
    if (statsPage < pages - 1) addHit(470, fy - 26, 100, 52, HIT_S_NEXT, 0);
  }
  g.setTextDatum(textdatum_t::top_left);
}

void drawStats()
{
  LovyanGFX &g = canvas;
  g.fillScreen(C_BG);
  addHit(0, 0, SCREEN_WIDTH, SCREEN_HEIGHT, HIT_SWALLOW, 0);

  // header: title, Fridge / Food tabs, Back
  g.setFont(&fonts::FreeSansBold18pt7b);
  g.setTextColor(C_INK);
  g.setTextDatum(textdatum_t::middle_left);
  g.drawString("Stats", 24, 34);
  const char *tabs[2] = {"Fridge", "Food"};
  g.fillSmoothRoundRect(300, 10, 248, 48, 14, C_FIELD);
  for (int t = 0; t < 2; t++) {
    int tx = 304 + t * 122;
    bool sel = t == statsTab;
    if (sel) g.fillSmoothRoundRect(tx, 14, 118, 40, 11, C_CARD);
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextColor(sel ? C_GREEN_DARK : C_MUTED);
    g.setTextDatum(textdatum_t::middle_center);
    g.drawString(tabs[t], tx + 59, 35);
    addHit(tx, 4, 118, 60, HIT_S_TAB, t);
  }
  g.fillSmoothRoundRect(656, 12, 128, 44, 22, C_GREEN);
  g.setFont(&fonts::FreeSansBold12pt7b);
  g.setTextColor((uint32_t)0xFFFFFF);
  g.drawString("Back", 720, 35);
  addHit(640, 0, 160, 66, HIT_S_BACK, 0);
  g.setTextDatum(textdatum_t::top_left);

  if (statsTab == 0) drawStatsFridge(g);
  else drawStatsFood(g);

  lcd.startWrite();
  canvas.pushSprite(0, 0);
  lcd.endWrite();
}

void drawHome()
{
  nHits = 0;
  if (statsOpen && detailIdx < 0 && !addOpen) {
    drawStats();
    return;
  }
  rebuildVisible();
  bool chart = chartMode && filterIdx == 1;
  int per = chart ? CHART_ROWS : PER_PAGE;
  int pages = std::max(1, (int)((visible.size() + per - 1) / per));
  if (page >= pages) page = pages - 1;
  if (page < 0) page = 0;

  LovyanGFX &g = canvas;
  g.fillScreen(C_BG);
  drawHeader(g, true);

  // --- stats (app: InventorySummary) ---
  int total = 0, attention = 0;
  for (auto &it : uiItems) {
    if (it.key == undoKey || isHidden(it.key)) continue;
    total++;
    if (needsAttention(it)) attention++;
  }
  int freshPct = total ? (int)lround((total - attention) * 100.0 / total) : 100;
  int warm = warmMinutes();
  if (warm > 0) {
    // The fridge is above 40 F: this replaces the stats until it cools down.
    // USDA: perishable food above 40 F for more than 2 hours is not safe.
    bool danger = warm >= 120;
    uint32_t fg = danger ? C_DANGER : C_WARN, bg = danger ? C_DANGER_SFT : C_WARN_SOFT;
    g.fillSmoothRoundRect(16, 66, 768, 52, 16, bg);
    g.fillSmoothRoundRect(30, 80, 6, 24, 3, fg);
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextColor(fg);
    char hbuf[16];
    if (warm < 60) snprintf(hbuf, sizeof(hbuf), "%d min", warm);
    else if (warm % 60) snprintf(hbuf, sizeof(hbuf), "%.1f h", warm / 60.0f);
    else snprintf(hbuf, sizeof(hbuf), "%d h", warm / 60);
    String hours = hbuf;
    drawTempF(g, "Fridge above ", 40, " for " + hours, 48, 92, fg);
    g.setFont(&fonts::FreeSansBold9pt7b);
    g.setTextDatum(textdatum_t::middle_right);
    g.drawString(danger ? "Check perishables - USDA: 2 h limit" : "Keep the door closed", 770, 92);
    g.setTextDatum(textdatum_t::top_left);
  } else {
    statCard(g, 16, 66, 248, 52, String(total), "TOTAL ITEMS", C_CARD, C_INK, C_GREEN_DARK);
    statCard(g, 276, 66, 248, 52, String(attention), "EXPIRING SOON", C_WARN_SOFT, C_WARN, C_WARN);
    statCard(g, 536, 66, 248, 52, String(freshPct) + "%", "FRESH SCORE", C_GREEN_SOFT, C_GREEN_DARK, C_GREEN);
  }

  // --- filter chips ---
  int cx = 16;
  for (int f = 0; f < 4; f++) {
    int count = 0;
    for (auto &it : uiItems) if (it.key != undoKey && !isHidden(it.key) && filterMatches(f, it)) count++;
    String label = String(FILTER_LABELS[f]) + " (" + count + ")";
    g.setFont(&fonts::FreeSansBold9pt7b);
    int w = g.textWidth(label.c_str()) + 32;
    bool sel = (f == filterIdx);
    g.fillSmoothRoundRect(cx, 128, w, 38, 19, sel ? C_GREEN : C_BORDER);
    if (!sel) g.fillSmoothRoundRect(cx + 1, 129, w - 2, 36, 18, C_CARD);
    g.setTextColor(sel ? (uint32_t)0xFFFFFF : C_INK_SOFT);
    g.setTextDatum(textdatum_t::middle_center);
    g.drawString(label.c_str(), cx + w / 2, 147);
    addHit(cx, 122, w, 50, HIT_CHIP, f);
    cx += w + 10;
  }
  // Stats: graphs for the food, the fridge climate and System 2's battery
  g.fillSmoothRoundRect(664, 128, 120, 38, 19, C_GREEN_SOFT);
  g.drawRoundRect(664, 128, 120, 38, 19, C_GREEN);
  g.fillRect(686, 150, 5, 8, C_GREEN_DARK);              // little bar-chart icon
  g.fillRect(693, 143, 5, 15, C_GREEN_DARK);
  g.fillRect(700, 139, 5, 19, C_GREEN_DARK);
  g.setFont(&fonts::FreeSansBold9pt7b);
  g.setTextColor(C_GREEN_DARK);
  g.setTextDatum(textdatum_t::middle_left);
  g.drawString("Stats", 714, 147);
  g.setTextDatum(textdatum_t::top_left);
  addHit(656, 122, 136, 50, HIT_CHART, 0);
  g.setTextDatum(textdatum_t::top_left);

  // --- items ---
  if (uiItems.empty() || visible.empty()) {
    g.fillSmoothRoundRect(16, GRID_Y, 768, 3 * CARD_H + 2 * ROW_GAP, 16, C_CARD);
    g.setTextDatum(textdatum_t::middle_center);
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextColor(C_INK);
    bool empty = uiItems.empty() || (total == 0);
    g.drawString(empty ? "Your fridge is empty" : "No items in this filter", 400, GRID_Y + 105);
    g.setFont(&fonts::FreeSans12pt7b);
    g.setTextColor(C_MUTED);
    if (empty) g.drawString("Scan a barcode or add items in the FreshTrack app.", 400, GRID_Y + 145);
    g.setTextDatum(textdatum_t::top_left);
  } else if (chart) {
    drawProduceChart(g, page * per);
  } else {
    int start = page * PER_PAGE;
    for (int i = 0; i < PER_PAGE && start + i < (int)visible.size(); i++) {
      int col = i % 2, row = i / 2;
      int x = GRID_X + col * (CARD_W + GRID_GAP);
      int y = GRID_Y + row * (CARD_H + ROW_GAP);
      drawCard(g, uiItems[visible[start + i]], visible[start + i], x, y);
    }
  }

  // --- footer: pages + sync status ---
  int fy = 450;
  if (pages > 1) {
    g.fillSmoothRoundRect(250, fy - 20, 60, 40, 20, page > 0 ? C_CARD : C_BG);
    g.fillSmoothRoundRect(490, fy - 20, 60, 40, 20, page < pages - 1 ? C_CARD : C_BG);
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextDatum(textdatum_t::middle_center);
    g.setTextColor(page > 0 ? C_INK : C_MUTED_LT);
    g.drawString("<", 280, fy);
    g.setTextColor(page < pages - 1 ? C_INK : C_MUTED_LT);
    g.drawString(">", 520, fy);
    g.setFont(&fonts::FreeSans12pt7b);
    g.setTextColor(C_INK_SOFT);
    g.drawString((String("Page ") + (page + 1) + " of " + pages).c_str(), 400, fy);
    addHit(230, fy - 26, 100, 52, HIT_PREV, 0);
    addHit(470, fy - 26, 100, 52, HIT_NEXT, 0);
  }

  // "+ Add item"
  g.fillSmoothRoundRect(612, fy - 21, 172, 42, 21, C_GREEN);
  g.setFont(&fonts::FreeSansBold12pt7b);
  g.setTextColor((uint32_t)0xFFFFFF);
  g.setTextDatum(textdatum_t::middle_center);
  g.drawString("+ Add item", 698, fy + 1);
  g.setTextDatum(textdatum_t::top_left);
  addHit(600, fy - 28, 200, 56, HIT_ADD, 0);

  bool online = (WiFi.status() == WL_CONNECTED) && lastSyncOk && millis() - lastSyncMs < 30000;
  g.fillSmoothCircle(24, fy, 6, online ? C_GREEN : C_DANGER);
  g.setFont(&fonts::FreeSans9pt7b);
  g.setTextColor(C_MUTED);
  g.setTextDatum(textdatum_t::middle_left);
  String status = online ? "Live" : "Offline - showing last list";
  if (outboxCount > 0)
    status += " - " + String(outboxCount) + (outboxCount == 1 ? " item" : " items") +
              (online ? " syncing" : " waiting to sync");
  g.drawString(status, 38, fy);
  g.setTextDatum(textdatum_t::top_left);

  // --- undo toast ---
  if (undoKey.length()) {
    int tw = 470, tx = 800 - tw - 16, ty = fy - 24;
    g.fillSmoothRoundRect(tx, ty, tw, 48, 14, C_INK);
    g.setFont(&fonts::FreeSans12pt7b);
    g.setTextColor((uint32_t)0xFFFFFF);
    g.setTextDatum(textdatum_t::middle_left);
    g.drawString(ellipsize(g, undoName + " marked as eaten", 330).c_str(), tx + 16, ty + 24);
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextColor((uint32_t)0x6EE7B7);
    g.setTextDatum(textdatum_t::middle_right);
    g.drawString("UNDO", tx + tw - 18, ty + 24);
    addHit(tx + tw - 110, ty - 6, 110, 60, HIT_UNDO, 0);
    g.setTextDatum(textdatum_t::top_left);
  }

  // --- "added" confirmation ---
  if (!undoKey.length() && toast.length() && (int32_t)(toastUntil - millis()) > 0) {
    int tw = 470, tx = 800 - tw - 16, ty = fy - 24;
    g.fillSmoothRoundRect(tx, ty, tw, 48, 14, C_INK);
    g.setFont(&fonts::FreeSans12pt7b);
    g.setTextColor((uint32_t)0xFFFFFF);
    g.setTextDatum(textdatum_t::middle_left);
    g.drawString(ellipsize(g, toast, tw - 32).c_str(), tx + 16, ty + 24);
    g.setTextDatum(textdatum_t::top_left);
  }

  if (addOpen) drawAddSheet(g);

  // --- item sheet ---
  if (detailIdx >= 0 && detailIdx < (int)uiItems.size()) {
    const Item &it = uiItems[detailIdx];
    uint32_t fg, bg;
    statusColors(it, fg, bg);
    g.fillRectAlpha(0, 0, SCREEN_WIDTH, SCREEN_HEIGHT, 110, C_INK);   // dim the list behind the sheet
    int sx = 140, sy = 60, sw = 520, sh = 360;
    g.fillSmoothRoundRect(sx, sy, sw, sh, 24, C_CARD);
    g.fillSmoothRoundRect(sx + 24, sy + 24, 56, 56, 14, bg);
    typeIcon(g, it.type, sx + 52, sy + 52, fg);
    g.setTextDatum(textdatum_t::middle_left);
    g.setFont(&fonts::FreeSansBold18pt7b);
    g.setTextColor(C_INK);
    g.drawString(ellipsize(g, it.name, sw - 120).c_str(), sx + 96, sy + 40);
    g.setFont(&fonts::FreeSans12pt7b);
    g.setTextColor(fg);
    String line = typeLabel(it.type) + "  -  " + expiryLabel(it);
    if (it.expiration.length() == 10) line += "  (" + it.expiration + ")";
    g.drawString(ellipsize(g, line, sw - 120).c_str(), sx + 96, sy + 70);

    g.setFont(&fonts::FreeSansBold9pt7b);
    g.setTextColor(C_INK_SOFT);
    g.drawString("How full is it?", sx + 24, sy + 116);
    int cur = 0;                                   // unknown counts as Full
    for (int f = 0; f < 5; f++) if (it.fullness == FULLNESS_VALUES[f]) cur = f;
    fullSlider(g, sx + 24, sy + 136, sw - 48, cur, HIT_FULL);
    g.setTextDatum(textdatum_t::middle_center);

    g.fillSmoothRoundRect(sx + 24, sy + 220, sw - 48, 56, 14, C_GREEN);
    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextColor((uint32_t)0xFFFFFF);
    g.drawString("Eaten - remove from fridge", sx + sw / 2, sy + 248);
    addHit(sx + 24, sy + 220, sw - 48, 56, HIT_D_EATEN, detailIdx);

    g.setFont(&fonts::FreeSansBold12pt7b);
    g.setTextColor(C_INK_SOFT);
    g.drawString("Close", sx + sw / 2, sy + 318);
    addHit(sx + 24, sy + 290, sw - 48, 60, HIT_D_CLOSE, 0);
    addHit(0, 0, SCREEN_WIDTH, sy, HIT_D_CLOSE, 0);          // tap outside closes
    g.setTextDatum(textdatum_t::top_left);
  }

  lcd.startWrite();
  canvas.pushSprite(0, 0);
  lcd.endWrite();
}

void drawLinkScreen()
{
  nHits = 0;
  LovyanGFX &g = canvas;
  g.fillScreen(C_BG);
  drawHeader(g, true);

  g.fillSmoothRoundRect(16, 76, 768, 388, 20, C_CARD);

  g.setTextDatum(textdatum_t::top_left);
  g.setFont(&fonts::FreeSansBold18pt7b);
  g.setTextColor(C_INK);
  g.drawString("Link this fridge", 48, 104);

  g.setFont(&fonts::FreeSans12pt7b);
  g.setTextColor(C_INK_SOFT);
  const char *steps[] = {
    "1.  Open the FreshTrack app on your phone",
    "2.  Tap  Link fridge",
    "3.  Scan this code",
  };
  for (int i = 0; i < 3; i++) g.drawString(steps[i], 48, 160 + i * 40);

  g.setFont(&fonts::FreeSans9pt7b);
  g.setTextColor(C_MUTED);
  g.drawString("The fridge will show your items as soon as it is linked.", 48, 300);
  g.drawString("Only people with access to this screen can link it.", 48, 324);

  if (deviceUid.length()) {
    String payload = String(LINK_PREFIX) + deviceUid;
    g.fillRect(500, 100, 260, 260, (uint32_t)0xFFFFFF);
    g.qrcode(payload.c_str(), 510, 110, 240, 4);
    g.setFont(&fonts::FreeSans9pt7b);
    g.setTextColor(C_MUTED_LT);
    g.setTextDatum(textdatum_t::top_center);
    g.drawString(("Device " + deviceUid.substring(0, 6)).c_str(), 630, 372);
    g.setTextDatum(textdatum_t::top_left);
  }

  g.fillSmoothCircle(56, 420, 6, C_WARN);
  g.setFont(&fonts::FreeSans9pt7b);
  g.setTextColor(C_MUTED);
  g.setTextDatum(textdatum_t::middle_left);
  g.drawString("Waiting for the app...", 70, 420);
  g.setTextDatum(textdatum_t::top_left);

  lcd.startWrite();
  canvas.pushSprite(0, 0);
  lcd.endWrite();
}

void drawStatusScreen(const String &title, const String &detail, uint32_t dot)
{
  nHits = 0;
  LovyanGFX &g = canvas;
  g.fillScreen(C_BG);
  drawHeader(g, true);
  g.fillSmoothRoundRect(16, 76, 768, 388, 20, C_CARD);
  g.fillSmoothCircle(60, 150, 9, dot);
  g.setTextDatum(textdatum_t::middle_left);
  g.setFont(&fonts::FreeSansBold18pt7b);
  g.setTextColor(C_INK);
  g.drawString(title.c_str(), 84, 150);
  g.setFont(&fonts::FreeSans12pt7b);
  g.setTextColor(C_INK_SOFT);
  // simple word wrap
  String rest = detail;
  int y = 210;
  while (rest.length() && y < 440) {
    int cut = rest.length();
    while (g.textWidth(rest.substring(0, cut).c_str()) > 700) {
      int sp = rest.lastIndexOf(' ', cut - 1);
      if (sp <= 0) break;
      cut = sp;
    }
    g.drawString(rest.substring(0, cut).c_str(), 48, y);
    rest = rest.substring(cut);
    rest.trim();
    y += 36;
  }
  g.setTextDatum(textdatum_t::top_left);
  lcd.startWrite();
  canvas.pushSprite(0, 0);
  lcd.endWrite();
}

// ================================================================= settings
// 0 = close, 1 = change WiFi, 2 = unlink
int settingsMenu()
{
  lcd.fillScreen(C_BG);
  lcd.setFont(&fonts::FreeSansBold18pt7b);
  lcd.setTextColor(C_INK);
  lcd.setTextDatum(textdatum_t::top_left);
  lcd.drawString("Settings", 24, 20);
  lcd.setFont(&fonts::FreeSans12pt7b);
  lcd.setTextColor(C_INK_SOFT);
  String info = String("WiFi: ") + WiFi.SSID() + "    " +
                (netState == NS_LINKED ? "Linked to a household" : "Not linked");
  lcd.drawString(info.c_str(), 24, 70);
  lcd.setFont(&fonts::FreeSans9pt7b);
  lcd.setTextColor(C_MUTED);
  lcd.drawString(("Device id: " + deviceUid).c_str(), 24, 104);

  drawBtn(150, 140, 500, 70, "Change WiFi", C_INK_SOFT);
  bool linked = (netState == NS_LINKED);
  drawBtn(150, 225, 500, 70, "Unlink this fridge", linked ? C_DANGER : C_MUTED_LT);
  drawBtn(150, 330, 500, 70, "Close", C_GREEN);
  while (true) {
    int tx, ty;
    waitTap(tx, ty, 0);
    if (inRect(tx, ty, 150, 140, 500, 70)) return 1;
    if (linked && inRect(tx, ty, 150, 225, 500, 70)) {
      lcd.fillScreen(C_BG);
      lcd.setFont(&fonts::FreeSansBold18pt7b);
      lcd.setTextColor(C_INK);
      lcd.drawString("Unlink this fridge?", 24, 60);
      lcd.setFont(&fonts::FreeSans12pt7b);
      lcd.setTextColor(C_INK_SOFT);
      lcd.drawString("It will stop showing your items until it is linked again.", 24, 120);
      drawBtn(150, 220, 500, 70, "Yes, unlink", C_DANGER);
      drawBtn(150, 310, 500, 70, "Cancel", C_GREEN);
      while (true) {
        waitTap(tx, ty, 0);
        if (inRect(tx, ty, 150, 220, 500, 70)) return 2;
        if (inRect(tx, ty, 150, 310, 500, 70)) return 0;
      }
    }
    if (inRect(tx, ty, 150, 330, 500, 70)) return 0;
  }
}

void openSettings()
{
  commitUndo();
  detailIdx = -1;
  addOpen = false;
  int a = settingsMenu();
  if (a == 1) {
    pauseNet();
    wifiSetupFlow(true);
    netPaused = false;
  } else if (a == 2) {
    postAct(ACT_UNLINK, "", "");
    drawStatusScreen("Unlinking...", "One moment.", C_WARN);
    uint32_t t = millis();
    while (netState == NS_LINKED && millis() - t < 10000) delay(50);
  }
  needRedraw = true;
}

// Offline for a while: try the saved networks again.
void recoverWiFi()
{
  pauseNet();
  int r = connectSaved();
  if (r == -1) wifiSetupFlow(true);
  netPaused = false;
  needRedraw = true;
}

// ================================================================= input
void handleTap(int x, int y)
{
  const Hit *h = hitAt(x, y);
  if (!h) return;

  switch (h->kind) {
    case HIT_SETTINGS:
      openSettings();
      break;
    case HIT_CHIP:
      filterIdx = h->idx;
      page = 0;
      needRedraw = true;
      break;
    case HIT_CHART:
      statsOpen = true;
      statsPage = 0;
      needRedraw = true;
      break;
    case HIT_S_BACK:
      statsOpen = false;
      needRedraw = true;
      break;
    case HIT_S_TAB:
      statsTab = h->idx;
      statsPage = 0;
      needRedraw = true;
      break;
    case HIT_S_PREV:
      if (statsPage > 0) { statsPage--; needRedraw = true; }
      break;
    case HIT_S_NEXT:
      statsPage++;
      needRedraw = true;
      break;
    case HIT_PREV:
      if (page > 0) { page--; needRedraw = true; }
      break;
    case HIT_NEXT:
      page++;
      needRedraw = true;
      break;
    case HIT_CARD:
      detailIdx = h->idx;
      detailKey = uiItems[h->idx].key;
      needRedraw = true;
      break;
    case HIT_EATEN:
    case HIT_D_EATEN:
      commitUndo();                              // only one undo at a time
      undoKey = uiItems[h->idx].key;
      undoName = uiItems[h->idx].name;
      undoDeadline = millis() + UNDO_MS;
      detailIdx = -1;
      needRedraw = true;
      break;
    case HIT_UNDO:
      undoKey = "";
      undoName = "";
      needRedraw = true;
      break;
    case HIT_FULL:
      if (detailIdx >= 0) {
        Item &it = uiItems[detailIdx];
        const char *v = FULLNESS_VALUES[slideStop(h, x)];
        if (it.fullness != v) {
          it.fullness = v;                       // show it right away
          postAct(ACT_FULLNESS, it.key, v);
          needRedraw = true;
        }
      }
      break;
    case HIT_D_CLOSE:
      detailIdx = -1;
      needRedraw = true;
      break;

    // ---- add sheet ----
    case HIT_ADD:
      openAdd(0);
      needRedraw = true;
      break;
    case HIT_A_TYPE:
      addProdMenu = false;
      if (h->idx != addType) {
        addType = h->idx;
        addName = "";
        addBarcode = "";
        addLookingUp = false;
        addNotFound = false;
      }
      addMsg = "";
      needRedraw = true;
      break;
    case HIT_A_PROD:
      addName = PRODUCE[h->idx];
      addProdMenu = false;
      addMsg = "";
      needRedraw = true;
      break;
    case HIT_A_PMENU:
      addProdMenu = !addProdMenu;
      needRedraw = true;
      break;
    case HIT_A_NAME: {
      addProdMenu = false;
      String name = addName;
      if (textInput("Item name", name, false, 0)) { name.trim(); addName = name; addMsg = ""; }
      needRedraw = true;
      break;
    }
    case HIT_A_FULL:
      addFull = slideStop(h, x);
      needRedraw = true;
      break;
    case HIT_A_QUICK:
      addDays = QUICK_DAYS[h->idx];
      addMsg = "";
      needRedraw = true;
      break;
    case HIT_A_MINUS:
      addDays = (addDays <= 0) ? 0 : addDays - 1;          // never in the past
      addMsg = "";
      needRedraw = true;
      break;
    case HIT_A_PLUS:
      addDays = (addDays < 0) ? 1 : std::min(addDays + 1, 3650);
      addMsg = "";
      needRedraw = true;
      break;
    case HIT_A_SAVE:
      saveAdd();
      needRedraw = true;
      break;
    case HIT_A_CANCEL:
      addOpen = false;
      closeCamView();
      needRedraw = true;
      break;
    case HIT_A_SCANPROD:
      if (!addReadingDate && !addCheckingProduce) {
        addProdMenu = false;
        closeCamView();
        camPurpose = 1;
        camOpen = true;
        addMsg = "";
        needRedraw = true;
      }
      break;
    case HIT_C_USE:
      if (prodShown) {
        addName = prodName;
        addDays = prodUse >= 0 ? prodUse : (prodFridge >= 0 ? prodFridge : -1);
        addMsg = "";
        toast = prodUse >= 0 ? prodName + ": use within " + (prodUse == 0 ? String("today") : daysText(prodUse))
                             : prodName + ": check it by eye";
        toastUntil = millis() + 4000;
        closeCamView();
        needRedraw = true;
      }
      break;
    case HIT_A_READ:
      // Open the camera page; nothing is taken until Take photo is tapped.
      if (!addReadingDate) {
        closeCamView();
        camPurpose = 0;
        camOpen = true;
        addMsg = "";
        needRedraw = true;
      }
      break;
    case HIT_C_CAPTURE:                      // Take photo / Retake
      if (!addReadingDate && !camSnapping) {
        askForPhoto();
        addMsg = "";
        needRedraw = true;
      }
      break;
    case HIT_C_SUBMIT:
      if (camPurpose == 1 && !addCheckingProduce && !camSnapping && previewImg) {
        // The main terminal sends the photo shown here to /produce and answers PRODUCE:<json>
        MainESP32Serial.println("PRODUCE_LAST");
        addCheckingProduce = true;
        produceAskedAt = millis();
        addMsg = "";
        needRedraw = true;
      } else if (camPurpose == 0 && !addReadingDate && !camSnapping && previewImg) {
        // The main terminal reads the photo shown here and answers DATE:<code>:<date>
        MainESP32Serial.println("PHOTO_LAST:" + addBarcode);
        addReadingDate = true;
        dateAskedAt = millis();
        addMsg = "";
        needRedraw = true;
      }
      break;
    case HIT_C_BACK:
      closeCamView();
      needRedraw = true;
      break;
    case HIT_SWALLOW:
      break;
  }
}

// ================================================================= setup / loop
void setup()
{
  Serial.begin(115200);
  delay(500);

  MainESP32Serial.setRxBufferSize(4096);   // the produce answer is ~1 KB in one line
  MainESP32Serial.begin(115200, SERIAL_8N1, MAIN_ESP32_RX, MAIN_ESP32_TX);

  Wire.begin(TOUCH_SDA, TOUCH_SCL, 100000);
  Wire.setTimeOut(1000);

  pinMode(TFT_BL, OUTPUT);
  digitalWrite(TFT_BL, HIGH);

  if (!initializeTouchHardware()) Serial.println("TOUCH INIT FAILED");
  delay(300);
  Serial.println(gt911Present() ? "GT911 OK" : "GT911 NOT FOUND");

  if (!lcd.begin()) { Serial.println("LCD BEGIN FAILED"); return; }

  canvas.setPsram(true);
  canvas.setColorDepth(16);
  if (!canvas.createSprite(SCREEN_WIDTH, SCREEN_HEIGHT)) {
    showMessage("PSRAM not enabled! Tools > PSRAM > OPI PSRAM");
    while (1) delay(1000);
  }

  dataMutex = xSemaphoreCreateMutex();
  actQueue  = xQueueCreate(16, sizeof(Act));
  outboxBegin();
  productCacheBegin();

  configTzTime(TIMEZONE, "pool.ntp.org", "time.google.com");

  // ---- WiFi: known network first, otherwise on-screen setup ----
  loadNets();
  int r = connectSaved();
  if (r != 1) {
    while (!wifiSetupFlow(false)) { }
  }

  loadAuth();
  prefs.begin("fb", true);
  ownerUid = prefs.getString("owner", "");
  prefs.end();

  drawStatusScreen("Connecting...", "Signing in to FreshTrack.", C_WARN);
  xTaskCreatePinnedToCore(netTask, "net", 12288, NULL, 1, NULL, 0);
  xTaskCreatePinnedToCore(previewTask, "preview", 6144, NULL, 1, NULL, 0);
}

void loop()
{
  handleUART();

  // ---- WiFi watchdog ----
  static uint32_t offlineSince = 0, lastRecover = 0, lastTry = 0;
  if (WiFi.status() == WL_CONNECTED) {
    offlineSince = 0;
  } else {
    if (offlineSince == 0) offlineSince = millis();
    if (millis() - lastTry > 5000) { lastTry = millis(); WiFi.reconnect(); }
    if (millis() - offlineSince > 45000 && millis() - lastRecover > 60000) {
      lastRecover = millis();
      recoverWiFi();
      offlineSince = 0;
    }
  }

  // ---- send "Eaten" once the undo window is over ----
  if (undoKey.length() && (int32_t)(millis() - undoDeadline) >= 0) {
    commitUndo();
    needRedraw = true;
  }

  // ---- barcode scanner on only while the Add page waits for a code ----
  {
    static bool scanAsked = false;
    static unsigned long lastScanAsk = 0;
    bool want = addOpen && addType == 0 && !addBarcode.length() && !addName.length();
    if (want && (!scanAsked || millis() - lastScanAsk > 3000)) {
      MainESP32Serial.println("SCAN_START");
      lastScanAsk = millis();
      scanAsked = true;
    } else if (!want && scanAsked) {
      MainESP32Serial.println("SCAN_STOP");
      scanAsked = false;
    }
  }

  // ---- a barcode from the scanner ----
  if (pendingScan.length()) {
    if (netState == NS_LINKED) { startScan(pendingScan); needRedraw = true; }
    pendingScan = "";
  }

  // ---- an expiration date read by the camera ----
  if (dateBusySeen) {
    dateBusySeen = false;
    // Ignored while the camera page waits for its photo (older main terminal
    // firmware also sent DATE_BUSY for SNAP).
    if (addOpen && addType == 0 && !addReadingDate && !camSnapping) {
      addReadingDate = true;  // started by the main terminal after a scan
      dateAskedAt = millis();
      needRedraw = true;
    }
    if (addReadingDate) dateAskedAt = millis();
  }
  if (camOpen && camSnapping) {
    if (snapReply == 1) {                    // photo taken: fetch it once
      snapReply = 0;
      previewWanted = true;
    } else if (snapReply == 2 || photoFetchFailed ||
               millis() - snapAskedAt > SNAP_TIMEOUT_MS) {
      snapReply = 0;
      photoFetchFailed = false;
      previewWanted = false;
      camSnapping = false;
      addMsg = "Couldn't take the photo. Tap Take photo to try again.";
      needRedraw = true;
    }
    xSemaphoreTake(dataMutex, portMAX_DELAY);
    if (previewNew) {
      clearCamPhoto();
      previewImg = previewNew;
      previewLen = previewNewLen;
      previewNew = nullptr;
      camSnapping = false;
      needRedraw = true;
    }
    xSemaphoreGive(dataMutex);
  }
  if (pendingProduce.length()) {
    String js = pendingProduce;
    pendingProduce = "";
    if (addCheckingProduce) {                  // ignored if the pop-up was closed
      addCheckingProduce = false;
      JsonDocument d;
      bool ok = !deserializeJson(d, js) && (d["ok"] | false);
      if (!ok) {
        String m = d["message"] | "";
        addMsg = m.length() ? m : String("Couldn't check that photo. Try again.");
        if (camOpen) clearCamPhoto();
      } else {
        prodName = String(d["name"] | "Produce");
        prodCond = String(d["condition"] | "");
        prodNote = String(d["condition_note"] | "");
        prodWhere = String(d["storage"]["where"] | "fridge");
        prodTip = String(d["storage"]["tips"][0] | "");
        prodUse = d["use_within_days"].is<int>() ? d["use_within_days"].as<int>() : -1;
        prodFridge = d["shelf_life_days"]["fridge"].is<int>() ? d["shelf_life_days"]["fridge"].as<int>() : -1;
        prodShown = true;
        addMsg = "";
      }
      needRedraw = true;
    }
  }
  if (addCheckingProduce && millis() - produceAskedAt > PRODUCE_TIMEOUT_MS) {
    addCheckingProduce = false;
    addMsg = "No answer from the produce check. Try again, or pick it from the list.";
    if (camOpen) clearCamPhoto();
    needRedraw = true;
  }
  if (pendingDate.length()) {
    String iso = pendingDate, code = pendingDateCode;
    pendingDate = "";
    bool forThisItem = addOpen && addType == 0 &&
                       (!code.length() || !addBarcode.length() || code == addBarcode);
    if (forThisItem) {
      addReadingDate = false;
      int d = 0;
      if (iso == "NONE" || !daysUntil(iso, d)) {
        addMsg = "Couldn't read the date. Turn it toward the camera, or pick it below.";
      } else if (d < 0) {
        addMsg = "The label says " + iso + ", which has already passed.";
      } else {
        addDays = d;
        addMsg = "";
        toast = "Date read from the label: " + iso;
        toastUntil = millis() + 4000;
        closeCamView();                       // back to the form with the date filled in
      }
      if (camOpen) clearCamPhoto();          // not read: take another photo
      needRedraw = true;
    }
  }
  if (addReadingDate) {
    // The main terminal sends DATE_BUSY about every second while it works. If it
    // goes quiet for 15 s (it restarted, or a wire came loose), stop waiting.
    uint32_t now = millis();
    if (now - dateAskedAt > 15000 && now - lastHeartbeatReceived > 15000) {
      addReadingDate = false;
      addMsg = "The camera stopped answering. Take another photo, or pick the date.";
      if (camOpen) clearCamPhoto();
      needRedraw = true;
    } else if (now - dateAskedAt > DATE_TIMEOUT_MS) {
      addReadingDate = false;
      addMsg = "No answer from the camera. Pick the date below.";
      if (camOpen) clearCamPhoto();
      needRedraw = true;
    }
  }
  // ---- new data / state from the network task ----
  if (dataVersion != seenVersion) {
    seenVersion = dataVersion;
    refreshFromNet();

    xSemaphoreTake(dataMutex, portMAX_DELAY);
    bool done = lookupDone;
    String code = lookupCode, name = lookupName, err = addError;
    if (done) lookupDone = false;
    uint8_t *img = nullptr;
    size_t imgLen = 0;
    if (lookupImg) {                       // photo arrived: take it over
      if (addOpen && addType == 0 && code == addBarcode) { img = lookupImg; imgLen = lookupImgLen; }
      else free(lookupImg);
      lookupImg = nullptr;
      lookupImgLen = 0;
    }
    addError = "";
    xSemaphoreGive(dataMutex);
    if (done && addLookingUp && code == addBarcode) {
      addLookingUp = false;
      addNotFound = !name.length();
      if (!addName.length()) addName = name;
      if (addNotFound) addMsg = "Not in the food database - tap the name to type it.";
      // Not saved yet: pick the date (or tap Read date), then Save.
    }
    if (img) { clearAddImg(); addImg = img; addImgLen = imgLen; }
    if (err.length()) { toast = err; toastUntil = millis() + 6000; }
    needRedraw = true;
  }

  // ---- climate history read from Firebase ----
  if (climLoadReady) {
    xSemaphoreTake(dataMutex, portMAX_DELAY);
    ClimLoad got[CLIM_KEEP];
    int n = climLoadN;
    for (int i = 0; i < n; i++) got[i] = climLoad[i];
    climLoadReady = false;
    xSemaphoreGive(dataMutex);
    for (int i = 0; i < n; i++)
      if (got[i].ts > 1700000000UL) rememberClimate(got[i].ts, got[i].t, got[i].h);
  }

  // ---- hide the toast when it runs out ----
  static bool toastShown = false;
  bool toastNow = toast.length() && (int32_t)(toastUntil - millis()) > 0;
  if (toastShown && !toastNow) needRedraw = true;
  toastShown = toastNow;

  // ---- clock tick (header time, and "days left" at midnight) ----
  if (clockReady()) {
    time_t now = time(nullptr);
    struct tm t;
    localtime_r(&now, &t);
    if (t.tm_min != lastMinute) {
      lastMinute = t.tm_min;
      computeDays(uiItems);
      sortBySoonest(uiItems);
      if (detailIdx >= 0) {
        detailIdx = -1;
        for (size_t i = 0; i < uiItems.size(); i++) if (uiItems[i].key == detailKey) detailIdx = i;
      }
      needRedraw = true;
    }
  }

  // ---- draw ----
  NetState st = netState;
  if (needRedraw) {
    needRedraw = false;
    String msg;
    xSemaphoreTake(dataMutex, portMAX_DELAY);
    msg = netMessage;
    xSemaphoreGive(dataMutex);

    if (st == NS_LINKED) {
      drawHome();
    } else if (st == NS_UNLINKED) {
      drawLinkScreen();
    } else if (st == NS_AUTH_ERROR) {
      drawStatusScreen("Can't connect to FreshTrack", msg, C_DANGER);
    } else if (st == NS_NO_WIFI) {
      drawStatusScreen("WiFi disconnected", "Trying to reconnect... Tap Settings to pick another network.", C_DANGER);
    } else {
      drawStatusScreen("Connecting...", msg.length() ? msg : String("Signing in to FreshTrack."), C_WARN);
    }
  }

  // ---- touch: tap, swipe for pages, hold top-left for settings ----
  static bool down = false;
  static int sx = 0, sy = 0, lx = 0, ly = 0;
  static uint32_t lastSeen = 0, downStart = 0;
  uint16_t x, y;
  if (touchNow(x, y)) {
    lastSeen = millis();
    if (!down) { down = true; sx = x; sy = y; downStart = millis(); }
    lx = x; ly = y;
    if (sx < 90 && sy < 70 && abs(lx - sx) < 25 && abs(ly - sy) < 25 && millis() - downStart > 1800) {
      down = false;
      openSettings();
      return;
    }
  } else if (down && millis() - lastSeen > 80) {
    down = false;
    int dx = lx - sx, dy = ly - sy;
    const Hit *start = hitAt(sx, sy);
    bool onSlider = start && (start->kind == HIT_FULL || start->kind == HIT_A_FULL);
    if (onSlider && abs(dy) < 80) {
      // Tap or drag on the fullness slider: it moves once, where the finger
      // lets go, so the slow panel only redraws one time.
      handleTap(constrain(lx, (int)start->x, start->x + start->w - 1), sy);
    } else if (st == NS_LINKED && detailIdx < 0 && !addOpen && abs(dx) > 90 && abs(dx) > abs(dy)) {
      page += (dx < 0) ? 1 : -1;               // swipe left = next page
      needRedraw = true;
    } else if (abs(dx) < 30 && abs(dy) < 30) {
      handleTap(sx, sy);
    }
  }

  delay(5);
}
