//personal note, gotta buy another 12 pack tomorrow


//settings to run w screen script:
//CPU frequency: 240 MHz
// CDC on boot:disabled
//flashmode QIO 80 MHz
//flash size 4MB
//Partition scheme: Huge App
//PSRAM:OPI PSRAM
//upload speed 921600 and BAUD RATE SERIAL MONITOR 115600(sumn like that)


//TX & RX Pins via UART are GPIO 43 / GPIO 44, YELLOW AND WHITE !!(incase wire slip)


//new trial. issues with scrolling, getting stuck when communicating with server.py
//new fix allows wifi to manual enter when prompted as startup screen + CP IP address
//reason- less uploading and waiting, autonomous is the aim. advancing here.

// CrowPanel V3.0 - Remote browser v5
// v4 page-cache scrolling + WiFi manager (saved networks + on-screen setup),
// automatic PC discovery, stuck-scroll recovery, hold-corner settings menu.
//saves up to 4, with a list

//vvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvvv
//safety SCROLL RESET - hold top left corner for 2 seconds and tap reset page / scrolling
//^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

//line 18,473 attempt ?

#include <Arduino.h>
#include <Wire.h>
#include <WiFi.h>
#include <WiFiUdp.h>
#include <HTTPClient.h>
#include <Preferences.h>
#include <LovyanGFX.hpp>
#include <lgfx/v1/platforms/esp32s3/Panel_RGB.hpp>
#include <lgfx/v1/platforms/esp32s3/Bus_RGB.hpp>

struct Key
{
  char label[8];
  int code;
  uint8_t w;
};

struct Ev
{
  uint8_t type;
  int16_t a;
  int16_t b;
};

// ================= USER SETTINGS =================
const char*    KEY         = "change-me";      // same as server.py
uint16_t       serverPort  = 8080;             // the PC's address is found automatically
#define DISCOVERY_PORT 8099
#define SWAP_BYTES 0           ////LEAVE IT TF ALONE. CHANGES static-y DRASTIC
// =================================================

// ---- feel / tuning ----
#define SYNC_WAIT_MS   40      // how long the server may hold an idle poll
#define SCROLL_SLOP    8       // px before a touch counts as a scroll
#define SHIFT_MIN_MS   16      // min time between local scroll steps (raise if display glitches)
#define FLING_FRICTION 3.0f    // higher = momentum stops sooner

#define SCREEN_WIDTH  800
#define SCREEN_HEIGHT 480
#define TFT_BL 2

#define KB_Y 260          // keyboard top (must match server.py)
#define KB_H 220
#define CB 2048           // page cache rows (must match server.py)
#define MAX_NET 1000000

#define TOUCH_SDA 19
#define TOUCH_SCL 20
#define TOUCH_RESET_GPIO 38

#define PCA9557_ADDR 0x18
#define PCA_OUTPUT   0x01
#define PCA_CONFIG   0x03

#define GT911_ADDR    0x5D
#define GT911_STATUS  0x814E
#define GT911_POINT_0 0x814F

// UART to main ESP32 (kept alive, no on-screen UI)
HardwareSerial MainESP32Serial(2);
#define MAIN_ESP32_RX 44
#define MAIN_ESP32_TX 43
String uartMessage = "";
uint32_t lastHeartbeatReceived = 0;

// ---------------- Display ----------------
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

    busConfig.freq_write = 14000000; ////////////////////// LEAVE IT TF ALONE. DONT TOUCH..drastically.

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

// ---------------- I2C / PCA9557 / GT911 (unchanged) ----------------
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

// ---------------- UART (background only) ----------------
void handleUART()
{
  while (MainESP32Serial.available()) {
    char c = MainESP32Serial.read();
    if (c == '\n' || c == '\r') {
      if (uartMessage.length() > 0) {
        if (uartMessage == "MAIN_HEARTBEAT" || uartMessage == "ACK") {
          lastHeartbeatReceived = millis();
        }
        uartMessage = "";
      }
    } else if (c >= 32 && c <= 126) {
      uartMessage += c;
      if (uartMessage.length() > 100) uartMessage = "";
    }
  }
}

// ---------------- Shared state ----------------
#define EV_TAP   1
#define EV_KEY   2
#define EV_RESET 3

QueueHandle_t     evQueue;       // UI thread -> network thread
SemaphoreHandle_t gfxMutex;      // guards every lcd.* call and the page cache while the net task runs

HTTPClient http;                 // used only by the network thread
uint8_t   *netBuf = nullptr;
uint16_t   rowBuf[SCREEN_WIDTH]; // network thread only

