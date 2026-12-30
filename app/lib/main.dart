import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'firebase_options.dart'; // dibuat oleh: flutterfire configure

// Ganti dengan IP komputer yang menjalankan backend.
const apiUrl = String.fromEnvironment('API_URL', defaultValue: 'http://192.168.1.10:8080');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Siaga Banjir',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.blue, useMaterial3: true),
        home: StreamBuilder<User?>(
          stream: FirebaseAuth.instance.authStateChanges(),
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Scaffold(body: Center(child: CircularProgressIndicator()));
            }
            return snap.hasData ? const Dashboard() : const LoginPage();
          },
        ),
      );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool register = false, busy = false;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    setState(() => busy = true);
    try {
      final auth = FirebaseAuth.instance;
      if (register) {
        await auth.createUserWithEmailAndPassword(email: email.text.trim(), password: password.text);
      } else {
        await auth.signInWithEmailAndPassword(email: email.text.trim(), password: password.text);
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? e.code)));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              const Icon(Icons.flood, size: 80, color: Colors.blue),
              const SizedBox(height: 12),
              Text('Siaga Banjir', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 24),
              TextField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: busy ? null : submit,
                child: Text(register ? 'Daftar' : 'Masuk'),
              ),
              TextButton(
                onPressed: () => setState(() => register = !register),
                child: Text(register ? 'Sudah punya akun? Masuk' : 'Belum punya akun? Daftar'),
              ),
            ]),
          ),
        ),
      );
}

Future<Map<String, String>> authHeader() async {
  final token = await FirebaseAuth.instance.currentUser!.getIdToken();
  return {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'};
}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  Map<String, dynamic>? data;
  String? error;
  Timer? timer;
  bool loading = false;

  @override
  void initState() {
    super.initState();
    load();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => load());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    if (loading) return;
    loading = true;
    try {
      final res = await http
          .get(Uri.parse('$apiUrl/api/state'), headers: await authHeader())
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) throw Exception('server ${res.statusCode}');
      final next = jsonDecode(res.body) as Map<String, dynamic>;
      if (!mounted) return;
      final alarm = next['status'] == 'BAHAYA' && data?['status'] != 'BAHAYA';
      setState(() {
        data = next;
        error = null;
      });
      if (alarm) showAlarm();
    } catch (e) {
      if (mounted) setState(() => error = 'Tidak bisa menghubungi server');
    } finally {
      loading = false;
    }
  }

  void showAlarm() {
    HapticFeedback.vibrate();
    SystemSound.play(SystemSoundType.alert);
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.warning, color: Colors.red, size: 48),
        title: const Text('BAHAYA BANJIR'),
        content: const Text('Tinggi air melewati batas bahaya. Segera amankan diri dan barang penting.'),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Mengerti'))],
      ),
    );
  }

  Future<void> editConfig() async {
    final cfg = data!['config'] as Map<String, dynamic>;
    final ctrls = {
      for (final k in ['sensorHeight', 'siaga', 'bahaya'])
        k: TextEditingController(text: '${cfg[k]}')
    };
    const labels = {'sensorHeight': 'Tinggi sensor (cm)', 'siaga': 'Batas siaga (cm)', 'bahaya': 'Batas bahaya (cm)'};
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Pengaturan batas'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final e in ctrls.entries)
              TextField(
                controller: e.value,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: labels[e.key]),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Simpan')),
        ],
      ),
    );
    if (ok != true) return;
    String msg = 'Tersimpan';
    try {
      final res = await http.put(
        Uri.parse('$apiUrl/api/config'),
        headers: await authHeader(),
        body: jsonEncode({for (final e in ctrls.entries) e.key: double.tryParse(e.value.text) ?? 0}),
      ).timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) msg = jsonDecode(res.body)['error'];
    } catch (_) {
      msg = 'Gagal menyimpan';
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    // Data lama jangan tampil seolah masih terbaru saat koneksi putus.
    final status = error != null ? 'OFFLINE' : (d?['status'] as String? ?? 'OFFLINE');
    final color = {
          'AMAN': Colors.green,
          'SIAGA': Colors.orange,
          'BAHAYA': Colors.red,
        }[status] ??
        Colors.grey;
    final level = (d?['level'] as num?)?.toDouble();
    final rate = (d?['ratePerMin'] as num?)?.toDouble();
    final eta = (d?['etaMinutes'] as num?)?.toDouble();
    final history = [for (final s in (d?['history'] as List? ?? [])) (s['level'] as num).toDouble()];

    return Scaffold(
      appBar: AppBar(title: const Text('Siaga Banjir'), actions: [
        if (d?['isAdmin'] == true) IconButton(onPressed: editConfig, icon: const Icon(Icons.tune)),
        IconButton(onPressed: () => FirebaseAuth.instance.signOut(), icon: const Icon(Icons.logout)),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
        Card(
          color: color,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              Text(status, style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: Colors.white)),
              Text(
                error != null || level == null ? '-- cm' : '${level.toStringAsFixed(1)} cm',
                style: const TextStyle(fontSize: 56, color: Colors.white),
              ),
            ]),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.trending_up),
            title: const Text('Prediksi'),
            subtitle: Text(error != null || rate == null
                ? 'Data belum cukup'
                : eta != null
                    ? 'Naik ${rate.toStringAsFixed(1)} cm/menit, perkiraan bahaya ${eta.ceil()} menit lagi'
                    : 'Perubahan ${rate.toStringAsFixed(1)} cm/menit'),
          ),
        ),
        const SizedBox(height: 16),
        const Text('Riwayat tinggi air'),
        const SizedBox(height: 8),
        SizedBox(
          height: 180,
          child: history.length < 2
              ? const Center(child: Text('Belum ada riwayat'))
              : CustomPaint(
                  painter: ChartPainter(history, (d!['config']['sensorHeight'] as num).toDouble()),
                  size: Size.infinite,
                ),
        ),
      ]),
    );
  }
}

class ChartPainter extends CustomPainter {
  ChartPainter(this.values, this.maxValue);
  final List<double> values;
  final double maxValue;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = size.width * i / (values.length - 1);
      final y = size.height * (1 - (values[i] / maxValue).clamp(0.0, 1.0));
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.blue.withAlpha(20));
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.blue
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(ChartPainter old) => true;
}
