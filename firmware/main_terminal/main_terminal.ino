//Line 3,319, attempt ?? latest attempt

//Change the HEARTBEAT if needed..super annoying, just need validation display is communicating

//GPIO:
//Barcode: 16 and 17
//Arducam: GPIO pin 10
//LED: pin 18
//Crowpanel: 44 and 43 (yellow n white)

//settings:
//CDC on boot disabled
//cpu freq 240 MHz
//Flash mode QIO 80 MHz
//Flash size 4MB
//OPI PSRAM
//HUGE APP
//921600
//Serial monitor baud rate 115600


//RUN all python scripts:
//---For OCR
//---For Screenshots on crowpanel to run the website
//---For climate control/calculations 


// ======================================================
// SMART FRIDGE MAIN TERMINAL
// Camera + OCR endpoint
// Barcode scanner
// CrowPanel UART
// Firebase inventory + BME688
// ESP-NOW BME688 receiver
// ======================================================

#include <WiFi.h>
#include <HTTPClient.h>
#include <WiFiClientSecure.h>
#include <SPI.h>
#include <Arducam_Mega.h>
#include <esp_now.h>
#include <esp_wifi.h>
#include <time.h>
#include <Preferences.h>

#include "secrets.h"   // WiFi + Firebase credentials (NOT committed - copy secrets.example.h)
// OCR server that reads the expiration date from a photo (backend/app.py /ocr).
// Set these in secrets.h. The defaults keep an older secrets.h compiling.
#ifndef SECRET_OCR_URL
#define SECRET_OCR_URL ""  // e.g. "https://fridge-ocr.onrender.com/ocr"
#endif
#ifndef SECRET_OCR_TOKEN
#define SECRET_OCR_TOKEN ""  // same value as OCR_TOKEN on the server, or ""
#endif
// 1 = after every barcode scan, also photograph the label and read its date.
// 0 = only when "Read date" is tapped on the fridge screen.
#ifndef OCR_AFTER_SCAN
#define OCR_AFTER_SCAN 0
#endif

// ======================================================
// WIFI
// ======================================================

// Wi-Fi comes from the fridge screen (it asks for it with "WIFI?" and the screen
// answers with the network it is on). The last one is saved, so it survives a
// restart. secrets.h is only the fallback for the very first start.
String wifiSsid = SECRET_WIFI_SSID;
String wifiPass = SECRET_WIFI_PASSWORD;
Preferences wifiPrefs;

void loadSavedWiFi() {
  wifiPrefs.begin("wifi", true);
  String s = wifiPrefs.getString("ssid", "");
  String p = wifiPrefs.getString("pass", "");
  wifiPrefs.end();
  if (s.length()) {
    wifiSsid = s;
    wifiPass = p;
    Serial.println("Using saved Wi-Fi from the screen: " + wifiSsid);
  }
}

String hexDecode(const String &h) {
  String out;
  for (unsigned i = 0; i + 1 < h.length(); i += 2) {
    char b[3] = {h[i], h[i + 1], 0};
    out += (char)strtol(b, nullptr, 16);
  }
  return out;
}

// "WIFI:<ssid hex>:<password hex>" from the screen.
void handleWiFiFromScreen(const String &msg) {
  int sep = msg.indexOf(':', 5);
  if (sep < 0) return;
  String s = hexDecode(msg.substring(5, sep));
  String p = hexDecode(msg.substring(sep + 1));
  if (!s.length()) return;
  bool same = (s == wifiSsid && p == wifiPass);
  if (same && WiFi.status() == WL_CONNECTED) return;
  wifiSsid = s;
  wifiPass = p;
  wifiPrefs.begin("wifi", false);
  wifiPrefs.putString("ssid", s);
  wifiPrefs.putString("pass", p);
  wifiPrefs.end();
  Serial.println("[WIFI] got network from the screen: " + s + " - connecting");
  WiFi.disconnect();
  WiFi.begin(wifiSsid.c_str(), wifiPass.c_str());
}



WiFiServer server(80);

// ======================================================
// FIREBASE
// ======================================================

const char* FB_DB_URL =
SECRET_FB_DB_URL;

const char* FB_API_KEY =
SECRET_FB_API_KEY;

const char* FB_DEV_EMAIL =
SECRET_FB_DEV_EMAIL;

const char* FB_DEV_PASS =
SECRET_FB_DEV_PASS;
//"Firebase_DEVICE_PASSWORD";   NOT sure if it needs to change..this is to the EMAIL user created above

// Climate data (System 2 -> System 1 -> Firebase). System 2 sends a reading
// every few seconds (the EE team sets that rate); System 1 averages them and
// sends ONE record per window to the fridge screen, which saves it to
// users/<household>/climate/history/<window start> (average, min and max).
// The app reads these to show fridge conditions.
#define AVG_WINDOW_SEC (30UL * 60UL)          // one average every 30 min, sent to the fridge screen
#define RETENTION_SEC (14UL * 24UL * 3600UL)  // two weeks; the fridge screen deletes older windows (CLIMATE_KEEP_SEC there)
#define PEND_MAX 40                           // 40 windows = 20 h kept while offline
#define SEND_LIVE_READING 0                   // 1 = also PUT every reading to /bme/latest

WiFiClientSecure fbClient;
HTTPClient fbHttp;

String fbToken = "";
unsigned long fbTokenTime = 0;
bool fbClientReady = false;

// ======================================================
// TIME
// ======================================================

const char* ntpServer = "pool.ntp.org";
const long gmtOffset_sec = -6 * 3600;
const int daylightOffset_sec = 3600;

// ======================================================
// ESP-NOW BME688 DATA
// ======================================================

typedef struct {
  float temperature;
  float humidity;
  float pressure;
  float gasResistance;
  uint32_t packetNumber;
  uint32_t sensorUptimeSeconds;
} SensorData;

SensorData receivedSensorData;
volatile bool newSensorData = false;

// Newer System 2 node (deep sleep + battery, System2_node.ino): 28 bytes,
// with a marker so other ESP-NOW traffic is not mistaken for it.
typedef struct {
  uint32_t packetNumber;
  uint32_t marker;
  float temperature;
  float humidity;
  float pressure;
  float gasResistance;   // ohms (the old node sent kOhms)
  float batteryVoltage;
} SensorPacketV2;
#define SENSOR_MARKER 0x12345678
volatile float system2Battery = -1;   // last battery voltage, -1 = unknown

// ======================================================
// FIREBASE BME HISTORY STRUCTURES
// ======================================================

struct Rec {
  uint32_t ts;
  float t, tx, tn;
  float h, hx;
  float p, g;
  uint16_t n;   // readings in this window
};