// Page cache: page row r lives in slot (r % CB). slotAbs[slot] says which row it holds.
uint16_t *pcache = nullptr;
int32_t   slotAbs[CB];

String serverHost = "";                 // found automatically (or typed in the settings)

volatile int32_t  winTop = 0;           // page row shown at the top of the scroll area
volatile int32_t  maxT = -1;            // bottom limit of the page (-1 = not known yet)
volatile int      ftH = 0, fbH = 0;     // fixed top/bottom bar heights (from server)
volatile int      scrollDir = 0;        // +1 / -1 while pushing (tells server where to pre-render)
volatile uint32_t bgColor = 0xFFFFFF;
volatile bool     needFull = true;
volatile bool     bootSync = true;      // first request after a (re)start asks the server for a clean state
volatile bool     kbVisible = false;
volatile bool     netPaused = false;
volatile bool     netIdle = false;
int  epochSeen = -1;
bool kbDirty = false;
int  kbLayer = 0;                // 0 = lower, 1 = upper, 2 = symbols

volatile int16_t touchX = 400, touchY = 240;

int pageH()
{
  int bottom = kbVisible ? KB_Y : (SCREEN_HEIGHT - fbH);
  return bottom - ftH;
}

void postEvent(uint8_t type, int a, int b)
{
  Ev e = {type, (int16_t)a, (int16_t)b};
  xQueueSend(evQueue, &e, 0);
}

void showMessage(const char *msg)
{
  lcd.fillScreen(0x000000);
  lcd.setFont(&fonts::Font4);
  lcd.setTextSize(1);
  lcd.setTextColor(0xFFFFFF, 0x000000);
  lcd.drawString(msg, 30, 220);
}

void pauseNet()
{
  netPaused = true;
  uint32_t t = millis();
  while (!netIdle && millis() - t < 6000) delay(20);
}

void clearPageCache()
{
  for (int i = 0; i < CB; i++) slotAbs[i] = -1;
  winTop = 0;
  maxT = -1;
  epochSeen = -1;
  bootSync = true;
  needFull = true;
}

// ---------------- Page cache -> screen ----------------
// Caller holds gfxMutex (or the net task is paused) and has called lcd.startWrite().
void blitRows(int32_t absStart, int count, int screenY)
{
  int i = 0;
  while (i < count) {
    int32_t r = absStart + i;
    bool have = (r >= 0) && (slotAbs[r % CB] == r);
    if (!have) {
      int j = i + 1;
      while (j < count) {
        int32_t rr = absStart + j;
        if (rr >= 0 && slotAbs[rr % CB] == rr) break;
        j++;
      }
      lcd.fillRect(0, screenY + i, SCREEN_WIDTH, j - i, (uint32_t)bgColor);
      i = j;
    } else {
      int slot = r % CB;
      int j = i + 1;
      while (j < count) {
        int32_t rr = absStart + j;
        int s2 = rr % CB;
        if (s2 != slot + (j - i) || slotAbs[s2] != rr) break;
        j++;
      }
      lcd.pushImage(0, screenY + i, SCREEN_WIDTH, j - i,
                    (const lgfx::rgb565_t *)(pcache + (size_t)slot * SCREEN_WIDTH));
      i = j;
    }
  }
}

// ---------------- Local (instant) scrolling ----------------
// dy > 0 : content moves up (page scrolls down). Returns how far it actually moved.
int localScroll(int dy)
{
  if (dy == 0) return 0;

  xSemaphoreTake(gfxMutex, portMAX_DELAY);
  int vh = pageH();
  int32_t nt = winTop + dy;
  if (nt < 0) nt = 0;
  if (maxT >= 0 && nt > maxT) nt = maxT;
  int d = (int)(nt - winTop);

  if (d == 0 || vh <= 0) {
    xSemaphoreGive(gfxMutex);
    return 0;
  }

  int a = abs(d);
  if (a > vh) a = vh;

  lcd.startWrite();
  if (a < vh) {
    if (d > 0) lcd.copyRect(0, ftH, SCREEN_WIDTH, vh - a, 0, ftH + a);
    else       lcd.copyRect(0, ftH + a, SCREEN_WIDTH, vh - a, 0, ftH);
  }
  winTop = nt;
  if (d > 0) blitRows(nt + vh - a, a, ftH + vh - a);   // exposed rows come from the cache
  else       blitRows(nt, a, ftH);
  lcd.endWrite();

  xSemaphoreGive(gfxMutex);
  return d;
}

