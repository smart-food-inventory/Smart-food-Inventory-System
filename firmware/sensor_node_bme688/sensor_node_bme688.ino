
//line 1976 - major attempt #6?

//Note: GPIO Pins 35, and 36

//ALWAYS CHECK COM BEFORE UPLOAD

//Settings:CDC on boot: Disabled
//CPU Frequency: 240 MHz
//Flash mode: QIO 80MHz
//Flash size: 4MB
//partition: Huge app(weird...mainly a touchscreen/display thing no?)
//*********** PSRAM:Disabled **************** -----> made ya a warning incase not followed..important here.
//upload speed: 921600
//Serial monitor baud rate: 115600



//eventual Goal: BME688->ESP32S3(sys2)->ESP-NOW->System1->firebase->Python(calculations)->Flutter

// ======================================================
// SMART FRIDGE - SYSTEM 2  (BME688 sensor node)  - PHASE 1
// BME688 -> ESP32-S3 --ESP-NOW--> Main Terminal (serial monitor)
// ======================================================

#include <Wire.h>
#include <Adafruit_BME680.h>
#include <WiFi.h>
#include <esp_now.h>
#include <esp_wifi.h>
#include <esp_system.h>

#include "secrets.h"   // WiFi credentials (NOT committed - copy secrets.example.h)

// ---------------- pins ----------------
#define SDA_PIN 35          // GPIO35/36/37 = PSRAM pins on N8R8/N16R8 boards.
#define SCL_PIN 36          // If PSRAM needed, move to SDA 8 / SCL 9 ?

// ---------------- WiFi (only used so both ESP32s share the router's channel) ----------------
const char* WIFI_SSID     = SECRET_WIFI_SSID; //gotta be same as computer's wifi..all components gotta have same wifi
const char* WIFI_PASSWORD = SECRET_WIFI_PASSWORD;

// ---------------- ESP-NOW target ----------------
#define USE_BROADCAST 1                      // 1 = broadcast (no MAC needed), 0 = send to mainMAC
uint8_t mainMAC[]      = {0x1C, 0xDB, 0xD4, 0x77, 0xCD, 0xF4};   // only used if USE_BROADCAST 0
uint8_t broadcastMAC[] = {0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF};
uint8_t *targetMAC;

#define FALLBACK_CHANNEL 6                   // used only if WiFi can't connect

const unsigned long SAMPLE_INTERVAL = 10000; // 10 s

// ---------------- packet (MUST match main terminal) ----------------
typedef struct {
  float temperature;
  float humidity;
  float pressure;
  float gasResistance;
  uint32_t packetNumber;
  uint32_t sensorUptimeSeconds;
} SensorData;

SensorData data;
uint32_t packetNumber = 0;
unsigned long lastSampleTime = 0;
unsigned long lastWifiTry = 0;

Adafruit_BME680 bme(&Wire);

// ---------------- helpers ----------------
bool isPsramPin(int p) { return p >= 35 && p <= 37; }

void printResetReason()
{
  esp_reset_reason_t r = esp_reset_reason();
  Serial.print("Reset reason: ");
  switch (r) {
    case ESP_RST_POWERON:   Serial.println("power on"); break;
    case ESP_RST_SW:        Serial.println("software reset"); break;
    case ESP_RST_PANIC:     Serial.println("CRASH (panic)"); break;
    case ESP_RST_INT_WDT:   Serial.println("CRASH (interrupt watchdog)"); break;
    case ESP_RST_TASK_WDT:  Serial.println("HANG (task watchdog)"); break;
    case ESP_RST_WDT:       Serial.println("HANG (watchdog)"); break;
    case ESP_RST_BROWNOUT:  Serial.println("brownout (power dip)"); break;
    default:                Serial.println((int)r); break;
  }
}

void scanI2C()
{
  Serial.println("I2C scan:");
  int found = 0;
  for (uint8_t a = 1; a < 127; a++) {
    Wire.beginTransmission(a);
    if (Wire.endTransmission() == 0) {
      Serial.printf("  device at 0x%02X\n", a);
      found++;
    }
  }
  if (!found) Serial.println("  nothing found - check wiring (SDA/SCL/3V3/GND)");
}

// ---------------- BME688 ----------------
bool initBME()
{
  Wire.begin(SDA_PIN, SCL_PIN, 100000);
  Wire.setTimeOut(500);
  scanI2C();

  const uint8_t addrs[] = {0x77, 0x76};
  for (uint8_t i = 0; i < 2; i++) {
    Serial.printf("Trying BME688 at 0x%02X...\n", addrs[i]);
    if (bme.begin(addrs[i])) {
      Serial.printf("BME688 FOUND at 0x%02X\n", addrs[i]);
      bme.setTemperatureOversampling(BME680_OS_8X);
      bme.setHumidityOversampling(BME680_OS_2X);
      bme.setPressureOversampling(BME680_OS_4X);
      bme.setIIRFilterSize(BME680_FILTER_SIZE_3);
      bme.setGasHeater(320, 150);
      return true;
    }
    Serial.println("  not there");
  }
  return false;
}

// ---------------- WiFi / channel ----------------
void setChannel(uint8_t ch)
{
  esp_wifi_set_promiscuous(true);
  esp_wifi_set_channel(ch, WIFI_SECOND_CHAN_NONE);
  esp_wifi_set_promiscuous(false);
}