Rec pend[PEND_MAX];
int pendCount = 0;

struct Agg {
  uint32_t bucket;
  int n;
  double t, h, p, g;
  float tx, tn, hx;
};

Agg agg = {
  0, 0,
  0, 0, 0, 0,
  -1000, 1000, -1000
};

// ======================================================
// FIREBASE AUTH
// ======================================================

String jsonStr(const String &s, const char *key) {
  String k = String("\"") + key + "\"";
  int i = s.indexOf(k);
  if (i < 0) return "";

  i = s.indexOf(':', i);
  int a = s.indexOf('"', i + 1);
  int b = s.indexOf('"', a + 1);

  if (a < 0 || b < 0) return "";

  return s.substring(a + 1, b);
}

bool fbSignIn() {
  WiFiClientSecure c;
  c.setInsecure();

  HTTPClient h;

  String url =
    String("https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=")
    + FB_API_KEY;

  if (!h.begin(c, url))
    return false;

  h.addHeader("Content-Type", "application/json");

  String body =
    String("{\"email\":\"") +
    FB_DEV_EMAIL +
    "\",\"password\":\"" +
    FB_DEV_PASS +
    "\",\"returnSecureToken\":true}";

  int code = h.POST(body);
  String resp = h.getString();

  h.end();

  if (code != 200) {
    Serial.printf("[FB] sign-in failed: HTTP %d\n", code);
    Serial.println(resp);
    return false;
  }

  String tok = jsonStr(resp, "idToken");

  if (tok.length() < 100) {
    Serial.println("[FB] sign-in: no token in reply");
    return false;
  }

  fbToken = tok;
  fbTokenTime = millis();

  Serial.println("[FB] signed in");

  return true;
}

bool fbEnsureToken() {
  if (
    fbToken.length() &&
    millis() - fbTokenTime < 50UL * 60UL * 1000UL
  ) {
    return true;
  }

  static unsigned long lastTry = 0;

  if (
    lastTry &&
    millis() - lastTry < 30000
  ) {
    return false;
  }

  lastTry = millis();

  return fbSignIn();
}

// ======================================================
// FIREBASE SEND
// ======================================================

int fbSend(
  const char *method,
  const String &path,
  const String &body
) {
  if (!fbEnsureToken())
    return -1;

  if (!fbClientReady) {
    fbClient.setInsecure();
    fbClientReady = true;
  }

  String url =
    String(FB_DB_URL) +
    path +
    ".json?auth=" +
    fbToken;

  if (!fbHttp.begin(fbClient, url))
    return -2;

  fbHttp.setReuse(true);
  fbHttp.setTimeout(8000);
  fbHttp.addHeader("Content-Type", "application/json");

  int code =
    fbHttp.sendRequest(
      method,
      body
    );

  fbHttp.getString();
  fbHttp.end();

  if (code == 401)
    fbToken = "";

  return code;
}

// ======================================================
// WINDOW AVERAGING (AVG_WINDOW_SEC)
// ======================================================

void aggReset() {
  agg.n = 0;

  agg.t = 0;
  agg.h = 0;
  agg.p = 0;
  agg.g = 0;

  agg.tx = -1000;
  agg.tn = 1000;
  agg.hx = -1000;
}

void aggFlush() {
  if (agg.n == 0)
    return;

  if (pendCount >= PEND_MAX) {
    memmove(
      &pend[0],
      &pend[1],
      sizeof(Rec) * (PEND_MAX - 1)
    );

    pendCount = PEND_MAX - 1;
  }

  Rec &r = pend[pendCount++];

  r.ts = agg.bucket * AVG_WINDOW_SEC;

  r.t = agg.t / agg.n;
  r.tx = agg.tx;
  r.tn = agg.tn;

  r.h = agg.h / agg.n;
  r.hx = agg.hx;

  r.p = agg.p / agg.n;
  r.g = agg.g / agg.n;

  r.n = agg.n;

  aggReset();
}

void aggAdd(
  uint32_t nowSec,
  float t,
  float h,
  float p,
  float g
) {
  uint32_t bucket = nowSec / AVG_WINDOW_SEC;

  if (
    agg.n > 0 &&
    bucket != agg.bucket
  ) {
    aggFlush();
  }

  if (agg.n == 0)
    agg.bucket = bucket;

  agg.n++;

  agg.t += t;
  agg.h += h;
  agg.p += p;
  agg.g += g;

  if (t > agg.tx)
    agg.tx = t;

  if (t < agg.tn)
    agg.tn = t;

  if (h > agg.hx)
    agg.hx = h;
}

// ======================================================
// SEND MINUTE HISTORY
// ======================================================

// The terminal does not write climate windows to Firebase itself. It hands
// each finished window to the fridge screen ("CLIMATE:<csv>"). The screen is
// linked to a household, saves it under users/<household>/climate/history and
// answers "CLIMATE_OK:<window start>". Until that answer comes the window
// stays in pend[] and is sent again.
extern HardwareSerial PanelSerial;

#define CLIMATE_RESEND_MS 20000

uint32_t climateInFlight = 0;        // window start we are waiting on, 0 = none
unsigned long climateSentAt = 0;

void sendPending(int maxSends) {
  (void)maxSends;

  if (pendCount == 0)
    return;

  if (
    climateInFlight == pend[0].ts &&
    millis() - climateSentAt < CLIMATE_RESEND_MS
  ) {
    return;
  }

  char buf[100];

  snprintf(
    buf,
    sizeof(buf),
    "CLIMATE:%lu,%.2f,%.2f,%.2f,%.1f,%.1f,%.1f,%.1f,%u",
    (unsigned long)pend[0].ts,
    pend[0].t,
    pend[0].tx,
    pend[0].tn,
    pend[0].h,
    pend[0].hx,
    pend[0].p,
    pend[0].g,
    (unsigned)pend[0].n
  );

  PanelSerial.println(buf);

  climateInFlight = pend[0].ts;
  climateSentAt = millis();

  Serial.printf(
    "UART -> CrowPanel: climate window %lu\n",
    (unsigned long)pend[0].ts
  );
}

// The screen saved the window: drop it and send the next one.
void climateAcked(uint32_t ts) {
  if (pendCount == 0 || pend[0].ts != ts)
    return;

  memmove(
    &pend[0],
    &pend[1],
    sizeof(Rec) * (pendCount - 1)
  );

  pendCount--;
  climateInFlight = 0;

  sendPending(1);
}

// ======================================================
// UPLOAD LATEST BME DATA
// ======================================================

