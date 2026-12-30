# Siaga Banjir

Alur: ESP32 -> backend Go -> Firestore, dan aplikasi Flutter -> backend Go.
Login memakai Firebase Authentication; token-nya diverifikasi oleh backend Go.

## 1. Firebase
1. Buat project di console.firebase.google.com.
2. Authentication > Sign-in method > aktifkan Email/Password.
3. Buat database Firestore (mode production; aplikasi tidak mengaksesnya langsung).
4. Project settings > Service accounts > Generate new private key.
   Simpan di luar folder project. JANGAN di-upload ke GitHub.

## 2. Backend
    cd backend
    go mod tidy
    export GOOGLE_APPLICATION_CREDENTIALS=/path/serviceAccount.json
    export DEVICE_KEY=isi-teks-acak-minimal-16-karakter
    export ADMIN_UIDS=uid-kamu
    go run .

UID ada di Firebase console > Authentication > Users (daftar dulu lewat aplikasi,
lalu restart backend). Hanya admin yang bisa mengubah batas air.
PowerShell: $env:DEVICE_KEY="..."

## 3. Aplikasi Flutter
    flutter create siaga_banjir
    cd siaga_banjir
    flutter pub add firebase_core firebase_auth http
    dart pub global activate flutterfire_cli
    flutterfire configure        (butuh Firebase CLI yang sudah login)

Salin app/lib/main.dart ke lib/main.dart.
Di android/app/src/main/AndroidManifest.xml:
- tambahkan di atas <application>:
  <uses-permission android:name="android.permission.INTERNET"/>
- tambahkan di tag <application> (hanya untuk tes HTTP lokal):
  android:usesCleartextTraffic="true"

Jalankan:
    flutter run --dart-define=API_URL=http://IP_KOMPUTER:8080

## 4. ESP32
Install library ArduinoJson, isi WiFi, IP server, dan DEVICE_KEY, lalu upload
esp32/flood_node/flood_node.ino. HP, komputer, dan ESP32 harus satu jaringan WiFi.

## Batasan
- HTTP lokal hanya untuk tes. Untuk online, pakai HTTPS.
- Alarm di HP hanya muncul saat aplikasi sedang dibuka.
- Satu sensor saja.
- Semua orang yang mendaftar bisa melihat data.