void connectWiFi()
{
  Serial.println();
  Serial.println("Connecting to fridge WiFi...");
  WiFi.mode(WIFI_STA);
  WiFi.setSleep(false);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);

  unsigned long t = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - t < 15000) {
    delay(500);
    Serial.print(".");
  }
  Serial.println();

  if (WiFi.status() == WL_CONNECTED) {
    Serial.print("WiFi CONNECTED, IP ");
    Serial.println(WiFi.localIP());
  } else {
    Serial.println("WiFi NOT connected - using fallback channel. Will keep retrying.");
    setChannel(FALLBACK_CHANNEL);
  }

  Serial.print("SYSTEM 2 MAC: ");
  Serial.println(WiFi.macAddress());
  Serial.print("SYSTEM 2 CHANNEL: ");
  Serial.println(WiFi.channel());
}

// ---------------- ESP-NOW ----------------
void OnDataSent(const wifi_tx_info_t *tx_info, esp_now_send_status_t status)
{
  Serial.print("ESP-NOW send status: ");
  Serial.println(status == ESP_NOW_SEND_SUCCESS ? "SUCCESS" : "FAILED");
}

void setupESPNow()
{
  Serial.println();
  Serial.println("Initializing ESP-NOW...");

  if (esp_now_init() != ESP_OK) {
    Serial.println("ERROR: ESP-NOW init failed - restarting in 5 s");
    delay(5000);
    ESP.restart();
  }
  esp_now_register_send_cb(OnDataSent);

  targetMAC = USE_BROADCAST ? broadcastMAC : mainMAC;

  esp_now_peer_info_t peer = {};
  memcpy(peer.peer_addr, targetMAC, 6);
  peer.channel = 0;                 // 0 = whatever channel the radio is on right now
  peer.ifidx   = WIFI_IF_STA;
  peer.encrypt = false;

  esp_err_t r = esp_now_add_peer(&peer);
  if (r != ESP_OK && r != ESP_ERR_ESPNOW_EXIST) {
    Serial.printf("ERROR: add peer failed (%d) - restarting in 5 s\n", (int)r);
    delay(5000);
    ESP.restart();
  }

  Serial.print("ESP-NOW target: ");
  if (USE_BROADCAST) Serial.println("BROADCAST");
  else Serial.printf("%02X:%02X:%02X:%02X:%02X:%02X\n",
                     targetMAC[0], targetMAC[1], targetMAC[2],
                     targetMAC[3], targetMAC[4], targetMAC[5]);
  Serial.println("ESP-NOW READY.");
}

// ---------------- read + send ----------------
void sendSensorData()
{
  if (!bme.performReading()) {
    Serial.println("ERROR: BME688 reading failed!");
    return;
  }

  packetNumber++;
  data.temperature         = bme.temperature;
  data.humidity            = bme.humidity;
  data.pressure            = bme.pressure / 100.0;
  data.gasResistance       = bme.gas_resistance / 1000.0;
  data.packetNumber        = packetNumber;
  data.sensorUptimeSeconds = millis() / 1000;

  Serial.println();
  Serial.println("------------------------------");
  Serial.println("BME688 SENSOR READING");
  Serial.println("------------------------------");
  Serial.printf("Temperature: %.2f C\n", data.temperature);
  Serial.printf("Humidity:    %.2f %%\n", data.humidity);
  Serial.printf("Pressure:    %.2f hPa\n", data.pressure);
  Serial.printf("Gas:         %.2f kOhms\n", data.gasResistance);
  Serial.printf("Packet #:    %lu\n", (unsigned long)data.packetNumber);
  Serial.printf("Uptime:      %lu sec\n", (unsigned long)data.sensorUptimeSeconds);

  esp_err_t r = esp_now_send(targetMAC, (uint8_t *)&data, sizeof(data));
  Serial.println(r == ESP_OK ? "ESP-NOW packet queued." : "ESP-NOW immediate error!");
  if (r != ESP_OK) Serial.println((int)r);
  Serial.println("------------------------------");
}

// ---------------- setup / loop ----------------
void setup()
{
  Serial.begin(115200);
  delay(2000);

  Serial.println();
  Serial.println("==============================");
  Serial.println(" SMART FRIDGE SYSTEM 2");
  Serial.println(" ESP32-S3 + BME688");
  Serial.println("==============================");
  printResetReason();

  // ---- PSRAM pin safety check ------------- CRUCIAL here
  if (psramFound() && (isPsramPin(SDA_PIN) || isPsramPin(SCL_PIN))) {
    while (true) {
      Serial.println();
      Serial.println("!!! PSRAM is ENABLED and your I2C pins are GPIO35/36/37 (PSRAM pins).");
      Serial.println("!!! Fix: Arduino IDE -> Tools -> PSRAM -> Disabled, re-upload.");
      Serial.println("!!! (or move SDA/SCL to other pins, e.g. 8 and 9, and re-wire)");
      delay(5000);
    }
  }

  // ---- BME688 first, so any problem is obvious ----
  Serial.println();
  Serial.println("Initializing BME688...");
  while (!initBME()) {
    Serial.println("BME688 NOT FOUND - check wiring/address. Retrying in 3 s...");
    delay(3000);
  }

  connectWiFi();
  setupESPNow();

  Serial.println();
  Serial.println("==============================");
  Serial.println(" SENSOR NODE READY");
  Serial.println(" Sampling every 10 seconds");
  Serial.println("==============================");

  lastSampleTime = millis() - SAMPLE_INTERVAL;   // first reading right away
}

void loop()
{
  if (millis() - lastSampleTime >= SAMPLE_INTERVAL) {
    lastSampleTime = millis();
    sendSensorData();
  }

  // keep following the router's channel if WiFi dropped
  if (WiFi.status() != WL_CONNECTED && millis() - lastWifiTry > 20000) {
    lastWifiTry = millis();
    Serial.println("WiFi lost - reconnecting...");
    WiFi.reconnect();
  }
}