void uploadLatest(
  uint32_t nowSec,
  float t,
  float h,
  float p,
  float g,
  uint32_t pkt,
  uint32_t up
) {
  char buf[200];

  snprintf(
    buf,
    sizeof(buf),
    "{\"ts\":%lu,\"t\":%.2f,\"h\":%.1f,\"p\":%.1f,\"g\":%.1f,\"pkt\":%lu,\"up\":%lu}",
    (unsigned long)nowSec,
    t,
    h,
    p,
    g,
    (unsigned long)pkt,
    (unsigned long)up
  );

  int code =
    fbSend(
      "PUT",
      "/bme/latest",
      String(buf)
    );

  if (code != 200) {
    Serial.printf(
      "[FB] latest -> HTTP %d\n",
      code
    );
  }
}

// ======================================================
// ESP-NOW RECEIVE CALLBACK
// ======================================================

void OnDataRecv(
  const esp_now_recv_info_t *recv_info,
  const uint8_t *incomingData,
  int len
) {
  Serial.println();
  Serial.println("########################################");
  Serial.println("       ESP-NOW PACKET RECEIVED");
  Serial.println("########################################");

  Serial.print("Sender MAC: ");

  Serial.printf(
    "%02X:%02X:%02X:%02X:%02X:%02X\n",
    recv_info->src_addr[0],
    recv_info->src_addr[1],
    recv_info->src_addr[2],
    recv_info->src_addr[3],
    recv_info->src_addr[4],
    recv_info->src_addr[5]
  );

  Serial.print("Packet length: ");
  Serial.println(len);

  if (len == sizeof(SensorPacketV2)) {
    SensorPacketV2 p;
    memcpy(&p, incomingData, sizeof(p));
    if (p.marker != SENSOR_MARKER) {
      Serial.println("ERROR: 28-byte packet without the System 2 marker.");
      Serial.println("########################################");
      return;
    }
    // Same fields the rest of the code already uses.
    receivedSensorData.temperature = p.temperature;
    receivedSensorData.humidity = p.humidity;
    receivedSensorData.pressure = p.pressure;
    receivedSensorData.gasResistance = p.gasResistance / 1000.0f;   // ohms -> kOhms
    receivedSensorData.packetNumber = p.packetNumber;
    receivedSensorData.sensorUptimeSeconds = 0;   // the sleeping node restarts each time
    system2Battery = p.batteryVoltage;
    newSensorData = true;
    Serial.printf("SYSTEM 2 PACKET ACCEPTED (battery %.2f V).\n", p.batteryVoltage);
    Serial.println("########################################");
    return;
  }

  Serial.print("Expected length: ");
  Serial.printf("%u or %u\n", (unsigned)sizeof(SensorData), (unsigned)sizeof(SensorPacketV2));

  if (len != sizeof(SensorData)) {
    Serial.println("ERROR: Packet size mismatch.");
    Serial.println("########################################");
    return;
  }

  memcpy(
    &receivedSensorData,
    incomingData,
    sizeof(receivedSensorData)
  );

  newSensorData = true;

  Serial.println("BME688 PACKET ACCEPTED.");
  Serial.println("########################################");
}

// ======================================================
// BME688 PROCESSING + FIREBASE
// ======================================================

void uploadBMEData() {
  static unsigned long lastWarn = 0;

  if (!newSensorData) {
    if (millis() - lastWarn > 15000) {
      lastWarn = millis();
      Serial.println(
        "[BME] waiting for System 2 packets..."
      );
    }

    return;
  }

  SensorData data = receivedSensorData;
  newSensorData = false;

  Serial.println();
  Serial.println("========================================");
  Serial.println("       MAIN TERMINAL BME688 DATA");
  Serial.println("========================================");

  float temperatureF =
    (data.temperature * 9.0 / 5.0) + 32.0;

  Serial.print("Temperature: ");
  Serial.print(data.temperature, 2);
  Serial.print(" °C / ");
  Serial.print(temperatureF, 2);
  Serial.println(" °F");

  Serial.print("Humidity:    ");
  Serial.print(data.humidity, 2);
  Serial.println(" %");

  Serial.print("Pressure:    ");
  Serial.print(data.pressure, 2);
  Serial.println(" hPa");

  Serial.print("Gas:         ");
  Serial.print(data.gasResistance, 2);
  Serial.println(" kOhms");

  Serial.print("Packet #:    ");
  Serial.println(data.packetNumber);

  Serial.print("Sensor uptime: ");
  Serial.print(data.sensorUptimeSeconds);
  Serial.println(" sec");

  // Live values for the fridge screen's Stats page (C, %, hPa, kOhm).
  PanelSerial.println("LIVE:" + String(data.temperature, 2) + "," +
                      String(data.humidity, 1) + "," +
                      String(data.pressure, 1) + "," +
                      String(data.gasResistance, 1));

  if (system2Battery >= 0) {
    Serial.print("Battery:     ");
    Serial.print(system2Battery, 2);
    Serial.println(" V");
    // The fridge screen shows it as a percentage and saves it for the app.
    PanelSerial.println("BATT:" + String(system2Battery, 2));
  }

  Serial.println("========================================");

  // ====================================================
  // FIREBASE BME UPLOAD
  // ====================================================

  time_t nowT = time(nullptr);

  if (nowT < 1700000000) {
    Serial.println(
      "[FB] clock not synced yet - not uploading"
    );
    return;
  }

  uint32_t nowSec =
    (uint32_t)nowT;

  // Build the one-minute history record.
  aggAdd(
    nowSec,
    data.temperature,
    data.humidity,
    data.pressure,
    data.gasResistance
  );

  if (WiFi.status() == WL_CONNECTED) {
#if SEND_LIVE_READING
    // Live reading on every packet. Off by default: the app uses the
    // 30-minute averages, and this is many writes a day.
    uploadLatest(
      nowSec,
      data.temperature,
      data.humidity,
      data.pressure,
      data.gasResistance,
      data.packetNumber,
      data.sensorUptimeSeconds
    );
#endif

    // Send any finished averaging windows (and any saved while offline).
    sendPending(3);
  }
}

// ======================================================
// CAMERA
// ======================================================

#define CS_PIN 10

Arducam_Mega cam(CS_PIN);
bool camOk = true;  // false when the camera did not start

uint8_t buf[128];

#define LED_PIN 18

// The LED lights the label only while the camera is in use. Every photo calls
// ledOn(); loop() turns it off LED_ON_MS after the last one, so a live preview
// on the fridge screen does not make it blink.
#define LED_ON_MS 5000
unsigned long ledOffAt = 0;   // 0 = off

void ledOn() {
  digitalWrite(LED_PIN, HIGH);
  ledOffAt = millis() + LED_ON_MS;
  if (ledOffAt == 0) ledOffAt = 1;
}

