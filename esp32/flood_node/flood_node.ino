// Butuh library: ArduinoJson (versi 7)
#include <WiFi.h>
#include <HTTPClient.h>
#include <ArduinoJson.h>

// ===== ISI BAGIAN INI =====
const char* WIFI_SSID  = "NAMA_WIFI";
const char* WIFI_PASS  = "PASSWORD_WIFI";
const char* API_URL    = "http://192.168.1.10:8080/api/ingest";
const char* DEVICE_KEY = "samakan-dengan-DEVICE_KEY-server";
// ==========================

const int PIN_TRIG = 5;
const int PIN_ECHO = 18;   // pakai pembagi tegangan jika sensor 5V
const int PIN_BUZZER = 25;

// nilai awal, diperbarui otomatis dari server
float tinggiSensor = 100, batasSiaga = 40, batasBahaya = 70;
String status = "ERROR";
unsigned long terakhirBaca = 0, terakhirKirim = 0;

float bacaSekali() {
  digitalWrite(PIN_TRIG, LOW);
  delayMicroseconds(2);
  digitalWrite(PIN_TRIG, HIGH);
  delayMicroseconds(20);
  digitalWrite(PIN_TRIG, LOW);
  unsigned long durasi = pulseIn(PIN_ECHO, HIGH, 30000);
  return durasi == 0 ? -1 : durasi * 0.0343 / 2.0;
}

float bacaJarak() {  // median dari 5 bacaan
  float d[5];
  int n = 0;
  for (int i = 0; i < 5; i++) {
    float j = bacaSekali();
    if (j > 0) d[n++] = j;
    delay(60);
  }
  if (n < 3) return -1;
  for (int i = 0; i < n - 1; i++)
    for (int k = i + 1; k < n; k++)
      if (d[k] < d[i]) { float t = d[i]; d[i] = d[k]; d[k] = t; }
  return d[n / 2];
}

void kirim(float jarak) {
  if (WiFi.status() != WL_CONNECTED) return;
  HTTPClient http;
  http.setConnectTimeout(2000);
  http.setTimeout(3000);
  http.begin(API_URL);
  http.addHeader("Content-Type", "application/json");
  http.addHeader("X-Device-Key", DEVICE_KEY);

  String body = jarak < 0 ? String("{\"distance\":null}")
                          : "{\"distance\":" + String(jarak, 1) + "}";
  int kode = http.POST(body);
  if (kode == 200) {
    JsonDocument doc;
    if (!deserializeJson(doc, http.getString())) {
      tinggiSensor = doc["sensorHeight"] | tinggiSensor;
      batasSiaga = doc["siaga"] | batasSiaga;
      batasBahaya = doc["bahaya"] | batasBahaya;
    }
  } else {
    Serial.printf("Gagal kirim: %d\n", kode);
  }
  http.end();
}

void setup() {
  Serial.begin(115200);
  pinMode(PIN_TRIG, OUTPUT);
  pinMode(PIN_ECHO, INPUT);
  pinMode(PIN_BUZZER, OUTPUT);
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
}

void loop() {
  if (millis() - terakhirBaca >= 1000) {
    terakhirBaca = millis();
    float jarak = bacaJarak();
    float air = -1;
    if (jarak < 0) {
      status = "ERROR";
    } else {
      air = max(0.0f, tinggiSensor - jarak);
      status = air >= batasBahaya ? "BAHAYA" : air >= batasSiaga ? "SIAGA" : "AMAN";
    }
    Serial.printf("Air: %.1f cm | %s\n", air, status.c_str());

    if (millis() - terakhirKirim >= 3000) {
      terakhirKirim = millis();
      kirim(jarak);
    }
  }

  bool bunyi = false;
  if (status == "BAHAYA")     bunyi = true;
  else if (status == "SIAGA") bunyi = millis() % 1000 < 200;
  else if (status == "ERROR") bunyi = millis() % 3000 < 50;
  digitalWrite(PIN_BUZZER, bunyi);
}
