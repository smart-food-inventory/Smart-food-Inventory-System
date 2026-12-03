//for the sensor node

#include <Wire.h>
#include <WiFi.h>
#include <esp_now.h>
#include <esp_wifi.h>
#include <esp_sleep.h>
#include <driver/gpio.h>

#include <Adafruit_BME680.h>
#include <Adafruit_NeoPixel.h>

// =====================================================
// HARDWARE CONFIGURATION
// =====================================================

// Onboard RGB LED; For manually turning off ESP32-S3 LED
#define RGB_LED_PIN 48

// BME688 I2C pins
#define SDA_PIN 8
#define SCL_PIN 9

#define BME_ADDRESS 0x77

// Battery monitoring
#define BATTERY_PIN 4

// Status LED
#define STATUS_LED 18

// ESP-NOW
#define ESPNOW_CHANNEL 1

// =====================================================
// BATTERY CONFIGURATION
// =====================================================

// Voltage divider resistors
const float R1 = 100000.0;
const float R2 = 100000.0;

// Battery thresholds; change this depending on what voltage to start blinking
const float LOW_BATTERY_VOLTAGE = 3.47;
const float RECOVERY_VOLTAGE = 3.49;

// LED blinking interval
const unsigned long BLINK_INTERVAL = 500;

// =====================================================
// SLEEP CONFIGURATION
// =====================================================

// Sleep duration; change this for how long to sleep
#define SLEEP_TIME_SECONDS 45

// =====================================================
// RECEIVER MAC ADDRESS
// =====================================================

///////////////////////////////////////////////////////////////////////////////////////////////
////////////////////////////// Change this if using another ESP32 ////////////////////////////
///////////////////////////////////////////////////////////////////////////////////////////////
uint8_t receiverAddress[] = {
  0x1C, 0xDB, 0xD4, 0x77, 0xE1, 0x94
};

// =====================================================
// SENSOR AND LED OBJECTS
// =====================================================

Adafruit_BME680 bme(&Wire);

Adafruit_NeoPixel onboardLED(
  1,
  RGB_LED_PIN,
  NEO_GRB + NEO_KHZ800
);

// =====================================================
// SENSOR PACKET
// =====================================================

typedef struct {

  uint32_t packetNumber;
  uint32_t marker;

  float temperature;
  float humidity;
  float pressure;
  float gasResistance;
 //////////////////////// New for battery monitoring
  float batteryVoltage;

} SensorPacket;

SensorPacket packet;

// Preserve packet counter during deep sleep
RTC_DATA_ATTR uint32_t packetCounter = 0;

// Channel the main terminal answered on last time (kept through deep sleep).
// The main terminal listens on its Wi-Fi router's channel, which is not
// always ESPNOW_CHANNEL, so transmitData() searches 1-13 when it gets no ACK.
RTC_DATA_ATTR uint8_t savedChannel = ESPNOW_CHANNEL;

// =====================================================
// BATTERY VARIABLES
// =====================================================

bool lowBattery = false;

bool ledState = true;

float batteryVoltage = 0.0;

// =====================================================
// ESP-NOW VARIABLES
// =====================================================

volatile bool callbackReceived = false;

volatile int lastSendStatus = -1;

// =====================================================
// ESP-NOW CALLBACK
// =====================================================