void ledTick() {
  if (ledOffAt && (long)(millis() - ledOffAt) >= 0) {
    digitalWrite(LED_PIN, LOW);
    ledOffAt = 0;
  }
}

bool focusDone = false;

// ======================================================
// BARCODE UART
// ======================================================

HardwareSerial ScannerSerial(1);

#define RX_PIN 16
#define TX_PIN 17

String barcodeBuffer = "";
String lastBarcode = "";

unsigned long lastScanTime = 0;
const int scanCooldown = 3000;

// ---- Scanner on only when needed --------------------------------------
// The fridge screen sends SCAN_START every few seconds while its Add page
// waits for a barcode, and SCAN_STOP when it is done. At startup the scanner
// (Grow GM65 / GM8xx-style serial commands) is put in command trigger mode,
// so it only lights up and reads while we trigger it. If the module does not
// answer these commands it is left in its own mode.
bool scannerControl = false;        // true when the module answered
unsigned long scanWantedUntil = 0;  // keep scanning until then (0 = off)
unsigned long lastTrigger = 0;
int scanAckSkip = 0;                // bytes of a command reply still to drop
#define SCAN_HOLD_MS 8000           // stop if the screen stops asking
#define SCAN_RETRIGGER_MS 4500      // one trigger reads for about 5 s

const uint8_t SCAN_TRIGGER[] = {0x7E, 0x00, 0x08, 0x01, 0x00, 0x02, 0x01, 0xAB, 0xCD};
const uint8_t SCAN_HALT[]    = {0x7E, 0x00, 0x08, 0x01, 0x00, 0x02, 0x00, 0xAB, 0xCD};

// One reply (02 00 00 len data.. crc crc): the first data byte, or -1.
int scannerReply(unsigned long ms) {
  unsigned long t0 = millis();
  uint8_t r[16];
  int n = 0;
  while (millis() - t0 < ms && n < 16) {
    if (!ScannerSerial.available()) continue;
    int b = ScannerSerial.read();
    if (n == 0 && b != 0x02) continue;
    r[n++] = (uint8_t)b;
    if (n >= 4 && n >= 4 + r[3] + 2) break;
  }
  if (n >= 5 && r[0] == 0x02 && r[1] == 0x00) return r[4];
  return -1;
}

void scannerSetup() {
  // The scanner can take a moment to boot, so ask up to 3 times.
  const uint8_t readMode[] = {0x7E, 0x00, 0x07, 0x01, 0x00, 0x00, 0x01, 0xAB, 0xCD};
  int v = -1;
  for (int attempt = 0; attempt < 3 && v < 0; attempt++) {
    delay(attempt ? 1000 : 300);
    while (ScannerSerial.available()) ScannerSerial.read();
    ScannerSerial.write(readMode, sizeof(readMode));
    v = scannerReply(500);
  }
  if (v < 0) {
    // Barcodes still arrive (scanner TX -> pin RX), but our commands get no
    // answer: usually the wire from this board's TX pin to the scanner's RX
    // is missing or loose. The scanner keeps its own always-on mode.
    Serial.println("[SCANNER] no answer to commands - left in its own mode");
    Serial.printf("[SCANNER] check the wire from ESP32 pin %d (TX) to the scanner's RX\n", TX_PIN);
    return;
  }
  uint8_t want = (uint8_t)((v & 0xFC) | 0x01);   // bits 1-0 = 01: command trigger
  if (want != v) {
    const uint8_t setMode[] = {0x7E, 0x00, 0x08, 0x01, 0x00, 0x00, want, 0xAB, 0xCD};
    ScannerSerial.write(setMode, sizeof(setMode));
    if (scannerReply(500) < 0) {
      Serial.println("[SCANNER] mode change not confirmed - left in its own mode");
      return;
    }
  }
  scannerControl = true;
  Serial.printf("[SCANNER] command mode (was 0x%02X); off until the screen asks\n", v);
}

void scannerWanted() {
  if (!scanWantedUntil) Serial.println("[SCANNER] on");
  scanWantedUntil = millis() + SCAN_HOLD_MS;
  if (scanWantedUntil == 0) scanWantedUntil = 1;
}

void scannerStop() {
  if (scanWantedUntil && scannerControl) {
    ScannerSerial.write(SCAN_HALT, sizeof(SCAN_HALT));
    Serial.println("[SCANNER] off");
  }
  scanWantedUntil = 0;
  lastTrigger = 0;
}

void scannerTick() {
  if (!scannerControl || !scanWantedUntil) return;
  if ((long)(millis() - scanWantedUntil) >= 0) {
    scannerStop();
    return;
  }
  if (lastTrigger == 0 || millis() - lastTrigger >= SCAN_RETRIGGER_MS) {
    ScannerSerial.write(SCAN_TRIGGER, sizeof(SCAN_TRIGGER));
    lastTrigger = millis();
  }
}

// ======================================================
// CROWPANEL UART
// ======================================================

HardwareSerial PanelSerial(2);

// Render's free plan puts the OCR server to sleep after ~15 min idle, and the
// first request then waits ~50 s. Ping it every 10 min (and right after Wi-Fi
// connects) from a background task, so "Read date" never hits a sleeping server.
void ocrKeepAliveTask(void *) {
  unsigned long last = 0;
  bool first = true;
  for (;;) {
    if (WiFi.status() == WL_CONNECTED && (first || millis() - last > 10UL * 60UL * 1000UL)) {
      String url = SECRET_OCR_URL;
      int cut = url.lastIndexOf("/ocr");
      if (cut > 0) url = url.substring(0, cut);
      url += "/health";
      WiFiClientSecure c;
      c.setInsecure();
      HTTPClient h;
      if (h.begin(c, url)) {
        h.setTimeout(60000);
        int code = h.GET();
        Serial.printf("[OCR] keep-alive %s -> %d\n", url.c_str(), code);
        h.end();
      }
      last = millis();
      first = false;
    }
    vTaskDelay(pdMS_TO_TICKS(5000));
  }
}

// While Wi-Fi is down, ask the screen for its network every 5 s.
void askScreenForWiFi() {
  static unsigned long lastAsk = 0;
  static bool wasConnected = false;
  bool up = WiFi.status() == WL_CONNECTED;
  if (up && !wasConnected) {
    Serial.print("[WIFI] connected to " + wifiSsid + ", IP ");
    Serial.println(WiFi.localIP());
  }
  wasConnected = up;
  static unsigned long lastIp = 0;
  if (up && millis() - lastIp > 5000) {   // the screen uses this for its camera view
    lastIp = millis();
    PanelSerial.println("MAINIP:" + WiFi.localIP().toString());
  }
  if (up || millis() - lastAsk < 5000) return;
  lastAsk = millis();
  PanelSerial.println("WIFI?");
}