// ---------------- On-screen keyboard ----------------
const char *KB_ROWS[3][3] = {
  {"qwertyuiop", "asdfghjkl", "zxcvbnm"},
  {"QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"},
  {"1234567890", "-/:;()$&@",  "_.,?!'\"#"}
};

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

void drawKeyboard()   // caller must hold gfxMutex (or the net task is paused)
{
  lcd.fillRect(0, KB_Y, SCREEN_WIDTH, KB_H, 0x1C1C1C);
  lcd.setFont(&fonts::Font4);
  lcd.setTextSize(1);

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
      uint32_t color = special ? 0x4A4A7A : 0x404040;

      lcd.fillRoundRect(x0 + 2, y0, x1 - x0 - 4, 51, 6, color);
      lcd.setTextColor(0xFFFFFF, color);
      int tw = lcd.textWidth(ks[i].label);
      int th = lcd.fontHeight();
      lcd.drawString(ks[i].label, x0 + (x1 - x0 - tw) / 2, y0 + (51 - th) / 2);
    }
  }
}

void drawKeyboardLocked()
{
  xSemaphoreTake(gfxMutex, portMAX_DELAY);
  drawKeyboard();
  xSemaphoreGive(gfxMutex);
}

// Which key code is under (x, y)? 0 = none.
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

void onKey(int code)
{
  if (code == 1000) { kbLayer = (kbLayer == 1) ? 0 : 1; drawKeyboardLocked(); return; }
  if (code == 1001) { kbLayer = (kbLayer == 2) ? 0 : 2; drawKeyboardLocked(); return; }

  postEvent(EV_KEY, code, 0);

  if (kbLayer == 1 && code >= 'A' && code <= 'Z') {    // one-shot shift
    kbLayer = 0;
    drawKeyboardLocked();
  }
}

void handleKeyTouch(uint16_t x, uint16_t y)
{
  int c = keyAt(x, y);
  if (c) onKey(c);
}

// ======================================================================
//  WiFi manager + server discovery (all drawing here happens with the
//  network task paused / not started yet, so no mutex is needed)
// ======================================================================
#define MAX_SAVED 5
#define MAX_SCAN  16

Preferences prefs;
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
    idx = savedN - 1;                       // new network: drops the oldest if the list is full (the limit is 4...)
  }
  for (int i = idx; i > 0; i--) {
    savedSsid[i] = savedSsid[i - 1];
    savedPass[i] = savedPass[i - 1];
  }
  savedSsid[0] = ssid;
  savedPass[0] = pass;
  saveNets();
}