// ESP32 core 3.3+ passes wifi_tx_info_t; older cores (3.0.x, which the
// fridge screen needs) pass the receiver's MAC. Works with both.
#if ESP_ARDUINO_VERSION >= ESP_ARDUINO_VERSION_VAL(3, 3, 0)
void onDataSent(
  const wifi_tx_info_t *info,
  esp_now_send_status_t status
) {
#else
void onDataSent(
  const uint8_t *mac,
  esp_now_send_status_t status
) {
#endif

  lastSendStatus = (int)status;

  callbackReceived = true;
}

// =====================================================
// TURN OFF ONBOARD RGB LED
// =====================================================

void turnOffOnboardLED() {

  onboardLED.begin();

  onboardLED.clear();

  onboardLED.show();
}

// =====================================================
// BATTERY VOLTAGE READING
// =====================================================

float readBatteryVoltage() {

  uint32_t totalMilliVolts = 0;

  const int samples = 10;

  // Average multiple ADC readings
  for (int i = 0; i < samples; i++) {

    totalMilliVolts += analogReadMilliVolts(BATTERY_PIN);

    delay(5);
  }

  // Calculate average voltage at ADC pin
  float pinVoltage =
    (totalMilliVolts / (float)samples) / 1000.0;

  // Calculate actual battery voltage
  float actualVoltage =
    pinVoltage * ((R1 + R2) / R2);

  return actualVoltage;
}

// =====================================================
// BATTERY MONITORING
// =====================================================

void checkBattery() {

  batteryVoltage = readBatteryVoltage();

  Serial.print("Battery Voltage: ");

  Serial.print(batteryVoltage, 2);

  Serial.println(" V");

  // Low battery detection with hysteresis
  if (!lowBattery &&
      batteryVoltage <= LOW_BATTERY_VOLTAGE) {

    lowBattery = true;

    Serial.println("WARNING: LOW BATTERY!");
  }

  else if (lowBattery &&
           batteryVoltage >= RECOVERY_VOLTAGE) {

    lowBattery = false;

    Serial.println("Battery voltage recovered.");
  }
}

// =====================================================
// STATUS LED CONTROL
// =====================================================

void updateStatusLED() {

  if (!lowBattery) {

    // Normal operation: LED stays ON
    ledState = true;

    digitalWrite(STATUS_LED, HIGH);
  }

  else {

    // Low battery: LED blinks
    ledState = !ledState;

    digitalWrite(STATUS_LED, ledState);

    delay(BLINK_INTERVAL);

  }
}

// =====================================================
// ESP-NOW INITIALIZATION
// =====================================================

bool initializeESPNow() {

  WiFi.mode(WIFI_STA);

  delay(100);

  if (WiFi.getMode() != WIFI_STA) {

    Serial.println("WiFi initialization failed.");

    return false;
  }

  // Configure ESP-NOW channel
  if (esp_wifi_set_channel(
        savedChannel,
        WIFI_SECOND_CHAN_NONE) != ESP_OK) {

    Serial.println("Channel configuration failed.");

    return false;
  }

  // Initialize ESP-NOW
  if (esp_now_init() != ESP_OK) {

    Serial.println("ESP-NOW initialization failed.");

    return false;
  }

  // Register callback
  if (esp_now_register_send_cb(onDataSent) != ESP_OK) {

    Serial.println("Callback registration failed.");

    return false;
  }

  // Configure receiver peer
  esp_now_peer_info_t peer = {};

  memcpy(peer.peer_addr, receiverAddress, 6);

  peer.channel = 0;   // 0 = the radio's current channel, so the search below can change it

  peer.encrypt = false;

  peer.ifidx = WIFI_IF_STA;

  if (esp_now_add_peer(&peer) != ESP_OK) {

    Serial.println("Failed to add receiver peer.");

    return false;
  }

  Serial.println("ESP-NOW initialized successfully.");

  return true;
}

// =====================================================
// BME688 INITIALIZATION
// =====================================================

bool initializeBME() {

  Wire.begin(SDA_PIN, SCL_PIN);

  if (!bme.begin(BME_ADDRESS)) {

    Serial.println("BME688 initialization failed.");

    return false;
  }

  // Sensor configuration
  bme.setTemperatureOversampling(BME680_OS_8X);

  bme.setHumidityOversampling(BME680_OS_2X);

  bme.setPressureOversampling(BME680_OS_4X);

  bme.setIIRFilterSize(BME680_FILTER_SIZE_3);

  bme.setGasHeater(320, 150);

  Serial.println("BME688 initialized successfully.");

  return true;
}

// =====================================================
// SENSOR READING
// =====================================================

bool readSensor() {

  if (!bme.performReading()) {

    Serial.println("Failed to read BME688.");

    return false;
  }

  // Update packet
  packet.packetNumber = ++packetCounter;

  packet.marker = 0x12345678;

  packet.temperature = bme.temperature;

  packet.humidity = bme.humidity;

  packet.pressure = bme.pressure / 100.0F;

  packet.gasResistance = bme.gas_resistance;

//////////////////////////new addition for battery
  packet.batteryVoltage = readBatteryVoltage();

  Serial.println("Sensor readings:");

  Serial.print("Temperature: ");

  Serial.println(packet.temperature);

  Serial.print("Humidity: ");

  Serial.println(packet.humidity);

  Serial.print("Pressure: ");

  Serial.println(packet.pressure);

  Serial.print("Gas Resistance: ");

  Serial.println(packet.gasResistance);
  
  /////////////// New battery additions.. next 3 lines
  Serial.print("Battery Voltage: ");

  Serial.print(packet.batteryVoltage, 2);

  Serial.println(" V");
  ////////////// END
  return true;
}

// =====================================================
// ESP-NOW TRANSMISSION
// =====================================================

bool sendOnce() {

  callbackReceived = false;

  lastSendStatus = -1;

  esp_err_t result = esp_now_send(
    receiverAddress,
    (uint8_t *)&packet,
    sizeof(packet)
  );

  if (result != ESP_OK) {

    Serial.println("ESP-NOW transmission failed.");

    return false;
  }

  // Wait for transmission callback
  unsigned long startTime = millis();

  while (!callbackReceived &&
         millis() - startTime < 500) {

    delay(5);
  }

  if (!callbackReceived) {

    Serial.println("Transmission callback timeout.");

    return false;
  }

  if (lastSendStatus == ESP_NOW_SEND_SUCCESS) {

    Serial.println("Data transmitted successfully.");

    return true;
  }

  Serial.println("Receiver did not acknowledge transmission.");

  return false;
}

// Send on the saved channel; if the main terminal does not answer, try the
// other channels and remember the one that works.
bool transmitData() {

  Serial.printf("Sending on channel %u...\n", savedChannel);

  if (sendOnce()) {
    return true;
  }

  for (uint8_t ch = 1; ch <= 13; ch++) {

    if (ch == savedChannel) continue;

    esp_wifi_set_channel(ch, WIFI_SECOND_CHAN_NONE);

    Serial.printf("Trying channel %u...\n", ch);

    if (sendOnce()) {

      savedChannel = ch;

      Serial.printf("Main terminal found on channel %u.\n", ch);

      return true;
    }
  }

  Serial.println("Main terminal did not answer on any channel.");

  return false;
}

// =====================================================
// ENTER DEEP SLEEP
// =====================================================

void enterDeepSleep() {

  Serial.println();

  Serial.println("Preparing for deep sleep...");

  // Shut down wireless communication
  esp_now_deinit();

  WiFi.mode(WIFI_OFF);

  // Turn off I2C communication
  Wire.end();

  // Keep status LED ON during normal deep sleep.
  // In low-battery mode, leave it OFF.
  if (lowBattery) {

    digitalWrite(STATUS_LED, LOW);

  } else {

    digitalWrite(STATUS_LED, HIGH);
  }

  // Hold status LED state during deep sleep
  gpio_hold_en((gpio_num_t)STATUS_LED);

  gpio_deep_sleep_hold_en();

  // Configure automatic wake-up
  esp_sleep_enable_timer_wakeup(
    (uint64_t)SLEEP_TIME_SECONDS * 1000000ULL
  );

  Serial.println("Entering deep sleep for 45 seconds.");

  delay(100);

  // Enter deep sleep
  esp_deep_sleep_start();
}

// =====================================================
// SETUP
// =====================================================

void setup() {

  Serial.begin(115200);

  delay(500);

  // Release GPIO hold from previous sleep cycle
  gpio_deep_sleep_hold_dis();

  gpio_hold_dis((gpio_num_t)STATUS_LED);

  // Turn off onboard RGB LED
  turnOffOnboardLED();

  // Configure status LED
  pinMode(STATUS_LED, OUTPUT);

  digitalWrite(STATUS_LED, HIGH);

  // Configure battery ADC
  pinMode(BATTERY_PIN, INPUT);

  analogReadResolution(12);

  analogSetPinAttenuation(
    BATTERY_PIN,
    ADC_11db
  );

  Serial.println();

  Serial.println("================================");

  Serial.println("SMART REFRIGERATOR SENSOR NODE");

  Serial.println("================================");

  // Check battery voltage
  checkBattery();

  // Update low-battery status
  if (!lowBattery) {

    digitalWrite(STATUS_LED, HIGH);
  }

  // Initialize BME688
  if (!initializeBME()) {

    Serial.println("Sensor initialization error.");

    enterDeepSleep();
  }

  // Initialize ESP-NOW
  if (!initializeESPNow()) {

    Serial.println("Communication initialization error.");

    enterDeepSleep();
  }

  // Read sensor
  if (!readSensor()) {

    enterDeepSleep();
  }

  // Transmit sensor data
  transmitData();

  // Briefly blink LED to indicate low battery
  // before entering deep sleep.
  if (lowBattery) {

    for (int i = 0; i < 4; i++) {

      digitalWrite(STATUS_LED, HIGH);

      delay(BLINK_INTERVAL);

      digitalWrite(STATUS_LED, LOW);

      delay(BLINK_INTERVAL);
    }
  }

  // Enter deep sleep
  enterDeepSleep();
}

// =====================================================
// MAIN LOOP
// =====================================================

void loop() {

  // Not used.
  // The entire operation happens in setup().
  // ESP32 restarts after every deep sleep cycle.

}