// The screen's yellow/white wires go to the breakout board's screw terminals.
// If the screen doesn't answer a scan (SCAN_OK), the next pin pair is tried,
// and the one that works is kept.
const int PANEL_PINS[][2] = {   // {TX, RX}
  {2, 42}, {42, 2}, {41, 42}, {42, 41}, {4, 5}, {5, 4}
};
const int PANEL_PIN_SETS = sizeof(PANEL_PINS) / sizeof(PANEL_PINS[0]);
int panelPinSet = 0;
int panelTx = PANEL_PINS[0][0];
int panelRx = PANEL_PINS[0][1];
String unackedScan = "";        // last code sent to the screen, not confirmed yet
unsigned long scanSentAt = 0;
int scanSwapTries = 0;

String panelBuffer = "";

unsigned long lastPanelHello = 0;
const unsigned long panelHelloInterval = 2000;

// ======================================================
// CAMERA SETUP
// ======================================================

void tuneCamera() {
  cam.setBrightness(CAM_BRIGHTNESS_LEVEL_2);
  cam.setContrast(CAM_CONTRAST_LEVEL_3);
  cam.setSharpness(CAM_SHARPNESS_LEVEL_3);
  cam.setSaturation(CAM_STAURATION_LEVEL_1);
}

void doFocus() {
  if (focusDone)
    return;

  Serial.println("Focusing...");

  cam.setAutoFocus(0x02);
  delay(2000);
  cam.setAutoFocus(0x00);

  focusDone = true;
}

// Focus again on whatever is in front of the camera right now
// (a label is usually much closer than whatever was there at startup).
void refocus() {
  if (!camOk) return;
  Serial.println("Refocusing...");
  cam.setAutoFocus(0x02);
  delay(900);
  cam.setAutoFocus(0x00);
}

// ======================================================
// IMAGE CAPTURE
// ======================================================

void sendImage(
  WiFiClient &client,
  int mode
) {
  if (!camOk) {
    client.println("HTTP/1.1 503 Service Unavailable");
    client.println("Content-Type: text/plain");
    client.println();
    client.println("Camera did not start");
    return;
  }
  ledOn();

  if (mode == 0) {
    // Live preview for the fridge screen: one quick 320x240 frame, no refocus.
    cam.takePicture(CAM_IMAGE_MODE_QVGA, CAM_IMAGE_PIX_FMT_JPG);
  } else {
    refocus();
    delay(300);
    cam.takePicture(CAM_IMAGE_MODE_QVGA, CAM_IMAGE_PIX_FMT_JPG);   // exposure settles
    delay(50);
    cam.takePicture(mode == 1 ? CAM_IMAGE_MODE_VGA : CAM_IMAGE_MODE_UXGA,
                    CAM_IMAGE_PIX_FMT_JPG);
  }

  uint32_t len =
    cam.getTotalLength();

  if (len < 500 || len > 250000) {
    Serial.println("BAD FRAME");

    client.println(
      "HTTP/1.1 500 Internal Server Error"
    );
    client.println("Content-Type: text/plain");
    client.println("Connection: close");
    client.println();
    client.println("Capture failed");

    return;
  }

  client.println("HTTP/1.1 200 OK");
  client.println("Content-Type: image/jpeg");

  client.println(
    "Content-Length: " +
    String(len)
  );

  client.println("Connection: close");
  client.println();

  while (len > 0) {
    int chunk =
      (len > sizeof(buf))
      ? sizeof(buf)
      : len;

    cam.readBuff(buf, chunk);
    client.write(buf, chunk);

    len -= chunk;
  }

  client.flush();
}

// ======================================================
// BARCODE
// ======================================================

// ======================================================
// EXPIRATION DATE: photo -> OCR server -> fridge screen
// ======================================================

String pendingPhotoCode = "";
bool photoPending = false;
bool photoUseLast = false;     // PHOTO_LAST: read the photo the screen is showing
bool snapPending = false;      // SNAP: take a photo for the screen to show
bool producePending = false;   // PRODUCE_LAST: check the photo with /produce
unsigned long photoDueAt = 0;

bool isIsoDate(const String &s) {
  if (s.length() != 10) return false;
  for (int i = 0; i < 10; i++) {
    char c = s[i];
    if (i == 4 || i == 7) {
      if (c != '-') return false;
    } else if (!isDigit(c)) {
      return false;
    }
  }
  return true;
}

// The last photo taken for the fridge screen's camera page (SNAP). The screen
// shows it, then either asks for another one (SNAP again) or sends it to be
// read (PHOTO_LAST). Kept in PSRAM; one at a time.
uint8_t *lastPhoto = nullptr;
uint32_t lastPhotoLen = 0;

void dropLastPhoto() {
  if (lastPhoto) free(lastPhoto);
  lastPhoto = nullptr;
  lastPhotoLen = 0;
}

// Refocuses and takes a 1280x720 photo of the label into PSRAM.
// Returns the JPEG (caller frees it) and sets len, or nullptr.
uint8_t *takeLabelPhoto(uint32_t &len) {
  len = 0;
  if (!camOk) {
    Serial.println("[OCR] camera did not start");
    return nullptr;
  }
  // The first frame lets exposure settle; the second one is kept.
  // No DATE_BUSY here: SNAP only takes a photo for the screen to show, and the
  // screen would read DATE_BUSY as "reading the date". The readers send it.
  ledOn();
  refocus();
  delay(300);
  cam.takePicture(CAM_IMAGE_MODE_QVGA, CAM_IMAGE_PIX_FMT_JPG);   // quick frame: exposure settles
  delay(50);
  cam.takePicture(CAM_IMAGE_MODE_HD, CAM_IMAGE_PIX_FMT_JPG);     // 1280x720
  uint32_t n = cam.getTotalLength();
  if (n < 2000 || n > 600000) {
    Serial.printf("[OCR] bad frame (%lu bytes)\n", (unsigned long)n);
    return nullptr;
  }
  uint8_t *buf = (uint8_t *)ps_malloc(n);
  if (!buf) {
    Serial.println("[OCR] no memory for the photo");
    return nullptr;
  }
  // readBuff takes at most 255 bytes per call.
  uint32_t got = 0;
  while (got < n) {
    uint8_t piece = (n - got) > 128 ? 128 : (uint8_t)(n - got);
    cam.readBuff(buf + got, piece);
    got += piece;
  }
  if (buf[0] != 0xFF || buf[1] != 0xD8) {
    Serial.println("[OCR] photo is not a JPEG");
    free(buf);
    return nullptr;
  }
  len = n;
  return buf;
}