bool touchNow(uint16_t &x, uint16_t &y)
{
  uint8_t c = 0, s = 0;
  return readTouch(x, y, c, s);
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

void drawBtn(int x, int y, int w, int h, const char *label, uint32_t color)
{
  lcd.fillRoundRect(x, y, w, h, 8, color);
  lcd.setFont(&fonts::Font4);
  lcd.setTextSize(1);
  lcd.setTextColor(0xFFFFFF, color);
  int tw = lcd.textWidth(label);
  int th = lcd.fontHeight();
  lcd.drawString(label, x + (w - tw) / 2, y + (h - th) / 2);
}

void splash(const char *l1, const char *l2)
{
  lcd.fillScreen(0x101820);
  lcd.setFont(&fonts::Font4);
  lcd.setTextSize(1);
  lcd.setTextColor(0xFFFFFF, 0x101820);
  lcd.drawString("Smart Fridge", 30, 150);
  lcd.drawString(l1, 30, 210);
  lcd.setTextColor(0x9FB3C8, 0x101820);
  lcd.drawString(l2, 30, 260);
}

void drawField(const String &value, bool show)
{
  lcd.fillRoundRect(20, 60, 630, 70, 8, 0x1E2A38);
  String disp = "";
  if (show) disp = value;
  else for (unsigned i = 0; i < value.length(); i++) disp += '*';
  lcd.setFont(&fonts::Font4);
  lcd.setTextSize(1);
  while (disp.length() > 1 && lcd.textWidth((disp + "_").c_str()) > 590) disp.remove(0, 1);
  lcd.setTextColor(0xFFFFFF, 0x1E2A38);
  lcd.drawString((disp + "_").c_str(), 34, 80);
}

// Full-screen text entry with the on-screen keyboard. GO = OK, HIDE = cancel.
// startLayer: 0 = letters, 2 = digits/symbols.
bool textInput(const char *title, String &value, bool secret, int startLayer)
{
  bool show = !secret;
  kbLayer = startLayer;

  lcd.fillScreen(0x101820);
  lcd.setFont(&fonts::Font4);
  lcd.setTextSize(1);
  lcd.setTextColor(0xFFFFFF, 0x101820);
  lcd.drawString(title, 20, 16);
  lcd.setTextColor(0x9FB3C8, 0x101820);
  lcd.drawString("GO = OK          HIDE = back", 20, 195);
  if (secret) drawBtn(660, 60, 120, 70, "Show", 0x34495E);
  drawKeyboard();
  drawField(value, show);

  while (true) {
    int tx, ty;
    waitTap(tx, ty, 0);
    if (secret && inRect(tx, ty, 660, 60, 120, 70)) {
      show = !show;
      drawBtn(660, 60, 120, 70, show ? "Hide" : "Show", 0x34495E);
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

// returns: index of the chosen network, -1 = type the name manually, -2 = back, -3 = rescan
int pickNetwork(bool allowCancel)
{
  int page = 0;
  const int perPage = 5;
  while (true) {
    lcd.fillScreen(0x101820);
    lcd.setFont(&fonts::Font4);
    lcd.setTextSize(1);
    lcd.setTextColor(0xFFFFFF, 0x101820);
    lcd.drawString("Choose a WiFi network", 20, 16);

    for (int i = 0; i < perPage; i++) {
      int idx = page * perPage + i;
      if (idx >= scanN) break;
      int y = 60 + i * 60;
      lcd.fillRoundRect(20, y, 760, 52, 8, 0x1E2A38);
      lcd.setTextColor(0xFFFFFF, 0x1E2A38);
      lcd.drawString(scanSsid[idx].c_str(), 36, y + 13);
      char info[32];
      snprintf(info, sizeof(info), "%s  %ddBm", scanOpen[idx] ? "open" : "locked", scanRssi[idx]);
      lcd.setTextColor(0x9FB3C8, 0x1E2A38);
      lcd.drawString(info, 560, y + 13);
    }
    if (scanN == 0) {
      lcd.setTextColor(0x9FB3C8, 0x101820);
      lcd.drawString("No networks found - try Rescan", 36, 120);
    }

    drawBtn(20, 400, 70, 60, "<", 0x34495E);
    drawBtn(100, 400, 70, 60, ">", 0x34495E);
    drawBtn(190, 400, 190, 60, "Type name", 0x34495E);
    drawBtn(390, 400, 150, 60, "Rescan", 0x2E7D32);
    if (allowCancel) drawBtn(550, 400, 230, 60, "Back", 0x7B1FA2);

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

// Interactive: pick network -> password -> connect. Returns true when connected (and saved).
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

// 1 = connected, 0 = nothing worked, -1 = ya tapped the screen (wants setup)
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

// ---- finding the PC ----
bool serverReachable(const String &host, uint16_t port)
{
  WiFiClient c;
  bool ok = c.connect(host.c_str(), port, 1500);
  c.stop();
  return ok;
}

bool discoverUDP()
{
  WiFiUDP udp;
  if (!udp.begin(8098)) return false;

  IPAddress ip = WiFi.localIP();
  IPAddress mask = WiFi.subnetMask();
  IPAddress directed(ip[0] | (uint8_t)~mask[0], ip[1] | (uint8_t)~mask[1],
                     ip[2] | (uint8_t)~mask[2], ip[3] | (uint8_t)~mask[3]);

  for (int attempt = 0; attempt < 6; attempt++) {
    udp.beginPacket(IPAddress(255, 255, 255, 255), DISCOVERY_PORT);
    udp.print("FRIDGE?");
    udp.endPacket();
    udp.beginPacket(directed, DISCOVERY_PORT);
    udp.print("FRIDGE?");
    udp.endPacket();

    uint32_t t = millis();
    while (millis() - t < 700) {
      int sz = udp.parsePacket();
      if (sz > 0) {
        char buf[48];
        int len = udp.read(buf, sizeof(buf) - 1);
        if (len > 0) {
          buf[len] = 0;
          if (strncmp(buf, "FRIDGE:", 7) == 0) {
            serverHost = udp.remoteIP().toString();
            serverPort = (uint16_t)atoi(buf + 7);
            udp.stop();
            return true;
          }
        }
      }
      delay(10);
    }
  }
  udp.stop();
  return false;
}

void saveServerIp()
{
  prefs.begin("srv", false);
  prefs.putString("ip", serverHost);
  prefs.end();
}

void forgetServerIp()
{
  prefs.begin("srv", false);
  prefs.putString("ip", "");
  prefs.end();
}

bool findServer()
{
  splash("Looking for the fridge server...", "PC on the same WiFi, run_all.py running");
  prefs.begin("srv", false);
  String saved = prefs.getString("ip", "");
  prefs.end();

  if (saved.length() && serverReachable(saved, serverPort)) {
    serverHost = saved;
    return true;
  }
  if (discoverUDP()) {
    saveServerIp();
    return true;
  }
  return false;
}

// 0 = retry, 1 = change WiFi, 2 = type the IP
int serverFailScreen()
{
  lcd.fillScreen(0x101820);
  lcd.setFont(&fonts::Font4);
  lcd.setTextSize(1);
  lcd.setTextColor(0xFFFFFF, 0x101820);
  lcd.drawString("Can't find the fridge server", 30, 60);
  lcd.setTextColor(0x9FB3C8, 0x101820);
  lcd.drawString("Is the PC on the same WiFi as this screen?", 30, 120);
  lcd.drawString("Is run_all.py (server.py) running?", 30, 160);
  lcd.drawString("Firewall: allow Python (UDP 8099, TCP 8080).", 30, 200);
  drawBtn(30, 380, 220, 70, "Retry", 0x2E7D32);
  drawBtn(280, 380, 220, 70, "Change WiFi", 0x34495E);
  drawBtn(530, 380, 240, 70, "Type PC IP", 0x34495E);
  while (true) {
    int tx, ty;
    waitTap(tx, ty, 0);
    if (inRect(tx, ty, 30, 380, 220, 70))  return 0;
    if (inRect(tx, ty, 280, 380, 220, 70)) return 1;
    if (inRect(tx, ty, 530, 380, 240, 70)) return 2;
  }
}

void acquireServer()
{
  while (!findServer()) {
    int a = serverFailScreen();
    if (a == 1) {
      wifiSetupFlow(true);
    } else if (a == 2) {
      String ip = serverHost;
      if (textInput("PC address, e.g. 192.168.1.20", ip, false, 2)) {
        ip.trim();
        if (ip.length() && serverReachable(ip, serverPort)) {
          serverHost = ip;
          saveServerIp();
          return;
        }
        showMessage("Could not reach that address");
        delay(1500);
      }
    }
  }
  Serial.print("Server: ");
  Serial.print(serverHost);
  Serial.print(":");
  Serial.println(serverPort);
}

// ---- hold the top-left corner for 2 s ----
// 0 = close, 1 = change WiFi, 2 = reset page, 3 = find server again
int settingsMenu()
{
  lcd.fillScreen(0x101820);
  lcd.setFont(&fonts::Font4);
  lcd.setTextSize(1);
  lcd.setTextColor(0xFFFFFF, 0x101820);
  lcd.drawString("Settings", 20, 16);
  lcd.setTextColor(0x9FB3C8, 0x101820);
  String info = String("WiFi: ") + WiFi.SSID() + "     PC: " + serverHost;
  lcd.drawString(info.c_str(), 20, 56);
  drawBtn(150, 100, 500, 70, "Change WiFi", 0x34495E);
  drawBtn(150, 185, 500, 70, "Reset page / scrolling", 0x34495E);
  drawBtn(150, 270, 500, 70, "Find PC again", 0x34495E);
  drawBtn(150, 355, 500, 70, "Close", 0x2E7D32);
  while (true) {
    int tx, ty;
    waitTap(tx, ty, 0);
    if (inRect(tx, ty, 150, 100, 500, 70)) return 1;
    if (inRect(tx, ty, 150, 185, 500, 70)) return 2;
    if (inRect(tx, ty, 150, 270, 500, 70)) return 3;
    if (inRect(tx, ty, 150, 355, 500, 70)) return 0;
  }
}

void restoreScreen()
{
  lcd.fillScreen(0x000000);
  lcd.startWrite();
  blitRows(winTop, pageH(), ftH);
  lcd.endWrite();
  if (kbVisible) drawKeyboard();
}

void openSettings()
{
  pauseNet();
  int a = settingsMenu();
  bool reload = false;

  if (a == 1) {
    if (wifiSetupFlow(true)) { acquireServer(); reload = true; }
  } else if (a == 2) {
    postEvent(EV_RESET, 0, 0);
    reload = true;
  } else if (a == 3) {
    forgetServerIp();
    acquireServer();
    reload = true;
  }

  if (reload) {
    clearPageCache();
    showMessage("Loading page...");
  } else {
    restoreScreen();
    needFull = true;                           // server re-sends the fixed bars
  }
  netPaused = false;
}

// Offline for a while: try the saved networks (home <-> hotspot) solo.
void recoverWiFi()
{
  pauseNet();
  int r = connectSaved();
  if (r == -1) wifiSetupFlow(true);
  if (WiFi.status() == WL_CONNECTED) acquireServer();
  clearPageCache();
  showMessage(WiFi.status() == WL_CONNECTED ? "Loading page..." : "WiFi offline - hold top-left corner for settings");
  netPaused = false;
}

// ---------------- Network thread ----------------
static inline uint16_t rd16(const uint8_t *p) { return p[0] | (p[1] << 8); }
static inline uint32_t rd32(const uint8_t *p) { return p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24); }

// Rect layout: x(u16) y(i32) w(u16) h(u16) mode(u16) len(u32).
// mode low byte: 0 = raw RGB565, 1 = run-length. mode bit 8: 0 = screen rect (fixed bars),
// 1 = page rows (y is a page row -> stored in the cache, drawn only if currently visible).
// Caller holds gfxMutex.
bool applyUpdate(const uint8_t *p, int len)
{
  if (len < 2) return false;
  int n = rd16(p);
  int off = 2;
  int vh = pageH();

  for (int i = 0; i < n; i++) {
    if (off + 16 > len) return false;
    int x = rd16(p + off);
    int32_t y = (int32_t)rd32(p + off + 2);
    int w = rd16(p + off + 6), h = rd16(p + off + 8);
    int mode = rd16(p + off + 10);
    uint32_t plen = rd32(p + off + 12);
    off += 16;

    int comp = mode & 0xFF;
    int kind = (mode >> 8) & 1;

    if (w <= 0 || h <= 0 || x + w > SCREEN_WIDTH || y < 0) return false;
    if (kind == 0 && y + h > SCREEN_HEIGHT) return false;
    if (kind == 1 && h > CB) return false;
    if (off + (int)plen > len) return false;
    if (comp == 0 && plen != (uint32_t)w * h * 2) return false;

    const uint8_t *d = p + off;
    uint32_t k = 0;
    int runLeft = 0;
    uint16_t runVal = 0;

    lcd.startWrite();
    for (int row = 0; row < h; row++) {
      int32_t r = y + row;
      int slot = 0;
      uint16_t *dst = rowBuf;
      if (kind == 1) {
        slot = (int)(r % CB);
        dst = pcache + (size_t)slot * SCREEN_WIDTH + x;
      }

      if (comp == 0) {
        memcpy(dst, d + (size_t)row * w * 2, w * 2);
      } else {
        int col = 0;
        while (col < w) {
          if (runLeft == 0) {
            if (k + 4 > plen) { lcd.endWrite(); return false; }
            runLeft = rd16(d + k);
            runVal = rd16(d + k + 2);
            k += 4;
            if (runLeft == 0) { lcd.endWrite(); return false; }
          }
          int take = min(runLeft, w - col);
          for (int j = 0; j < take; j++) dst[col + j] = runVal;
          col += take;
          runLeft -= take;
        }
      }

      if (kind == 1) {
        slotAbs[slot] = r;
        int32_t top = winTop;
        if (r >= top && r < top + vh) {
          lcd.pushImage(x, ftH + (int)(r - top), w, 1, (const lgfx::rgb565_t *)dst);
        }
      } else {
        lcd.pushImage(x, (int)r, w, 1, (const lgfx::rgb565_t *)dst);
      }
    }
    lcd.endWrite();
    off += plen;
  }
  return true;
}

bool fetchUpdate(int waitMs)
{
  char path[176];
  snprintf(path, sizeof(path), "/sync?k=%s&t=%ld&dir=%d&kb=%d&wait=%d&full=%d&sw=%d&boot=%d",
           KEY, (long)winTop, (int)scrollDir, kbVisible ? 1 : 0, waitMs, needFull ? 1 : 0,
           SWAP_BYTES, bootSync ? 1 : 0);
  const char *hdrs[] = {"X-Kb", "X-Bg", "X-Max", "X-Ft", "X-Fb", "X-Ep"};

  http.begin(serverHost, serverPort, path);
  http.setReuse(true);
  http.setTimeout(3000);
  http.collectHeaders(hdrs, 6);

  int code = http.GET();
  if (code != 200) {
    http.end();
    needFull = true;
    vTaskDelay(pdMS_TO_TICKS(200));
    return false;
  }

  int len = http.getSize();
  WiFiClient *s = http.getStreamPtr();
  if (len < 2 || len > MAX_NET) {
    if (s) s->stop();
    http.end();
    needFull = true;
    return false;
  }

  int got = 0;
  uint32_t t = millis();
  while (got < len && millis() - t < 3000) {
    int a = s->available();
    if (a > 0) {
      got += s->readBytes(netBuf + got, min(a, len - got));
      t = millis();
    } else {
      vTaskDelay(1);
    }
  }

  bool kbNow = (http.header("X-Kb") == "1");
  uint32_t bg = (uint32_t)http.header("X-Bg").toInt();
  int32_t mx = (int32_t)http.header("X-Max").toInt();
  int ft = http.header("X-Ft").toInt();
  int fb = http.header("X-Fb").toInt();
  int ep = http.header("X-Ep").toInt();

  if (got != len) {
    s->stop();
    http.end();
    needFull = true;
    return false;
  }
  http.end();
  bootSync = false;

  xSemaphoreTake(gfxMutex, portMAX_DELAY);
  ftH = ft;
  fbH = fb;
  maxT = mx;
  bgColor = bg;

  if (ep != epochSeen) {                       // server started a new page coordinate system
    epochSeen = ep;
    winTop = 0;
    for (int i = 0; i < CB; i++) slotAbs[i] = -1;
  }

  bool kbChanged = (kbNow != kbVisible);
  if (kbChanged) {
    kbVisible = kbNow;
    kbLayer = 0;
  }

  bool ok = applyUpdate(netBuf, len);

  if (ok && kbChanged) {
    if (kbVisible) {
      kbDirty = true;
    } else {                                   // keyboard closed: restore the page rows under it
      int n = (SCREEN_HEIGHT - fbH) - KB_Y;
      if (n > 0 && KB_Y >= ftH) {
        lcd.startWrite();
        blitRows(winTop + (KB_Y - ftH), n, KB_Y);
        lcd.endWrite();
      }
    }
  }
  if (ok && kbVisible && kbDirty) {
    drawKeyboard();
    kbDirty = false;
  }
  xSemaphoreGive(gfxMutex);

  if (!ok) { needFull = true; return false; }
  needFull = false;
  return true;
}

void simpleGet(const char *path)
{
  http.begin(serverHost, serverPort, path);
  http.setReuse(true);
  http.setTimeout(2000);
  http.GET();
  http.getString();      // consume body so the kept-alive connection stays clean
  http.end();
}

void sendEvent(const Ev &e)
{
  char path[160];
  if (e.type == EV_TAP) {
    snprintf(path, sizeof(path), "/tap?k=%s&x=%d&y=%d&t=%ld", KEY, e.a, e.b, (long)winTop);
  } else if (e.type == EV_KEY) {
    snprintf(path, sizeof(path), "/key?k=%s&c=%d&t=%ld", KEY, e.a, (long)winTop);
  } else {
    snprintf(path, sizeof(path), "/reset?k=%s", KEY);
  }
  simpleGet(path);
}

void netTask(void *)
{
  for (;;) {
    if (netPaused) {                           // the UI is using the screen (setup / settings)
      netIdle = true;
      vTaskDelay(pdMS_TO_TICKS(50));
      continue;
    }
    netIdle = false;

    if (WiFi.status() != WL_CONNECTED) {
      needFull = true;
      vTaskDelay(pdMS_TO_TICKS(500));
      continue;
    }
    Ev e;
    while (xQueueReceive(evQueue, &e, 0) == pdTRUE) sendEvent(e);
    fetchUpdate(SYNC_WAIT_MS);
    vTaskDelay(1);
  }
}

// ---------------- Setup ----------------
void setup()
{
  Serial.begin(115200);
  delay(1000);

  MainESP32Serial.begin(115200, SERIAL_8N1, MAIN_ESP32_RX, MAIN_ESP32_TX);

  Wire.begin(TOUCH_SDA, TOUCH_SCL, 100000);
  Wire.setTimeOut(1000);

  pinMode(TFT_BL, OUTPUT);
  digitalWrite(TFT_BL, HIGH);

  if (!initializeTouchHardware()) Serial.println("TOUCH INIT FAILED");
  delay(300);
  Serial.println(gt911Present() ? "GT911 OK" : "GT911 NOT FOUND");

  if (!lcd.begin()) { Serial.println("LCD BEGIN FAILED"); return; }

  gfxMutex = xSemaphoreCreateMutex();
  evQueue = xQueueCreate(16, sizeof(Ev));

  netBuf = (uint8_t *)ps_malloc(MAX_NET);                              // needs PSRAM enabled
  pcache = (uint16_t *)ps_malloc((size_t)CB * SCREEN_WIDTH * 2);       // ~3.3 MB page cache
  if (!netBuf || !pcache) { showMessage("PSRAM not enabled!"); while (1) delay(1000); }
  for (int i = 0; i < CB; i++) slotAbs[i] = -1;

  // ---- WiFi: known network first, otherwise on-screen setup ----
  loadNets();
  int r = connectSaved();
  if (r != 1) {
    while (!wifiSetupFlow(false)) { }
  }

  // ---- find the PC automatically ----
  acquireServer();
  clearPageCache();
  showMessage("Loading page...");

  xTaskCreatePinnedToCore(netTask, "net", 16384, NULL, 1, NULL, 0);   // network on core 0
}

// ---------------- Loop (UI thread, core 1) ----------------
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

  static bool down = false, scrolling = false, keyHandled = false, wasFlinging = false;
  static int sx = 0, sy = 0, ly = 0;
  static uint32_t lastSeen = 0, lastShift = 0, lastMove = 0, lastFling = 0, downStart = 0;
  static float vel = 0, intent = 0, flingV = 0, frac = 0;

  uint16_t x = 0, y = 0;
  uint8_t contacts = 0, status = 0;

  if (readTouch(x, y, contacts, status)) {
    lastSeen = millis();
    touchX = x; touchY = y;

    if (!down) {                                       // finger just touched
      down = true; scrolling = false; keyHandled = false;
      sx = x; sy = y; ly = y; vel = 0; intent = 0;
      downStart = millis();
      wasFlinging = fabsf(flingV) > 60.0f;             // touching a gliding page stops it (no click)
      flingV = 0; frac = 0;

      if (kbVisible && y >= KB_Y) {                    // touch on the on-screen keyboard
        keyHandled = true;
        handleKeyTouch(x, y);
      }
    } else if (!keyHandled) {
      if (!scrolling && abs((int)y - sy) > SCROLL_SLOP) {
        scrolling = true;
        ly = y;
        lastShift = millis();
        lastMove = lastShift;
      }
      if (scrolling) {
        uint32_t now = millis();
        int dy = ly - (int)y;                          // finger up -> content up
        if (dy != 0 && now - lastShift >= SHIFT_MIN_MS) {
          float dt = (now - lastShift) / 1000.0f;
          int moved = localScroll(dy);
          ly = y;
          vel = 0.6f * vel + 0.4f * (moved / dt);
          intent = 0.6f * intent + 0.4f * (dy / dt);   // what the finger WANTS, even when clamped
          lastShift = now;
          lastMove = now;
        }
      } else if (sx < 90 && sy < 70 && abs((int)x - sx) < 25 && millis() - downStart > 1800) {
        openSettings();                                // hold the top-left corner for ~2s... SAFTETY FEATURE HERE -<<<<<<<<<
        down = false;
        keyHandled = true;
        flingV = 0;
        lastSeen = millis();
      }
    }
  } else if (down && millis() - lastSeen > 120) {      // finger lifted
    down = false;
    if (keyHandled) {
      // key already sent
    } else if (scrolling) {
      if (millis() - lastMove < 90 && fabsf(vel) > 80.0f) {   // flick -> momentum
        flingV = constrain(vel, -4000.0f, 4000.0f);
        lastFling = millis();
        frac = 0;
      }
    } else if (!wasFlinging) {
      postEvent(EV_TAP, sx, sy);                       // tap = mouse click
    }
  }

  // ---- momentum ----
  if (!down && fabsf(flingV) > 25.0f) {
    uint32_t now = millis();
    if (now - lastFling >= SHIFT_MIN_MS) {
      float dt = (now - lastFling) / 1000.0f;
      lastFling = now;
      frac += flingV * dt;
      int mv = (int)frac;
      frac -= mv;
      if (mv != 0) {
        if (localScroll(mv) == 0) flingV = 0;          // hit the top/bottom of the page
      }
      flingV *= expf(-FLING_FRICTION * dt);
    }
  }

  // ---- tell the server which way we are pushing (also when we are stuck against an edge) ----
  if (scrolling && down && millis() - lastMove < 300 && fabsf(intent) > 60.0f) scrollDir = (intent > 0) ? 1 : -1;
  else if (!down && fabsf(flingV) > 60.0f)                                    scrollDir = (flingV > 0) ? 1 : -1;
  else                                                                         scrollDir = 0;

  delay(1);
}