// Posts a JPEG to url as the multipart field "image" (the same request the
// phone app sends) and returns the response body, or "" when it failed.
// Sends `busy` to the screen about once a second so it keeps waiting.
String uploadPhoto(const String &url, const uint8_t *jpg, uint32_t len, const char *busy) {
  if (!url.length()) {
    Serial.println("[OCR] SECRET_OCR_URL is not set in secrets.h");
    return "";
  }
  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("[OCR] no Wi-Fi");
    return "";
  }

  // Split https://host[:port]/path
  bool https = url.startsWith("https://");
  int hostStart = url.indexOf("://") + 3;
  int pathStart = url.indexOf('/', hostStart);
  String hostPort = pathStart < 0 ? url.substring(hostStart) : url.substring(hostStart, pathStart);
  String path = pathStart < 0 ? String("/ocr") : url.substring(pathStart);
  String host = hostPort;
  uint16_t port = https ? 443 : 80;
  int colon = hostPort.indexOf(':');
  if (colon >= 0) {
    host = hostPort.substring(0, colon);
    port = hostPort.substring(colon + 1).toInt();
  }
  Serial.printf("[OCR] photo %lu bytes -> %s\n", (unsigned long)len, url.c_str());
  PanelSerial.println(busy);

  WiFiClientSecure secure;
  WiFiClient plain;
  WiFiClient *net = &plain;
  if (https) {
    secure.setInsecure();  // no certificate pinning on this project
    net = &secure;
  }
  if (!net->connect(host.c_str(), port)) {
    Serial.println("[OCR] could not connect to " + host);
    return "";
  }

  const char *boundary = "----FreshTrackLabelPhoto";
  String head = String("--") + boundary + "\r\n" +
                "Content-Disposition: form-data; name=\"image\"; filename=\"label.jpg\"\r\n" +
                "Content-Type: image/jpeg\r\n\r\n";
  String tail = String("\r\n--") + boundary + "--\r\n";

  net->print(String("POST ") + path + " HTTP/1.1\r\n");
  net->print(String("Host: ") + host + "\r\n");
  net->print(String("Content-Type: multipart/form-data; boundary=") + boundary + "\r\n");
  net->print(String("Content-Length: ") + String((unsigned long)(head.length() + len + tail.length())) + "\r\n");
  if (strlen(SECRET_OCR_TOKEN)) net->print(String("X-OCR-Token: ") + SECRET_OCR_TOKEN + "\r\n");
  net->print("Connection: close\r\n\r\n");
  net->print(head);

  uint32_t sent = 0;
  unsigned long upBeat = 0;
  while (sent < len) {
    size_t n = (len - sent) > 1024 ? 1024 : (len - sent);
    if (millis() - upBeat >= 1000) { upBeat = millis(); PanelSerial.println(busy); }
    if (net->write(jpg + sent, n) != n) {
      Serial.println("[OCR] upload failed");
      net->stop();
      return "";
    }
    sent += n;
  }
  net->print(tail);

  // Wait for the answer. A hosted server that was asleep can take ~50 s.
  String resp;
  unsigned long deadline = millis() + 70000;
  unsigned long lastBeat = 0;
  while ((net->connected() || net->available()) && (long)(deadline - millis()) > 0) {
    if (millis() - lastBeat >= 1000) {   // keep the screen from giving up on us
      lastBeat = millis();
      PanelSerial.println(busy);
    }
    if (net->available()) {
      char c = net->read();
      if (resp.length() < 4000) resp += c;
    } else {
      delay(10);
    }
  }
  net->stop();

  int bodyAt = resp.indexOf("\r\n\r\n");
  String body = bodyAt >= 0 ? resp.substring(bodyAt + 4) : resp;
  Serial.println("[OCR] reply: " + resp.substring(0, resp.indexOf('\r')));
  Serial.println("[OCR] " + body.substring(0, 300));

  return body;
}

// Reads the expiration date from a JPEG with SECRET_OCR_URL (/ocr).
// Returns "YYYY-MM-DD", or "" when none was found.
String readDateFromPhoto(const uint8_t *jpg, uint32_t len) {
  String body = uploadPhoto(SECRET_OCR_URL, jpg, len, "DATE_BUSY");
  bool success = false;
  int s = body.indexOf("\"success\"");
  if (s >= 0) {
    int v = body.indexOf(':', s) + 1;
    while (v > 0 && v < (int)body.length() && body[v] == ' ') v++;
    success = v > 0 && body.startsWith("true", v);
  }
  String date = success ? jsonStr(body, "date") : String("");
  return isIsoDate(date) ? date : String("");
}

// /produce on the same server as SECRET_OCR_URL.
String produceUrl() {
  String url = SECRET_OCR_URL;
  int cut = url.lastIndexOf("/ocr");
  if (cut > 0) url = url.substring(0, cut);
  return url + "/produce";
}

// "Submit" on the screen's Scan produce page: sends the photo it showed (or a
// fresh one) to /produce and passes the JSON answer on as PRODUCE:<json>.
void handleProduceRequest() {
  PanelSerial.println("PRODUCE_BUSY");
  uint32_t len = lastPhotoLen;
  const uint8_t *jpg = lastPhoto;
  uint8_t *fresh = nullptr;
  if (!jpg) {
    fresh = takeLabelPhoto(len);
    jpg = fresh;
  }
  String body = jpg ? uploadPhoto(produceUrl(), jpg, len, "PRODUCE_BUSY") : String("");
  if (fresh) free(fresh);
  dropLastPhoto();
  body.replace("\r", "");
  body.replace("\n", " ");
  body.trim();
  if (!body.startsWith("{")) {
    body = "{\"ok\":false,\"error\":\"unavailable\","
           "\"message\":\"Couldn't reach the produce check. Try again.\"}";
  }
  PanelSerial.println("PRODUCE:" + body);
  Serial.println("UART -> CrowPanel: PRODUCE:" + body.substring(0, 120));
}

// Takes a fresh photo and reads it (after a barcode scan, or PHOTO:).
String readDateFromCamera() {
  PanelSerial.println("DATE_BUSY");
  uint32_t len = 0;
  uint8_t *jpg = takeLabelPhoto(len);
  if (!jpg) return "";
  String date = readDateFromPhoto(jpg, len);
  free(jpg);
  return date;
}

// Reads the date and tells the fridge screen: DATE:<barcode>:<YYYY-MM-DD|NONE>
void handlePhotoRequest(const String &code, bool useLast) {
  PanelSerial.println("DATE_BUSY");
  Serial.println("[OCR] reading the date for " + (code.length() ? code : String("(no barcode)")));
  String date;
  if (useLast && lastPhoto) {
    date = readDateFromPhoto(lastPhoto, lastPhotoLen);   // the photo the screen showed
  } else {
    date = readDateFromCamera();
  }
  dropLastPhoto();
  String msg = "DATE:" + code + ":" + (date.length() ? date : String("NONE"));
  PanelSerial.println(msg);
  Serial.println("UART -> CrowPanel: " + msg);
}
void handleBarcode() {
  while (ScannerSerial.available()) {
    char c = ScannerSerial.read();
    // Replies to our scanner commands (02 00 00 len ...) are not barcodes.
    if (scanAckSkip > 0) { scanAckSkip--; continue; }
    if ((uint8_t)c == 0x02) { scanAckSkip = 6; continue; }

    if (c == '\n' || c == '\r') {
      String barcode = barcodeBuffer;
      barcodeBuffer = "";

      barcode.trim();

      if (barcode.length() < 8)
        return;

      for (int i = 0; i < barcode.length(); i++) {
        if (!isDigit(barcode[i]))
          return;
      }

      if (
        barcode == lastBarcode &&
        millis() - lastScanTime < scanCooldown
      ) {
        Serial.println("Duplicate ignored");
        return;
      }

      lastBarcode = barcode;
      lastScanTime = millis();
      scannerStop();   // got one: scanner off until the screen asks again

      Serial.println(
        "\nSCANNED: " +
        barcode
      );

      // Hand the code to the fridge screen. The screen looks the product up,
      // lets you pick the date and fullness, and saves it to the linked
      // household (users/<uid>/fridge_items). The terminal no longer writes
      // items to Firebase itself.
      PanelSerial.println("SCAN:" + barcode);
      unackedScan = barcode;
      scanSentAt = millis();
      scanSwapTries = 0;
      if (OCR_AFTER_SCAN) {
        pendingPhotoCode = barcode;
        photoPending = true;
        photoDueAt = millis() + 1500;  // a moment to turn the date toward the camera
      }
      Serial.println("UART -> CrowPanel: SCAN:" + barcode);

      Serial.println("Ready...");
    }
    else if (c >= 32 && c <= 126) {
      barcodeBuffer += c;

      if (barcodeBuffer.length() > 100)
        barcodeBuffer = "";
    }
  }
}

// ======================================================
// CROWPANEL UART
// ======================================================

void sendPanelHeartbeat() {
  PanelSerial.println("MAIN_HEARTBEAT");

  Serial.println(
    "UART -> CrowPanel: MAIN_HEARTBEAT"
  );
}

void handlePanelUART() {
  static unsigned long lastPanelHeartbeat = 0;

  if (
    millis() - lastPanelHeartbeat >= 1000
  ) {
    lastPanelHeartbeat = millis();
    sendPanelHeartbeat();
  }

  while (PanelSerial.available()) {
    char c = PanelSerial.read();

    if (c == '\n' || c == '\r') {
      if (panelBuffer.length() > 0) {
        if (!panelBuffer.startsWith("WIFI:")) {
          Serial.print(
          "UART <- CrowPanel: "
        );

        Serial.println(panelBuffer);
        }

        if (panelBuffer == "FOCUS") {
          refocus();   // the screen opened its camera view
        }
        if (panelBuffer.startsWith("WIFI:")) {
          handleWiFiFromScreen(panelBuffer);
        }
        if (panelBuffer.startsWith("CLIMATE_OK:")) {
          climateAcked((uint32_t)strtoul(panelBuffer.substring(11).c_str(), nullptr, 10));
        }
        if (panelBuffer == "SCAN_OK") {
          unackedScan = "";
          Serial.printf("Screen got the scan (TX=GPIO%d RX=GPIO%d)\n", panelTx, panelRx);
        }
        if (panelBuffer == "SCAN_START") {
          scannerWanted();   // the Add page is waiting for a barcode
        }
        if (panelBuffer == "SCAN_STOP") {
          scannerStop();
        }
        if (panelBuffer == "SNAP") {
          // The screen's camera page: take one photo for it to show.
          snapPending = true;
        }
        if (panelBuffer == "PRODUCE_LAST") {
          // "Submit" on the screen's Scan produce page.
          producePending = true;
        }
        if (panelBuffer.startsWith("PHOTO_LAST:")) {
          // "Submit" on the screen: read the photo it just showed.
          pendingPhotoCode = panelBuffer.substring(11);
          pendingPhotoCode.trim();
          photoUseLast = true;
          photoPending = true;
          photoDueAt = millis();
        } else if (panelBuffer.startsWith("PHOTO:")) {
          // Take a new photo and read it.
          pendingPhotoCode = panelBuffer.substring(6);
          pendingPhotoCode.trim();
          photoUseLast = false;
          photoPending = true;
          photoDueAt = millis();
        }
        if (panelBuffer == "TOUCH_TEST") {
          Serial.println(
            ">>> TOUCH TEST RECEIVED <<<"
          );

          PanelSerial.println("ACK");

          Serial.println(
            "UART -> CrowPanel: ACK"
          );
        }

        panelBuffer = "";
      }
    }
    else if (c >= 32 && c <= 126) {
      panelBuffer += c;

      if (panelBuffer.length() > 300)
        panelBuffer = "";
    }
  }
}

// ======================================================
// WIFI SETUP
// ======================================================

void connectWiFi() {
  WiFi.mode(WIFI_STA);
  WiFi.setSleep(false);

  loadSavedWiFi();
  WiFi.begin(
    wifiSsid.c_str(),
    wifiPass.c_str()
  );

  Serial.print(
    "Connecting to Wi-Fi"
  );

  // Give up after 20 s so the scanner still works without Wi-Fi
  // (the screen does the lookup and saving). Wi-Fi keeps retrying by itself.
  unsigned long wifiStart = millis();
  while (
    WiFi.status() != WL_CONNECTED &&
    millis() - wifiStart < 20000
  ) {
    delay(300);
    Serial.print(".");
  }
  if (WiFi.status() != WL_CONNECTED) {
    Serial.println();
    Serial.println("WiFi NOT connected - check SECRET_WIFI_SSID / PASSWORD in secrets.h");
    WiFi.setAutoReconnect(true);
    return;
  }

  Serial.println();
  Serial.println("WiFi OK");

  Serial.print("Main ESP32 IP: ");
  Serial.println(WiFi.localIP());

  Serial.print("MAIN ESP32 MAC: ");
  Serial.println(WiFi.macAddress());

  Serial.print("MAIN WIFI CHANNEL: ");
  Serial.println(WiFi.channel());

  // NTP
  configTime(
    gmtOffset_sec,
    daylightOffset_sec,
    ntpServer
  );

  Serial.println(
    "NTP time synchronization started."
  );
}

// ======================================================
// SETUP
// ======================================================

void setup() {
  Serial.begin(115200);
  delay(1000);
  // Why did we (re)start? 1=power on, 3=software, 4=crash, 6/7=watchdog, 9=brownout (power dip)
  Serial.printf("Reset reason: %d\n", (int)esp_reset_reason());

  // ====================================================
  // CAMERA
  // ====================================================

  pinMode(
    LED_PIN,
    OUTPUT
  );

  // Lit for the first focus only; loop() turns it off a few seconds later.
  ledOn();

  SPI.begin(
    12,
    13,
    11,
    CS_PIN
  );

  SPI.setFrequency(1000000);

  if (cam.begin() != 0) {
    // Keep going: the barcode scanner and the screen still work without it.
    Serial.println("CAM FAIL - continuing without the camera");
    camOk = false;
  } else {
    tuneCamera();
    delay(1000);
    doFocus();
  }

  // ====================================================
  // BARCODE
  // ====================================================

  ScannerSerial.begin(
    9600,
    SERIAL_8N1,
    RX_PIN,
    TX_PIN
  );
  scannerSetup();   // scanner off until the screen asks

  // ====================================================
  // CROWPANEL
  // ====================================================

  PanelSerial.begin(
    115200,
    SERIAL_8N1,
    panelRx,
    panelTx
  );

  Serial.println();
  Serial.println("CrowPanel UART READY");
  Serial.printf("TX = GPIO%d\n", panelTx);
  Serial.printf("RX = GPIO%d\n", panelRx);

  // ====================================================
  // WIFI
  // ====================================================

  connectWiFi();

  // ====================================================
  // ESP-NOW
  // ====================================================

  Serial.println();
  Serial.println(
    "Initializing ESP-NOW receiver..."
  );

  if (esp_now_init() != ESP_OK) {
    Serial.println(
      "ERROR: ESP-NOW initialization failed!"
    );
    // Keep going: scanning still works without the sensor link.
  } else {
    esp_now_register_recv_cb(OnDataRecv);
  }

  Serial.println(
    "ESP-NOW receiver READY."
  );

  Serial.println(
    "Waiting for BME688 sensor..."
  );

  // ====================================================
  // WEB SERVER
  // ====================================================

  server.begin();
  if (strlen(SECRET_OCR_URL)) xTaskCreatePinnedToCore(ocrKeepAliveTask, "ocrAlive", 12288, NULL, 1, NULL, 0);

  Serial.println();
  Serial.println("==============================");
  Serial.println(" MAIN TERMINAL READY");
  Serial.println("==============================");
}

// ======================================================
// LOOP
// ======================================================

// No SCAN_OK from the screen: the TX/RX wires may be the other way round.
void checkScanAck() {
  if (!unackedScan.length() || millis() - scanSentAt < 1500) return;
  if (scanSwapTries < PANEL_PIN_SETS - 1) {
    scanSwapTries++;
    PanelSerial.end();
    panelPinSet = (panelPinSet + 1) % PANEL_PIN_SETS;
    panelTx = PANEL_PINS[panelPinSet][0];
    panelRx = PANEL_PINS[panelPinSet][1];
    PanelSerial.begin(115200, SERIAL_8N1, panelRx, panelTx);
    Serial.printf("[PANEL] no answer - trying TX=GPIO%d RX=GPIO%d, resending\n", panelTx, panelRx);
    PanelSerial.println("SCAN:" + unackedScan);
    scanSentAt = millis();
  } else {
    Serial.println("[PANEL] the screen did not answer on any pin pair - check the yellow/white wires");
    unackedScan = "";
  }
}

void loop() {
  ledTick();
  scannerTick();
  checkScanAck();
  askScreenForWiFi();
  // BME688
  uploadBMEData();

  // CrowPanel UART
  handlePanelUART();

  // ====================================================
  // WEB SERVER
  // ====================================================

  WiFiClient client =
    server.available();

  if (client) {
    // Don't wait forever: browsers sometimes open a connection and send nothing,
    // which used to freeze the whole main terminal (scanner included).
    unsigned long reqStart = millis();
    while (!client.available() && client.connected() && millis() - reqStart < 2000)
      delay(1);
    if (!client.available()) {
      client.stop();
      return;
    }

    String req =
      client.readStringUntil('\r');

    client.flush();

    if (req.indexOf("GET / ") >= 0) {
      client.println("HTTP/1.1 200 OK");
      client.println("Content-Type: text/html");
      client.println();

      client.println(
        "<h2>ESP32 SYSTEM</h2>"
      );

      client.println(
        "<a href='/capture'>CAPTURE</a>"
      );
    }
    else if (req.indexOf("/photo") >= 0) {
      // The photo taken for the screen (SNAP), as it is.
      if (lastPhoto) {
        client.println("HTTP/1.1 200 OK");
        client.println("Content-Type: image/jpeg");
        client.println("Content-Length: " + String(lastPhotoLen));
        client.println("Connection: close");
        client.println();
        uint32_t sent = 0;
        while (sent < lastPhotoLen) {
          size_t n = (lastPhotoLen - sent) > 2048 ? 2048 : (lastPhotoLen - sent);
          client.write(lastPhoto + sent, n);
          sent += n;
        }
        client.flush();
      } else {
        client.println("HTTP/1.1 404 Not Found");
        client.println("Connection: close");
        client.println();
      }
      client.stop();
    }
    else if (req.indexOf("/preview") >= 0) {
      sendImage(client, 0);
      client.stop();
    }
    else if (
      req.indexOf("/capture") >= 0
    ) {
      sendImage(client, 1);
      client.stop();
    }
    else {
      client.stop();
    }
  }

  // Barcode
  handleBarcode();
  // Expiration date photo (asked for by the screen, or after a scan)
  if (snapPending) {
    snapPending = false;
    dropLastPhoto();
    uint32_t len = 0;
    lastPhoto = takeLabelPhoto(len);
    lastPhotoLen = len;
    PanelSerial.println(lastPhoto ? "SNAP_OK" : "SNAP_FAIL");
    Serial.printf("UART -> CrowPanel: %s (%lu bytes)\n", lastPhoto ? "SNAP_OK" : "SNAP_FAIL",
                  (unsigned long)len);
  }
  if (producePending) {
    producePending = false;
    handleProduceRequest();
  }
  if (photoPending && (long)(millis() - photoDueAt) >= 0) {
    photoPending = false;
    handlePhotoRequest(pendingPhotoCode, photoUseLast);
  }
}
