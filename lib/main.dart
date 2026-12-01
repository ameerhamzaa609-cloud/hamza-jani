import 'package:country_picker/country_picker.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show pi, sin;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:image_picker/image_picker.dart' as img;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';


// ===== HAMZA JANI - CLOUDINARY =====
const String cloudName = 'ajritqmx';
const String uploadPreset = 'hamza_jani';

// ===== DISTINCT CALL SOUNDS =====
// Incoming calls use the app's ringtone. Outgoing calls use a separate
// standard telephone-style ringback (2 seconds ringing, 4 seconds pause).
final AudioPlayer incomingRingPlayer = AudioPlayer();
final AudioPlayer outgoingRingPlayer = AudioPlayer();

Future<void> playHamzaRingtone() async {
  try {
    await outgoingRingPlayer.stop();
    await incomingRingPlayer.setReleaseMode(ReleaseMode.loop);
    await incomingRingPlayer.play(BytesSource(_makeIncomingRingtoneWav()));
  } catch (e) {
    debugPrint('Incoming ringtone failed: $e');
  }
}

Uint8List _makeIncomingRingtoneWav() {
  const sampleRate = 16000;
  const seconds = 4;
  const sampleCount = sampleRate * seconds;
  const dataLength = sampleCount * 2;
  final bytes = Uint8List(44 + dataLength);
  final header = ByteData.sublistView(bytes);
  void writeText(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      bytes[offset + i] = value.codeUnitAt(i);
    }
  }

  writeText(0, 'RIFF');
  header.setUint32(4, 36 + dataLength, Endian.little);
  writeText(8, 'WAVE');
  writeText(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, sampleRate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  writeText(36, 'data');
  header.setUint32(40, dataLength, Endian.little);

  for (var i = 0; i < sampleCount; i++) {
    final t = i / sampleRate;
    final phase = t % seconds;
    var frequency = 0.0;
    if (phase < 0.32 || (phase >= 0.90 && phase < 1.22)) {
      frequency = 784;
    } else if ((phase >= 0.40 && phase < 0.72) ||
        (phase >= 1.30 && phase < 1.62)) {
      frequency = 988;
    }
    final sample = frequency == 0
        ? 0.0
        : 0.18 * sin(2 * pi * frequency * t);
    header.setInt16(44 + i * 2, (sample * 32767).round(), Endian.little);
  }
  return bytes;
}

Uint8List _makeTelephoneRingbackWav() {
  const sampleRate = 16000;
  const seconds = 6;
  const sampleCount = sampleRate * seconds;
  const dataLength = sampleCount * 2;
  final bytes = Uint8List(44 + dataLength);
  final header = ByteData.sublistView(bytes);
  void writeText(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      bytes[offset + i] = value.codeUnitAt(i);
    }
  }

  writeText(0, 'RIFF');
  header.setUint32(4, 36 + dataLength, Endian.little);
  writeText(8, 'WAVE');
  writeText(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, sampleRate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  writeText(36, 'data');
  header.setUint32(40, dataLength, Endian.little);

  for (var i = 0; i < sampleCount; i++) {
    final t = i / sampleRate;
    final ringing = (t % seconds) < 2.0;
    var sample = 0.0;
    if (ringing) {
      sample = (0.16 * (sin(2 * pi * 440 * t) + sin(2 * pi * 480 * t)) / 2);
    }
    header.setInt16(44 + i * 2, (sample * 32767).round(), Endian.little);
  }
  return bytes;
}

Future<void> playOutgoingRingback() async {
  try {
    await incomingRingPlayer.stop();
    await outgoingRingPlayer.setReleaseMode(ReleaseMode.loop);
    await outgoingRingPlayer.play(BytesSource(_makeTelephoneRingbackWav()));
  } catch (e) {
    debugPrint('Outgoing ringback failed: $e');
  }
}

Future<void> stopRingtone() async {
  try { await incomingRingPlayer.stop(); } catch (_) {}
  try { await outgoingRingPlayer.stop(); } catch (_) {}
}

// ===== NOTIFICATIONS =====
final FlutterLocalNotificationsPlugin localNotif = FlutterLocalNotificationsPlugin();
Future<void> _firebaseBgHandler(RemoteMessage msg) async {
  await Firebase.initializeApp();
}

Future<String?> uploadToCloudinary(File file, String type) async {
  try {
    final url = Uri.parse('https://api.cloudinary.com/v1_1/$cloudName/$type/upload');
  final req = http.MultipartRequest('POST', url);
    req.fields['upload_preset'] = uploadPreset;
    req.files.add(await http.MultipartFile.fromPath('file', file.path));
    var streamed = await req.send();
    var body = await streamed.stream.bytesToString();
    if (streamed.statusCode == 200) {
      var j = jsonDecode(body);
      return j['secure_url'] as String?;
    } else {
      debugPrint('Cloudinary error: $body');
      return null;
    }
  } catch (e) {
    debugPrint('Upload error: $e');
    return null;
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HamzaJaniApp());
}

class HamzaJaniApp extends StatefulWidget {
  const HamzaJaniApp({super.key});

  @override
  State<HamzaJaniApp> createState() => _HamzaJaniAppState();
}

class _HamzaJaniAppState extends State<HamzaJaniApp> {
  bool _ready = false;
  bool _starting = false;
  String? _startupError;

  @override
  void initState() {
    super.initState();
    _initializeApp();
  }

  Future<void> _initializeApp() async {
    if (_starting) return;
    setState(() {
      _starting = true;
      _startupError = null;
    });

    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(_firebaseBgHandler);

      // Notifications are useful but must never prevent the app from opening.
      try {
        const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
        await localNotif.initialize(
          const InitializationSettings(android: androidInit),
        );
        const channel = AndroidNotificationChannel(
          'hamza_calls',
          'Hamza Jani Calls',
          description: 'Incoming calls',
          importance: Importance.max,
          playSound: true,
        );
        await localNotif
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.createNotificationChannel(channel);
      } catch (e) {
        debugPrint('Notification initialization skipped: $e');
      }

      if (!mounted) return;
      setState(() {
        _ready = true;
        _starting = false;
      });
    } catch (e, stack) {
      debugPrint('Hamza Jani startup failed: $e');
      debugPrintStack(stackTrace: stack);
      if (!mounted) return;
      setState(() {
        _startupError = e.toString();
        _starting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Hamza Jani',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFD4AF37),
          brightness: Brightness.dark,
          surface: const Color(0xFF171717),
        ),
        scaffoldBackgroundColor: const Color(0xFF000000),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF101010),
          foregroundColor: Color(0xFFD4AF37),
          elevation: 0,
        ),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: Color(0xFFD4AF37),
          foregroundColor: Color(0xFF000000),
        ),
        dividerColor: Color(0xFF333333),
      ),
      home: _ready
          ? const AuthGate()
          : _startupError != null
              ? StartupErrorScreen(
                  error: _startupError!,
                  onRetry: _initializeApp,
                )
              : const StartupScreen(),
    );
  }
}

class StartupScreen extends StatelessWidget {
  const StartupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFF000000),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HamzaJaniLogo(size: 112),
            SizedBox(height: 18),
            Text(
              'HAMZA JANI',
              style: TextStyle(
                color: Colors.white,
                fontSize: 27,
                fontWeight: FontWeight.bold,
              ),
            ),
            SizedBox(height: 22),
            CircularProgressIndicator(color: Colors.white),
            SizedBox(height: 12),
            Text('Starting app...', style: TextStyle(color: Colors.white70)),
          ],
        ),
      ),
    );
  }
}

class StartupErrorScreen extends StatelessWidget {
  final String error;
  final VoidCallback onRetry;

  const StartupErrorScreen({
    super.key,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, color: Colors.red, size: 56),
                const SizedBox(height: 16),
                const Text(
                  'Hamza Jani could not start',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Please check your internet connection and try again. '
                  'If this message stays, send this error to support:',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                SelectableText(
                  error,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.red),
                ),
                const SizedBox(height: 22),
                ElevatedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('TRY AGAIN'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}


class HamzaJaniLogo extends StatelessWidget {
  final double size;
  const HamzaJaniLogo({super.key, this.size = 104});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        'assets/hamza_jani_logo.jpg',
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
      ),
    );
  }
}

// ===== EMAIL VERIFICATION GATE =====
Future<void> _publishVerifiedEmailProfile(User user) async {
  await user.reload();
  final verifiedUser = FirebaseAuth.instance.currentUser;
  if (verifiedUser == null || !verifiedUser.emailVerified) {
    throw StateError('Your email is not verified yet. Open the verification link first.');
  }

  final db = FirebaseFirestore.instance;
  final privateRef = db.collection('privateUsers').doc(verifiedUser.uid);
  final privateSnapshot = await privateRef.get();
  final privateData = privateSnapshot.data() ?? {};
  final username = (privateData['pendingUsername'] ?? '').toString().trim().toLowerCase();
  if (username.isEmpty) return; // Existing verified profile; no pending registration to publish.

  final displayName = (privateData['pendingDisplayName'] ?? username).toString().trim();
  final email = (verifiedUser.email ?? '').trim().toLowerCase();
  final claimRef = db.collection('usernameClaims').doc(username);
  final userRef = db.collection('users').doc(username);
  final publicRef = db.collection('publicProfiles').doc(verifiedUser.uid);

  await db.runTransaction((transaction) async {
    final claim = await transaction.get(claimRef);
    if (claim.exists && claim.data()?['uid'] != verifiedUser.uid) {
      throw StateError('That username has already been taken. Please contact support before choosing another.');
    }
    transaction.set(claimRef, {
      'uid': verifiedUser.uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    transaction.set(userRef, {
      'uid': verifiedUser.uid,
      'username': username,
      'displayName': displayName,
      'displayNameLower': displayName.toLowerCase(),
      'online': true,
      'discoverableByPhone': false,
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    transaction.set(publicRef, {
      'uid': verifiedUser.uid,
      'username': username,
      'displayName': displayName,
      'displayNameLower': displayName.toLowerCase(),
      'online': true,
      'discoverableByPhone': false,
    });
    transaction.set(privateRef, {
      'email': email,
      'pendingUsername': FieldValue.delete(),
      'pendingDisplayName': FieldValue.delete(),
      'pendingEmailVerification': FieldValue.delete(),
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  });
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.userChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        final user = snapshot.data;
        if (user == null) return const LoginScreen();
        // Legacy username accounts use an internal placeholder email, and
        // phone-authenticated accounts do not require email verification.
        final isLegacyAccount = (user.email ?? '').endsWith('@hamzajani.app');
        if (user.email != null && !isLegacyAccount && !user.emailVerified) {
          return EmailVerificationScreen(user: user);
        }
        return const HomeScreen();
      },
    );
  }
}

class EmailVerificationScreen extends StatefulWidget {
  final User user;
  const EmailVerificationScreen({super.key, required this.user});
  @override
  State<EmailVerificationScreen> createState() => _EmailVerificationScreenState();
}

class _EmailVerificationScreenState extends State<EmailVerificationScreen> {
  bool _busy = false;
  String _message = 'We sent a verification link to your email. Open it, then return here and tap I HAVE VERIFIED.';
  Future<void> _resend() async {
    if (_busy) return;
    setState(() { _busy = true; _message = 'Sending verification email…'; });
    try {
      await widget.user.sendEmailVerification();
      if (mounted) setState(() => _message = 'Verification email sent. Check your inbox and spam folder.');
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'Could not send the verification email.');
    } catch (e) {
      if (mounted) setState(() => _message = 'Could not send the verification email: $e');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _checkVerified() async {
    if (_busy) return;
    setState(() { _busy = true; _message = 'Checking your email verification…'; });
    try {
      await widget.user.reload();
      final current = FirebaseAuth.instance.currentUser;
      if (current == null) throw StateError('Please sign in again.');
      await current.getIdToken(true);
      await current.reload();
      final refreshed = FirebaseAuth.instance.currentUser!;
      if (!refreshed.emailVerified) {
        if (mounted) setState(() => _message = 'Not verified yet. Open the link in your email, then try again.');
        return;
      }
      await _publishVerifiedEmailProfile(refreshed);
      if (mounted) setState(() => _message = 'Email verified. Opening Hamza Jani…');
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'Could not verify your email yet.');
    } catch (e) {
      if (mounted) setState(() => _message = e.toString().replaceFirst('Bad state: ', ''));
    } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const HamzaJaniLogo(size: 112),
                const SizedBox(height: 20),
                const Text('VERIFY YOUR EMAIL', style: TextStyle(color: Color(0xFFD4AF37), fontSize: 22, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                Text(widget.user.email ?? '', style: const TextStyle(color: Colors.white, fontSize: 16)),
                const SizedBox(height: 12),
                const Text('Your account will appear in user search only after you verify your email.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                const SizedBox(height: 18),
                Text(_message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.orangeAccent)),
                const SizedBox(height: 22),
                SizedBox(width: double.infinity, child: ElevatedButton(
                  onPressed: _busy ? null : _checkVerified,
                  child: Text(_busy ? 'PLEASE WAIT…' : 'I HAVE VERIFIED'),
                )),
                TextButton(onPressed: _busy ? null : _resend, child: const Text('RESEND VERIFICATION EMAIL')),
                TextButton(onPressed: _busy ? null : () async => FirebaseAuth.instance.signOut(), child: const Text('LOG OUT')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ===== ACCOUNT: EMAIL/PASSWORD, UNIQUE USERNAME, AND LEGACY PHONE OTP =====
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override State<LoginScreen> createState() => _LoginScreenState();
}
class _LoginScreenState extends State<LoginScreen> {
  final _phone = TextEditingController(), _otp = TextEditingController();
  final _email = TextEditingController(), _username = TextEditingController();
  final _displayName = TextEditingController(), _password = TextEditingController();
  final _legacyUsername = TextEditingController();
  bool _registerMode = true, _phoneMode = false, _legacyMode = false, _busy = false;
  String _message = '';
  String? _verificationId;
  String _countryCode = '971', _countryName = 'United Arab Emirates', _countryFlag = '🇦🇪';

  void _chooseCountry() {
    showCountryPicker(context: context, showPhoneCode: true, onSelect: (Country country) {
      setState(() { _countryCode = country.phoneCode; _countryName = country.name; _countryFlag = country.flagEmoji; _message = ''; });
    }, countryListTheme: const CountryListThemeData(
      backgroundColor: Color(0xFF171717), textStyle: TextStyle(color: Colors.white),
      searchTextStyle: TextStyle(color: Colors.white),
      inputDecoration: InputDecoration(labelText: 'Search country', labelStyle: TextStyle(color: Color(0xFFD4AF37)), prefixIcon: Icon(Icons.search, color: Color(0xFFD4AF37))),
    ));
  }

  Future<void> _registerWithEmail() async {
    final email = _email.text.trim().toLowerCase();
    final username = _username.text.trim().toLowerCase();
    final displayName = _displayName.text.trim().isEmpty ? username : _displayName.text.trim();
    final password = _password.text;
    if (!RegExp(r'^[a-z0-9_]{3,20}$').hasMatch(username)) {
      setState(() => _message = 'Username must be 3–20 characters: lowercase letters, numbers or _.');
      return;
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+.hasMatch(email)) {
      setState(() => _message = 'Enter a valid email address.');
      return;
    }
    if (password.length < 8) {
      setState(() => _message = 'Password must be at least 8 characters.');
      return;
    }

    setState(() { _busy = true; _message = 'Creating your account…'; });
    User? newUser;
    try {
      final credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      newUser = credential.user;
      if (newUser == null) throw StateError('Firebase did not return a user.');
      await newUser.updateDisplayName(username);

      // Keep registration details private until the user verifies their email.
      // No username claim or public profile is created at this stage.
      await FirebaseFirestore.instance.collection('privateUsers').doc(newUser.uid).set({
        'email': email,
        'pendingUsername': username,
        'pendingDisplayName': displayName,
        'pendingEmailVerification': true,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      await newUser.sendEmailVerification();
      if (mounted) {
        setState(() => _message = 'Account started. Check your email and tap the verification link. Your profile will be published after verification.');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() => _message = e.code == 'email-already-in-use'
          ? 'This email already has an account. Please log in.'
          : (e.message ?? 'Could not create account.'));
      }
    } catch (e) {
      if (newUser != null) {
        try {
          await FirebaseFirestore.instance.collection('privateUsers').doc(newUser.uid).delete();
          await newUser.delete();
        } catch (_) {
          await FirebaseAuth.instance.signOut();
        }
      }
      if (mounted) setState(() => _message = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loginWithEmail() async {
    final email = _email.text.trim().toLowerCase(), password = _password.text;
    if (email.isEmpty || password.isEmpty) { setState(() => _message = 'Enter your email and password.'); return; }
    setState(() { _busy = true; _message = 'Signing in…'; });
    try {
      final result = await FirebaseAuth.instance.signInWithEmailAndPassword(email: email, password: password);
      final user = result.user!;
      final profile = await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).get();
      final username = (profile.data()?['username'] ?? user.displayName ?? '').toString().trim().toLowerCase();
      if (username.isNotEmpty) {
        await user.updateDisplayName(username);
        await FirebaseFirestore.instance.collection('users').doc(username).set({'uid': user.uid, 'username': username, 'online': true}, SetOptions(merge: true));
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'Login failed.');
    } catch (e) {
      if (mounted) setState(() => _message = 'Could not load your profile: $e');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _legacyLogin() async {
    final name = _legacyUsername.text.trim().toLowerCase(), password = _password.text;
    if (name.isEmpty || password.isEmpty) { setState(() => _message = 'Enter your old username and password.'); return; }
    setState(() { _busy = true; _message = 'Signing in…'; });
    try {
      final result = await FirebaseAuth.instance.signInWithEmailAndPassword(email: '$name@hamzajani.app', password: password);
      final user = result.user!;
      await user.updateDisplayName(name);
      await FirebaseFirestore.instance.collection('users').doc(name).set({'username': name, 'uid': user.uid, 'online': true}, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({'uid': user.uid, 'username': name, 'displayName': name, 'displayNameLower': name, 'online': true, 'discoverableByPhone': false}, SetOptions(merge: true));
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'Login failed.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _savePhone(User user) async {
    final number = user.phoneNumber;
    if (number == null || number.isEmpty) throw StateError('Verified phone number missing.');
    final ref = FirebaseFirestore.instance.collection('users').doc(number);
    final old = await ref.get();
    final data = old.data() ?? {};
    await ref.set({'username': number, 'phoneNumber': number, 'phoneSearch': number.replaceAll(RegExp(r'[^0-9]'), ''), 'uid': user.uid, 'displayName': data['displayName'] ?? 'New User', 'discoverableByPhone': data['discoverableByPhone'] != false, if (!old.exists) 'createdAt': FieldValue.serverTimestamp(), 'online': true}, SetOptions(merge: true));
    final discoverable = data['discoverableByPhone'] != false;
    final publicUsername = discoverable ? number : 'user_' + user.uid.substring(0, 8);
    await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({
      'uid': user.uid, 'username': publicUsername, 'displayName': data['displayName'] ?? 'New User',
      'displayNameLower': (data['displayName'] ?? 'New User').toString().toLowerCase(),
      'discoverableByPhone': discoverable, 'online': true,
      if (discoverable) ...{'phoneNumber': number, 'phoneSearch': number.replaceAll(RegExp(r'[^0-9]'), '')},
      if (!discoverable) 'phoneNumber': FieldValue.delete(), if (!discoverable) 'phoneSearch': FieldValue.delete(),
      if (data['photoUrl'] != null) 'photoUrl': data['photoUrl'],
    }, SetOptions(merge: true));
  }

  Future<void> _sendOtp() async {
    if (_busy) return;
    var national = _phone.text.trim().replaceAll(RegExp(r'[^0-9]'), '');
    if (national.startsWith(_countryCode)) national = national.substring(_countryCode.length);
    if (national.startsWith('0')) national = national.substring(1);
    final number = '+$_countryCode$national';
    if (!RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(number)) { setState(() => _message = 'Enter a valid phone number.'); return; }
    setState(() { _busy = true; _message = 'Requesting OTP…'; });
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: number, timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) async {
          try {
            final result = await FirebaseAuth.instance.signInWithCredential(credential);
            await _savePhone(result.user!);
            if (mounted) setState(() { _busy = false; _message = 'Phone verified.'; });
          } catch (e) { if (mounted) setState(() { _busy = false; _message = 'Sign-in failed: $e'; }); }
        },
        verificationFailed: (error) {
          if (mounted) setState(() { _busy = false; _message = 'OTP failed (' + error.code + '): ' + (error.message ?? 'Try again.'); });
        },
        codeSent: (id, token) { if (mounted) setState(() { _verificationId = id; _busy = false; _message = 'OTP sent. Enter the 6-digit code.'; }); },
        codeAutoRetrievalTimeout: (id) { _verificationId = id; if (mounted) setState(() => _busy = false); },
      );
    } catch (e) { if (mounted) setState(() { _busy = false; _message = 'Could not request OTP: $e'; }); }
  }

  Future<void> _verifyOtp() async {
    if (_verificationId == null || _otp.text.trim().length != 6) { setState(() => _message = 'Enter the 6-digit OTP.'); return; }
    setState(() => _busy = true);
    try {
      final credential = PhoneAuthProvider.credential(verificationId: _verificationId!, smsCode: _otp.text.trim());
      final result = await FirebaseAuth.instance.signInWithCredential(credential);
      await _savePhone(result.user!);
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'OTP verification failed.');
    } catch (e) { if (mounted) setState(() => _message = '$e'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  void dispose() { _phone.dispose(); _otp.dispose(); _email.dispose(); _username.dispose(); _displayName.dispose(); _password.dispose(); _legacyUsername.dispose(); super.dispose(); }
  InputDecoration _decoration(String label) => InputDecoration(labelText: label);

  @override
  Widget build(BuildContext context) {
    final title = _phoneMode ? 'Phone verification' : _legacyMode ? 'Existing username login' : (_registerMode ? 'Create your account' : 'Welcome back');
    return Scaffold(backgroundColor: const Color(0xFF000000), body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24), child: Column(children: [
        const HamzaJaniLogo(size: 124), const SizedBox(height: 16),
        const Text('HAMZA JANI', style: TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold)),
        const SizedBox(height: 24),
        Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: const Color(0xFF171717), border: Border.all(color: const Color(0xFF5A4A20)), borderRadius: BorderRadius.circular(20)),
          child: Column(children: [
            Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            if (_phoneMode) ...[
              const SizedBox(height: 14),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(flex: 4, child: OutlinedButton(onPressed: _busy ? null : _chooseCountry, style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFD4AF37), side: const BorderSide(color: Color(0xFFD4AF37)), padding: const EdgeInsets.symmetric(vertical: 16)), child: Text('$_countryFlag +$_countryCode'))),
                const SizedBox(width: 10),
                Expanded(flex: 6, child: TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: 'Phone number', hintText: '501234567', helperText: _countryName))),
              ]),
              if (_verificationId != null) TextField(controller: _otp, keyboardType: TextInputType.number, maxLength: 6, decoration: _decoration('6-digit OTP')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _busy ? null : (_verificationId == null ? _sendOtp : _verifyOtp), child: Text(_busy ? 'Please wait…' : (_verificationId == null ? 'SEND OTP' : 'VERIFY OTP'))),
            ] else if (_legacyMode) ...[
              TextField(controller: _legacyUsername, decoration: _decoration('Old username')),
              TextField(controller: _password, obscureText: true, decoration: _decoration('Password')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _busy ? null : _legacyLogin, child: Text(_busy ? 'Please wait…' : 'LOGIN')),
            ] else ...[
              if (_registerMode) ...[
                TextField(controller: _username, autocorrect: false, textCapitalization: TextCapitalization.none, decoration: _decoration('Unique username (3–20 characters)')),
                TextField(controller: _displayName, decoration: _decoration('Display name (optional)')),
              ],
              TextField(controller: _email, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: _decoration('Email address (private)')),
              TextField(controller: _password, obscureText: true, decoration: _decoration('Password (at least 8 characters)')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _busy ? null : (_registerMode ? _registerWithEmail : _loginWithEmail), child: Text(_busy ? 'Please wait…' : (_registerMode ? 'CREATE ACCOUNT' : 'LOGIN'))),
              TextButton(onPressed: _busy ? null : () => setState(() { _registerMode = !_registerMode; _message = ''; }), child: Text(_registerMode ? 'Already have an account? Log in' : 'New to Hamza Jani? Create account')),
            ],
            if (_message.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_message, textAlign: TextAlign.center, style: TextStyle(color: _message.contains('successfully') ? Colors.green : Colors.orangeAccent))),
            const Divider(height: 28),
            Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
              TextButton(onPressed: _busy ? null : () => setState(() { _phoneMode = !_phoneMode; _legacyMode = false; _verificationId = null; _message = ''; }), child: Text(_phoneMode ? 'Use email account' : 'Use phone OTP')),
              TextButton(onPressed: _busy ? null : () => setState(() { _legacyMode = !_legacyMode; _phoneMode = false; _message = ''; }), child: Text(_legacyMode ? 'Use new email login' : 'Old username login')),
            ]),
          ]),
        ),
      ]),
    ))));
  }
}

// ===== COMMUNITIES =====
class CommunityScreen extends StatefulWidget {
  final String myName;
  const CommunityScreen({super.key, required this.myName});
  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  Future<void> _createCommunity() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New community'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(
            labelText: 'Community name',
            hintText: 'e.g. Family',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('CREATE')),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    try {
      final user = FirebaseAuth.instance.currentUser!;
      await FirebaseFirestore.instance.collection('communities').add({
        'name': name,
        'createdByUid': user.uid,
        'createdByName': widget.myName,
        'memberUids': [user.uid],
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not create community: $e')),
      );
    }
  }

  Future<void> _inviteMember(String communityId) async {
    final controller = TextEditingController();
    final username = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Invite by username'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.none,
          decoration: const InputDecoration(labelText: 'Hamza Jani username'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim().toLowerCase()), child: const Text('INVITE')),
        ],
      ),
    );
    controller.dispose();
    if (username == null || username.isEmpty || !mounted) return;
    try {
      final matches = await FirebaseFirestore.instance.collection('publicProfiles')
          .where('username', isEqualTo: username).limit(1).get();
      if (matches.docs.isEmpty) throw StateError('No verified user found with that username.');
      final targetUid = matches.docs.first.id;
      await FirebaseFirestore.instance.collection('communities').doc(communityId)
          .update({'memberUids': FieldValue.arrayUnion([targetUid])});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Invited @$username to the community.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not invite member: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const Center(child: Text('Please sign in again.'));
    return Scaffold(
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance.collection('communities')
            .where('memberUids', arrayContains: uid).snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text('Could not load communities: ${snapshot.error}'));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          if (snapshot.data!.docs.isEmpty) {
            return Center(child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: const [
                Icon(Icons.groups_outlined, size: 64, color: Colors.grey),
                SizedBox(height: 14),
                Text('Stay connected', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                SizedBox(height: 8),
                Text('Create a community to bring related groups together.', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
              ]),
            ));
          }
          return ListView(
            children: snapshot.data!.docs.map((doc) {
              final data = doc.data() as Map<String, dynamic>;
              return ListTile(
                leading: const CircleAvatar(backgroundColor: Color(0xFF2A2415), child: Icon(Icons.groups, color: Color(0xFFD4AF37))),
                title: Text((data['name'] ?? 'Community').toString()),
                subtitle: Text('${(data['memberUids'] as List?)?.length ?? 1} member(s) • Tap to chat'),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CommunityChatScreen(
                  communityId: doc.id,
                  communityName: (data['name'] ?? 'Community').toString(),
                  myName: widget.myName,
                ))),
                trailing: data['createdByUid'] == uid
                    ? IconButton(
                        tooltip: 'Invite member',
                        icon: const Icon(Icons.person_add_alt_1, color: Color(0xFFD4AF37)),
                        onPressed: () => _inviteMember(doc.id),
                      )
                    : null,
              );
            }).toList(),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createCommunity,
        backgroundColor: const Color(0xFFD4AF37),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('New community'),
      ),
    );
  }
}

// ===== COMMUNITY GROUP CHAT =====
class CommunityChatScreen extends StatefulWidget {
  final String communityId;
  final String communityName;
  final String myName;
  const CommunityChatScreen({
    super.key,
    required this.communityId,
    required this.communityName,
    required this.myName,
  });

  @override
  State<CommunityChatScreen> createState() => _CommunityChatScreenState();
}

class _CommunityChatScreenState extends State<CommunityChatScreen> {
  final _controller = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    setState(() => _sending = true);
    _controller.clear();
    try {
      final community = FirebaseFirestore.instance.collection('communities').doc(widget.communityId);
      await community.collection('messages').add({
        'senderUid': user.uid,
        'senderName': widget.myName,
        'text': text,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await community.set({
        'lastMessage': text,
        'lastMessageSenderUid': user.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      _controller.text = text;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send group message: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const Scaffold(body: Center(child: Text('Please sign in again.')));
    final messages = FirebaseFirestore.instance.collection('communities')
        .doc(widget.communityId).collection('messages').orderBy('createdAt').snapshots();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.communityName),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
      ),
      body: Column(children: [
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: messages,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Center(child: Text('Could not load group messages: ${snapshot.error}'));
              if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
              if (snapshot.data!.docs.isEmpty) return const Center(child: Text('Start the community conversation.'));
              return ListView(
                padding: const EdgeInsets.all(12),
                children: snapshot.data!.docs.map((doc) {
                  final data = doc.data() as Map<String, dynamic>;
                  final mine = data['senderUid'] == user.uid;
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 320),
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: mine ? const Color(0xFF332A16) : const Color(0xFF202020),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if (!mine) Text((data['senderName'] ?? 'Member').toString(),
                          style: const TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold)),
                        Text((data['text'] ?? '').toString()),
                      ]),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Row(children: [
              Expanded(child: TextField(
                controller: _controller,
                minLines: 1,
                maxLines: 4,
                maxLength: 4000,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(hintText: 'Message the community'),
              )),
              IconButton(
                onPressed: _sending ? null : _send,
                icon: const Icon(Icons.send, color: Color(0xFFD4AF37)),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ===== SETTINGS =====
class SettingsScreen extends StatelessWidget {
  final String myName;
  const SettingsScreen({super.key, required this.myName});

  @override
  Widget build(BuildContext context) {
    final userRef = FirebaseFirestore.instance.collection('users').doc(myName);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings'), backgroundColor: const Color(0xFFD4AF37), foregroundColor: Colors.white),
      body: ListView(
        children: [
          StreamBuilder<DocumentSnapshot>(
            stream: userRef.snapshots(),
            builder: (context, snapshot) {
              final data = snapshot.data?.data() as Map<String, dynamic>?;
              final displayName = (data?['displayName'] ?? data?['username'] ?? myName).toString();
              return ListTile(
                leading: CircleAvatar(radius: 27, child: Text(displayName.isNotEmpty ? displayName[0].toUpperCase() : '?')),
                title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: const Text('Profile and personal information'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(myName: myName))),
              );
            },
          ),
          const Divider(),
          const ListTile(title: Text('ACCOUNT', style: TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold))),
          ListTile(
            leading: const Icon(Icons.person_outline), title: const Text('Account'),
            subtitle: const Text('Your phone number and account details'),
            onTap: () => showDialog<void>(context: context, builder: (c) => AlertDialog(
              title: const Text('Account'), content: Text('Signed in as ${FirebaseAuth.instance.currentUser?.phoneNumber ?? myName}'),
              actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
            )),
          ),
          ListTile(
            leading: const Icon(Icons.lock_outline), title: const Text('Privacy'),
            subtitle: const Text('Control who can find you by phone number'),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PrivacySettingsScreen(myName: myName))),
          ),
          const Divider(),
          const ListTile(title: Text('CHATS', style: TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold))),
          const ListTile(leading: Icon(Icons.chat_outlined), title: Text('Chats'), subtitle: Text('Your conversations and message settings')),
          ListTile(
            leading: const Icon(Icons.translate, color: Color(0xFFD4AF37)),
            title: const Text('Message translation'),
            subtitle: const Text('Choose the language messages should be translated into'),
            onTap: () async {
              final current = await userRef.get();
              final initial = (current.data()?['preferredLanguage'] ?? 'English').toString();
              final controller = TextEditingController(text: initial);
              final chosen = await showDialog<String>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  backgroundColor: const Color(0xFF171717),
                  title: const Text('Preferred language'),
                  content: TextField(controller: controller, autofocus: true,
                    decoration: const InputDecoration(labelText: 'Language name', hintText: 'e.g. Arabic, English, Hindi')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
                    ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('SAVE')),
                  ],
                ),
              );
              controller.dispose();
              if (chosen == null || chosen.trim().isEmpty) return;
              try {
                await userRef.set({'preferredLanguage': chosen.trim()}, SetOptions(merge: true));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Translation language set to ' + chosen.trim())),
                );
              } catch (e) {
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Could not save language: $e')),
                );
              }
            },
          ),
          const Divider(),
          const ListTile(title: Text('NOTIFICATIONS'), leading: Icon(Icons.notifications_outlined), subtitle: Text('Call and message alerts')),
          const Divider(),
          const ListTile(title: Text('STORAGE AND DATA'), leading: Icon(Icons.storage_outlined), subtitle: Text('Media and data usage')),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.logout, color: Colors.red), title: const Text('Log out'),
            onTap: () async {
              await userRef.set({'online': false}, SetOptions(merge: true));
              await FirebaseAuth.instance.signOut();
              if (context.mounted) Navigator.pop(context);
            },
          ),
          const ListTile(title: Text('Hamza Jani', style: TextStyle(color: Colors.grey)), subtitle: Text('Messaging and calling')),
        ],
      ),
    );
  }
}

class PrivacySettingsScreen extends StatelessWidget {
  final String myName;
  const PrivacySettingsScreen({super.key, required this.myName});
  @override
  Widget build(BuildContext context) {
    final ref = FirebaseFirestore.instance.collection('users').doc(myName);
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy'), backgroundColor: const Color(0xFFD4AF37), foregroundColor: Colors.white),
      body: StreamBuilder<DocumentSnapshot>(
        stream: ref.snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final data = snapshot.data!.data() as Map<String, dynamic>? ?? {};
          final discoverable = data['discoverableByPhone'] != false;
          return SwitchListTile(
            title: const Text('Find me by phone number'),
            subtitle: const Text('When off, other users cannot find you using your phone number.'),
            value: discoverable,
            onChanged: (value) async {
              try {
                final user = FirebaseAuth.instance.currentUser;
                if (user == null) throw StateError('Please sign in again.');
                final firestore = FirebaseFirestore.instance;
                final batch = firestore.batch();
                batch.set(ref, {'discoverableByPhone': value}, SetOptions(merge: true));

                // Contact discovery reads publicProfiles, so keep the privacy
                // setting synchronized there as well as in the private user doc.
                final profileRef = firestore.collection('publicProfiles').doc(user.uid);
                final phoneNumber = user.phoneNumber;
                batch.set(profileRef, {
                  'uid': user.uid,
                  'discoverableByPhone': value,
                  if (value && phoneNumber != null && phoneNumber.isNotEmpty) ...{
                    'phoneNumber': phoneNumber,
                    'phoneSearch': phoneNumber.replaceAll(RegExp(r'[^0-9]'), ''),
                    'username': phoneNumber,
                  },
                  if (!value) ...{
                    'phoneNumber': FieldValue.delete(),
                    'phoneSearch': FieldValue.delete(),
                    'username': 'user_' + user.uid.substring(0, 8),
                  },
                }, SetOptions(merge: true));
                await batch.commit();
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not update contact privacy: $e')),
                  );
                }
              }
            },
          );
        },
      ),
    );
  }
}

// ===== HOME + INCOMING CALL LISTENER =====
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  bool _showHistory = false;
  final _searchCtrl = TextEditingController();
  String _search = '';
  StreamSubscription? _incomingSub;
  Set<String> _shownCalls = {};
  bool _contactsLoading = false;
  bool _contactsPermissionDenied = false;
  String? _contactsError;
  List<Map<String, dynamic>> _matchedContacts = [];
  Map<String, String> _contactNamesByUid = {};

  String get myName {
    final user = FirebaseAuth.instance.currentUser;
    final publicName = user?.displayName?.trim();
    if (publicName != null && publicName.isNotEmpty) return publicName;
    final email = user?.email ?? '';
    if (email.isNotEmpty) return email.replaceAll('@hamzajani.app', '').split('@').first;
    return user?.phoneNumber ?? user?.uid ?? 'user';
  }

  @override
  void initState() {
    super.initState();
    _setupPush();
    _listenIncoming();
  }

  Future<void> _setupPush() async {
    try {
      await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
      String? token = await FirebaseMessaging.instance.getToken();
      if (token != null) {
        final uid = FirebaseAuth.instance.currentUser?.uid;
        if (uid != null) {
          await FirebaseFirestore.instance.collection('privateUsers').doc(uid).set({'fcmToken': token}, SetOptions(merge: true));
        }
      }

      // Keep the server-side call destination current when FCM rotates a token.
      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
        final uid = FirebaseAuth.instance.currentUser?.uid;
        if (uid == null || newToken.isEmpty) return;
        try {
          await FirebaseFirestore.instance.collection('privateUsers').doc(uid)
              .set({'fcmToken': newToken}, SetOptions(merge: true));
        } catch (e) {
          debugPrint('FCM token refresh save failed: $e');
        }
      });

      FirebaseMessaging.onMessage.listen((msg) {
        // App open but in background tab - show incoming screen
        if (msg.data['type'] == 'call') {
          _showIncoming(msg.data['callId'] ?? '', msg.data['caller'] ?? 'Unknown', msg.data['isVideo'] == 'true');
        }
      });
      FirebaseMessaging.onMessageOpenedApp.listen((msg) {
        if (msg.data['type'] == 'call') {
          _showIncoming(msg.data['callId'] ?? '', msg.data['caller'] ?? 'Unknown', msg.data['isVideo'] == 'true');
        }
      });

      // If Android launched the app from a call notification after it was
      // terminated, open the incoming-call flow once the app is ready.
      final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null && initialMessage.data['type'] == 'call') {
        _showIncoming(
          initialMessage.data['callId'] ?? '',
          initialMessage.data['caller'] ?? 'Unknown',
          initialMessage.data['isVideo'] == 'true',
        );
      }
    } catch (e) { debugPrint('Push setup: $e'); }
  }

  void _listenIncoming() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    // UID-based query is required by participant-only Firestore rules.
    _incomingSub = FirebaseFirestore.instance.collection('calls')
        .where('participantUids', arrayContains: uid)
        .snapshots().listen((snap) {
      for (final doc in snap.docs) {
        final data = doc.data();
        if (data['calleeUid'] == uid && data['status'] == 'calling') {
          _showIncoming(doc.id, (data['caller'] ?? 'Unknown').toString(), data['isVideo'] == true);
        }
      }
    }, onError: (Object error) {
      debugPrint('Incoming call listener failed: $error');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cannot receive calls: $error')),
      );
    });
  }

  Future<void> _showIncoming(String callId, String caller, bool isVideo) async {
    if (!mounted || callId.isEmpty || _shownCalls.contains(callId)) return;
    _shownCalls.add(callId);

    // Ignore stale push notifications or calls already answered elsewhere.
    try {
      final call = await FirebaseFirestore.instance.collection('calls').doc(callId).get();
      if (!mounted || !call.exists || call.data()?['status'] != 'calling') {
        _shownCalls.remove(callId);
        return;
      }
      final data = call.data()!;
      caller = (data['caller'] ?? caller).toString();
      isVideo = data['isVideo'] == true;
    } catch (e) {
      debugPrint('Checking incoming call failed: $e');
      _shownCalls.remove(callId);
      return;
    }

    // Put the Answer/Reject controls on screen immediately. Audio and
    // notification work must never delay the in-app incoming-call dialog.
    unawaited(playHamzaRingtone().catchError((Object e) {
      debugPrint('Incoming ringtone failed: $e');
    }));

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => IncomingCallDialog(
        callId: callId,
        caller: caller,
        myName: myName,
        isVideo: isVideo,
        onAnswered: () async { await stopRingtone(); },
        onRejected: () async { await stopRingtone(); },
      ),
    ).then((_) {
      _shownCalls.remove(callId);
    });

    // A notification is secondary while the app is already open. Run it
    // separately so a notification plugin error cannot hide call controls.
    unawaited(() async {
      try {
        await localNotif.show(
          999,
          'Hamza Jani - Incoming Call',
          '$caller is calling you...',
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'hamza_calls',
              'Hamza Jani Calls',
              importance: Importance.max,
              priority: Priority.max,
              playSound: true,
            ),
          ),
        );
      } catch (e) {
        debugPrint('Incoming call notification failed: $e');
      }
    }());
  }

  @override
  void dispose() { _incomingSub?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          const ['Chats', 'Updates', 'Communities', 'Calls'][_tab],
          style: const TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.w600),
        ),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.auto_awesome, color: Color(0xFFD4AF37)), tooltip: 'Hamza AI', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HamzaAIChatScreen()))),
          IconButton(icon: const Icon(Icons.settings), tooltip: 'Settings', onPressed: _openSettings),
          IconButton(icon: const Icon(Icons.logout), tooltip: 'Log out', onPressed: () async {
            await FirebaseFirestore.instance.collection('users').doc(myName).set({'online': false}, SetOptions(merge: true));
            await FirebaseFirestore.instance.collection('publicProfiles').doc(FirebaseAuth.instance.currentUser!.uid).set({'online':false},SetOptions(merge:true));
            await FirebaseAuth.instance.signOut();
          }),
        ],
      ),
      body: _tab == 1
          ? StatusScreen(myName: myName)
          : _tab == 2
              ? CommunityScreen(myName: myName)
              : Column(children: [
                  if (_tab == 0 || _tab == 3)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
                        decoration: InputDecoration(
                          hintText: _tab == 0 ? 'Search chats' : 'Search by username, name or phone',
                          prefixIcon: const Icon(Icons.search),
                          filled: true,
                          fillColor: Colors.grey.shade100,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                        ),
                      ),
                    ),
                  if (_tab == 3) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                      child: Row(children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _contactsLoading ? null : _loadDeviceContacts,
                            icon: const Icon(Icons.sync),
                            label: const Text('Sync Phonebook'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFB8860B),
                              foregroundColor: Colors.black,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _addContact,
                            icon: const Icon(Icons.person_add_alt_1),
                            label: const Text('Add Contact'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFD4AF37),
                              side: const BorderSide(color: Color(0xFFB8860B)),
                            ),
                          ),
                        ),
                      ]),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => setState(() => _showHistory = !_showHistory),
                        icon: const Icon(Icons.history),
                        label: Text(_showHistory ? 'Show contacts' : 'Call history'),
                      ),
                    ),
                  ],
                  Expanded(child: _tab == 0 ? _chatsList() : (_showHistory ? _historyList() : _usersList())),
                ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          setState(() {
            _tab = i; _search = ''; _searchCtrl.clear(); _showHistory = false;
          });
          if (i == 3) unawaited(_loadDeviceContacts());
        },
        backgroundColor: const Color(0xFF101010),
        indicatorColor: const Color(0xFF332A16),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            color: selected ? const Color(0xFFD4AF37) : Colors.white60,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          );
        }),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: 'Chats'),
          NavigationDestination(icon: Icon(Icons.circle_outlined), selectedIcon: Icon(Icons.circle), label: 'Updates'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Communities'),
          NavigationDestination(icon: Icon(Icons.contacts_outlined), selectedIcon: Icon(Icons.contacts), label: 'Contacts'),
        ],
      ),
    );
  }


  Future<void> _addContact() async {
    final nameController = TextEditingController();
    final phoneController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Add new contact', style: TextStyle(color: Color(0xFFD4AF37))),
        content: Form(
          key: formKey,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: nameController,
              decoration: const InputDecoration(labelText: 'Contact name'),
              validator: (value) => (value == null || value.trim().isEmpty)
                  ? 'Enter a contact name' : null,
            ),
            TextFormField(
              controller: phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Phone number',
                hintText: '+971501234567',
              ),
              validator: (value) {
                final digits = (value ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                return digits.length < 7 ? 'Enter a valid phone number' : null;
              },
            ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, null),
            child: const Text('CANCEL'),
          ),
          OutlinedButton.icon(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, 'phone');
              }
            },
            icon: const Icon(Icons.save_alt),
            label: const Text('SAVE TO PHONE'),
          ),
          ElevatedButton.icon(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, 'app');
              }
            },
            icon: const Icon(Icons.person_add),
            label: const Text('SAVE IN APP'),
          ),
        ],
      ),
    );
    if (result == null) {
      nameController.dispose();
      phoneController.dispose();
      return;
    }

    try {
      final raw = phoneController.text.trim();
      if (result == 'phone') {
        final permission = await FlutterContacts.permissions.request(PermissionType.write);
        if (permission != PermissionStatus.granted) {
          throw StateError('Contacts write permission is required. Please allow it in phone settings.');
        }
        // Ask for read access as well: the Contacts tab can only show
        // registered users whose numbers are actually in the phonebook.
        final readPermission = await FlutterContacts.permissions.request(PermissionType.read);
        if (readPermission != PermissionStatus.granted) {
          throw StateError('Read contacts permission is required to show this person in Hamza Jani.');
        }
        await FlutterContacts.create(Contact(
          name: Name(first: nameController.text.trim()),
          phones: [Phone(number: raw)],
        ));
        // Refresh the registered-user matches immediately after saving.
        await _loadDeviceContacts();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Number saved to your phone. Contacts list refreshed.')),
          );
        }
        return;
      }
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) throw StateError('Please sign in again.');
      final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
      await FirebaseFirestore.instance
          .collection('savedContacts').doc(uid).collection('contacts')
          .doc(digits).set({
        'name': nameController.text.trim(),
        'phoneNumber': raw,
        'phoneSearch': digits,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Contact saved in Hamza Jani.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save contact: $e')),
        );
      }
    } finally {
      nameController.dispose();
      phoneController.dispose();
    }
  }

  Future<void> _openSettings() async {
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => SettingsScreen(myName: myName),
    ));
  }

  Future<void> _loadDeviceContacts() async {
    if (_contactsLoading) return;
    if (mounted) setState(() {
      _contactsLoading = true;
      _contactsError = null;
    });
    try {
      final permission = await FlutterContacts.permissions.request(PermissionType.read);
      if (permission != PermissionStatus.granted) {
        if (mounted) setState(() {
          _contactsPermissionDenied = true;
          _matchedContacts = [];
          _contactNamesByUid = {};
        });
        return;
      }

      final deviceContacts = await FlutterContacts.getAll(
        properties: {ContactProperty.phone},
      );
      final signedInUid = FirebaseAuth.instance.currentUser?.uid;
      if (signedInUid == null) throw StateError('Please sign in again.');

      // Keep the user's phonebook private in their own account. Contact
      // discovery is performed by an authenticated callable function; this
      // device never downloads the complete publicProfiles collection.
      final savedContacts = FirebaseFirestore.instance
          .collection('savedContacts').doc(signedInUid).collection('contacts');
      final desired = <String, Map<String, dynamic>>{};
      final phoneOwners = <String, String>{};
      for (final contact in deviceContacts) {
        final contactName = (contact.displayName ?? '').trim();
        for (final phone in contact.phones) {
          final raw = phone.number.trim();
          final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
          if (digits.length < 7 || digits.length > 15) continue;
          final label = contactName.isNotEmpty ? contactName : raw;
          desired[digits] = {
            'name': label,
            'phoneNumber': raw,
            'phoneSearch': digits,
            'createdAt': FieldValue.serverTimestamp(),
          };
          phoneOwners.putIfAbsent(digits, () => label);
        }
      }

      final existing = await savedContacts.get();
      final operations = <void Function(WriteBatch)>[];
      for (final entry in desired.entries) {
        operations.add((batch) => batch.set(
          savedContacts.doc(entry.key), entry.value, SetOptions(merge: true)));
      }
      for (final doc in existing.docs) {
        if (!desired.containsKey(doc.id)) {
          operations.add((batch) => batch.delete(doc.reference));
        }
      }
      for (var start = 0; start < operations.length; start += 450) {
        final batch = FirebaseFirestore.instance.batch();
        for (final operation in operations.skip(start).take(450)) {
          operation(batch);
        }
        await batch.commit();
      }

      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('findContactsOnHamzaJani');
      final matches = <Map<String, dynamic>>[];
      final names = <String, String>{};
      final phoneNumbers = desired.keys.toList(growable: false);
      for (var start = 0; start < phoneNumbers.length; start += 300) {
        final response = await callable.call({
          'phoneNumbers': phoneNumbers.skip(start).take(300).toList(),
        });
        final returned = (response.data['matches'] as List<dynamic>? ?? []);
        for (final item in returned) {
          if (item is! Map) continue;
          final profile = Map<String, dynamic>.from(item);
          final uid = (profile['uid'] ?? '').toString();
          final matchedPhone = (profile['matchedPhone'] ?? '').toString();
          if (uid.isEmpty || uid == signedInUid) continue;
          final localName = phoneOwners[matchedPhone];
          if (localName == null) continue;
          profile.remove('matchedPhone');
          matches.add(profile);
          names[uid] = localName;
        }
      }
      matches.sort((a, b) =>
          (names[a['uid']] ?? '').toLowerCase().compareTo(
            (names[b['uid']] ?? '').toLowerCase()));
      if (mounted) setState(() {
        _contactsPermissionDenied = false;
        _matchedContacts = matches;
        _contactNamesByUid = names;
      });
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => _contactsError =
          e.message ?? 'Secure contact matching is not available yet.');
    } catch (e) {
      if (mounted) setState(() => _contactsError = e.toString());
    } finally {
      if (mounted) setState(() => _contactsLoading = false);
    }
  }

  Future<List<Map<String, dynamic>>> _searchPublicProfiles() async {
    final query = _search.trim().toLowerCase();
    if (query.isEmpty) return [];
    final profiles = FirebaseFirestore.instance.collection('publicProfiles');
    final searches = <Future<QuerySnapshot<Map<String, dynamic>>>>[
      profiles.where('username', isGreaterThanOrEqualTo: query)
          .where('username', isLessThanOrEqualTo: '$query\uf8ff').limit(20).get(),
      profiles.where('displayNameLower', isGreaterThanOrEqualTo: query)
          .where('displayNameLower', isLessThanOrEqualTo: '$query\uf8ff').limit(20).get(),
    ];
    final digits = query.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 3) {
      searches.add(profiles.where('phoneSearch', isGreaterThanOrEqualTo: digits)
          .where('phoneSearch', isLessThanOrEqualTo: '$digits\uf8ff').limit(20).get());
    }
    final results = await Future.wait(searches);
    final found = <String, Map<String, dynamic>>{};
    for (final result in results) {
      for (final doc in result.docs) {
        if (doc.id == FirebaseAuth.instance.currentUser?.uid) continue;
        final data = doc.data();
        found[doc.id] = {...data, 'uid': doc.id};
      }
    }
    return found.values.toList()
      ..sort((a, b) => (a['username'] ?? '').toString().compareTo((b['username'] ?? '').toString()));
  }

  Widget _publicProfileSearchList() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _searchPublicProfiles(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: Text('Search failed: ${snapshot.error}'));
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final people = snapshot.data!;
        if (people.isEmpty) return const Center(child: Text('No Hamza Jani users found.'));
        return ListView.builder(
          itemCount: people.length,
          itemBuilder: (context, index) {
            final person = people[index];
            final username = (person['username'] ?? '').toString();
            final displayName = (person['displayName'] ?? username).toString();
            final online = person['online'] == true;
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: const Color(0xFF332A16),
                child: Text(displayName.isNotEmpty ? displayName[0].toUpperCase() : '?',
                    style: const TextStyle(color: Color(0xFFD4AF37))),
              ),
              title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('@$username • ${online ? 'Online' : 'Offline'}',
                  style: TextStyle(color: online ? const Color(0xFFD4AF37) : Colors.grey)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Message',
                  icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () => Navigator.push(context, MaterialPageRoute(
                    builder: (_) => ChatScreen(myName: myName, otherName: username),
                  )),
                ),
                IconButton(
                  tooltip: 'Voice call',
                  icon: const Icon(Icons.call, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () => _startCall(username, false),
                ),
                IconButton(
                  tooltip: 'Video call',
                  icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () => _startCall(username, true),
                ),
              ]),
            );
          },
        );
      },
    );
  }

  Widget _usersList() {
    if (_search.isNotEmpty) return _publicProfileSearchList();
    if (_contactsLoading) return const Center(child: CircularProgressIndicator());
    if (_contactsPermissionDenied) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.contacts_outlined, size: 48, color: Color(0xFFB8860B)),
          const SizedBox(height: 12),
          const Text('Allow contacts access to find people you know on Hamza Jani.',
              textAlign: TextAlign.center),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: () => FlutterContacts.permissions.openSettings(),
            child: const Text('OPEN PHONE SETTINGS'),
          ),
          TextButton(onPressed: _loadDeviceContacts, child: const Text('TRY AGAIN')),
        ]),
      ));
    }
    if (_contactsError != null) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Could not load contacts: $_contactsError', textAlign: TextAlign.center),
          TextButton(onPressed: _loadDeviceContacts, child: const Text('RETRY')),
        ]),
      ));
    }
    final docs = _matchedContacts.where((data) {
      final uid = (data['uid'] ?? '').toString();
      final localName = (_contactNamesByUid[uid] ?? '').toLowerCase();
      final displayName = (data['displayName'] ?? '').toString().toLowerCase();
      final username = (data['username'] ?? '').toString().toLowerCase();
      return _search.isEmpty || localName.contains(_search) ||
          displayName.contains(_search) || username.contains(_search);
    }).toList();
    return Column(children: [
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: _loadDeviceContacts,
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh contacts'),
        ),
      ),
      Expanded(child: docs.isEmpty
          ? Center(child: Text(_matchedContacts.isEmpty
              ? 'No saved phone contacts are using Hamza Jani yet.'
              : 'No matching contacts found.'))
          : ListView.builder(
              itemCount: docs.length,
              itemBuilder: (context, index) {
                final data = docs[index];
                final uid = (data['uid'] ?? '').toString();
                final username = (data['username'] ?? uid).toString();
                final localName = _contactNamesByUid[uid] ?? username;
                final online = data['online'] == true;
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: const Color(0xFF332A16),
                    child: Text(localName.isNotEmpty ? localName[0].toUpperCase() : '?',
                        style: const TextStyle(color: Color(0xFFD4AF37))),
                  ),
                  title: Text(localName, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    '${data['displayName'] ?? username} • ${online ? 'Online' : 'Offline'}',
                    style: TextStyle(color: online ? const Color(0xFFD4AF37) : Colors.grey),
                  ),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)),
                      onPressed: () => Navigator.push(context, MaterialPageRoute(
                        builder: (_) => ChatScreen(myName: myName, otherName: username),
                      )),
                    ),
                    IconButton(
                      icon: const Icon(Icons.call, color: Color(0xFFD4AF37)),
                      onPressed: () => _startCall(username, false),
                    ),
                    IconButton(
                      icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)),
                      onPressed: () => _startCall(username, true),
                    ),
                  ]),
                );
              },
            )),
    ]);
  }

  Widget _chatsList() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const Center(child: Text('Please sign in again.'));
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('chats')
          .where('participantUids', arrayContains: uid).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: Text('Could not load chats: ${snapshot.error}'));
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final docs = snapshot.data!.docs.where((doc) {
          final data = doc.data() as Map<String, dynamic>;
          final names = (data['participants'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final uids = (data['participantUids'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final myIndex = uids.indexOf(uid);
          final other = myIndex >= 0 && myIndex < names.length
              ? names[myIndex == 0 ? 1 : 0]
              : names.firstWhere((name) => name != myName, orElse: () => '');
          if (_search.isEmpty) return true;
          return other.toLowerCase().contains(_search) ||
              (data['lastMessage'] ?? '').toString().toLowerCase().contains(_search);
        }).toList()
          ..sort((a, b) {
            final ad = a.data() as Map<String, dynamic>;
            final bd = b.data() as Map<String, dynamic>;
            final at = ad['updatedAt'] as Timestamp?;
            final bt = bd['updatedAt'] as Timestamp?;
            if (at == null && bt == null) return 0;
            if (at == null) return 1;
            if (bt == null) return -1;
            return bt.compareTo(at);
          });
        if (docs.isEmpty) return const Center(child: Text('No chats yet. Find a contact in Calls to start chatting.'));
        return ListView.builder(itemCount: docs.length, itemBuilder: (context, index) {
          final doc = docs[index];
          final data = doc.data() as Map<String, dynamic>;
          final names = (data['participants'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final uids = (data['participantUids'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final myIndex = uids.indexOf(uid);
          final other = myIndex >= 0 && myIndex < names.length
              ? names[myIndex == 0 ? 1 : 0]
              : names.firstWhere((name) => name != myName, orElse: () => 'Contact');
          return ListTile(
            leading: CircleAvatar(child: Text(other.isNotEmpty ? other[0].toUpperCase() : '?')),
            title: Text(other),
            subtitle: Text((data['lastMessage'] ?? 'Tap to open chat').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(myName: myName, otherName: other))),
          );
        });
      },
    );
  }

  Widget _historyList() {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('calls').where('participantUids', arrayContains: FirebaseAuth.instance.currentUser?.uid).limit(100).snapshots(),
      builder: (c, s) {
        if (s.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.history, size: 44, color: Colors.grey),
                  const SizedBox(height: 12),
                  const Text('Call history could not be loaded.', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text('${s.error}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.red, fontSize: 12)),
                ],
              ),
            ),
          );
        }
        if (s.connectionState == ConnectionState.waiting && !s.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!s.hasData) return const Center(child: Text('No call history yet'));
        if (s.data!.docs.isEmpty) return const Center(child: Text('No call history yet'));
        final historyDocs = List<QueryDocumentSnapshot>.from(s.data!.docs);
        historyDocs.sort((a, b) {
          final aData = a.data() as Map<String, dynamic>;
          final bData = b.data() as Map<String, dynamic>;
          final aTime = aData['createdAt'] as Timestamp?;
          final bTime = bData['createdAt'] as Timestamp?;
          if (aTime == null && bTime == null) return 0;
          if (aTime == null) return 1;
          if (bTime == null) return -1;
          return bTime.compareTo(aTime);
        });
        return ListView.builder(
          itemCount: historyDocs.length,
          itemBuilder: (c, i) {
            final d = historyDocs[i];
            final other = (d['caller'] == myName) ? d['callee'] : d['caller'];
            return ListTile(
              leading: Icon(d['isVideo'] == true ? Icons.videocam : Icons.call, color: const Color(0xFFD4AF37)),
              title: Text(other.toString()),
              subtitle: Text('${d['caller']} → ${d['callee']} • ${d['status'] ?? ''}'),
              trailing: IconButton(icon: const Icon(Icons.call), onPressed: () => _startCall(other.toString(), d['isVideo'] == true)),
            );
          },
        );
      },
    );
  }

  Future<void> _startCall(String other, bool isVideo) async {
    final callId = '${myName}_to_${other}_${DateTime.now().millisecondsSinceEpoch}';
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    final matches = await FirebaseFirestore.instance.collection('publicProfiles')
        .where('username', isEqualTo: other).limit(1).get();
    if (matches.docs.isEmpty) throw StateError('This contact has no verified account identity yet.');
    final otherUid = matches.docs.first.id;
    await FirebaseFirestore.instance.collection('calls').doc(callId).set({
      'caller': myName, 'callee': other, 'participants': [myName, other],
      'callerUid': me.uid, 'calleeUid': otherUid, 'participantUids': [me.uid, otherUid],
      'isVideo': isVideo, 'status': 'calling', 'createdAt': FieldValue.serverTimestamp(),
    });
    // Ring the caller while the other phone is being alerted.
    unawaited(playOutgoingRingback());
    if (!mounted) { await stopRingtone(); return; }
    Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(callId: callId, myName: myName, otherName: other, isCaller: true, isVideo: isVideo)));
  }
}

// ===== INCOMING CALL DIALOG - WITH RINGTONE =====
class IncomingCallDialog extends StatelessWidget {
  final String callId; final String caller; final String myName; final bool isVideo;
  final VoidCallback onAnswered; final VoidCallback onRejected;
  const IncomingCallDialog({super.key, required this.callId, required this.caller, required this.myName, required this.isVideo, required this.onAnswered, required this.onRejected});
  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF101010),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('HAMZA JANI', style: TextStyle(color: Colors.white70, letterSpacing: 2)),
            const SizedBox(height: 12),
            CircleAvatar(radius: 55, backgroundColor: Colors.white, child: Text(caller.isNotEmpty ? caller[0].toUpperCase() : '?', style: const TextStyle(fontSize: 40, color: Color(0xFFD4AF37)))),
            const SizedBox(height: 12),
            Text(caller, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold)),
            Text(isVideo ? 'Video Call...' : 'Voice Call...', style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 8),
            const Text('Incoming call ringtone', style: TextStyle(color: Color(0xFFD4AF37))),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                FloatingActionButton.large(backgroundColor: Colors.red, onPressed: () async {
                  onRejected();
                  await FirebaseFirestore.instance.collection('calls').doc(callId).set({'status': 'ended'}, SetOptions(merge: true));
                  Navigator.pop(context);
                }, child: const Icon(Icons.call_end, color: Colors.white)),
                FloatingActionButton.large(backgroundColor: const Color(0xFFD4AF37), onPressed: () async {
                  onAnswered();
                  Navigator.pop(context);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(callId: callId, myName: myName, otherName: caller, isCaller: false, isVideo: isVideo)));
                }, child: const Icon(Icons.call, color: Colors.black)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ===== CHAT =====
class ChatScreen extends StatefulWidget {
  final String myName; final String otherName;
  const ChatScreen({super.key, required this.myName, required this.otherName});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _msgCtrl = TextEditingController();
  final _picker = img.ImagePicker();
  final AudioRecorder _voiceRecorder = AudioRecorder();
  final AudioPlayer _voicePlayer = AudioPlayer();
  late final StreamSubscription<void> _voiceCompleteSubscription;
  bool _uploading = false;
  bool _isRecordingVoice = false;
  bool _voicePaused = false;
  String? _playingVoiceId;
  Map<String, dynamic>? _replyTo;
  String? _replyToId;

  @override
  void initState() {
    super.initState();
    _voiceCompleteSubscription = _voicePlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() { _playingVoiceId = null; _voicePaused = false; });
    });
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    _voiceCompleteSubscription.cancel();
    unawaited(_voicePlayer.dispose());
    unawaited(_voiceRecorder.dispose());
    super.dispose();
  }

  Future<void> _startVoiceRecording() async {
    if (_uploading || _isRecordingVoice) return;
    try {
      if (!await _voiceRecorder.hasPermission()) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Microphone permission is required to record a voice message.')),
        );
        return;
      }
      final path = p.join(Directory.systemTemp.path,
          'hamza_voice_${DateTime.now().microsecondsSinceEpoch}.m4a');
      await _voiceRecorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100),
        path: path,
      );
      if (mounted) setState(() => _isRecordingVoice = true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start recording: $e')),
      );
    }
  }

  Future<void> _stopAndSendVoice() async {
    if (!_isRecordingVoice) return;
    String? path;
    try {
      path = await _voiceRecorder.stop();
      if (mounted) setState(() { _isRecordingVoice = false; _uploading = true; });
      if (path == null || !await File(path).exists() || await File(path).length() == 0) {
        throw StateError('No voice recording was created.');
      }
      final url = await uploadToCloudinary(File(path), 'video');
      if (url == null) throw StateError('Voice upload failed. Please try again.');
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({
        'participants': [widget.myName, widget.otherName],
        'participantUids': [me.uid, otherUid],
        'lastMessage': 'Voice message',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await chatRef.collection('messages').add({
        'from': widget.myName,
        'to': widget.otherName,
        'senderUid': me.uid,
        'recipientUid': otherUid,
        'type': 'voice',
        'text': '',
        'url': url,
        'fileName': p.basename(path),
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send voice message: $e')),
      );
    } finally {
      if (path != null) {
        try { await File(path).delete(); } catch (_) {}
      }
      if (mounted) setState(() { _isRecordingVoice = false; _uploading = false; });
    }
  }

  Future<void> _toggleVoicePlayback(String messageId, String url) async {
    if (url.isEmpty) return;
    try {
      if (_playingVoiceId == messageId) {
        if (_voicePaused) {
          await _voicePlayer.resume();
          setState(() => _voicePaused = false);
        } else {
          await _voicePlayer.pause();
          setState(() => _voicePaused = true);
        }
        return;
      }
      await _voicePlayer.stop();
      setState(() { _playingVoiceId = messageId; _voicePaused = false; });
      await _voicePlayer.play(UrlSource(url));
    } catch (e) {
      if (mounted) {
        setState(() { _playingVoiceId = null; _voicePaused = false; });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not play voice message: $e')),
        );
      }
    }
  }

  String get chatId {
    final names = [widget.myName.trim().toLowerCase(), widget.otherName.trim().toLowerCase()]..sort();
    return '${names[0]}_${names[1]}';
  }

  Future<String> _resolveOtherUid() async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    // Existing chats already contain the trusted participant UIDs. Use them
    // so a contact who hides their phone number can still receive a call.
    final chat = await FirebaseFirestore.instance.collection('chats').doc(chatId).get();
    final participantUids = (chat.data()?['participantUids'] as List?)
        ?.map((value) => value.toString()).toList() ?? <String>[];
    final existingOtherUid = participantUids.firstWhere(
      (value) => value != me.uid,
      orElse: () => '',
    );
    if (existingOtherUid.isNotEmpty) return existingOtherUid;
    final matches = await FirebaseFirestore.instance.collection('publicProfiles')
        .where('username', isEqualTo: widget.otherName).limit(1).get();
    if (matches.docs.isEmpty) {
      throw StateError('This contact has no verified account identity yet.');
    }
    return matches.docs.first.id;
  }

  Future<void> _startChatCall(bool isVideo) async {
    final callId = '${widget.myName}_to_${widget.otherName}_${DateTime.now().millisecondsSinceEpoch}';
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      await FirebaseFirestore.instance.collection('calls').doc(callId).set({
        'caller': widget.myName,
        'callee': widget.otherName,
        'callerUid': me.uid,
        'calleeUid': otherUid,
        'participantUids': [me.uid, otherUid],
        'participants': [widget.myName, widget.otherName],
        'isVideo': isVideo,
        'status': 'calling',
        'createdAt': FieldValue.serverTimestamp(),
      });
      unawaited(playOutgoingRingback());
      if (!mounted) { await stopRingtone(); return; }
      await Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(
        callId: callId,
        myName: widget.myName,
        otherName: widget.otherName,
        isCaller: true,
        isVideo: isVideo,
      )));
    } catch (e) {
      await stopRingtone();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start call: $e')),
      );
    }
  }

  Future<void> _sendText() async {
    final t = _msgCtrl.text.trim();
    if (t.isEmpty) return;
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      final chatRef=FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({'participants':[widget.myName,widget.otherName],'participantUids':[me.uid,otherUid],'lastMessage':t,'lastSender':widget.myName,'lastSenderUid':me.uid,'updatedAt':FieldValue.serverTimestamp()},SetOptions(merge:true));
      await chatRef.collection('messages').add({'from':widget.myName,'to':widget.otherName,'senderUid':me.uid,'recipientUid':otherUid,'type':'text','text':t,'url':'','createdAt':FieldValue.serverTimestamp(),if (_replyTo != null) 'replyTo': _replyTo,'replyToId': _replyToId});
      if(mounted) setState(() { _msgCtrl.clear(); _replyTo = null; _replyToId = null; });
    } catch (e) {
      debugPrint('Message send failed for $chatId: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Message not sent: $e')),
        );
      }
    }
  }

  void _setReply(QueryDocumentSnapshot message) {
    final data = message.data() as Map<String, dynamic>;
    setState(() {
      _replyToId = message.id;
      _replyTo = {
        'from': data['from'] ?? 'User',
        'text': data['type'] == 'text' ? (data['text'] ?? '') : '[${data['type'] ?? 'message'}]',
      };
    });
  }

  Future<void> _translateMessage(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    final original = (data['text'] ?? '').toString().trim();
    if (original.isEmpty) return;
    try {
      final settings = await FirebaseFirestore.instance.collection('users').doc(widget.myName).get();
      final language = (settings.data()?['preferredLanguage'] ?? 'English').toString();
      final callable = FirebaseFunctions.instance.httpsCallable('translateMessage');
      final result = await callable.call({'text': original, 'targetLanguage': language});
      final response = result.data;
      final translated = response is Map ? (response['translation'] ?? '').toString() : '';
      if (translated.trim().isEmpty) throw StateError('No translation was returned.');
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF171717),
          title: Text('Translation • $language', style: const TextStyle(color: Color(0xFFD4AF37))),
          content: SingleChildScrollView(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Original', style: TextStyle(color: Colors.white54, fontSize: 12)),
              const SizedBox(height: 4),
              SelectableText(original),
              const Divider(height: 24),
              const Text('Translated message', style: TextStyle(color: Color(0xFFD4AF37), fontSize: 12)),
              const SizedBox(height: 4),
              SelectableText(translated, style: const TextStyle(fontSize: 16)),
            ],
          )),
          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CLOSE'))],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Translation is not ready: $e')),
      );
    }
  }

  Future<void> _forwardMessage(QueryDocumentSnapshot message) async {
    final controller = TextEditingController();
    final target = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Forward message'),
        content: TextField(controller: controller, decoration: const InputDecoration(labelText: 'Recipient username')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('FORWARD')),
        ],
      ),
    );
    controller.dispose();
    if (target == null || target.isEmpty || !mounted) return;
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final result = await FirebaseFirestore.instance.collection('publicProfiles')
          .where('username', isEqualTo: target).limit(1).get();
      if (result.docs.isEmpty) throw StateError('No Hamza Jani user found with that username.');
      final recipient = result.docs.first;
      if (recipient.id == me.uid) throw StateError('Choose another user.');
      final names = [widget.myName.trim().toLowerCase(), target.toLowerCase()]..sort();
      final destinationId = '${names[0]}_${names[1]}';
      final destination = FirebaseFirestore.instance.collection('chats').doc(destinationId);
      final data = message.data() as Map<String, dynamic>;
      final type = (data['type'] ?? 'text').toString();
      await destination.set({
        'participants': [widget.myName, target],
        'participantUids': [me.uid, recipient.id],
        'lastMessage': type == 'text' ? (data['text'] ?? '') : 'Forwarded ${type}',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await destination.collection('messages').add({
        'from': widget.myName,
        'to': target,
        'senderUid': me.uid,
        'recipientUid': recipient.id,
        'type': type,
        'text': data['text'] ?? '',
        'url': data['url'] ?? '',
        'fileName': data['fileName'] ?? '',
        'forwarded': true,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Message forwarded.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Forward failed: $e')));
    }
  }

  Future<void> _markMessageRead(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null || data['recipientUid'] != me.uid || data['readAt'] != null) return;
    try {
      await message.reference.update({'readAt': FieldValue.serverTimestamp()});
    } catch (e) {
      debugPrint('Read receipt update failed: $e');
    }
  }

  Future<void> _editMessage(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    if (data['senderUid'] != FirebaseAuth.instance.currentUser?.uid ||
        data['type'] != 'text') return;
    final controller = TextEditingController(text: (data['text'] ?? '').toString());
    final edited = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Edit message', style: TextStyle(color: Color(0xFFD4AF37))),
        content: TextField(controller: controller, autofocus: true, maxLines: 4),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('SAVE')),
        ],
      ),
    );
    controller.dispose();
    if (edited == null || edited.isEmpty || edited == data['text']) return;
    try {
      await message.reference.update({
        'text': edited,
        'editedAt': FieldValue.serverTimestamp(),
      });
      await FirebaseFirestore.instance.collection('chats').doc(chatId).set({
        'lastMessage': edited,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not edit message: $e')),
      );
    }
  }

  Future<void> _deleteMessage(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    if (data['senderUid'] != FirebaseAuth.instance.currentUser?.uid) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Delete message?'),
        content: const Text('This removes the message for everyone in this chat.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('DELETE')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await message.reference.delete();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete message: $e')),
      );
    }
  }

  Future<void> _pickAndSend(String kind) async {
    if (kind != 'image' && kind != 'video') return;
    final img.XFile? file = kind == 'image'
        ? await _picker.pickImage(source: img.ImageSource.gallery, imageQuality: 70)
        : await _picker.pickVideo(source: img.ImageSource.gallery);
    if (file == null || !mounted) return;

    setState(() => _uploading = true);
    try {
      final url = await uploadToCloudinary(File(file.path), kind);
      if (url == null) throw StateError('Upload failed - please try again.');

      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      final label = kind == 'image' ? 'Photo' : 'Video';
      await chatRef.set({
        'participants': [widget.myName, widget.otherName],
        'participantUids': [me.uid, otherUid],
        'lastMessage': label,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await chatRef.collection('messages').add({
        'from': widget.myName,
        'to': widget.otherName,
        'senderUid': me.uid,
        'recipientUid': otherUid,
        'type': kind,
        'text': '',
        'url': url,
        'fileName': p.basename(file.path),
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not send $kind: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.otherName),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
        actions: [
          IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call), onPressed: () => _startChatCall(false)),
          IconButton(tooltip: 'Video call', icon: const Icon(Icons.videocam), onPressed: () => _startChatCall(true)),
        ],
      ),
      body: Column(
        children: [
          if (_uploading) const LinearProgressIndicator(color: Color(0xFFD4AF37)),
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('chats').doc(chatId).collection('messages').snapshots(),
              builder: (c, s) {
                if (s.hasError) return Center(child: Padding(padding: const EdgeInsets.all(20), child: Text('Cannot load messages from Firebase: ${s.error}', textAlign: TextAlign.center)));
                if (s.connectionState == ConnectionState.waiting && !s.hasData) return const Center(child: CircularProgressIndicator());
                final msgs = List<QueryDocumentSnapshot>.from(s.data!.docs)
                  ..sort((a, b) {
                    final aTime = (a.data() as Map<String, dynamic>)['createdAt'] as Timestamp?;
                    final bTime = (b.data() as Map<String, dynamic>)['createdAt'] as Timestamp?;
                    if (aTime == null && bTime == null) return 0;
                    if (aTime == null) return -1;
                    if (bTime == null) return 1;
                    return aTime.compareTo(bTime);
                  });
                for (final message in msgs) { unawaited(_markMessageRead(message)); }
                return ListView.builder(
                  itemCount: msgs.length,
                  itemBuilder: (c, i) {
                    final m = msgs[i];
                    final mine = m['from'] == widget.myName;
                    final type = m['type'] ?? 'text';
                    return Align(
                      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: mine ? const Color(0xFF332A16) : const Color(0xFF242424), border: Border.all(color: mine ? const Color(0xFFD4AF37) : Colors.white12), borderRadius: BorderRadius.circular(14)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (m['replyTo'] is Map) Container(margin: const EdgeInsets.only(bottom: 5), padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: Colors.black26, border: const Border(left: BorderSide(color: Color(0xFFD4AF37), width: 3))), child: Text('Reply to ${m['replyTo']['from']}: ${m['replyTo']['text']}', style: const TextStyle(fontSize: 11, color: Colors.white70))),
                            if (type == 'text') Text(m['text'] ?? ''),
                            if (type == 'image') ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(m['url'] ?? '', width: 200, errorBuilder: (_, __, ___) => const Text('Image'))),
                            if (type == 'video') Text('🎥 Video: ${m['fileName'] ?? ''}\n${m['url'] ?? ''}', style: const TextStyle(fontSize: 12)),
                            if (type == 'voice') Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(_playingVoiceId == m.id && !_voicePaused ? Icons.pause_circle_filled : Icons.play_circle_fill, color: const Color(0xFFD4AF37), size: 32),
                                  onPressed: () => _toggleVoicePlayback(m.id, (m['url'] ?? '').toString()),
                                ),
                                const Text('Voice message'),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(mine ? 'You' : widget.otherName, style: const TextStyle(fontSize: 10, color: Colors.grey)),
                                if (mine && m['readAt'] != null) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.done_all, size: 13, color: Color(0xFF4FC3F7))),
                                if (m['forwarded'] == true) const Padding(padding: EdgeInsets.only(left: 5), child: Text('Forwarded', style: TextStyle(fontSize: 9, color: Colors.white54))),
                                if (m['editedAt'] != null) const Padding(
                                  padding: EdgeInsets.only(left: 6),
                                  child: Text('edited', style: TextStyle(fontSize: 9, color: Colors.white54)),
                                ),
                                PopupMenuButton<String>(
                                  padding: EdgeInsets.zero,
                                  iconSize: 18,
                                  onSelected: (action) {
                                    if (action == 'reply') _setReply(m);
                                    if (action == 'forward') _forwardMessage(m);
                                    if (action == 'translate') _translateMessage(m);
                                    if (action == 'edit') _editMessage(m);
                                    if (action == 'delete') _deleteMessage(m);
                                  },
                                  itemBuilder: (_) => [
                                    const PopupMenuItem(value: 'reply', child: Text('Reply')),
                                    const PopupMenuItem(value: 'forward', child: Text('Forward')),
                                    if (type == 'text') const PopupMenuItem(value: 'translate', child: Text('Translate')),
                                    if (mine && type == 'text') const PopupMenuItem(value: 'edit', child: Text('Edit')),
                                    if (mine) const PopupMenuItem(value: 'delete', child: Text('Delete')),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  IconButton(tooltip: 'Send photo', icon: const Icon(Icons.photo, color: Color(0xFFD4AF37)), onPressed: _uploading ? null : () => _pickAndSend('image')),
                  IconButton(tooltip: 'Send video', icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)), onPressed: _uploading ? null : () => _pickAndSend('video')),
                  IconButton(
                    tooltip: _isRecordingVoice ? 'Stop and send voice message' : 'Record voice message',
                    icon: Icon(_isRecordingVoice ? Icons.stop_circle : Icons.mic,
                        color: _isRecordingVoice ? Colors.redAccent : const Color(0xFFD4AF37)),
                    onPressed: _uploading ? null : (_isRecordingVoice ? _stopAndSendVoice : _startVoiceRecording),
                  ),
                                    Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (_replyTo != null) Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: const BoxDecoration(color: Color(0xFF332A16), border: Border(left: BorderSide(color: Color(0xFFD4AF37), width: 3))), child: Row(children: [Expanded(child: Text('Replying to ${_replyTo!['from']}: ${_replyTo!['text']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11))), IconButton(icon: const Icon(Icons.close, size: 16), onPressed: () => setState(() { _replyTo = null; _replyToId = null; }))])),
                    TextField(controller: _msgCtrl, enabled: !_isRecordingVoice, decoration: InputDecoration(hintText: _isRecordingVoice ? 'Recording voice message...' : 'Message...', border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)))),
                  ])),
                  const SizedBox(width: 6),
                  CircleAvatar(backgroundColor: const Color(0xFFD4AF37), child: IconButton(icon: const Icon(Icons.send, color: Colors.black), onPressed: _sendText)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ===== HAMZA AI ASSISTANT =====
class HamzaAIChatScreen extends StatefulWidget {
  const HamzaAIChatScreen({super.key});
  @override State<HamzaAIChatScreen> createState() => _HamzaAIChatScreenState();
}
class _HamzaAIChatScreenState extends State<HamzaAIChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final List<Map<String, String>> _messages = [];
  bool _sending = false;

  @override
  void dispose() { _controller.dispose(); _scrollController.dispose(); super.dispose(); }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(_scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _sendMessage() async {
    final prompt = _controller.text.trim();
    if (prompt.isEmpty || _sending) return;
    final previous = _messages.length > 10
        ? _messages.sublist(_messages.length - 10)
        : List<Map<String, String>>.from(_messages);
    final history = previous.map((item) => {
      'role': item['role'] == 'assistant' ? 'model' : 'user',
      'text': item['text'] ?? '',
    }).toList();
    _controller.clear();
    setState(() { _messages.add({'role': 'user', 'text': prompt}); _sending = true; });
    _scrollToBottom();
    try {
      final callable = FirebaseFunctions.instance.httpsCallable('askHamzaAI');
      final result = await callable.call({'message': prompt, 'history': history});
      final data = result.data;
      final reply = data is Map ? (data['reply'] ?? '').toString() : '';
      if (reply.trim().isEmpty) throw StateError('Hamza AI returned an empty answer.');
      if (!mounted) return;
      setState(() => _messages.add({'role': 'assistant', 'text': reply}));
    } catch (e) {
      if (mounted) setState(() => _messages.add({
        'role': 'assistant',
        'text': 'Hamza AI is not ready yet. The app administrator may need to configure its secure AI service. Details: $e',
      }));
    } finally {
      if (mounted) { setState(() => _sending = false); _scrollToBottom(); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(title: const Text('Hamza AI', style: TextStyle(color: Color(0xFFD4AF37))), backgroundColor: const Color(0xFF101010)),
      body: Column(children: [
        Expanded(
          child: _messages.isEmpty
            ? const Center(child: Padding(
                padding: EdgeInsets.all(28),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.auto_awesome, color: Color(0xFFD4AF37), size: 54),
                  SizedBox(height: 14),
                  Text('Hello! I’m Hamza AI.', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                  SizedBox(height: 8),
                  Text('Ask a question to get started.', style: TextStyle(color: Colors.white60)),
                ]),
              ))
            : ListView.builder(
                controller: _scrollController, padding: const EdgeInsets.all(14),
                itemCount: _messages.length + (_sending ? 1 : 0),
                itemBuilder: (context, index) {
                  if (_sending && index == _messages.length) {
                    return const Align(alignment: Alignment.centerLeft, child: Padding(
                      padding: EdgeInsets.all(12), child: Text('Hamza AI is thinking…', style: TextStyle(color: Color(0xFFD4AF37))),
                    ));
                  }
                  final item = _messages[index];
                  final mine = item['role'] == 'user';
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 320),
                      margin: const EdgeInsets.symmetric(vertical: 5),
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: mine ? const Color(0xFF332A16) : const Color(0xFF202020),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: mine ? const Color(0xFF8A6D1D) : const Color(0xFF333333)),
                      ),
                      child: SelectableText(item['text'] ?? ''),
                    ),
                  );
                },
              ),
        ),
        SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
          child: Row(children: [
            Expanded(child: TextField(
              controller: _controller, minLines: 1, maxLines: 4,
              textInputAction: TextInputAction.send, onSubmitted: (_) => _sendMessage(),
              decoration: InputDecoration(
                hintText: 'Ask Hamza AI…', filled: true, fillColor: const Color(0xFF171717),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
              ),
            )),
            const SizedBox(width: 8),
            CircleAvatar(backgroundColor: const Color(0xFFD4AF37), child: IconButton(
              onPressed: _sending ? null : _sendMessage,
              icon: const Icon(Icons.send, color: Colors.black),
            )),
          ]),
        )),
      ]),
    );
  }
}

// ===== PROFILE =====
class ProfileScreen extends StatefulWidget{final String myName;const ProfileScreen({super.key,required this.myName});@override State<ProfileScreen> createState()=>_ProfileScreenState();}
class _ProfileScreenState extends State<ProfileScreen>{
 final _name=TextEditingController();final _picker=img.ImagePicker();bool _loading=true,_discoverable=true;String? _photo,_phone;
 DocumentReference<Map<String,dynamic>> get _ref=>FirebaseFirestore.instance.collection('users').doc(widget.myName);
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final d=(await _ref.get()).data()??{};_name.text=(d['displayName']??d['username']??widget.myName).toString();_photo=d['photoUrl']?.toString();_phone=d['phoneNumber']?.toString()??FirebaseAuth.instance.currentUser?.phoneNumber;_discoverable=d['discoverableByPhone']!=false;if(mounted)setState(()=>_loading=false);}
 Future<void> _save() async {
  final n = _name.text.trim();
  if (n.isEmpty) return;
  await _ref.set({
   'displayName': n,
   'displayNameLower': n.toLowerCase(),
   'discoverableByPhone': _discoverable,
   if (_phone != null) 'phoneNumber': _phone,
   if (_phone != null) 'phoneSearch': _phone!.replaceAll(RegExp(r'[^0-9]'), ''),
  }, SetOptions(merge: true));
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw StateError('Please sign in again.');
  final isPhoneUsername = widget.myName.startsWith('+') && RegExp(r'^\+[1-9][0-9]{7,14}.hasMatch(widget.myName) && widget.myName.length <= 16;
  final publicUsername = isPhoneUsername && !_discoverable ? 'user_' + user.uid.substring(0, 8) : widget.myName;
  await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({
   'uid': user.uid,
   'username': publicUsername,
   'displayName': n,
   'photoUrl': _photo,
   'discoverableByPhone': _discoverable,
   'online': true,
   if (_discoverable && _phone != null) 'phoneNumber': _phone,
   if (_discoverable && _phone != null) 'phoneSearch': _phone!.replaceAll(RegExp(r'[^0-9]'), ''),
   if (!_discoverable) 'phoneNumber': FieldValue.delete(),
   if (!_discoverable) 'phoneSearch': FieldValue.delete(),
  }, SetOptions(merge: true));
  if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile saved')));
 }
 Future<void> _changePhoto()async{final f=await _picker.pickImage(source:img.ImageSource.gallery,imageQuality:75);if(f==null)return;setState(()=>_loading=true);try{final u=await uploadToCloudinary(File(f.path),'image');if(u==null)throw StateError('Upload failed');await _ref.set({'photoUrl':u},SetOptions(merge:true));
  await FirebaseFirestore.instance.collection('publicProfiles').doc(FirebaseAuth.instance.currentUser!.uid).set({'photoUrl':u},SetOptions(merge:true));_photo=u;}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}if(mounted)setState(()=>_loading=false);}
 @override void dispose(){_name.dispose();super.dispose();}
 @override Widget build(BuildContext context){if(_loading)return const Center(child:CircularProgressIndicator());return ListView(padding:const EdgeInsets.all(22),children:[
  Center(child:GestureDetector(onTap:_changePhoto,child:CircleAvatar(radius:54,backgroundImage:_photo==null?null:NetworkImage(_photo!),child:_photo==null?const Icon(Icons.person,size:48):null))),
  const SizedBox(height:20),TextField(controller:_name,decoration:const InputDecoration(labelText:'Your name',border:OutlineInputBorder())),
  ListTile(leading:const Icon(Icons.phone),title:const Text('Verified phone'),subtitle:Text(_phone??'Not linked')),
  SwitchListTile(title:const Text('Allow people to find me by phone'),value:_discoverable,onChanged:(v)=>setState(()=>_discoverable=v)),
  ElevatedButton(onPressed:_save,child:const Text('SAVE PROFILE')),
 ]);}
}

// ===== STATUS: TEXT OR PHOTO, EXPIRES AFTER 24 HOURS =====
class StatusScreen extends StatefulWidget{final String myName;const StatusScreen({super.key,required this.myName});@override State<StatusScreen> createState()=>_StatusScreenState();}
class _StatusScreenState extends State<StatusScreen>{
 final _picker=img.ImagePicker();bool _uploading=false;
 Future<void> _save(String type,{String text='',String? url})async{final u=(await FirebaseFirestore.instance.collection('users').doc(widget.myName).get()).data()??{};final user=FirebaseAuth.instance.currentUser;if(user==null)throw StateError('Please sign in again.');final now=DateTime.now();await FirebaseFirestore.instance.collection('statuses').add({'owner':widget.myName,'ownerUid':user.uid,'displayName':u['displayName']??widget.myName,'photoUrl':u['photoUrl'],'type':type,'text':text,'mediaUrl':url,'createdAt':Timestamp.fromDate(now),'expiresAt':Timestamp.fromDate(now.add(const Duration(hours:24)))});}
 Future<void> _textStatus()async{final c=TextEditingController();final v=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Share text status'),content:TextField(controller:c,maxLength:500,maxLines:4,decoration:const InputDecoration(hintText:'What is happening?')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('CANCEL')),ElevatedButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('SHARE'))]));c.dispose();if(v!=null&&v.isNotEmpty){try{await _save('text',text:v);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}}}
 Future<void> _photoStatus()async{final f=await _picker.pickImage(source:img.ImageSource.gallery,imageQuality:80);if(f==null)return;setState(()=>_uploading=true);try{final u=await uploadToCloudinary(File(f.path),'image');if(u==null)throw StateError('Upload failed');await _save('image',url:u);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}finally{if(mounted)setState(()=>_uploading=false);}}
 @override Widget build(BuildContext context)=>Column(children:[
  Padding(padding:const EdgeInsets.all(12),child:Row(children:[Expanded(child:OutlinedButton.icon(onPressed:_uploading?null:_textStatus,icon:const Icon(Icons.edit),label:const Text('Text status'))),const SizedBox(width:8),Expanded(child:ElevatedButton.icon(onPressed:_uploading?null:_photoStatus,icon:const Icon(Icons.photo),label:Text(_uploading?'Uploading':'Photo status')))])),
  Expanded(child:StreamBuilder<QuerySnapshot>(stream:FirebaseFirestore.instance.collection('statuses').where('expiresAt',isGreaterThan:Timestamp.now()).snapshots(),builder:(context,s){
   if(s.hasError)return Center(child:Text('Status error: ${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());
   final docs=s.data!.docs.toList()..sort((a,b){final x=(a.data() as Map<String,dynamic>)['createdAt'] as Timestamp?,y=(b.data() as Map<String,dynamic>)['createdAt'] as Timestamp?;if(x==null&&y==null)return 0;if(x==null)return 1;if(y==null)return -1;return y.compareTo(x);});
   if(docs.isEmpty)return const Center(child:Text('No status yet. Share your first update.'));
   return ListView.builder(itemCount:docs.length,itemBuilder:(context,i){final d=docs[i].data() as Map<String,dynamic>;final n=(d['displayName']??d['owner']??'User').toString();final p=d['photoUrl']?.toString();final t=d['createdAt'] as Timestamp?;final age=t==null?'':DateTime.now().difference(t.toDate()).inHours.toString()+'h ago';
    return ListTile(leading:CircleAvatar(backgroundImage:p==null||p.isEmpty?null:NetworkImage(p),child:p==null||p.isEmpty?Text(n.isNotEmpty?n[0].toUpperCase():'?'):null),title:Text(d['owner']==widget.myName?'My status':n),subtitle:Text(d['type']=='image'?'Photo • $age':'${d['text']??''} • $age',maxLines:1,overflow:TextOverflow.ellipsis),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>StatusViewer(data:d))));
   });
  })),
 ]);}
class StatusViewer extends StatelessWidget{final Map<String,dynamic> data;const StatusViewer({super.key,required this.data});@override Widget build(BuildContext context){final image=data['type']=='image';return Scaffold(backgroundColor:Colors.black,appBar:AppBar(backgroundColor:Colors.black,foregroundColor:Colors.white,title:Text((data['displayName']??'Status').toString())),body:Center(child:image?InteractiveViewer(child:Image.network((data['mediaUrl']??'').toString(),fit:BoxFit.contain)):Padding(padding:const EdgeInsets.all(24),child:Text((data['text']??'').toString(),textAlign:TextAlign.center,style:const TextStyle(color:Colors.white,fontSize:26)))));}}
// ===== CALL SCREEN =====
class CallScreen extends StatefulWidget {
  final String callId; final String myName; final String otherName; final bool isCaller; final bool isVideo;
  const CallScreen({super.key, required this.callId, required this.myName, required this.otherName, required this.isCaller, required this.isVideo});
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  RTCPeerConnection? _pc;
  final _local = RTCVideoRenderer();
  final _remote = RTCVideoRenderer();
  MediaStream? _localStream;
  bool _muted = false; bool _speaker = false; bool _connected = false; bool _front = true;
  bool _localVideoExpanded = false;
  String _callStatus = 'Starting call...';
  StreamSubscription? _callSub; StreamSubscription? _candSub;
  Timer? _callTimeout;
  bool _remoteDescriptionReady = false;
  bool _handlingOffer = false;
  bool _handlingAnswer = false;
  bool _ending = false;
  final List<RTCIceCandidate> _pendingCandidates = [];

  @override
  void initState() {
    super.initState();
    _callTimeout = Timer(const Duration(seconds: 45), () async {
      if (!_connected && mounted) {
        try {
          await FirebaseFirestore.instance.collection('calls').doc(widget.callId)
              .set({'status': 'missed', 'endedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
        } catch (e) { debugPrint('Call timeout update failed: $e'); }
        _endLocal();
      }
    });
    _init();
  }

  Future<void> _init() async {
    try {
    if (mounted) setState(() => _callStatus = 'Preparing call...');
    await _local.initialize(); await _remote.initialize();
    // Start calls on the private earpiece; the in-call button can switch to loudspeaker.
    await Helper.setSpeakerphoneOn(false);
    _localStream = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': widget.isVideo ? {'facingMode': 'user'} : false});
    _local.srcObject = _localStream;
    final iceServers = await _loadIceServers();
    _pc = await createPeerConnection({
      'iceServers': iceServers,
      // Gather candidates early so direct peer-to-peer paths can be tested
      // quickly while TURN remains optional.
      'iceCandidatePoolSize': 10,
    });
    _pc!.onTrack = (e) {
      debugPrint('WebRTC remote track received: ${e.track.kind}, streams=${e.streams.length}');
      if (e.streams.isNotEmpty && mounted) {
        setState(() => _remote.srcObject = e.streams[0]);
      }
    };
    _pc!.onIceConnectionState = (state) {
      debugPrint('WebRTC ICE connection state: $state');
      if (!mounted) return;
      final label = state.toString().split('.').last;
      if (label.toLowerCase().contains('failed')) {
        setState(() => _callStatus = 'Direct network path failed. This network may require a TURN relay.');
      } else if (label.toLowerCase().contains('checking')) {
        setState(() => _callStatus = 'Checking network path...');
      } else if (label.toLowerCase().contains('connected') || label.toLowerCase().contains('completed')) {
        setState(() => _callStatus = 'Network path established; waiting for media...');
      }
    };
    _pc!.onIceCandidate = (c) async {
      if (c.candidate == null) return;
      try {
        await FirebaseFirestore.instance.collection('calls').doc(widget.callId).collection('candidates').add({
          'from': widget.myName,
          'fromUid': FirebaseAuth.instance.currentUser?.uid,
          'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex,
        });
      } catch (e) { debugPrint('Saving ICE candidate failed: $e'); }
    };
    _pc!.onConnectionState = (state) {
      if (!mounted) return;
      debugPrint('WebRTC peer connection state: $state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _callTimeout?.cancel();
        unawaited(stopRingtone());
        setState(() { _connected = true; _callStatus = 'Connected'; });
        unawaited(FirebaseFirestore.instance.collection('calls').doc(widget.callId)
            .set({'status': 'connected', 'connectedAt': FieldValue.serverTimestamp()},
                SetOptions(merge: true))
            .catchError((Object e) => debugPrint('Updating connected call status failed: $e')));
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnecting) {
        setState(() => _callStatus = 'Connecting audio and video...');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        setState(() => _callStatus = 'Connection failed. This network may require a TURN relay.');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        setState(() => _callStatus = 'Reconnecting...');
      }
    };
    // Wait for every local audio/video track to be attached before creating SDP.
    // Creating the offer too early can negotiate a call with no media tracks.
    for (final track in _localStream!.getTracks()) {
      await _pc!.addTrack(track, _localStream!);
    }
    if (widget.isCaller) {
      var offer = await _pc!.createOffer();
      await _pc!.setLocalDescription(offer);
      await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set({'offer': offer.toMap()}, SetOptions(merge: true));
    }
    _callSub = FirebaseFirestore.instance.collection('calls').doc(widget.callId).snapshots().listen((doc) async {
      if (!doc.exists) return;
      var d = doc.data()!;
      if (widget.isCaller && ['accepted','connected','ended','missed','rejected'].contains(d['status'])) unawaited(stopRingtone());
      if (d['status'] == 'ended' || d['status'] == 'missed' || d['status'] == 'rejected') { _endLocal(); return; }
      if (!widget.isCaller && d['offer'] != null && !_handlingOffer && !_remoteDescriptionReady) {
        _handlingOffer = true;
        try {
          await _pc!.setRemoteDescription(RTCSessionDescription(d['offer']['sdp'], d['offer']['type']));
          _remoteDescriptionReady = true;
          await _flushPendingCandidates();
          final answer = await _pc!.createAnswer();
          await _pc!.setLocalDescription(answer);
          await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set(
            {'answer': answer.toMap(), 'status': 'accepted'}, SetOptions(merge: true));
        } finally {
          _handlingOffer = false;
        }
      }
      if (widget.isCaller && d['answer'] != null && !_handlingAnswer && !_remoteDescriptionReady) {
        _handlingAnswer = true;
        try {
          await _pc!.setRemoteDescription(RTCSessionDescription(d['answer']['sdp'], d['answer']['type']));
          _remoteDescriptionReady = true;
          await _flushPendingCandidates();
        } finally {
          _handlingAnswer = false;
        }
      }
    }, onError: (e) { debugPrint('Call signaling listener failed: $e'); if (mounted) _endCall(); });
    _candSub = FirebaseFirestore.instance.collection('calls').doc(widget.callId).collection('candidates').snapshots().listen((snap) {
      for (var doc in snap.docChanges) {
        if (doc.type == DocumentChangeType.added) {
          var cd = doc.doc.data()!;
          final myUid = FirebaseAuth.instance.currentUser?.uid;
          final isOtherUser = cd['fromUid'] != null && myUid != null
              ? cd['fromUid'] != myUid
              : cd['from'] != widget.myName;
          if (isOtherUser && cd['candidate'] != null) {
            final candidate = RTCIceCandidate(
              cd['candidate'] as String?,
              cd['sdpMid'] as String?,
              (cd['sdpMLineIndex'] as num?)?.toInt(),
            );
            if (_remoteDescriptionReady) {
              _pc!.addCandidate(candidate).catchError((e) => debugPrint('Adding ICE candidate failed: $e'));
            } else {
              _pendingCandidates.add(candidate);
            }
          }
        }
      }
    }, onError: (e) {
      debugPrint('ICE candidate listener failed: $e');
      if (mounted) setState(() => _callStatus = 'Could not receive network candidates');
    });
    } catch (e, st) {
      debugPrint('Call setup failed: $e\\n$st');
      if (mounted) setState(() => _callStatus = 'Call setup failed: $e');
    }
  }

  // Public STUN fallback improves direct peer-to-peer discovery without
  // requiring billing or exposing any relay credentials in the mobile app.
  // STUN cannot relay media; some restrictive networks still require TURN.
  List<Map<String, dynamic>> _directIceServers() => [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {'urls': 'stun:stun2.l.google.com:19302'},
    {'urls': 'stun:stun3.l.google.com:19302'},
    {'urls': 'stun:stun4.l.google.com:19302'},
  ];

  // Fetch short-lived TURN credentials from our authenticated Worker.
  // The Cloudflare API secret must never be embedded in this mobile app.
  Future<List<Map<String, dynamic>>> _loadIceServers() async {
    const endpoint = String.fromEnvironment('TURN_CONFIG_URL');
    if (endpoint.isEmpty) {
      _callStatus = 'Trying a direct connection (TURN not set up)';
      debugPrint('TURN_CONFIG_URL is empty; trying multiple STUN servers. Some restrictive networks still require TURN.');
      return _directIceServers();
    }
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('You must be signed in to place a call');
      final token = await user.getIdToken();
      final response = await http.post(
        Uri.parse(endpoint),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw HttpException('TURN service returned ${response.statusCode}');
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final servers = body['iceServers'];
      if (servers is! List || servers.isEmpty) {
        throw const FormatException('TURN service returned no ICE servers');
      }
      _callStatus = 'Connecting securely...';
      return servers.map((server) => Map<String, dynamic>.from(server as Map)).toList();
    } catch (e) {
      debugPrint('TURN credentials unavailable: $e');
      _callStatus = 'TURN unavailable — trying direct connection';
      return _directIceServers();
    }
  }

  Future<void> _flushPendingCandidates() async {
    final pending = List<RTCIceCandidate>.from(_pendingCandidates);
    _pendingCandidates.clear();
    for (final candidate in pending) {
      try { await _pc?.addCandidate(candidate); }
      catch (e) { debugPrint('Queued ICE candidate failed: $e'); }
    }
  }

  Future<void> _toggleMute() async {
    _localStream?.getAudioTracks().forEach((t) => t.enabled = _muted);
    setState(() => _muted = !_muted);
  }
  Future<void> _toggleSpeaker() async {
    final nextSpeakerState = !_speaker;
    try {
      await Helper.setSpeakerphoneOn(nextSpeakerState);
      if (mounted) setState(() => _speaker = nextSpeakerState);
    } catch (e) {
      debugPrint('Changing call audio output failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not change audio output: $e')),
        );
      }
    }
  }
  Future<void> _switchCamera() async {
    try {
      final tracks = _localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
      if (tracks.isEmpty) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera is not available in this call')),
        );
        return;
      }
      await Helper.switchCamera(tracks.first);
      if (mounted) setState(() => _front = !_front);
    } catch (e) {
      debugPrint('Camera switch failed: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not switch camera: $e')),
      );
    }
  }
  Future<void> _endCall() async {
    await stopRingtone();
    await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set({'status': 'ended'}, SetOptions(merge: true));
    _endLocal();
  }
  void _endLocal() async {
    if (_ending) return;
    _ending = true;
    await stopRingtone();
    _callTimeout?.cancel();
    await _callSub?.cancel(); await _candSub?.cancel();
    await _pc?.close(); await _localStream?.dispose();
    _local.dispose(); _remote.dispose();
    if (mounted && Navigator.of(context).canPop()) Navigator.pop(context);
  }
  @override
  void dispose() {
    _callTimeout?.cancel();
    _callSub?.cancel(); _candSub?.cancel();
    _pc?.close(); _localStream?.dispose(); _local.dispose(); _remote.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            if (widget.isVideo)
              Positioned.fill(
                child: GestureDetector(
                  onTap: () => setState(() => _localVideoExpanded = !_localVideoExpanded),
                  child: RTCVideoView(
                    _localVideoExpanded ? _local : _remote,
                    mirror: _localVideoExpanded ? _front : false,
                  ),
                ),
              )
            else
              Positioned.fill(
                child: Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  CircleAvatar(radius: 60, child: Text(widget.otherName[0].toUpperCase(), style: const TextStyle(fontSize: 40))),
                  const SizedBox(height: 16),
                  Text(widget.otherName, style: const TextStyle(color: Colors.white, fontSize: 24)),
                  Text(_callStatus, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                ])),
              ),
            if (widget.isVideo)
              Positioned(
                top: 16, right: 16, width: 120, height: 170,
                child: GestureDetector(
                  onTap: () => setState(() => _localVideoExpanded = !_localVideoExpanded),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        RTCVideoView(
                          _localVideoExpanded ? _remote : _local,
                          mirror: _localVideoExpanded ? false : _front,
                        ),
                        Positioned(
                          right: 6, bottom: 6,
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Icon(Icons.swap_horiz, color: Colors.white, size: 18),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (widget.isVideo) Positioned(
              top: 16, left: 16, right: 150,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                child: Text(_callStatus, style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),
            Positioned(bottom: 30, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              FloatingActionButton(backgroundColor: _muted ? Colors.white : Colors.grey.shade800, onPressed: _toggleMute, child: Icon(_muted ? Icons.mic_off : Icons.mic, color: _muted ? Colors.black : Colors.white)),
              FloatingActionButton(backgroundColor: _speaker ? Colors.white : Colors.grey.shade800, onPressed: _toggleSpeaker, child: Icon(Icons.volume_up, color: _speaker ? Colors.black : Colors.white)),
              if (widget.isVideo) FloatingActionButton(backgroundColor: Colors.grey.shade800, onPressed: _switchCamera, child: const Icon(Icons.switch_camera, color: Colors.white)),
              FloatingActionButton(backgroundColor: Colors.red, onPressed: _endCall, child: const Icon(Icons.call_end, color: Colors.white)),
            ])),
          ],
        ),
      ),
    );
  }
}
).hasMatch(email)) {
      setState(() => _message = 'Enter a valid email address.');
      return;
    }
    if (password.length < 8) {
      setState(() => _message = 'Password must be at least 8 characters.');
      return;
    }

    setState(() { _busy = true; _message = 'Creating your account…'; });
    User? newUser;
    try {
      final credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      newUser = credential.user;
      if (newUser == null) throw StateError('Firebase did not return a user.');
      await newUser.updateDisplayName(username);

      // Keep registration details private until the user verifies their email.
      // No username claim or public profile is created at this stage.
      await FirebaseFirestore.instance.collection('privateUsers').doc(newUser.uid).set({
        'email': email,
        'pendingUsername': username,
        'pendingDisplayName': displayName,
        'pendingEmailVerification': true,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      await newUser.sendEmailVerification();
      if (mounted) {
        setState(() => _message = 'Account started. Check your email and tap the verification link. Your profile will be published after verification.');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() => _message = e.code == 'email-already-in-use'
          ? 'This email already has an account. Please log in.'
          : (e.message ?? 'Could not create account.'));
      }
    } catch (e) {
      if (newUser != null) {
        try {
          await FirebaseFirestore.instance.collection('privateUsers').doc(newUser.uid).delete();
          await newUser.delete();
        } catch (_) {
          await FirebaseAuth.instance.signOut();
        }
      }
      if (mounted) setState(() => _message = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loginWithEmail() async {
    final email = _email.text.trim().toLowerCase(), password = _password.text;
    if (email.isEmpty || password.isEmpty) { setState(() => _message = 'Enter your email and password.'); return; }
    setState(() { _busy = true; _message = 'Signing in…'; });
    try {
      final result = await FirebaseAuth.instance.signInWithEmailAndPassword(email: email, password: password);
      final user = result.user!;
      final profile = await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).get();
      final username = (profile.data()?['username'] ?? user.displayName ?? '').toString().trim().toLowerCase();
      if (username.isNotEmpty) {
        await user.updateDisplayName(username);
        await FirebaseFirestore.instance.collection('users').doc(username).set({'uid': user.uid, 'username': username, 'online': true}, SetOptions(merge: true));
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'Login failed.');
    } catch (e) {
      if (mounted) setState(() => _message = 'Could not load your profile: $e');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _legacyLogin() async {
    final name = _legacyUsername.text.trim().toLowerCase(), password = _password.text;
    if (name.isEmpty || password.isEmpty) { setState(() => _message = 'Enter your old username and password.'); return; }
    setState(() { _busy = true; _message = 'Signing in…'; });
    try {
      final result = await FirebaseAuth.instance.signInWithEmailAndPassword(email: '$name@hamzajani.app', password: password);
      final user = result.user!;
      await user.updateDisplayName(name);
      await FirebaseFirestore.instance.collection('users').doc(name).set({'username': name, 'uid': user.uid, 'online': true}, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({'uid': user.uid, 'username': name, 'displayName': name, 'displayNameLower': name, 'online': true, 'discoverableByPhone': false}, SetOptions(merge: true));
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'Login failed.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _savePhone(User user) async {
    final number = user.phoneNumber;
    if (number == null || number.isEmpty) throw StateError('Verified phone number missing.');
    final ref = FirebaseFirestore.instance.collection('users').doc(number);
    final old = await ref.get();
    final data = old.data() ?? {};
    await ref.set({'username': number, 'phoneNumber': number, 'phoneSearch': number.replaceAll(RegExp(r'[^0-9]'), ''), 'uid': user.uid, 'displayName': data['displayName'] ?? 'New User', 'discoverableByPhone': data['discoverableByPhone'] != false, if (!old.exists) 'createdAt': FieldValue.serverTimestamp(), 'online': true}, SetOptions(merge: true));
    final discoverable = data['discoverableByPhone'] != false;
    final publicUsername = discoverable ? number : 'user_' + user.uid.substring(0, 8);
    await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({
      'uid': user.uid, 'username': publicUsername, 'displayName': data['displayName'] ?? 'New User',
      'displayNameLower': (data['displayName'] ?? 'New User').toString().toLowerCase(),
      'discoverableByPhone': discoverable, 'online': true,
      if (discoverable) ...{'phoneNumber': number, 'phoneSearch': number.replaceAll(RegExp(r'[^0-9]'), '')},
      if (!discoverable) 'phoneNumber': FieldValue.delete(), if (!discoverable) 'phoneSearch': FieldValue.delete(),
      if (data['photoUrl'] != null) 'photoUrl': data['photoUrl'],
    }, SetOptions(merge: true));
  }

  Future<void> _sendOtp() async {
    if (_busy) return;
    var national = _phone.text.trim().replaceAll(RegExp(r'[^0-9]'), '');
    if (national.startsWith(_countryCode)) national = national.substring(_countryCode.length);
    if (national.startsWith('0')) national = national.substring(1);
    final number = '+$_countryCode$national';
    if (!RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(number)) { setState(() => _message = 'Enter a valid phone number.'); return; }
    setState(() { _busy = true; _message = 'Requesting OTP…'; });
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: number, timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) async {
          try {
            final result = await FirebaseAuth.instance.signInWithCredential(credential);
            await _savePhone(result.user!);
            if (mounted) setState(() { _busy = false; _message = 'Phone verified.'; });
          } catch (e) { if (mounted) setState(() { _busy = false; _message = 'Sign-in failed: $e'; }); }
        },
        verificationFailed: (error) {
          if (mounted) setState(() { _busy = false; _message = 'OTP failed (' + error.code + '): ' + (error.message ?? 'Try again.'); });
        },
        codeSent: (id, token) { if (mounted) setState(() { _verificationId = id; _busy = false; _message = 'OTP sent. Enter the 6-digit code.'; }); },
        codeAutoRetrievalTimeout: (id) { _verificationId = id; if (mounted) setState(() => _busy = false); },
      );
    } catch (e) { if (mounted) setState(() { _busy = false; _message = 'Could not request OTP: $e'; }); }
  }

  Future<void> _verifyOtp() async {
    if (_verificationId == null || _otp.text.trim().length != 6) { setState(() => _message = 'Enter the 6-digit OTP.'); return; }
    setState(() => _busy = true);
    try {
      final credential = PhoneAuthProvider.credential(verificationId: _verificationId!, smsCode: _otp.text.trim());
      final result = await FirebaseAuth.instance.signInWithCredential(credential);
      await _savePhone(result.user!);
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'OTP verification failed.');
    } catch (e) { if (mounted) setState(() => _message = '$e'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  void dispose() { _phone.dispose(); _otp.dispose(); _email.dispose(); _username.dispose(); _displayName.dispose(); _password.dispose(); _legacyUsername.dispose(); super.dispose(); }
  InputDecoration _decoration(String label) => InputDecoration(labelText: label);

  @override
  Widget build(BuildContext context) {
    final title = _phoneMode ? 'Phone verification' : _legacyMode ? 'Existing username login' : (_registerMode ? 'Create your account' : 'Welcome back');
    return Scaffold(backgroundColor: const Color(0xFF000000), body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24), child: Column(children: [
        const HamzaJaniLogo(size: 124), const SizedBox(height: 16),
        const Text('HAMZA JANI', style: TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold)),
        const SizedBox(height: 24),
        Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: const Color(0xFF171717), border: Border.all(color: const Color(0xFF5A4A20)), borderRadius: BorderRadius.circular(20)),
          child: Column(children: [
            Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            if (_phoneMode) ...[
              const SizedBox(height: 14),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(flex: 4, child: OutlinedButton(onPressed: _busy ? null : _chooseCountry, style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFD4AF37), side: const BorderSide(color: Color(0xFFD4AF37)), padding: const EdgeInsets.symmetric(vertical: 16)), child: Text('$_countryFlag +$_countryCode'))),
                const SizedBox(width: 10),
                Expanded(flex: 6, child: TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: 'Phone number', hintText: '501234567', helperText: _countryName))),
              ]),
              if (_verificationId != null) TextField(controller: _otp, keyboardType: TextInputType.number, maxLength: 6, decoration: _decoration('6-digit OTP')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _busy ? null : (_verificationId == null ? _sendOtp : _verifyOtp), child: Text(_busy ? 'Please wait…' : (_verificationId == null ? 'SEND OTP' : 'VERIFY OTP'))),
            ] else if (_legacyMode) ...[
              TextField(controller: _legacyUsername, decoration: _decoration('Old username')),
              TextField(controller: _password, obscureText: true, decoration: _decoration('Password')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _busy ? null : _legacyLogin, child: Text(_busy ? 'Please wait…' : 'LOGIN')),
            ] else ...[
              if (_registerMode) ...[
                TextField(controller: _username, autocorrect: false, textCapitalization: TextCapitalization.none, decoration: _decoration('Unique username (3–20 characters)')),
                TextField(controller: _displayName, decoration: _decoration('Display name (optional)')),
              ],
              TextField(controller: _email, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: _decoration('Email address (private)')),
              TextField(controller: _password, obscureText: true, decoration: _decoration('Password (at least 8 characters)')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _busy ? null : (_registerMode ? _registerWithEmail : _loginWithEmail), child: Text(_busy ? 'Please wait…' : (_registerMode ? 'CREATE ACCOUNT' : 'LOGIN'))),
              TextButton(onPressed: _busy ? null : () => setState(() { _registerMode = !_registerMode; _message = ''; }), child: Text(_registerMode ? 'Already have an account? Log in' : 'New to Hamza Jani? Create account')),
            ],
            if (_message.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_message, textAlign: TextAlign.center, style: TextStyle(color: _message.contains('successfully') ? Colors.green : Colors.orangeAccent))),
            const Divider(height: 28),
            Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
              TextButton(onPressed: _busy ? null : () => setState(() { _phoneMode = !_phoneMode; _legacyMode = false; _verificationId = null; _message = ''; }), child: Text(_phoneMode ? 'Use email account' : 'Use phone OTP')),
              TextButton(onPressed: _busy ? null : () => setState(() { _legacyMode = !_legacyMode; _phoneMode = false; _message = ''; }), child: Text(_legacyMode ? 'Use new email login' : 'Old username login')),
            ]),
          ]),
        ),
      ]),
    ))));
  }
}

// ===== COMMUNITIES =====
class CommunityScreen extends StatefulWidget {
  final String myName;
  const CommunityScreen({super.key, required this.myName});
  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  Future<void> _createCommunity() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New community'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(
            labelText: 'Community name',
            hintText: 'e.g. Family',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('CREATE')),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    try {
      final user = FirebaseAuth.instance.currentUser!;
      await FirebaseFirestore.instance.collection('communities').add({
        'name': name,
        'createdByUid': user.uid,
        'createdByName': widget.myName,
        'memberUids': [user.uid],
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not create community: $e')),
      );
    }
  }

  Future<void> _inviteMember(String communityId) async {
    final controller = TextEditingController();
    final username = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Invite by username'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.none,
          decoration: const InputDecoration(labelText: 'Hamza Jani username'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim().toLowerCase()), child: const Text('INVITE')),
        ],
      ),
    );
    controller.dispose();
    if (username == null || username.isEmpty || !mounted) return;
    try {
      final matches = await FirebaseFirestore.instance.collection('publicProfiles')
          .where('username', isEqualTo: username).limit(1).get();
      if (matches.docs.isEmpty) throw StateError('No verified user found with that username.');
      final targetUid = matches.docs.first.id;
      await FirebaseFirestore.instance.collection('communities').doc(communityId)
          .update({'memberUids': FieldValue.arrayUnion([targetUid])});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Invited @$username to the community.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not invite member: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const Center(child: Text('Please sign in again.'));
    return Scaffold(
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance.collection('communities')
            .where('memberUids', arrayContains: uid).snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text('Could not load communities: ${snapshot.error}'));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          if (snapshot.data!.docs.isEmpty) {
            return Center(child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: const [
                Icon(Icons.groups_outlined, size: 64, color: Colors.grey),
                SizedBox(height: 14),
                Text('Stay connected', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                SizedBox(height: 8),
                Text('Create a community to bring related groups together.', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
              ]),
            ));
          }
          return ListView(
            children: snapshot.data!.docs.map((doc) {
              final data = doc.data() as Map<String, dynamic>;
              return ListTile(
                leading: const CircleAvatar(backgroundColor: Color(0xFF2A2415), child: Icon(Icons.groups, color: Color(0xFFD4AF37))),
                title: Text((data['name'] ?? 'Community').toString()),
                subtitle: Text('${(data['memberUids'] as List?)?.length ?? 1} member(s) • Tap to chat'),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CommunityChatScreen(
                  communityId: doc.id,
                  communityName: (data['name'] ?? 'Community').toString(),
                  myName: widget.myName,
                ))),
                trailing: data['createdByUid'] == uid
                    ? IconButton(
                        tooltip: 'Invite member',
                        icon: const Icon(Icons.person_add_alt_1, color: Color(0xFFD4AF37)),
                        onPressed: () => _inviteMember(doc.id),
                      )
                    : null,
              );
            }).toList(),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createCommunity,
        backgroundColor: const Color(0xFFD4AF37),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('New community'),
      ),
    );
  }
}

// ===== COMMUNITY GROUP CHAT =====
class CommunityChatScreen extends StatefulWidget {
  final String communityId;
  final String communityName;
  final String myName;
  const CommunityChatScreen({
    super.key,
    required this.communityId,
    required this.communityName,
    required this.myName,
  });

  @override
  State<CommunityChatScreen> createState() => _CommunityChatScreenState();
}

class _CommunityChatScreenState extends State<CommunityChatScreen> {
  final _controller = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    setState(() => _sending = true);
    _controller.clear();
    try {
      final community = FirebaseFirestore.instance.collection('communities').doc(widget.communityId);
      await community.collection('messages').add({
        'senderUid': user.uid,
        'senderName': widget.myName,
        'text': text,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await community.set({
        'lastMessage': text,
        'lastMessageSenderUid': user.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      _controller.text = text;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send group message: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const Scaffold(body: Center(child: Text('Please sign in again.')));
    final messages = FirebaseFirestore.instance.collection('communities')
        .doc(widget.communityId).collection('messages').orderBy('createdAt').snapshots();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.communityName),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
      ),
      body: Column(children: [
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: messages,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Center(child: Text('Could not load group messages: ${snapshot.error}'));
              if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
              if (snapshot.data!.docs.isEmpty) return const Center(child: Text('Start the community conversation.'));
              return ListView(
                padding: const EdgeInsets.all(12),
                children: snapshot.data!.docs.map((doc) {
                  final data = doc.data() as Map<String, dynamic>;
                  final mine = data['senderUid'] == user.uid;
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 320),
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: mine ? const Color(0xFF332A16) : const Color(0xFF202020),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if (!mine) Text((data['senderName'] ?? 'Member').toString(),
                          style: const TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold)),
                        Text((data['text'] ?? '').toString()),
                      ]),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Row(children: [
              Expanded(child: TextField(
                controller: _controller,
                minLines: 1,
                maxLines: 4,
                maxLength: 4000,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(hintText: 'Message the community'),
              )),
              IconButton(
                onPressed: _sending ? null : _send,
                icon: const Icon(Icons.send, color: Color(0xFFD4AF37)),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ===== SETTINGS =====
class SettingsScreen extends StatelessWidget {
  final String myName;
  const SettingsScreen({super.key, required this.myName});

  @override
  Widget build(BuildContext context) {
    final userRef = FirebaseFirestore.instance.collection('users').doc(myName);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings'), backgroundColor: const Color(0xFFD4AF37), foregroundColor: Colors.white),
      body: ListView(
        children: [
          StreamBuilder<DocumentSnapshot>(
            stream: userRef.snapshots(),
            builder: (context, snapshot) {
              final data = snapshot.data?.data() as Map<String, dynamic>?;
              final displayName = (data?['displayName'] ?? data?['username'] ?? myName).toString();
              return ListTile(
                leading: CircleAvatar(radius: 27, child: Text(displayName.isNotEmpty ? displayName[0].toUpperCase() : '?')),
                title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: const Text('Profile and personal information'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(myName: myName))),
              );
            },
          ),
          const Divider(),
          const ListTile(title: Text('ACCOUNT', style: TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold))),
          ListTile(
            leading: const Icon(Icons.person_outline), title: const Text('Account'),
            subtitle: const Text('Your phone number and account details'),
            onTap: () => showDialog<void>(context: context, builder: (c) => AlertDialog(
              title: const Text('Account'), content: Text('Signed in as ${FirebaseAuth.instance.currentUser?.phoneNumber ?? myName}'),
              actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
            )),
          ),
          ListTile(
            leading: const Icon(Icons.lock_outline), title: const Text('Privacy'),
            subtitle: const Text('Control who can find you by phone number'),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PrivacySettingsScreen(myName: myName))),
          ),
          const Divider(),
          const ListTile(title: Text('CHATS', style: TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold))),
          const ListTile(leading: Icon(Icons.chat_outlined), title: Text('Chats'), subtitle: Text('Your conversations and message settings')),
          ListTile(
            leading: const Icon(Icons.translate, color: Color(0xFFD4AF37)),
            title: const Text('Message translation'),
            subtitle: const Text('Choose the language messages should be translated into'),
            onTap: () async {
              final current = await userRef.get();
              final initial = (current.data()?['preferredLanguage'] ?? 'English').toString();
              final controller = TextEditingController(text: initial);
              final chosen = await showDialog<String>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  backgroundColor: const Color(0xFF171717),
                  title: const Text('Preferred language'),
                  content: TextField(controller: controller, autofocus: true,
                    decoration: const InputDecoration(labelText: 'Language name', hintText: 'e.g. Arabic, English, Hindi')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
                    ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('SAVE')),
                  ],
                ),
              );
              controller.dispose();
              if (chosen == null || chosen.trim().isEmpty) return;
              try {
                await userRef.set({'preferredLanguage': chosen.trim()}, SetOptions(merge: true));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Translation language set to ' + chosen.trim())),
                );
              } catch (e) {
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Could not save language: $e')),
                );
              }
            },
          ),
          const Divider(),
          const ListTile(title: Text('NOTIFICATIONS'), leading: Icon(Icons.notifications_outlined), subtitle: Text('Call and message alerts')),
          const Divider(),
          const ListTile(title: Text('STORAGE AND DATA'), leading: Icon(Icons.storage_outlined), subtitle: Text('Media and data usage')),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.logout, color: Colors.red), title: const Text('Log out'),
            onTap: () async {
              await userRef.set({'online': false}, SetOptions(merge: true));
              await FirebaseAuth.instance.signOut();
              if (context.mounted) Navigator.pop(context);
            },
          ),
          const ListTile(title: Text('Hamza Jani', style: TextStyle(color: Colors.grey)), subtitle: Text('Messaging and calling')),
        ],
      ),
    );
  }
}

class PrivacySettingsScreen extends StatelessWidget {
  final String myName;
  const PrivacySettingsScreen({super.key, required this.myName});
  @override
  Widget build(BuildContext context) {
    final ref = FirebaseFirestore.instance.collection('users').doc(myName);
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy'), backgroundColor: const Color(0xFFD4AF37), foregroundColor: Colors.white),
      body: StreamBuilder<DocumentSnapshot>(
        stream: ref.snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final data = snapshot.data!.data() as Map<String, dynamic>? ?? {};
          final discoverable = data['discoverableByPhone'] != false;
          return SwitchListTile(
            title: const Text('Find me by phone number'),
            subtitle: const Text('When off, other users cannot find you using your phone number.'),
            value: discoverable,
            onChanged: (value) async {
              try {
                final user = FirebaseAuth.instance.currentUser;
                if (user == null) throw StateError('Please sign in again.');
                final firestore = FirebaseFirestore.instance;
                final batch = firestore.batch();
                batch.set(ref, {'discoverableByPhone': value}, SetOptions(merge: true));

                // Contact discovery reads publicProfiles, so keep the privacy
                // setting synchronized there as well as in the private user doc.
                final profileRef = firestore.collection('publicProfiles').doc(user.uid);
                final phoneNumber = user.phoneNumber;
                batch.set(profileRef, {
                  'uid': user.uid,
                  'discoverableByPhone': value,
                  if (value && phoneNumber != null && phoneNumber.isNotEmpty) ...{
                    'phoneNumber': phoneNumber,
                    'phoneSearch': phoneNumber.replaceAll(RegExp(r'[^0-9]'), ''),
                    'username': phoneNumber,
                  },
                  if (!value) ...{
                    'phoneNumber': FieldValue.delete(),
                    'phoneSearch': FieldValue.delete(),
                    'username': 'user_' + user.uid.substring(0, 8),
                  },
                }, SetOptions(merge: true));
                await batch.commit();
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not update contact privacy: $e')),
                  );
                }
              }
            },
          );
        },
      ),
    );
  }
}

// ===== HOME + INCOMING CALL LISTENER =====
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  bool _showHistory = false;
  final _searchCtrl = TextEditingController();
  String _search = '';
  StreamSubscription? _incomingSub;
  Set<String> _shownCalls = {};
  bool _contactsLoading = false;
  bool _contactsPermissionDenied = false;
  String? _contactsError;
  List<Map<String, dynamic>> _matchedContacts = [];
  Map<String, String> _contactNamesByUid = {};

  String get myName {
    final user = FirebaseAuth.instance.currentUser;
    final publicName = user?.displayName?.trim();
    if (publicName != null && publicName.isNotEmpty) return publicName;
    final email = user?.email ?? '';
    if (email.isNotEmpty) return email.replaceAll('@hamzajani.app', '').split('@').first;
    return user?.phoneNumber ?? user?.uid ?? 'user';
  }

  @override
  void initState() {
    super.initState();
    _setupPush();
    _listenIncoming();
  }

  Future<void> _setupPush() async {
    try {
      await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
      String? token = await FirebaseMessaging.instance.getToken();
      if (token != null) {
        final uid = FirebaseAuth.instance.currentUser?.uid;
        if (uid != null) {
          await FirebaseFirestore.instance.collection('privateUsers').doc(uid).set({'fcmToken': token}, SetOptions(merge: true));
        }
      }

      // Keep the server-side call destination current when FCM rotates a token.
      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
        final uid = FirebaseAuth.instance.currentUser?.uid;
        if (uid == null || newToken.isEmpty) return;
        try {
          await FirebaseFirestore.instance.collection('privateUsers').doc(uid)
              .set({'fcmToken': newToken}, SetOptions(merge: true));
        } catch (e) {
          debugPrint('FCM token refresh save failed: $e');
        }
      });

      FirebaseMessaging.onMessage.listen((msg) {
        // App open but in background tab - show incoming screen
        if (msg.data['type'] == 'call') {
          _showIncoming(msg.data['callId'] ?? '', msg.data['caller'] ?? 'Unknown', msg.data['isVideo'] == 'true');
        }
      });
      FirebaseMessaging.onMessageOpenedApp.listen((msg) {
        if (msg.data['type'] == 'call') {
          _showIncoming(msg.data['callId'] ?? '', msg.data['caller'] ?? 'Unknown', msg.data['isVideo'] == 'true');
        }
      });

      // If Android launched the app from a call notification after it was
      // terminated, open the incoming-call flow once the app is ready.
      final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null && initialMessage.data['type'] == 'call') {
        _showIncoming(
          initialMessage.data['callId'] ?? '',
          initialMessage.data['caller'] ?? 'Unknown',
          initialMessage.data['isVideo'] == 'true',
        );
      }
    } catch (e) { debugPrint('Push setup: $e'); }
  }

  void _listenIncoming() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    // UID-based query is required by participant-only Firestore rules.
    _incomingSub = FirebaseFirestore.instance.collection('calls')
        .where('participantUids', arrayContains: uid)
        .snapshots().listen((snap) {
      for (final doc in snap.docs) {
        final data = doc.data();
        if (data['calleeUid'] == uid && data['status'] == 'calling') {
          _showIncoming(doc.id, (data['caller'] ?? 'Unknown').toString(), data['isVideo'] == true);
        }
      }
    }, onError: (Object error) {
      debugPrint('Incoming call listener failed: $error');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cannot receive calls: $error')),
      );
    });
  }

  Future<void> _showIncoming(String callId, String caller, bool isVideo) async {
    if (!mounted || callId.isEmpty || _shownCalls.contains(callId)) return;
    _shownCalls.add(callId);

    // Ignore stale push notifications or calls already answered elsewhere.
    try {
      final call = await FirebaseFirestore.instance.collection('calls').doc(callId).get();
      if (!mounted || !call.exists || call.data()?['status'] != 'calling') {
        _shownCalls.remove(callId);
        return;
      }
      final data = call.data()!;
      caller = (data['caller'] ?? caller).toString();
      isVideo = data['isVideo'] == true;
    } catch (e) {
      debugPrint('Checking incoming call failed: $e');
      _shownCalls.remove(callId);
      return;
    }

    // Put the Answer/Reject controls on screen immediately. Audio and
    // notification work must never delay the in-app incoming-call dialog.
    unawaited(playHamzaRingtone().catchError((Object e) {
      debugPrint('Incoming ringtone failed: $e');
    }));

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => IncomingCallDialog(
        callId: callId,
        caller: caller,
        myName: myName,
        isVideo: isVideo,
        onAnswered: () async { await stopRingtone(); },
        onRejected: () async { await stopRingtone(); },
      ),
    ).then((_) {
      _shownCalls.remove(callId);
    });

    // A notification is secondary while the app is already open. Run it
    // separately so a notification plugin error cannot hide call controls.
    unawaited(() async {
      try {
        await localNotif.show(
          999,
          'Hamza Jani - Incoming Call',
          '$caller is calling you...',
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'hamza_calls',
              'Hamza Jani Calls',
              importance: Importance.max,
              priority: Priority.max,
              playSound: true,
            ),
          ),
        );
      } catch (e) {
        debugPrint('Incoming call notification failed: $e');
      }
    }());
  }

  @override
  void dispose() { _incomingSub?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          const ['Chats', 'Updates', 'Communities', 'Calls'][_tab],
          style: const TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.w600),
        ),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.auto_awesome, color: Color(0xFFD4AF37)), tooltip: 'Hamza AI', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HamzaAIChatScreen()))),
          IconButton(icon: const Icon(Icons.settings), tooltip: 'Settings', onPressed: _openSettings),
          IconButton(icon: const Icon(Icons.logout), tooltip: 'Log out', onPressed: () async {
            await FirebaseFirestore.instance.collection('users').doc(myName).set({'online': false}, SetOptions(merge: true));
            await FirebaseFirestore.instance.collection('publicProfiles').doc(FirebaseAuth.instance.currentUser!.uid).set({'online':false},SetOptions(merge:true));
            await FirebaseAuth.instance.signOut();
          }),
        ],
      ),
      body: _tab == 1
          ? StatusScreen(myName: myName)
          : _tab == 2
              ? CommunityScreen(myName: myName)
              : Column(children: [
                  if (_tab == 0 || _tab == 3)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
                        decoration: InputDecoration(
                          hintText: _tab == 0 ? 'Search chats' : 'Search by username, name or phone',
                          prefixIcon: const Icon(Icons.search),
                          filled: true,
                          fillColor: Colors.grey.shade100,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                        ),
                      ),
                    ),
                  if (_tab == 3) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                      child: Row(children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _contactsLoading ? null : _loadDeviceContacts,
                            icon: const Icon(Icons.sync),
                            label: const Text('Sync Phonebook'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFB8860B),
                              foregroundColor: Colors.black,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _addContact,
                            icon: const Icon(Icons.person_add_alt_1),
                            label: const Text('Add Contact'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFD4AF37),
                              side: const BorderSide(color: Color(0xFFB8860B)),
                            ),
                          ),
                        ),
                      ]),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => setState(() => _showHistory = !_showHistory),
                        icon: const Icon(Icons.history),
                        label: Text(_showHistory ? 'Show contacts' : 'Call history'),
                      ),
                    ),
                  ],
                  Expanded(child: _tab == 0 ? _chatsList() : (_showHistory ? _historyList() : _usersList())),
                ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          setState(() {
            _tab = i; _search = ''; _searchCtrl.clear(); _showHistory = false;
          });
          if (i == 3) unawaited(_loadDeviceContacts());
        },
        backgroundColor: const Color(0xFF101010),
        indicatorColor: const Color(0xFF332A16),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            color: selected ? const Color(0xFFD4AF37) : Colors.white60,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          );
        }),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: 'Chats'),
          NavigationDestination(icon: Icon(Icons.circle_outlined), selectedIcon: Icon(Icons.circle), label: 'Updates'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Communities'),
          NavigationDestination(icon: Icon(Icons.contacts_outlined), selectedIcon: Icon(Icons.contacts), label: 'Contacts'),
        ],
      ),
    );
  }


  Future<void> _addContact() async {
    final nameController = TextEditingController();
    final phoneController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Add new contact', style: TextStyle(color: Color(0xFFD4AF37))),
        content: Form(
          key: formKey,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: nameController,
              decoration: const InputDecoration(labelText: 'Contact name'),
              validator: (value) => (value == null || value.trim().isEmpty)
                  ? 'Enter a contact name' : null,
            ),
            TextFormField(
              controller: phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Phone number',
                hintText: '+971501234567',
              ),
              validator: (value) {
                final digits = (value ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                return digits.length < 7 ? 'Enter a valid phone number' : null;
              },
            ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, null),
            child: const Text('CANCEL'),
          ),
          OutlinedButton.icon(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, 'phone');
              }
            },
            icon: const Icon(Icons.save_alt),
            label: const Text('SAVE TO PHONE'),
          ),
          ElevatedButton.icon(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, 'app');
              }
            },
            icon: const Icon(Icons.person_add),
            label: const Text('SAVE IN APP'),
          ),
        ],
      ),
    );
    if (result == null) {
      nameController.dispose();
      phoneController.dispose();
      return;
    }

    try {
      final raw = phoneController.text.trim();
      if (result == 'phone') {
        final permission = await FlutterContacts.permissions.request(PermissionType.write);
        if (permission != PermissionStatus.granted) {
          throw StateError('Contacts write permission is required. Please allow it in phone settings.');
        }
        // Ask for read access as well: the Contacts tab can only show
        // registered users whose numbers are actually in the phonebook.
        final readPermission = await FlutterContacts.permissions.request(PermissionType.read);
        if (readPermission != PermissionStatus.granted) {
          throw StateError('Read contacts permission is required to show this person in Hamza Jani.');
        }
        await FlutterContacts.create(Contact(
          name: Name(first: nameController.text.trim()),
          phones: [Phone(number: raw)],
        ));
        // Refresh the registered-user matches immediately after saving.
        await _loadDeviceContacts();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Number saved to your phone. Contacts list refreshed.')),
          );
        }
        return;
      }
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) throw StateError('Please sign in again.');
      final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
      await FirebaseFirestore.instance
          .collection('savedContacts').doc(uid).collection('contacts')
          .doc(digits).set({
        'name': nameController.text.trim(),
        'phoneNumber': raw,
        'phoneSearch': digits,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Contact saved in Hamza Jani.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save contact: $e')),
        );
      }
    } finally {
      nameController.dispose();
      phoneController.dispose();
    }
  }

  Future<void> _openSettings() async {
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => SettingsScreen(myName: myName),
    ));
  }

  Future<void> _loadDeviceContacts() async {
    if (_contactsLoading) return;
    if (mounted) setState(() {
      _contactsLoading = true;
      _contactsError = null;
    });
    try {
      final permission = await FlutterContacts.permissions.request(PermissionType.read);
      if (permission != PermissionStatus.granted) {
        if (mounted) setState(() {
          _contactsPermissionDenied = true;
          _matchedContacts = [];
          _contactNamesByUid = {};
        });
        return;
      }

      final deviceContacts = await FlutterContacts.getAll(
        properties: {ContactProperty.phone},
      );
      final signedInUid = FirebaseAuth.instance.currentUser?.uid;
      if (signedInUid == null) throw StateError('Please sign in again.');

      // Keep the user's phonebook private in their own account. Contact
      // discovery is performed by an authenticated callable function; this
      // device never downloads the complete publicProfiles collection.
      final savedContacts = FirebaseFirestore.instance
          .collection('savedContacts').doc(signedInUid).collection('contacts');
      final desired = <String, Map<String, dynamic>>{};
      final phoneOwners = <String, String>{};
      for (final contact in deviceContacts) {
        final contactName = (contact.displayName ?? '').trim();
        for (final phone in contact.phones) {
          final raw = phone.number.trim();
          final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
          if (digits.length < 7 || digits.length > 15) continue;
          final label = contactName.isNotEmpty ? contactName : raw;
          desired[digits] = {
            'name': label,
            'phoneNumber': raw,
            'phoneSearch': digits,
            'createdAt': FieldValue.serverTimestamp(),
          };
          phoneOwners.putIfAbsent(digits, () => label);
        }
      }

      final existing = await savedContacts.get();
      final operations = <void Function(WriteBatch)>[];
      for (final entry in desired.entries) {
        operations.add((batch) => batch.set(
          savedContacts.doc(entry.key), entry.value, SetOptions(merge: true)));
      }
      for (final doc in existing.docs) {
        if (!desired.containsKey(doc.id)) {
          operations.add((batch) => batch.delete(doc.reference));
        }
      }
      for (var start = 0; start < operations.length; start += 450) {
        final batch = FirebaseFirestore.instance.batch();
        for (final operation in operations.skip(start).take(450)) {
          operation(batch);
        }
        await batch.commit();
      }

      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('findContactsOnHamzaJani');
      final matches = <Map<String, dynamic>>[];
      final names = <String, String>{};
      final phoneNumbers = desired.keys.toList(growable: false);
      for (var start = 0; start < phoneNumbers.length; start += 300) {
        final response = await callable.call({
          'phoneNumbers': phoneNumbers.skip(start).take(300).toList(),
        });
        final returned = (response.data['matches'] as List<dynamic>? ?? []);
        for (final item in returned) {
          if (item is! Map) continue;
          final profile = Map<String, dynamic>.from(item);
          final uid = (profile['uid'] ?? '').toString();
          final matchedPhone = (profile['matchedPhone'] ?? '').toString();
          if (uid.isEmpty || uid == signedInUid) continue;
          final localName = phoneOwners[matchedPhone];
          if (localName == null) continue;
          profile.remove('matchedPhone');
          matches.add(profile);
          names[uid] = localName;
        }
      }
      matches.sort((a, b) =>
          (names[a['uid']] ?? '').toLowerCase().compareTo(
            (names[b['uid']] ?? '').toLowerCase()));
      if (mounted) setState(() {
        _contactsPermissionDenied = false;
        _matchedContacts = matches;
        _contactNamesByUid = names;
      });
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => _contactsError =
          e.message ?? 'Secure contact matching is not available yet.');
    } catch (e) {
      if (mounted) setState(() => _contactsError = e.toString());
    } finally {
      if (mounted) setState(() => _contactsLoading = false);
    }
  }

  Future<List<Map<String, dynamic>>> _searchPublicProfiles() async {
    final query = _search.trim().toLowerCase();
    if (query.isEmpty) return [];
    final profiles = FirebaseFirestore.instance.collection('publicProfiles');
    final searches = <Future<QuerySnapshot<Map<String, dynamic>>>>[
      profiles.where('username', isGreaterThanOrEqualTo: query)
          .where('username', isLessThanOrEqualTo: '$query\uf8ff').limit(20).get(),
      profiles.where('displayNameLower', isGreaterThanOrEqualTo: query)
          .where('displayNameLower', isLessThanOrEqualTo: '$query\uf8ff').limit(20).get(),
    ];
    final digits = query.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 3) {
      searches.add(profiles.where('phoneSearch', isGreaterThanOrEqualTo: digits)
          .where('phoneSearch', isLessThanOrEqualTo: '$digits\uf8ff').limit(20).get());
    }
    final results = await Future.wait(searches);
    final found = <String, Map<String, dynamic>>{};
    for (final result in results) {
      for (final doc in result.docs) {
        if (doc.id == FirebaseAuth.instance.currentUser?.uid) continue;
        final data = doc.data();
        found[doc.id] = {...data, 'uid': doc.id};
      }
    }
    return found.values.toList()
      ..sort((a, b) => (a['username'] ?? '').toString().compareTo((b['username'] ?? '').toString()));
  }

  Widget _publicProfileSearchList() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _searchPublicProfiles(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: Text('Search failed: ${snapshot.error}'));
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final people = snapshot.data!;
        if (people.isEmpty) return const Center(child: Text('No Hamza Jani users found.'));
        return ListView.builder(
          itemCount: people.length,
          itemBuilder: (context, index) {
            final person = people[index];
            final username = (person['username'] ?? '').toString();
            final displayName = (person['displayName'] ?? username).toString();
            final online = person['online'] == true;
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: const Color(0xFF332A16),
                child: Text(displayName.isNotEmpty ? displayName[0].toUpperCase() : '?',
                    style: const TextStyle(color: Color(0xFFD4AF37))),
              ),
              title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('@$username • ${online ? 'Online' : 'Offline'}',
                  style: TextStyle(color: online ? const Color(0xFFD4AF37) : Colors.grey)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Message',
                  icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () => Navigator.push(context, MaterialPageRoute(
                    builder: (_) => ChatScreen(myName: myName, otherName: username),
                  )),
                ),
                IconButton(
                  tooltip: 'Voice call',
                  icon: const Icon(Icons.call, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () => _startCall(username, false),
                ),
                IconButton(
                  tooltip: 'Video call',
                  icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () => _startCall(username, true),
                ),
              ]),
            );
          },
        );
      },
    );
  }

  Widget _usersList() {
    if (_search.isNotEmpty) return _publicProfileSearchList();
    if (_contactsLoading) return const Center(child: CircularProgressIndicator());
    if (_contactsPermissionDenied) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.contacts_outlined, size: 48, color: Color(0xFFB8860B)),
          const SizedBox(height: 12),
          const Text('Allow contacts access to find people you know on Hamza Jani.',
              textAlign: TextAlign.center),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: () => FlutterContacts.permissions.openSettings(),
            child: const Text('OPEN PHONE SETTINGS'),
          ),
          TextButton(onPressed: _loadDeviceContacts, child: const Text('TRY AGAIN')),
        ]),
      ));
    }
    if (_contactsError != null) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Could not load contacts: $_contactsError', textAlign: TextAlign.center),
          TextButton(onPressed: _loadDeviceContacts, child: const Text('RETRY')),
        ]),
      ));
    }
    final docs = _matchedContacts.where((data) {
      final uid = (data['uid'] ?? '').toString();
      final localName = (_contactNamesByUid[uid] ?? '').toLowerCase();
      final displayName = (data['displayName'] ?? '').toString().toLowerCase();
      final username = (data['username'] ?? '').toString().toLowerCase();
      return _search.isEmpty || localName.contains(_search) ||
          displayName.contains(_search) || username.contains(_search);
    }).toList();
    return Column(children: [
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: _loadDeviceContacts,
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh contacts'),
        ),
      ),
      Expanded(child: docs.isEmpty
          ? Center(child: Text(_matchedContacts.isEmpty
              ? 'No saved phone contacts are using Hamza Jani yet.'
              : 'No matching contacts found.'))
          : ListView.builder(
              itemCount: docs.length,
              itemBuilder: (context, index) {
                final data = docs[index];
                final uid = (data['uid'] ?? '').toString();
                final username = (data['username'] ?? uid).toString();
                final localName = _contactNamesByUid[uid] ?? username;
                final online = data['online'] == true;
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: const Color(0xFF332A16),
                    child: Text(localName.isNotEmpty ? localName[0].toUpperCase() : '?',
                        style: const TextStyle(color: Color(0xFFD4AF37))),
                  ),
                  title: Text(localName, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    '${data['displayName'] ?? username} • ${online ? 'Online' : 'Offline'}',
                    style: TextStyle(color: online ? const Color(0xFFD4AF37) : Colors.grey),
                  ),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)),
                      onPressed: () => Navigator.push(context, MaterialPageRoute(
                        builder: (_) => ChatScreen(myName: myName, otherName: username),
                      )),
                    ),
                    IconButton(
                      icon: const Icon(Icons.call, color: Color(0xFFD4AF37)),
                      onPressed: () => _startCall(username, false),
                    ),
                    IconButton(
                      icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)),
                      onPressed: () => _startCall(username, true),
                    ),
                  ]),
                );
              },
            )),
    ]);
  }

  Widget _chatsList() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const Center(child: Text('Please sign in again.'));
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('chats')
          .where('participantUids', arrayContains: uid).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: Text('Could not load chats: ${snapshot.error}'));
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final docs = snapshot.data!.docs.where((doc) {
          final data = doc.data() as Map<String, dynamic>;
          final names = (data['participants'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final uids = (data['participantUids'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final myIndex = uids.indexOf(uid);
          final other = myIndex >= 0 && myIndex < names.length
              ? names[myIndex == 0 ? 1 : 0]
              : names.firstWhere((name) => name != myName, orElse: () => '');
          if (_search.isEmpty) return true;
          return other.toLowerCase().contains(_search) ||
              (data['lastMessage'] ?? '').toString().toLowerCase().contains(_search);
        }).toList()
          ..sort((a, b) {
            final ad = a.data() as Map<String, dynamic>;
            final bd = b.data() as Map<String, dynamic>;
            final at = ad['updatedAt'] as Timestamp?;
            final bt = bd['updatedAt'] as Timestamp?;
            if (at == null && bt == null) return 0;
            if (at == null) return 1;
            if (bt == null) return -1;
            return bt.compareTo(at);
          });
        if (docs.isEmpty) return const Center(child: Text('No chats yet. Find a contact in Calls to start chatting.'));
        return ListView.builder(itemCount: docs.length, itemBuilder: (context, index) {
          final doc = docs[index];
          final data = doc.data() as Map<String, dynamic>;
          final names = (data['participants'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final uids = (data['participantUids'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final myIndex = uids.indexOf(uid);
          final other = myIndex >= 0 && myIndex < names.length
              ? names[myIndex == 0 ? 1 : 0]
              : names.firstWhere((name) => name != myName, orElse: () => 'Contact');
          return ListTile(
            leading: CircleAvatar(child: Text(other.isNotEmpty ? other[0].toUpperCase() : '?')),
            title: Text(other),
            subtitle: Text((data['lastMessage'] ?? 'Tap to open chat').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(myName: myName, otherName: other))),
          );
        });
      },
    );
  }

  Widget _historyList() {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('calls').where('participantUids', arrayContains: FirebaseAuth.instance.currentUser?.uid).limit(100).snapshots(),
      builder: (c, s) {
        if (s.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.history, size: 44, color: Colors.grey),
                  const SizedBox(height: 12),
                  const Text('Call history could not be loaded.', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text('${s.error}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.red, fontSize: 12)),
                ],
              ),
            ),
          );
        }
        if (s.connectionState == ConnectionState.waiting && !s.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!s.hasData) return const Center(child: Text('No call history yet'));
        if (s.data!.docs.isEmpty) return const Center(child: Text('No call history yet'));
        final historyDocs = List<QueryDocumentSnapshot>.from(s.data!.docs);
        historyDocs.sort((a, b) {
          final aData = a.data() as Map<String, dynamic>;
          final bData = b.data() as Map<String, dynamic>;
          final aTime = aData['createdAt'] as Timestamp?;
          final bTime = bData['createdAt'] as Timestamp?;
          if (aTime == null && bTime == null) return 0;
          if (aTime == null) return 1;
          if (bTime == null) return -1;
          return bTime.compareTo(aTime);
        });
        return ListView.builder(
          itemCount: historyDocs.length,
          itemBuilder: (c, i) {
            final d = historyDocs[i];
            final other = (d['caller'] == myName) ? d['callee'] : d['caller'];
            return ListTile(
              leading: Icon(d['isVideo'] == true ? Icons.videocam : Icons.call, color: const Color(0xFFD4AF37)),
              title: Text(other.toString()),
              subtitle: Text('${d['caller']} → ${d['callee']} • ${d['status'] ?? ''}'),
              trailing: IconButton(icon: const Icon(Icons.call), onPressed: () => _startCall(other.toString(), d['isVideo'] == true)),
            );
          },
        );
      },
    );
  }

  Future<void> _startCall(String other, bool isVideo) async {
    final callId = '${myName}_to_${other}_${DateTime.now().millisecondsSinceEpoch}';
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    final matches = await FirebaseFirestore.instance.collection('publicProfiles')
        .where('username', isEqualTo: other).limit(1).get();
    if (matches.docs.isEmpty) throw StateError('This contact has no verified account identity yet.');
    final otherUid = matches.docs.first.id;
    await FirebaseFirestore.instance.collection('calls').doc(callId).set({
      'caller': myName, 'callee': other, 'participants': [myName, other],
      'callerUid': me.uid, 'calleeUid': otherUid, 'participantUids': [me.uid, otherUid],
      'isVideo': isVideo, 'status': 'calling', 'createdAt': FieldValue.serverTimestamp(),
    });
    // Ring the caller while the other phone is being alerted.
    unawaited(playOutgoingRingback());
    if (!mounted) { await stopRingtone(); return; }
    Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(callId: callId, myName: myName, otherName: other, isCaller: true, isVideo: isVideo)));
  }
}

// ===== INCOMING CALL DIALOG - WITH RINGTONE =====
class IncomingCallDialog extends StatelessWidget {
  final String callId; final String caller; final String myName; final bool isVideo;
  final VoidCallback onAnswered; final VoidCallback onRejected;
  const IncomingCallDialog({super.key, required this.callId, required this.caller, required this.myName, required this.isVideo, required this.onAnswered, required this.onRejected});
  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF101010),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('HAMZA JANI', style: TextStyle(color: Colors.white70, letterSpacing: 2)),
            const SizedBox(height: 12),
            CircleAvatar(radius: 55, backgroundColor: Colors.white, child: Text(caller.isNotEmpty ? caller[0].toUpperCase() : '?', style: const TextStyle(fontSize: 40, color: Color(0xFFD4AF37)))),
            const SizedBox(height: 12),
            Text(caller, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold)),
            Text(isVideo ? 'Video Call...' : 'Voice Call...', style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 8),
            const Text('Incoming call ringtone', style: TextStyle(color: Color(0xFFD4AF37))),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                FloatingActionButton.large(backgroundColor: Colors.red, onPressed: () async {
                  onRejected();
                  await FirebaseFirestore.instance.collection('calls').doc(callId).set({'status': 'ended'}, SetOptions(merge: true));
                  Navigator.pop(context);
                }, child: const Icon(Icons.call_end, color: Colors.white)),
                FloatingActionButton.large(backgroundColor: const Color(0xFFD4AF37), onPressed: () async {
                  onAnswered();
                  Navigator.pop(context);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(callId: callId, myName: myName, otherName: caller, isCaller: false, isVideo: isVideo)));
                }, child: const Icon(Icons.call, color: Colors.black)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ===== CHAT =====
class ChatScreen extends StatefulWidget {
  final String myName; final String otherName;
  const ChatScreen({super.key, required this.myName, required this.otherName});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _msgCtrl = TextEditingController();
  final _picker = img.ImagePicker();
  final AudioRecorder _voiceRecorder = AudioRecorder();
  final AudioPlayer _voicePlayer = AudioPlayer();
  late final StreamSubscription<void> _voiceCompleteSubscription;
  bool _uploading = false;
  bool _isRecordingVoice = false;
  bool _voicePaused = false;
  String? _playingVoiceId;
  Map<String, dynamic>? _replyTo;
  String? _replyToId;

  @override
  void initState() {
    super.initState();
    _voiceCompleteSubscription = _voicePlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() { _playingVoiceId = null; _voicePaused = false; });
    });
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    _voiceCompleteSubscription.cancel();
    unawaited(_voicePlayer.dispose());
    unawaited(_voiceRecorder.dispose());
    super.dispose();
  }

  Future<void> _startVoiceRecording() async {
    if (_uploading || _isRecordingVoice) return;
    try {
      if (!await _voiceRecorder.hasPermission()) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Microphone permission is required to record a voice message.')),
        );
        return;
      }
      final path = p.join(Directory.systemTemp.path,
          'hamza_voice_${DateTime.now().microsecondsSinceEpoch}.m4a');
      await _voiceRecorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100),
        path: path,
      );
      if (mounted) setState(() => _isRecordingVoice = true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start recording: $e')),
      );
    }
  }

  Future<void> _stopAndSendVoice() async {
    if (!_isRecordingVoice) return;
    String? path;
    try {
      path = await _voiceRecorder.stop();
      if (mounted) setState(() { _isRecordingVoice = false; _uploading = true; });
      if (path == null || !await File(path).exists() || await File(path).length() == 0) {
        throw StateError('No voice recording was created.');
      }
      final url = await uploadToCloudinary(File(path), 'video');
      if (url == null) throw StateError('Voice upload failed. Please try again.');
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({
        'participants': [widget.myName, widget.otherName],
        'participantUids': [me.uid, otherUid],
        'lastMessage': 'Voice message',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await chatRef.collection('messages').add({
        'from': widget.myName,
        'to': widget.otherName,
        'senderUid': me.uid,
        'recipientUid': otherUid,
        'type': 'voice',
        'text': '',
        'url': url,
        'fileName': p.basename(path),
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send voice message: $e')),
      );
    } finally {
      if (path != null) {
        try { await File(path).delete(); } catch (_) {}
      }
      if (mounted) setState(() { _isRecordingVoice = false; _uploading = false; });
    }
  }

  Future<void> _toggleVoicePlayback(String messageId, String url) async {
    if (url.isEmpty) return;
    try {
      if (_playingVoiceId == messageId) {
        if (_voicePaused) {
          await _voicePlayer.resume();
          setState(() => _voicePaused = false);
        } else {
          await _voicePlayer.pause();
          setState(() => _voicePaused = true);
        }
        return;
      }
      await _voicePlayer.stop();
      setState(() { _playingVoiceId = messageId; _voicePaused = false; });
      await _voicePlayer.play(UrlSource(url));
    } catch (e) {
      if (mounted) {
        setState(() { _playingVoiceId = null; _voicePaused = false; });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not play voice message: $e')),
        );
      }
    }
  }

  String get chatId {
    final names = [widget.myName.trim().toLowerCase(), widget.otherName.trim().toLowerCase()]..sort();
    return '${names[0]}_${names[1]}';
  }

  Future<String> _resolveOtherUid() async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    // Existing chats already contain the trusted participant UIDs. Use them
    // so a contact who hides their phone number can still receive a call.
    final chat = await FirebaseFirestore.instance.collection('chats').doc(chatId).get();
    final participantUids = (chat.data()?['participantUids'] as List?)
        ?.map((value) => value.toString()).toList() ?? <String>[];
    final existingOtherUid = participantUids.firstWhere(
      (value) => value != me.uid,
      orElse: () => '',
    );
    if (existingOtherUid.isNotEmpty) return existingOtherUid;
    final matches = await FirebaseFirestore.instance.collection('publicProfiles')
        .where('username', isEqualTo: widget.otherName).limit(1).get();
    if (matches.docs.isEmpty) {
      throw StateError('This contact has no verified account identity yet.');
    }
    return matches.docs.first.id;
  }

  Future<void> _startChatCall(bool isVideo) async {
    final callId = '${widget.myName}_to_${widget.otherName}_${DateTime.now().millisecondsSinceEpoch}';
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      await FirebaseFirestore.instance.collection('calls').doc(callId).set({
        'caller': widget.myName,
        'callee': widget.otherName,
        'callerUid': me.uid,
        'calleeUid': otherUid,
        'participantUids': [me.uid, otherUid],
        'participants': [widget.myName, widget.otherName],
        'isVideo': isVideo,
        'status': 'calling',
        'createdAt': FieldValue.serverTimestamp(),
      });
      unawaited(playOutgoingRingback());
      if (!mounted) { await stopRingtone(); return; }
      await Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(
        callId: callId,
        myName: widget.myName,
        otherName: widget.otherName,
        isCaller: true,
        isVideo: isVideo,
      )));
    } catch (e) {
      await stopRingtone();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start call: $e')),
      );
    }
  }

  Future<void> _sendText() async {
    final t = _msgCtrl.text.trim();
    if (t.isEmpty) return;
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      final chatRef=FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({'participants':[widget.myName,widget.otherName],'participantUids':[me.uid,otherUid],'lastMessage':t,'lastSender':widget.myName,'lastSenderUid':me.uid,'updatedAt':FieldValue.serverTimestamp()},SetOptions(merge:true));
      await chatRef.collection('messages').add({'from':widget.myName,'to':widget.otherName,'senderUid':me.uid,'recipientUid':otherUid,'type':'text','text':t,'url':'','createdAt':FieldValue.serverTimestamp(),if (_replyTo != null) 'replyTo': _replyTo,'replyToId': _replyToId});
      if(mounted) setState(() { _msgCtrl.clear(); _replyTo = null; _replyToId = null; });
    } catch (e) {
      debugPrint('Message send failed for $chatId: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Message not sent: $e')),
        );
      }
    }
  }

  void _setReply(QueryDocumentSnapshot message) {
    final data = message.data() as Map<String, dynamic>;
    setState(() {
      _replyToId = message.id;
      _replyTo = {
        'from': data['from'] ?? 'User',
        'text': data['type'] == 'text' ? (data['text'] ?? '') : '[${data['type'] ?? 'message'}]',
      };
    });
  }

  Future<void> _translateMessage(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    final original = (data['text'] ?? '').toString().trim();
    if (original.isEmpty) return;
    try {
      final settings = await FirebaseFirestore.instance.collection('users').doc(widget.myName).get();
      final language = (settings.data()?['preferredLanguage'] ?? 'English').toString();
      final callable = FirebaseFunctions.instance.httpsCallable('translateMessage');
      final result = await callable.call({'text': original, 'targetLanguage': language});
      final response = result.data;
      final translated = response is Map ? (response['translation'] ?? '').toString() : '';
      if (translated.trim().isEmpty) throw StateError('No translation was returned.');
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF171717),
          title: Text('Translation • $language', style: const TextStyle(color: Color(0xFFD4AF37))),
          content: SingleChildScrollView(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Original', style: TextStyle(color: Colors.white54, fontSize: 12)),
              const SizedBox(height: 4),
              SelectableText(original),
              const Divider(height: 24),
              const Text('Translated message', style: TextStyle(color: Color(0xFFD4AF37), fontSize: 12)),
              const SizedBox(height: 4),
              SelectableText(translated, style: const TextStyle(fontSize: 16)),
            ],
          )),
          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CLOSE'))],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Translation is not ready: $e')),
      );
    }
  }

  Future<void> _forwardMessage(QueryDocumentSnapshot message) async {
    final controller = TextEditingController();
    final target = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Forward message'),
        content: TextField(controller: controller, decoration: const InputDecoration(labelText: 'Recipient username')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('FORWARD')),
        ],
      ),
    );
    controller.dispose();
    if (target == null || target.isEmpty || !mounted) return;
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final result = await FirebaseFirestore.instance.collection('publicProfiles')
          .where('username', isEqualTo: target).limit(1).get();
      if (result.docs.isEmpty) throw StateError('No Hamza Jani user found with that username.');
      final recipient = result.docs.first;
      if (recipient.id == me.uid) throw StateError('Choose another user.');
      final names = [widget.myName.trim().toLowerCase(), target.toLowerCase()]..sort();
      final destinationId = '${names[0]}_${names[1]}';
      final destination = FirebaseFirestore.instance.collection('chats').doc(destinationId);
      final data = message.data() as Map<String, dynamic>;
      final type = (data['type'] ?? 'text').toString();
      await destination.set({
        'participants': [widget.myName, target],
        'participantUids': [me.uid, recipient.id],
        'lastMessage': type == 'text' ? (data['text'] ?? '') : 'Forwarded ${type}',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await destination.collection('messages').add({
        'from': widget.myName,
        'to': target,
        'senderUid': me.uid,
        'recipientUid': recipient.id,
        'type': type,
        'text': data['text'] ?? '',
        'url': data['url'] ?? '',
        'fileName': data['fileName'] ?? '',
        'forwarded': true,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Message forwarded.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Forward failed: $e')));
    }
  }

  Future<void> _markMessageRead(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null || data['recipientUid'] != me.uid || data['readAt'] != null) return;
    try {
      await message.reference.update({'readAt': FieldValue.serverTimestamp()});
    } catch (e) {
      debugPrint('Read receipt update failed: $e');
    }
  }

  Future<void> _editMessage(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    if (data['senderUid'] != FirebaseAuth.instance.currentUser?.uid ||
        data['type'] != 'text') return;
    final controller = TextEditingController(text: (data['text'] ?? '').toString());
    final edited = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Edit message', style: TextStyle(color: Color(0xFFD4AF37))),
        content: TextField(controller: controller, autofocus: true, maxLines: 4),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('SAVE')),
        ],
      ),
    );
    controller.dispose();
    if (edited == null || edited.isEmpty || edited == data['text']) return;
    try {
      await message.reference.update({
        'text': edited,
        'editedAt': FieldValue.serverTimestamp(),
      });
      await FirebaseFirestore.instance.collection('chats').doc(chatId).set({
        'lastMessage': edited,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not edit message: $e')),
      );
    }
  }

  Future<void> _deleteMessage(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    if (data['senderUid'] != FirebaseAuth.instance.currentUser?.uid) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Delete message?'),
        content: const Text('This removes the message for everyone in this chat.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('DELETE')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await message.reference.delete();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete message: $e')),
      );
    }
  }

  Future<void> _pickAndSend(String kind) async {
    if (kind != 'image' && kind != 'video') return;
    final img.XFile? file = kind == 'image'
        ? await _picker.pickImage(source: img.ImageSource.gallery, imageQuality: 70)
        : await _picker.pickVideo(source: img.ImageSource.gallery);
    if (file == null || !mounted) return;

    setState(() => _uploading = true);
    try {
      final url = await uploadToCloudinary(File(file.path), kind);
      if (url == null) throw StateError('Upload failed - please try again.');

      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      final label = kind == 'image' ? 'Photo' : 'Video';
      await chatRef.set({
        'participants': [widget.myName, widget.otherName],
        'participantUids': [me.uid, otherUid],
        'lastMessage': label,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await chatRef.collection('messages').add({
        'from': widget.myName,
        'to': widget.otherName,
        'senderUid': me.uid,
        'recipientUid': otherUid,
        'type': kind,
        'text': '',
        'url': url,
        'fileName': p.basename(file.path),
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not send $kind: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.otherName),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
        actions: [
          IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call), onPressed: () => _startChatCall(false)),
          IconButton(tooltip: 'Video call', icon: const Icon(Icons.videocam), onPressed: () => _startChatCall(true)),
        ],
      ),
      body: Column(
        children: [
          if (_uploading) const LinearProgressIndicator(color: Color(0xFFD4AF37)),
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('chats').doc(chatId).collection('messages').snapshots(),
              builder: (c, s) {
                if (s.hasError) return Center(child: Padding(padding: const EdgeInsets.all(20), child: Text('Cannot load messages from Firebase: ${s.error}', textAlign: TextAlign.center)));
                if (s.connectionState == ConnectionState.waiting && !s.hasData) return const Center(child: CircularProgressIndicator());
                final msgs = List<QueryDocumentSnapshot>.from(s.data!.docs)
                  ..sort((a, b) {
                    final aTime = (a.data() as Map<String, dynamic>)['createdAt'] as Timestamp?;
                    final bTime = (b.data() as Map<String, dynamic>)['createdAt'] as Timestamp?;
                    if (aTime == null && bTime == null) return 0;
                    if (aTime == null) return -1;
                    if (bTime == null) return 1;
                    return aTime.compareTo(bTime);
                  });
                for (final message in msgs) { unawaited(_markMessageRead(message)); }
                return ListView.builder(
                  itemCount: msgs.length,
                  itemBuilder: (c, i) {
                    final m = msgs[i];
                    final mine = m['from'] == widget.myName;
                    final type = m['type'] ?? 'text';
                    return Align(
                      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: mine ? const Color(0xFF332A16) : const Color(0xFF242424), border: Border.all(color: mine ? const Color(0xFFD4AF37) : Colors.white12), borderRadius: BorderRadius.circular(14)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (m['replyTo'] is Map) Container(margin: const EdgeInsets.only(bottom: 5), padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: Colors.black26, border: const Border(left: BorderSide(color: Color(0xFFD4AF37), width: 3))), child: Text('Reply to ${m['replyTo']['from']}: ${m['replyTo']['text']}', style: const TextStyle(fontSize: 11, color: Colors.white70))),
                            if (type == 'text') Text(m['text'] ?? ''),
                            if (type == 'image') ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(m['url'] ?? '', width: 200, errorBuilder: (_, __, ___) => const Text('Image'))),
                            if (type == 'video') Text('🎥 Video: ${m['fileName'] ?? ''}\n${m['url'] ?? ''}', style: const TextStyle(fontSize: 12)),
                            if (type == 'voice') Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(_playingVoiceId == m.id && !_voicePaused ? Icons.pause_circle_filled : Icons.play_circle_fill, color: const Color(0xFFD4AF37), size: 32),
                                  onPressed: () => _toggleVoicePlayback(m.id, (m['url'] ?? '').toString()),
                                ),
                                const Text('Voice message'),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(mine ? 'You' : widget.otherName, style: const TextStyle(fontSize: 10, color: Colors.grey)),
                                if (mine && m['readAt'] != null) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.done_all, size: 13, color: Color(0xFF4FC3F7))),
                                if (m['forwarded'] == true) const Padding(padding: EdgeInsets.only(left: 5), child: Text('Forwarded', style: TextStyle(fontSize: 9, color: Colors.white54))),
                                if (m['editedAt'] != null) const Padding(
                                  padding: EdgeInsets.only(left: 6),
                                  child: Text('edited', style: TextStyle(fontSize: 9, color: Colors.white54)),
                                ),
                                PopupMenuButton<String>(
                                  padding: EdgeInsets.zero,
                                  iconSize: 18,
                                  onSelected: (action) {
                                    if (action == 'reply') _setReply(m);
                                    if (action == 'forward') _forwardMessage(m);
                                    if (action == 'translate') _translateMessage(m);
                                    if (action == 'edit') _editMessage(m);
                                    if (action == 'delete') _deleteMessage(m);
                                  },
                                  itemBuilder: (_) => [
                                    const PopupMenuItem(value: 'reply', child: Text('Reply')),
                                    const PopupMenuItem(value: 'forward', child: Text('Forward')),
                                    if (type == 'text') const PopupMenuItem(value: 'translate', child: Text('Translate')),
                                    if (mine && type == 'text') const PopupMenuItem(value: 'edit', child: Text('Edit')),
                                    if (mine) const PopupMenuItem(value: 'delete', child: Text('Delete')),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  IconButton(tooltip: 'Send photo', icon: const Icon(Icons.photo, color: Color(0xFFD4AF37)), onPressed: _uploading ? null : () => _pickAndSend('image')),
                  IconButton(tooltip: 'Send video', icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)), onPressed: _uploading ? null : () => _pickAndSend('video')),
                  IconButton(
                    tooltip: _isRecordingVoice ? 'Stop and send voice message' : 'Record voice message',
                    icon: Icon(_isRecordingVoice ? Icons.stop_circle : Icons.mic,
                        color: _isRecordingVoice ? Colors.redAccent : const Color(0xFFD4AF37)),
                    onPressed: _uploading ? null : (_isRecordingVoice ? _stopAndSendVoice : _startVoiceRecording),
                  ),
                                    Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (_replyTo != null) Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: const BoxDecoration(color: Color(0xFF332A16), border: Border(left: BorderSide(color: Color(0xFFD4AF37), width: 3))), child: Row(children: [Expanded(child: Text('Replying to ${_replyTo!['from']}: ${_replyTo!['text']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11))), IconButton(icon: const Icon(Icons.close, size: 16), onPressed: () => setState(() { _replyTo = null; _replyToId = null; }))])),
                    TextField(controller: _msgCtrl, enabled: !_isRecordingVoice, decoration: InputDecoration(hintText: _isRecordingVoice ? 'Recording voice message...' : 'Message...', border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)))),
                  ])),
                  const SizedBox(width: 6),
                  CircleAvatar(backgroundColor: const Color(0xFFD4AF37), child: IconButton(icon: const Icon(Icons.send, color: Colors.black), onPressed: _sendText)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ===== HAMZA AI ASSISTANT =====
class HamzaAIChatScreen extends StatefulWidget {
  const HamzaAIChatScreen({super.key});
  @override State<HamzaAIChatScreen> createState() => _HamzaAIChatScreenState();
}
class _HamzaAIChatScreenState extends State<HamzaAIChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final List<Map<String, String>> _messages = [];
  bool _sending = false;

  @override
  void dispose() { _controller.dispose(); _scrollController.dispose(); super.dispose(); }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(_scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _sendMessage() async {
    final prompt = _controller.text.trim();
    if (prompt.isEmpty || _sending) return;
    final previous = _messages.length > 10
        ? _messages.sublist(_messages.length - 10)
        : List<Map<String, String>>.from(_messages);
    final history = previous.map((item) => {
      'role': item['role'] == 'assistant' ? 'model' : 'user',
      'text': item['text'] ?? '',
    }).toList();
    _controller.clear();
    setState(() { _messages.add({'role': 'user', 'text': prompt}); _sending = true; });
    _scrollToBottom();
    try {
      final callable = FirebaseFunctions.instance.httpsCallable('askHamzaAI');
      final result = await callable.call({'message': prompt, 'history': history});
      final data = result.data;
      final reply = data is Map ? (data['reply'] ?? '').toString() : '';
      if (reply.trim().isEmpty) throw StateError('Hamza AI returned an empty answer.');
      if (!mounted) return;
      setState(() => _messages.add({'role': 'assistant', 'text': reply}));
    } catch (e) {
      if (mounted) setState(() => _messages.add({
        'role': 'assistant',
        'text': 'Hamza AI is not ready yet. The app administrator may need to configure its secure AI service. Details: $e',
      }));
    } finally {
      if (mounted) { setState(() => _sending = false); _scrollToBottom(); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(title: const Text('Hamza AI', style: TextStyle(color: Color(0xFFD4AF37))), backgroundColor: const Color(0xFF101010)),
      body: Column(children: [
        Expanded(
          child: _messages.isEmpty
            ? const Center(child: Padding(
                padding: EdgeInsets.all(28),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.auto_awesome, color: Color(0xFFD4AF37), size: 54),
                  SizedBox(height: 14),
                  Text('Hello! I’m Hamza AI.', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                  SizedBox(height: 8),
                  Text('Ask a question to get started.', style: TextStyle(color: Colors.white60)),
                ]),
              ))
            : ListView.builder(
                controller: _scrollController, padding: const EdgeInsets.all(14),
                itemCount: _messages.length + (_sending ? 1 : 0),
                itemBuilder: (context, index) {
                  if (_sending && index == _messages.length) {
                    return const Align(alignment: Alignment.centerLeft, child: Padding(
                      padding: EdgeInsets.all(12), child: Text('Hamza AI is thinking…', style: TextStyle(color: Color(0xFFD4AF37))),
                    ));
                  }
                  final item = _messages[index];
                  final mine = item['role'] == 'user';
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 320),
                      margin: const EdgeInsets.symmetric(vertical: 5),
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: mine ? const Color(0xFF332A16) : const Color(0xFF202020),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: mine ? const Color(0xFF8A6D1D) : const Color(0xFF333333)),
                      ),
                      child: SelectableText(item['text'] ?? ''),
                    ),
                  );
                },
              ),
        ),
        SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
          child: Row(children: [
            Expanded(child: TextField(
              controller: _controller, minLines: 1, maxLines: 4,
              textInputAction: TextInputAction.send, onSubmitted: (_) => _sendMessage(),
              decoration: InputDecoration(
                hintText: 'Ask Hamza AI…', filled: true, fillColor: const Color(0xFF171717),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
              ),
            )),
            const SizedBox(width: 8),
            CircleAvatar(backgroundColor: const Color(0xFFD4AF37), child: IconButton(
              onPressed: _sending ? null : _sendMessage,
              icon: const Icon(Icons.send, color: Colors.black),
            )),
          ]),
        )),
      ]),
    );
  }
}

// ===== PROFILE =====
class ProfileScreen extends StatefulWidget{final String myName;const ProfileScreen({super.key,required this.myName});@override State<ProfileScreen> createState()=>_ProfileScreenState();}
class _ProfileScreenState extends State<ProfileScreen>{
 final _name=TextEditingController();final _picker=img.ImagePicker();bool _loading=true,_discoverable=true;String? _photo,_phone;
 DocumentReference<Map<String,dynamic>> get _ref=>FirebaseFirestore.instance.collection('users').doc(widget.myName);
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final d=(await _ref.get()).data()??{};_name.text=(d['displayName']??d['username']??widget.myName).toString();_photo=d['photoUrl']?.toString();_phone=d['phoneNumber']?.toString()??FirebaseAuth.instance.currentUser?.phoneNumber;_discoverable=d['discoverableByPhone']!=false;if(mounted)setState(()=>_loading=false);}
 Future<void> _save() async {
  final n = _name.text.trim();
  if (n.isEmpty) return;
  await _ref.set({
   'displayName': n,
   'displayNameLower': n.toLowerCase(),
   'discoverableByPhone': _discoverable,
   if (_phone != null) 'phoneNumber': _phone,
   if (_phone != null) 'phoneSearch': _phone!.replaceAll(RegExp(r'[^0-9]'), ''),
  }, SetOptions(merge: true));
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw StateError('Please sign in again.');
  final isPhoneUsername = widget.myName.startsWith('+') && RegExp(r'^\\+[1-9][0-9]{7,14}').hasMatch(widget.myName) && widget.myName.length <= 16;
  final publicUsername = isPhoneUsername && !_discoverable ? 'user_' + user.uid.substring(0, 8) : widget.myName;
  await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({
   'uid': user.uid,
   'username': publicUsername,
   'displayName': n,
   'photoUrl': _photo,
   'discoverableByPhone': _discoverable,
   'online': true,
   if (_discoverable && _phone != null) 'phoneNumber': _phone,
   if (_discoverable && _phone != null) 'phoneSearch': _phone!.replaceAll(RegExp(r'[^0-9]'), ''),
   if (!_discoverable) 'phoneNumber': FieldValue.delete(),
   if (!_discoverable) 'phoneSearch': FieldValue.delete(),
  }, SetOptions(merge: true));
  if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile saved')));
 }
 Future<void> _changePhoto()async{final f=await _picker.pickImage(source:img.ImageSource.gallery,imageQuality:75);if(f==null)return;setState(()=>_loading=true);try{final u=await uploadToCloudinary(File(f.path),'image');if(u==null)throw StateError('Upload failed');await _ref.set({'photoUrl':u},SetOptions(merge:true));
  await FirebaseFirestore.instance.collection('publicProfiles').doc(FirebaseAuth.instance.currentUser!.uid).set({'photoUrl':u},SetOptions(merge:true));_photo=u;}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}if(mounted)setState(()=>_loading=false);}
 @override void dispose(){_name.dispose();super.dispose();}
 @override Widget build(BuildContext context){if(_loading)return const Center(child:CircularProgressIndicator());return ListView(padding:const EdgeInsets.all(22),children:[
  Center(child:GestureDetector(onTap:_changePhoto,child:CircleAvatar(radius:54,backgroundImage:_photo==null?null:NetworkImage(_photo!),child:_photo==null?const Icon(Icons.person,size:48):null))),
  const SizedBox(height:20),TextField(controller:_name,decoration:const InputDecoration(labelText:'Your name',border:OutlineInputBorder())),
  ListTile(leading:const Icon(Icons.phone),title:const Text('Verified phone'),subtitle:Text(_phone??'Not linked')),
  SwitchListTile(title:const Text('Allow people to find me by phone'),value:_discoverable,onChanged:(v)=>setState(()=>_discoverable=v)),
  ElevatedButton(onPressed:_save,child:const Text('SAVE PROFILE')),
 ]);}
}

// ===== STATUS: TEXT OR PHOTO, EXPIRES AFTER 24 HOURS =====
class StatusScreen extends StatefulWidget{final String myName;const StatusScreen({super.key,required this.myName});@override State<StatusScreen> createState()=>_StatusScreenState();}
class _StatusScreenState extends State<StatusScreen>{
 final _picker=img.ImagePicker();bool _uploading=false;
 Future<void> _save(String type,{String text='',String? url})async{final u=(await FirebaseFirestore.instance.collection('users').doc(widget.myName).get()).data()??{};final user=FirebaseAuth.instance.currentUser;if(user==null)throw StateError('Please sign in again.');final now=DateTime.now();await FirebaseFirestore.instance.collection('statuses').add({'owner':widget.myName,'ownerUid':user.uid,'displayName':u['displayName']??widget.myName,'photoUrl':u['photoUrl'],'type':type,'text':text,'mediaUrl':url,'createdAt':Timestamp.fromDate(now),'expiresAt':Timestamp.fromDate(now.add(const Duration(hours:24)))});}
 Future<void> _textStatus()async{final c=TextEditingController();final v=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Share text status'),content:TextField(controller:c,maxLength:500,maxLines:4,decoration:const InputDecoration(hintText:'What is happening?')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('CANCEL')),ElevatedButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('SHARE'))]));c.dispose();if(v!=null&&v.isNotEmpty){try{await _save('text',text:v);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}}}
 Future<void> _photoStatus()async{final f=await _picker.pickImage(source:img.ImageSource.gallery,imageQuality:80);if(f==null)return;setState(()=>_uploading=true);try{final u=await uploadToCloudinary(File(f.path),'image');if(u==null)throw StateError('Upload failed');await _save('image',url:u);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}finally{if(mounted)setState(()=>_uploading=false);}}
 @override Widget build(BuildContext context)=>Column(children:[
  Padding(padding:const EdgeInsets.all(12),child:Row(children:[Expanded(child:OutlinedButton.icon(onPressed:_uploading?null:_textStatus,icon:const Icon(Icons.edit),label:const Text('Text status'))),const SizedBox(width:8),Expanded(child:ElevatedButton.icon(onPressed:_uploading?null:_photoStatus,icon:const Icon(Icons.photo),label:Text(_uploading?'Uploading':'Photo status')))])),
  Expanded(child:StreamBuilder<QuerySnapshot>(stream:FirebaseFirestore.instance.collection('statuses').where('expiresAt',isGreaterThan:Timestamp.now()).snapshots(),builder:(context,s){
   if(s.hasError)return Center(child:Text('Status error: ${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());
   final docs=s.data!.docs.toList()..sort((a,b){final x=(a.data() as Map<String,dynamic>)['createdAt'] as Timestamp?,y=(b.data() as Map<String,dynamic>)['createdAt'] as Timestamp?;if(x==null&&y==null)return 0;if(x==null)return 1;if(y==null)return -1;return y.compareTo(x);});
   if(docs.isEmpty)return const Center(child:Text('No status yet. Share your first update.'));
   return ListView.builder(itemCount:docs.length,itemBuilder:(context,i){final d=docs[i].data() as Map<String,dynamic>;final n=(d['displayName']??d['owner']??'User').toString();final p=d['photoUrl']?.toString();final t=d['createdAt'] as Timestamp?;final age=t==null?'':DateTime.now().difference(t.toDate()).inHours.toString()+'h ago';
    return ListTile(leading:CircleAvatar(backgroundImage:p==null||p.isEmpty?null:NetworkImage(p),child:p==null||p.isEmpty?Text(n.isNotEmpty?n[0].toUpperCase():'?'):null),title:Text(d['owner']==widget.myName?'My status':n),subtitle:Text(d['type']=='image'?'Photo • $age':'${d['text']??''} • $age',maxLines:1,overflow:TextOverflow.ellipsis),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>StatusViewer(data:d))));
   });
  })),
 ]);}
class StatusViewer extends StatelessWidget{final Map<String,dynamic> data;const StatusViewer({super.key,required this.data});@override Widget build(BuildContext context){final image=data['type']=='image';return Scaffold(backgroundColor:Colors.black,appBar:AppBar(backgroundColor:Colors.black,foregroundColor:Colors.white,title:Text((data['displayName']??'Status').toString())),body:Center(child:image?InteractiveViewer(child:Image.network((data['mediaUrl']??'').toString(),fit:BoxFit.contain)):Padding(padding:const EdgeInsets.all(24),child:Text((data['text']??'').toString(),textAlign:TextAlign.center,style:const TextStyle(color:Colors.white,fontSize:26)))));}}
// ===== CALL SCREEN =====
class CallScreen extends StatefulWidget {
  final String callId; final String myName; final String otherName; final bool isCaller; final bool isVideo;
  const CallScreen({super.key, required this.callId, required this.myName, required this.otherName, required this.isCaller, required this.isVideo});
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  RTCPeerConnection? _pc;
  final _local = RTCVideoRenderer();
  final _remote = RTCVideoRenderer();
  MediaStream? _localStream;
  bool _muted = false; bool _speaker = false; bool _connected = false; bool _front = true;
  bool _localVideoExpanded = false;
  String _callStatus = 'Starting call...';
  StreamSubscription? _callSub; StreamSubscription? _candSub;
  Timer? _callTimeout;
  bool _remoteDescriptionReady = false;
  bool _handlingOffer = false;
  bool _handlingAnswer = false;
  bool _ending = false;
  final List<RTCIceCandidate> _pendingCandidates = [];

  @override
  void initState() {
    super.initState();
    _callTimeout = Timer(const Duration(seconds: 45), () async {
      if (!_connected && mounted) {
        try {
          await FirebaseFirestore.instance.collection('calls').doc(widget.callId)
              .set({'status': 'missed', 'endedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
        } catch (e) { debugPrint('Call timeout update failed: $e'); }
        _endLocal();
      }
    });
    _init();
  }

  Future<void> _init() async {
    try {
    if (mounted) setState(() => _callStatus = 'Preparing call...');
    await _local.initialize(); await _remote.initialize();
    // Start calls on the private earpiece; the in-call button can switch to loudspeaker.
    await Helper.setSpeakerphoneOn(false);
    _localStream = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': widget.isVideo ? {'facingMode': 'user'} : false});
    _local.srcObject = _localStream;
    final iceServers = await _loadIceServers();
    _pc = await createPeerConnection({
      'iceServers': iceServers,
      // Gather candidates early so direct peer-to-peer paths can be tested
      // quickly while TURN remains optional.
      'iceCandidatePoolSize': 10,
    });
    _pc!.onTrack = (e) {
      debugPrint('WebRTC remote track received: ${e.track.kind}, streams=${e.streams.length}');
      if (e.streams.isNotEmpty && mounted) {
        setState(() => _remote.srcObject = e.streams[0]);
      }
    };
    _pc!.onIceConnectionState = (state) {
      debugPrint('WebRTC ICE connection state: $state');
      if (!mounted) return;
      final label = state.toString().split('.').last;
      if (label.toLowerCase().contains('failed')) {
        setState(() => _callStatus = 'Direct network path failed. This network may require a TURN relay.');
      } else if (label.toLowerCase().contains('checking')) {
        setState(() => _callStatus = 'Checking network path...');
      } else if (label.toLowerCase().contains('connected') || label.toLowerCase().contains('completed')) {
        setState(() => _callStatus = 'Network path established; waiting for media...');
      }
    };
    _pc!.onIceCandidate = (c) async {
      if (c.candidate == null) return;
      try {
        await FirebaseFirestore.instance.collection('calls').doc(widget.callId).collection('candidates').add({
          'from': widget.myName,
          'fromUid': FirebaseAuth.instance.currentUser?.uid,
          'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex,
        });
      } catch (e) { debugPrint('Saving ICE candidate failed: $e'); }
    };
    _pc!.onConnectionState = (state) {
      if (!mounted) return;
      debugPrint('WebRTC peer connection state: $state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _callTimeout?.cancel();
        unawaited(stopRingtone());
        setState(() { _connected = true; _callStatus = 'Connected'; });
        unawaited(FirebaseFirestore.instance.collection('calls').doc(widget.callId)
            .set({'status': 'connected', 'connectedAt': FieldValue.serverTimestamp()},
                SetOptions(merge: true))
            .catchError((Object e) => debugPrint('Updating connected call status failed: $e')));
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnecting) {
        setState(() => _callStatus = 'Connecting audio and video...');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        setState(() => _callStatus = 'Connection failed. This network may require a TURN relay.');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        setState(() => _callStatus = 'Reconnecting...');
      }
    };
    // Wait for every local audio/video track to be attached before creating SDP.
    // Creating the offer too early can negotiate a call with no media tracks.
    for (final track in _localStream!.getTracks()) {
      await _pc!.addTrack(track, _localStream!);
    }
    if (widget.isCaller) {
      var offer = await _pc!.createOffer();
      await _pc!.setLocalDescription(offer);
      await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set({'offer': offer.toMap()}, SetOptions(merge: true));
    }
    _callSub = FirebaseFirestore.instance.collection('calls').doc(widget.callId).snapshots().listen((doc) async {
      if (!doc.exists) return;
      var d = doc.data()!;
      if (widget.isCaller && ['accepted','connected','ended','missed','rejected'].contains(d['status'])) unawaited(stopRingtone());
      if (d['status'] == 'ended' || d['status'] == 'missed' || d['status'] == 'rejected') { _endLocal(); return; }
      if (!widget.isCaller && d['offer'] != null && !_handlingOffer && !_remoteDescriptionReady) {
        _handlingOffer = true;
        try {
          await _pc!.setRemoteDescription(RTCSessionDescription(d['offer']['sdp'], d['offer']['type']));
          _remoteDescriptionReady = true;
          await _flushPendingCandidates();
          final answer = await _pc!.createAnswer();
          await _pc!.setLocalDescription(answer);
          await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set(
            {'answer': answer.toMap(), 'status': 'accepted'}, SetOptions(merge: true));
        } finally {
          _handlingOffer = false;
        }
      }
      if (widget.isCaller && d['answer'] != null && !_handlingAnswer && !_remoteDescriptionReady) {
        _handlingAnswer = true;
        try {
          await _pc!.setRemoteDescription(RTCSessionDescription(d['answer']['sdp'], d['answer']['type']));
          _remoteDescriptionReady = true;
          await _flushPendingCandidates();
        } finally {
          _handlingAnswer = false;
        }
      }
    }, onError: (e) { debugPrint('Call signaling listener failed: $e'); if (mounted) _endCall(); });
    _candSub = FirebaseFirestore.instance.collection('calls').doc(widget.callId).collection('candidates').snapshots().listen((snap) {
      for (var doc in snap.docChanges) {
        if (doc.type == DocumentChangeType.added) {
          var cd = doc.doc.data()!;
          final myUid = FirebaseAuth.instance.currentUser?.uid;
          final isOtherUser = cd['fromUid'] != null && myUid != null
              ? cd['fromUid'] != myUid
              : cd['from'] != widget.myName;
          if (isOtherUser && cd['candidate'] != null) {
            final candidate = RTCIceCandidate(
              cd['candidate'] as String?,
              cd['sdpMid'] as String?,
              (cd['sdpMLineIndex'] as num?)?.toInt(),
            );
            if (_remoteDescriptionReady) {
              _pc!.addCandidate(candidate).catchError((e) => debugPrint('Adding ICE candidate failed: $e'));
            } else {
              _pendingCandidates.add(candidate);
            }
          }
        }
      }
    }, onError: (e) {
      debugPrint('ICE candidate listener failed: $e');
      if (mounted) setState(() => _callStatus = 'Could not receive network candidates');
    });
    } catch (e, st) {
      debugPrint('Call setup failed: $e\\n$st');
      if (mounted) setState(() => _callStatus = 'Call setup failed: $e');
    }
  }

  // Public STUN fallback improves direct peer-to-peer discovery without
  // requiring billing or exposing any relay credentials in the mobile app.
  // STUN cannot relay media; some restrictive networks still require TURN.
  List<Map<String, dynamic>> _directIceServers() => [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {'urls': 'stun:stun2.l.google.com:19302'},
    {'urls': 'stun:stun3.l.google.com:19302'},
    {'urls': 'stun:stun4.l.google.com:19302'},
  ];

  // Fetch short-lived TURN credentials from our authenticated Worker.
  // The Cloudflare API secret must never be embedded in this mobile app.
  Future<List<Map<String, dynamic>>> _loadIceServers() async {
    const endpoint = String.fromEnvironment('TURN_CONFIG_URL');
    if (endpoint.isEmpty) {
      _callStatus = 'Trying a direct connection (TURN not set up)';
      debugPrint('TURN_CONFIG_URL is empty; trying multiple STUN servers. Some restrictive networks still require TURN.');
      return _directIceServers();
    }
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('You must be signed in to place a call');
      final token = await user.getIdToken();
      final response = await http.post(
        Uri.parse(endpoint),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw HttpException('TURN service returned ${response.statusCode}');
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final servers = body['iceServers'];
      if (servers is! List || servers.isEmpty) {
        throw const FormatException('TURN service returned no ICE servers');
      }
      _callStatus = 'Connecting securely...';
      return servers.map((server) => Map<String, dynamic>.from(server as Map)).toList();
    } catch (e) {
      debugPrint('TURN credentials unavailable: $e');
      _callStatus = 'TURN unavailable — trying direct connection';
      return _directIceServers();
    }
  }

  Future<void> _flushPendingCandidates() async {
    final pending = List<RTCIceCandidate>.from(_pendingCandidates);
    _pendingCandidates.clear();
    for (final candidate in pending) {
      try { await _pc?.addCandidate(candidate); }
      catch (e) { debugPrint('Queued ICE candidate failed: $e'); }
    }
  }

  Future<void> _toggleMute() async {
    _localStream?.getAudioTracks().forEach((t) => t.enabled = _muted);
    setState(() => _muted = !_muted);
  }
  Future<void> _toggleSpeaker() async {
    final nextSpeakerState = !_speaker;
    try {
      await Helper.setSpeakerphoneOn(nextSpeakerState);
      if (mounted) setState(() => _speaker = nextSpeakerState);
    } catch (e) {
      debugPrint('Changing call audio output failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not change audio output: $e')),
        );
      }
    }
  }
  Future<void> _switchCamera() async {
    try {
      final tracks = _localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
      if (tracks.isEmpty) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera is not available in this call')),
        );
        return;
      }
      await Helper.switchCamera(tracks.first);
      if (mounted) setState(() => _front = !_front);
    } catch (e) {
      debugPrint('Camera switch failed: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not switch camera: $e')),
      );
    }
  }
  Future<void> _endCall() async {
    await stopRingtone();
    await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set({'status': 'ended'}, SetOptions(merge: true));
    _endLocal();
  }
  void _endLocal() async {
    if (_ending) return;
    _ending = true;
    await stopRingtone();
    _callTimeout?.cancel();
    await _callSub?.cancel(); await _candSub?.cancel();
    await _pc?.close(); await _localStream?.dispose();
    _local.dispose(); _remote.dispose();
    if (mounted && Navigator.of(context).canPop()) Navigator.pop(context);
  }
  @override
  void dispose() {
    _callTimeout?.cancel();
    _callSub?.cancel(); _candSub?.cancel();
    _pc?.close(); _localStream?.dispose(); _local.dispose(); _remote.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            if (widget.isVideo)
              Positioned.fill(
                child: GestureDetector(
                  onTap: () => setState(() => _localVideoExpanded = !_localVideoExpanded),
                  child: RTCVideoView(
                    _localVideoExpanded ? _local : _remote,
                    mirror: _localVideoExpanded ? _front : false,
                  ),
                ),
              )
            else
              Positioned.fill(
                child: Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  CircleAvatar(radius: 60, child: Text(widget.otherName[0].toUpperCase(), style: const TextStyle(fontSize: 40))),
                  const SizedBox(height: 16),
                  Text(widget.otherName, style: const TextStyle(color: Colors.white, fontSize: 24)),
                  Text(_callStatus, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                ])),
              ),
            if (widget.isVideo)
              Positioned(
                top: 16, right: 16, width: 120, height: 170,
                child: GestureDetector(
                  onTap: () => setState(() => _localVideoExpanded = !_localVideoExpanded),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        RTCVideoView(
                          _localVideoExpanded ? _remote : _local,
                          mirror: _localVideoExpanded ? false : _front,
                        ),
                        Positioned(
                          right: 6, bottom: 6,
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Icon(Icons.swap_horiz, color: Colors.white, size: 18),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (widget.isVideo) Positioned(
              top: 16, left: 16, right: 150,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                child: Text(_callStatus, style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),
            Positioned(bottom: 30, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              FloatingActionButton(backgroundColor: _muted ? Colors.white : Colors.grey.shade800, onPressed: _toggleMute, child: Icon(_muted ? Icons.mic_off : Icons.mic, color: _muted ? Colors.black : Colors.white)),
              FloatingActionButton(backgroundColor: _speaker ? Colors.white : Colors.grey.shade800, onPressed: _toggleSpeaker, child: Icon(Icons.volume_up, color: _speaker ? Colors.black : Colors.white)),
              if (widget.isVideo) FloatingActionButton(backgroundColor: Colors.grey.shade800, onPressed: _switchCamera, child: const Icon(Icons.switch_camera, color: Colors.white)),
              FloatingActionButton(backgroundColor: Colors.red, onPressed: _endCall, child: const Icon(Icons.call_end, color: Colors.white)),
            ])),
          ],
        ),
      ),
    );
  }
}
).hasMatch(widget.myName) && widget.myName.length <= 16;
  final publicUsername = isPhoneUsername && !_discoverable ? 'user_' + user.uid.substring(0, 8) : widget.myName;
  await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({
   'uid': user.uid,
   'username': publicUsername,
   'displayName': n,
   'photoUrl': _photo,
   'discoverableByPhone': _discoverable,
   'online': true,
   if (_discoverable && _phone != null) 'phoneNumber': _phone,
   if (_discoverable && _phone != null) 'phoneSearch': _phone!.replaceAll(RegExp(r'[^0-9]'), ''),
   if (!_discoverable) 'phoneNumber': FieldValue.delete(),
   if (!_discoverable) 'phoneSearch': FieldValue.delete(),
  }, SetOptions(merge: true));
  if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile saved')));
 }
 Future<void> _changePhoto()async{final f=await _picker.pickImage(source:img.ImageSource.gallery,imageQuality:75);if(f==null)return;setState(()=>_loading=true);try{final u=await uploadToCloudinary(File(f.path),'image');if(u==null)throw StateError('Upload failed');await _ref.set({'photoUrl':u},SetOptions(merge:true));
  await FirebaseFirestore.instance.collection('publicProfiles').doc(FirebaseAuth.instance.currentUser!.uid).set({'photoUrl':u},SetOptions(merge:true));_photo=u;}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}if(mounted)setState(()=>_loading=false);}
 @override void dispose(){_name.dispose();super.dispose();}
 @override Widget build(BuildContext context){if(_loading)return const Center(child:CircularProgressIndicator());return ListView(padding:const EdgeInsets.all(22),children:[
  Center(child:GestureDetector(onTap:_changePhoto,child:CircleAvatar(radius:54,backgroundImage:_photo==null?null:NetworkImage(_photo!),child:_photo==null?const Icon(Icons.person,size:48):null))),
  const SizedBox(height:20),TextField(controller:_name,decoration:const InputDecoration(labelText:'Your name',border:OutlineInputBorder())),
  ListTile(leading:const Icon(Icons.phone),title:const Text('Verified phone'),subtitle:Text(_phone??'Not linked')),
  SwitchListTile(title:const Text('Allow people to find me by phone'),value:_discoverable,onChanged:(v)=>setState(()=>_discoverable=v)),
  ElevatedButton(onPressed:_save,child:const Text('SAVE PROFILE')),
 ]);}
}

// ===== STATUS: TEXT OR PHOTO, EXPIRES AFTER 24 HOURS =====
class StatusScreen extends StatefulWidget{final String myName;const StatusScreen({super.key,required this.myName});@override State<StatusScreen> createState()=>_StatusScreenState();}
class _StatusScreenState extends State<StatusScreen>{
 final _picker=img.ImagePicker();bool _uploading=false;
 Future<void> _save(String type,{String text='',String? url})async{final u=(await FirebaseFirestore.instance.collection('users').doc(widget.myName).get()).data()??{};final user=FirebaseAuth.instance.currentUser;if(user==null)throw StateError('Please sign in again.');final now=DateTime.now();await FirebaseFirestore.instance.collection('statuses').add({'owner':widget.myName,'ownerUid':user.uid,'displayName':u['displayName']??widget.myName,'photoUrl':u['photoUrl'],'type':type,'text':text,'mediaUrl':url,'createdAt':Timestamp.fromDate(now),'expiresAt':Timestamp.fromDate(now.add(const Duration(hours:24)))});}
 Future<void> _textStatus()async{final c=TextEditingController();final v=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Share text status'),content:TextField(controller:c,maxLength:500,maxLines:4,decoration:const InputDecoration(hintText:'What is happening?')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('CANCEL')),ElevatedButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('SHARE'))]));c.dispose();if(v!=null&&v.isNotEmpty){try{await _save('text',text:v);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}}}
 Future<void> _photoStatus()async{final f=await _picker.pickImage(source:img.ImageSource.gallery,imageQuality:80);if(f==null)return;setState(()=>_uploading=true);try{final u=await uploadToCloudinary(File(f.path),'image');if(u==null)throw StateError('Upload failed');await _save('image',url:u);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}finally{if(mounted)setState(()=>_uploading=false);}}
 @override Widget build(BuildContext context)=>Column(children:[
  Padding(padding:const EdgeInsets.all(12),child:Row(children:[Expanded(child:OutlinedButton.icon(onPressed:_uploading?null:_textStatus,icon:const Icon(Icons.edit),label:const Text('Text status'))),const SizedBox(width:8),Expanded(child:ElevatedButton.icon(onPressed:_uploading?null:_photoStatus,icon:const Icon(Icons.photo),label:Text(_uploading?'Uploading':'Photo status')))])),
  Expanded(child:StreamBuilder<QuerySnapshot>(stream:FirebaseFirestore.instance.collection('statuses').where('expiresAt',isGreaterThan:Timestamp.now()).snapshots(),builder:(context,s){
   if(s.hasError)return Center(child:Text('Status error: ${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());
   final docs=s.data!.docs.toList()..sort((a,b){final x=(a.data() as Map<String,dynamic>)['createdAt'] as Timestamp?,y=(b.data() as Map<String,dynamic>)['createdAt'] as Timestamp?;if(x==null&&y==null)return 0;if(x==null)return 1;if(y==null)return -1;return y.compareTo(x);});
   if(docs.isEmpty)return const Center(child:Text('No status yet. Share your first update.'));
   return ListView.builder(itemCount:docs.length,itemBuilder:(context,i){final d=docs[i].data() as Map<String,dynamic>;final n=(d['displayName']??d['owner']??'User').toString();final p=d['photoUrl']?.toString();final t=d['createdAt'] as Timestamp?;final age=t==null?'':DateTime.now().difference(t.toDate()).inHours.toString()+'h ago';
    return ListTile(leading:CircleAvatar(backgroundImage:p==null||p.isEmpty?null:NetworkImage(p),child:p==null||p.isEmpty?Text(n.isNotEmpty?n[0].toUpperCase():'?'):null),title:Text(d['owner']==widget.myName?'My status':n),subtitle:Text(d['type']=='image'?'Photo • $age':'${d['text']??''} • $age',maxLines:1,overflow:TextOverflow.ellipsis),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>StatusViewer(data:d))));
   });
  })),
 ]);}
class StatusViewer extends StatelessWidget{final Map<String,dynamic> data;const StatusViewer({super.key,required this.data});@override Widget build(BuildContext context){final image=data['type']=='image';return Scaffold(backgroundColor:Colors.black,appBar:AppBar(backgroundColor:Colors.black,foregroundColor:Colors.white,title:Text((data['displayName']??'Status').toString())),body:Center(child:image?InteractiveViewer(child:Image.network((data['mediaUrl']??'').toString(),fit:BoxFit.contain)):Padding(padding:const EdgeInsets.all(24),child:Text((data['text']??'').toString(),textAlign:TextAlign.center,style:const TextStyle(color:Colors.white,fontSize:26)))));}}
// ===== CALL SCREEN =====
class CallScreen extends StatefulWidget {
  final String callId; final String myName; final String otherName; final bool isCaller; final bool isVideo;
  const CallScreen({super.key, required this.callId, required this.myName, required this.otherName, required this.isCaller, required this.isVideo});
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  RTCPeerConnection? _pc;
  final _local = RTCVideoRenderer();
  final _remote = RTCVideoRenderer();
  MediaStream? _localStream;
  bool _muted = false; bool _speaker = false; bool _connected = false; bool _front = true;
  bool _localVideoExpanded = false;
  String _callStatus = 'Starting call...';
  StreamSubscription? _callSub; StreamSubscription? _candSub;
  Timer? _callTimeout;
  bool _remoteDescriptionReady = false;
  bool _handlingOffer = false;
  bool _handlingAnswer = false;
  bool _ending = false;
  final List<RTCIceCandidate> _pendingCandidates = [];

  @override
  void initState() {
    super.initState();
    _callTimeout = Timer(const Duration(seconds: 45), () async {
      if (!_connected && mounted) {
        try {
          await FirebaseFirestore.instance.collection('calls').doc(widget.callId)
              .set({'status': 'missed', 'endedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
        } catch (e) { debugPrint('Call timeout update failed: $e'); }
        _endLocal();
      }
    });
    _init();
  }

  Future<void> _init() async {
    try {
    if (mounted) setState(() => _callStatus = 'Preparing call...');
    await _local.initialize(); await _remote.initialize();
    // Start calls on the private earpiece; the in-call button can switch to loudspeaker.
    await Helper.setSpeakerphoneOn(false);
    _localStream = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': widget.isVideo ? {'facingMode': 'user'} : false});
    _local.srcObject = _localStream;
    final iceServers = await _loadIceServers();
    _pc = await createPeerConnection({
      'iceServers': iceServers,
      // Gather candidates early so direct peer-to-peer paths can be tested
      // quickly while TURN remains optional.
      'iceCandidatePoolSize': 10,
    });
    _pc!.onTrack = (e) {
      debugPrint('WebRTC remote track received: ${e.track.kind}, streams=${e.streams.length}');
      if (e.streams.isNotEmpty && mounted) {
        setState(() => _remote.srcObject = e.streams[0]);
      }
    };
    _pc!.onIceConnectionState = (state) {
      debugPrint('WebRTC ICE connection state: $state');
      if (!mounted) return;
      final label = state.toString().split('.').last;
      if (label.toLowerCase().contains('failed')) {
        setState(() => _callStatus = 'Direct network path failed. This network may require a TURN relay.');
      } else if (label.toLowerCase().contains('checking')) {
        setState(() => _callStatus = 'Checking network path...');
      } else if (label.toLowerCase().contains('connected') || label.toLowerCase().contains('completed')) {
        setState(() => _callStatus = 'Network path established; waiting for media...');
      }
    };
    _pc!.onIceCandidate = (c) async {
      if (c.candidate == null) return;
      try {
        await FirebaseFirestore.instance.collection('calls').doc(widget.callId).collection('candidates').add({
          'from': widget.myName,
          'fromUid': FirebaseAuth.instance.currentUser?.uid,
          'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex,
        });
      } catch (e) { debugPrint('Saving ICE candidate failed: $e'); }
    };
    _pc!.onConnectionState = (state) {
      if (!mounted) return;
      debugPrint('WebRTC peer connection state: $state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _callTimeout?.cancel();
        unawaited(stopRingtone());
        setState(() { _connected = true; _callStatus = 'Connected'; });
        unawaited(FirebaseFirestore.instance.collection('calls').doc(widget.callId)
            .set({'status': 'connected', 'connectedAt': FieldValue.serverTimestamp()},
                SetOptions(merge: true))
            .catchError((Object e) => debugPrint('Updating connected call status failed: $e')));
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnecting) {
        setState(() => _callStatus = 'Connecting audio and video...');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        setState(() => _callStatus = 'Connection failed. This network may require a TURN relay.');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        setState(() => _callStatus = 'Reconnecting...');
      }
    };
    // Wait for every local audio/video track to be attached before creating SDP.
    // Creating the offer too early can negotiate a call with no media tracks.
    for (final track in _localStream!.getTracks()) {
      await _pc!.addTrack(track, _localStream!);
    }
    if (widget.isCaller) {
      var offer = await _pc!.createOffer();
      await _pc!.setLocalDescription(offer);
      await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set({'offer': offer.toMap()}, SetOptions(merge: true));
    }
    _callSub = FirebaseFirestore.instance.collection('calls').doc(widget.callId).snapshots().listen((doc) async {
      if (!doc.exists) return;
      var d = doc.data()!;
      if (widget.isCaller && ['accepted','connected','ended','missed','rejected'].contains(d['status'])) unawaited(stopRingtone());
      if (d['status'] == 'ended' || d['status'] == 'missed' || d['status'] == 'rejected') { _endLocal(); return; }
      if (!widget.isCaller && d['offer'] != null && !_handlingOffer && !_remoteDescriptionReady) {
        _handlingOffer = true;
        try {
          await _pc!.setRemoteDescription(RTCSessionDescription(d['offer']['sdp'], d['offer']['type']));
          _remoteDescriptionReady = true;
          await _flushPendingCandidates();
          final answer = await _pc!.createAnswer();
          await _pc!.setLocalDescription(answer);
          await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set(
            {'answer': answer.toMap(), 'status': 'accepted'}, SetOptions(merge: true));
        } finally {
          _handlingOffer = false;
        }
      }
      if (widget.isCaller && d['answer'] != null && !_handlingAnswer && !_remoteDescriptionReady) {
        _handlingAnswer = true;
        try {
          await _pc!.setRemoteDescription(RTCSessionDescription(d['answer']['sdp'], d['answer']['type']));
          _remoteDescriptionReady = true;
          await _flushPendingCandidates();
        } finally {
          _handlingAnswer = false;
        }
      }
    }, onError: (e) { debugPrint('Call signaling listener failed: $e'); if (mounted) _endCall(); });
    _candSub = FirebaseFirestore.instance.collection('calls').doc(widget.callId).collection('candidates').snapshots().listen((snap) {
      for (var doc in snap.docChanges) {
        if (doc.type == DocumentChangeType.added) {
          var cd = doc.doc.data()!;
          final myUid = FirebaseAuth.instance.currentUser?.uid;
          final isOtherUser = cd['fromUid'] != null && myUid != null
              ? cd['fromUid'] != myUid
              : cd['from'] != widget.myName;
          if (isOtherUser && cd['candidate'] != null) {
            final candidate = RTCIceCandidate(
              cd['candidate'] as String?,
              cd['sdpMid'] as String?,
              (cd['sdpMLineIndex'] as num?)?.toInt(),
            );
            if (_remoteDescriptionReady) {
              _pc!.addCandidate(candidate).catchError((e) => debugPrint('Adding ICE candidate failed: $e'));
            } else {
              _pendingCandidates.add(candidate);
            }
          }
        }
      }
    }, onError: (e) {
      debugPrint('ICE candidate listener failed: $e');
      if (mounted) setState(() => _callStatus = 'Could not receive network candidates');
    });
    } catch (e, st) {
      debugPrint('Call setup failed: $e\\n$st');
      if (mounted) setState(() => _callStatus = 'Call setup failed: $e');
    }
  }

  // Public STUN fallback improves direct peer-to-peer discovery without
  // requiring billing or exposing any relay credentials in the mobile app.
  // STUN cannot relay media; some restrictive networks still require TURN.
  List<Map<String, dynamic>> _directIceServers() => [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {'urls': 'stun:stun2.l.google.com:19302'},
    {'urls': 'stun:stun3.l.google.com:19302'},
    {'urls': 'stun:stun4.l.google.com:19302'},
  ];

  // Fetch short-lived TURN credentials from our authenticated Worker.
  // The Cloudflare API secret must never be embedded in this mobile app.
  Future<List<Map<String, dynamic>>> _loadIceServers() async {
    const endpoint = String.fromEnvironment('TURN_CONFIG_URL');
    if (endpoint.isEmpty) {
      _callStatus = 'Trying a direct connection (TURN not set up)';
      debugPrint('TURN_CONFIG_URL is empty; trying multiple STUN servers. Some restrictive networks still require TURN.');
      return _directIceServers();
    }
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('You must be signed in to place a call');
      final token = await user.getIdToken();
      final response = await http.post(
        Uri.parse(endpoint),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw HttpException('TURN service returned ${response.statusCode}');
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final servers = body['iceServers'];
      if (servers is! List || servers.isEmpty) {
        throw const FormatException('TURN service returned no ICE servers');
      }
      _callStatus = 'Connecting securely...';
      return servers.map((server) => Map<String, dynamic>.from(server as Map)).toList();
    } catch (e) {
      debugPrint('TURN credentials unavailable: $e');
      _callStatus = 'TURN unavailable — trying direct connection';
      return _directIceServers();
    }
  }

  Future<void> _flushPendingCandidates() async {
    final pending = List<RTCIceCandidate>.from(_pendingCandidates);
    _pendingCandidates.clear();
    for (final candidate in pending) {
      try { await _pc?.addCandidate(candidate); }
      catch (e) { debugPrint('Queued ICE candidate failed: $e'); }
    }
  }

  Future<void> _toggleMute() async {
    _localStream?.getAudioTracks().forEach((t) => t.enabled = _muted);
    setState(() => _muted = !_muted);
  }
  Future<void> _toggleSpeaker() async {
    final nextSpeakerState = !_speaker;
    try {
      await Helper.setSpeakerphoneOn(nextSpeakerState);
      if (mounted) setState(() => _speaker = nextSpeakerState);
    } catch (e) {
      debugPrint('Changing call audio output failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not change audio output: $e')),
        );
      }
    }
  }
  Future<void> _switchCamera() async {
    try {
      final tracks = _localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
      if (tracks.isEmpty) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera is not available in this call')),
        );
        return;
      }
      await Helper.switchCamera(tracks.first);
      if (mounted) setState(() => _front = !_front);
    } catch (e) {
      debugPrint('Camera switch failed: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not switch camera: $e')),
      );
    }
  }
  Future<void> _endCall() async {
    await stopRingtone();
    await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set({'status': 'ended'}, SetOptions(merge: true));
    _endLocal();
  }
  void _endLocal() async {
    if (_ending) return;
    _ending = true;
    await stopRingtone();
    _callTimeout?.cancel();
    await _callSub?.cancel(); await _candSub?.cancel();
    await _pc?.close(); await _localStream?.dispose();
    _local.dispose(); _remote.dispose();
    if (mounted && Navigator.of(context).canPop()) Navigator.pop(context);
  }
  @override
  void dispose() {
    _callTimeout?.cancel();
    _callSub?.cancel(); _candSub?.cancel();
    _pc?.close(); _localStream?.dispose(); _local.dispose(); _remote.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            if (widget.isVideo)
              Positioned.fill(
                child: GestureDetector(
                  onTap: () => setState(() => _localVideoExpanded = !_localVideoExpanded),
                  child: RTCVideoView(
                    _localVideoExpanded ? _local : _remote,
                    mirror: _localVideoExpanded ? _front : false,
                  ),
                ),
              )
            else
              Positioned.fill(
                child: Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  CircleAvatar(radius: 60, child: Text(widget.otherName[0].toUpperCase(), style: const TextStyle(fontSize: 40))),
                  const SizedBox(height: 16),
                  Text(widget.otherName, style: const TextStyle(color: Colors.white, fontSize: 24)),
                  Text(_callStatus, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                ])),
              ),
            if (widget.isVideo)
              Positioned(
                top: 16, right: 16, width: 120, height: 170,
                child: GestureDetector(
                  onTap: () => setState(() => _localVideoExpanded = !_localVideoExpanded),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        RTCVideoView(
                          _localVideoExpanded ? _remote : _local,
                          mirror: _localVideoExpanded ? false : _front,
                        ),
                        Positioned(
                          right: 6, bottom: 6,
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Icon(Icons.swap_horiz, color: Colors.white, size: 18),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (widget.isVideo) Positioned(
              top: 16, left: 16, right: 150,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                child: Text(_callStatus, style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),
            Positioned(bottom: 30, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              FloatingActionButton(backgroundColor: _muted ? Colors.white : Colors.grey.shade800, onPressed: _toggleMute, child: Icon(_muted ? Icons.mic_off : Icons.mic, color: _muted ? Colors.black : Colors.white)),
              FloatingActionButton(backgroundColor: _speaker ? Colors.white : Colors.grey.shade800, onPressed: _toggleSpeaker, child: Icon(Icons.volume_up, color: _speaker ? Colors.black : Colors.white)),
              if (widget.isVideo) FloatingActionButton(backgroundColor: Colors.grey.shade800, onPressed: _switchCamera, child: const Icon(Icons.switch_camera, color: Colors.white)),
              FloatingActionButton(backgroundColor: Colors.red, onPressed: _endCall, child: const Icon(Icons.call_end, color: Colors.white)),
            ])),
          ],
        ),
      ),
    );
  }
}
).hasMatch(email)) {
      setState(() => _message = 'Enter a valid email address.');
      return;
    }
    if (password.length < 8) {
      setState(() => _message = 'Password must be at least 8 characters.');
      return;
    }

    setState(() { _busy = true; _message = 'Creating your account…'; });
    User? newUser;
    try {
      final credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      newUser = credential.user;
      if (newUser == null) throw StateError('Firebase did not return a user.');
      await newUser.updateDisplayName(username);

      // Keep registration details private until the user verifies their email.
      // No username claim or public profile is created at this stage.
      await FirebaseFirestore.instance.collection('privateUsers').doc(newUser.uid).set({
        'email': email,
        'pendingUsername': username,
        'pendingDisplayName': displayName,
        'pendingEmailVerification': true,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      await newUser.sendEmailVerification();
      if (mounted) {
        setState(() => _message = 'Account started. Check your email and tap the verification link. Your profile will be published after verification.');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() => _message = e.code == 'email-already-in-use'
          ? 'This email already has an account. Please log in.'
          : (e.message ?? 'Could not create account.'));
      }
    } catch (e) {
      if (newUser != null) {
        try {
          await FirebaseFirestore.instance.collection('privateUsers').doc(newUser.uid).delete();
          await newUser.delete();
        } catch (_) {
          await FirebaseAuth.instance.signOut();
        }
      }
      if (mounted) setState(() => _message = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loginWithEmail() async {
    final email = _email.text.trim().toLowerCase(), password = _password.text;
    if (email.isEmpty || password.isEmpty) { setState(() => _message = 'Enter your email and password.'); return; }
    setState(() { _busy = true; _message = 'Signing in…'; });
    try {
      final result = await FirebaseAuth.instance.signInWithEmailAndPassword(email: email, password: password);
      final user = result.user!;
      final profile = await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).get();
      final username = (profile.data()?['username'] ?? user.displayName ?? '').toString().trim().toLowerCase();
      if (username.isNotEmpty) {
        await user.updateDisplayName(username);
        await FirebaseFirestore.instance.collection('users').doc(username).set({'uid': user.uid, 'username': username, 'online': true}, SetOptions(merge: true));
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'Login failed.');
    } catch (e) {
      if (mounted) setState(() => _message = 'Could not load your profile: $e');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _legacyLogin() async {
    final name = _legacyUsername.text.trim().toLowerCase(), password = _password.text;
    if (name.isEmpty || password.isEmpty) { setState(() => _message = 'Enter your old username and password.'); return; }
    setState(() { _busy = true; _message = 'Signing in…'; });
    try {
      final result = await FirebaseAuth.instance.signInWithEmailAndPassword(email: '$name@hamzajani.app', password: password);
      final user = result.user!;
      await user.updateDisplayName(name);
      await FirebaseFirestore.instance.collection('users').doc(name).set({'username': name, 'uid': user.uid, 'online': true}, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({'uid': user.uid, 'username': name, 'displayName': name, 'displayNameLower': name, 'online': true, 'discoverableByPhone': false}, SetOptions(merge: true));
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'Login failed.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _savePhone(User user) async {
    final number = user.phoneNumber;
    if (number == null || number.isEmpty) throw StateError('Verified phone number missing.');
    final ref = FirebaseFirestore.instance.collection('users').doc(number);
    final old = await ref.get();
    final data = old.data() ?? {};
    await ref.set({'username': number, 'phoneNumber': number, 'phoneSearch': number.replaceAll(RegExp(r'[^0-9]'), ''), 'uid': user.uid, 'displayName': data['displayName'] ?? 'New User', 'discoverableByPhone': data['discoverableByPhone'] != false, if (!old.exists) 'createdAt': FieldValue.serverTimestamp(), 'online': true}, SetOptions(merge: true));
    final discoverable = data['discoverableByPhone'] != false;
    final publicUsername = discoverable ? number : 'user_' + user.uid.substring(0, 8);
    await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({
      'uid': user.uid, 'username': publicUsername, 'displayName': data['displayName'] ?? 'New User',
      'displayNameLower': (data['displayName'] ?? 'New User').toString().toLowerCase(),
      'discoverableByPhone': discoverable, 'online': true,
      if (discoverable) ...{'phoneNumber': number, 'phoneSearch': number.replaceAll(RegExp(r'[^0-9]'), '')},
      if (!discoverable) 'phoneNumber': FieldValue.delete(), if (!discoverable) 'phoneSearch': FieldValue.delete(),
      if (data['photoUrl'] != null) 'photoUrl': data['photoUrl'],
    }, SetOptions(merge: true));
  }

  Future<void> _sendOtp() async {
    if (_busy) return;
    var national = _phone.text.trim().replaceAll(RegExp(r'[^0-9]'), '');
    if (national.startsWith(_countryCode)) national = national.substring(_countryCode.length);
    if (national.startsWith('0')) national = national.substring(1);
    final number = '+$_countryCode$national';
    if (!RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(number)) { setState(() => _message = 'Enter a valid phone number.'); return; }
    setState(() { _busy = true; _message = 'Requesting OTP…'; });
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: number, timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) async {
          try {
            final result = await FirebaseAuth.instance.signInWithCredential(credential);
            await _savePhone(result.user!);
            if (mounted) setState(() { _busy = false; _message = 'Phone verified.'; });
          } catch (e) { if (mounted) setState(() { _busy = false; _message = 'Sign-in failed: $e'; }); }
        },
        verificationFailed: (error) {
          if (mounted) setState(() { _busy = false; _message = 'OTP failed (' + error.code + '): ' + (error.message ?? 'Try again.'); });
        },
        codeSent: (id, token) { if (mounted) setState(() { _verificationId = id; _busy = false; _message = 'OTP sent. Enter the 6-digit code.'; }); },
        codeAutoRetrievalTimeout: (id) { _verificationId = id; if (mounted) setState(() => _busy = false); },
      );
    } catch (e) { if (mounted) setState(() { _busy = false; _message = 'Could not request OTP: $e'; }); }
  }

  Future<void> _verifyOtp() async {
    if (_verificationId == null || _otp.text.trim().length != 6) { setState(() => _message = 'Enter the 6-digit OTP.'); return; }
    setState(() => _busy = true);
    try {
      final credential = PhoneAuthProvider.credential(verificationId: _verificationId!, smsCode: _otp.text.trim());
      final result = await FirebaseAuth.instance.signInWithCredential(credential);
      await _savePhone(result.user!);
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _message = e.message ?? 'OTP verification failed.');
    } catch (e) { if (mounted) setState(() => _message = '$e'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  void dispose() { _phone.dispose(); _otp.dispose(); _email.dispose(); _username.dispose(); _displayName.dispose(); _password.dispose(); _legacyUsername.dispose(); super.dispose(); }
  InputDecoration _decoration(String label) => InputDecoration(labelText: label);

  @override
  Widget build(BuildContext context) {
    final title = _phoneMode ? 'Phone verification' : _legacyMode ? 'Existing username login' : (_registerMode ? 'Create your account' : 'Welcome back');
    return Scaffold(backgroundColor: const Color(0xFF000000), body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24), child: Column(children: [
        const HamzaJaniLogo(size: 124), const SizedBox(height: 16),
        const Text('HAMZA JANI', style: TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold)),
        const SizedBox(height: 24),
        Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: const Color(0xFF171717), border: Border.all(color: const Color(0xFF5A4A20)), borderRadius: BorderRadius.circular(20)),
          child: Column(children: [
            Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            if (_phoneMode) ...[
              const SizedBox(height: 14),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(flex: 4, child: OutlinedButton(onPressed: _busy ? null : _chooseCountry, style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFD4AF37), side: const BorderSide(color: Color(0xFFD4AF37)), padding: const EdgeInsets.symmetric(vertical: 16)), child: Text('$_countryFlag +$_countryCode'))),
                const SizedBox(width: 10),
                Expanded(flex: 6, child: TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: 'Phone number', hintText: '501234567', helperText: _countryName))),
              ]),
              if (_verificationId != null) TextField(controller: _otp, keyboardType: TextInputType.number, maxLength: 6, decoration: _decoration('6-digit OTP')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _busy ? null : (_verificationId == null ? _sendOtp : _verifyOtp), child: Text(_busy ? 'Please wait…' : (_verificationId == null ? 'SEND OTP' : 'VERIFY OTP'))),
            ] else if (_legacyMode) ...[
              TextField(controller: _legacyUsername, decoration: _decoration('Old username')),
              TextField(controller: _password, obscureText: true, decoration: _decoration('Password')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _busy ? null : _legacyLogin, child: Text(_busy ? 'Please wait…' : 'LOGIN')),
            ] else ...[
              if (_registerMode) ...[
                TextField(controller: _username, autocorrect: false, textCapitalization: TextCapitalization.none, decoration: _decoration('Unique username (3–20 characters)')),
                TextField(controller: _displayName, decoration: _decoration('Display name (optional)')),
              ],
              TextField(controller: _email, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: _decoration('Email address (private)')),
              TextField(controller: _password, obscureText: true, decoration: _decoration('Password (at least 8 characters)')),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _busy ? null : (_registerMode ? _registerWithEmail : _loginWithEmail), child: Text(_busy ? 'Please wait…' : (_registerMode ? 'CREATE ACCOUNT' : 'LOGIN'))),
              TextButton(onPressed: _busy ? null : () => setState(() { _registerMode = !_registerMode; _message = ''; }), child: Text(_registerMode ? 'Already have an account? Log in' : 'New to Hamza Jani? Create account')),
            ],
            if (_message.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_message, textAlign: TextAlign.center, style: TextStyle(color: _message.contains('successfully') ? Colors.green : Colors.orangeAccent))),
            const Divider(height: 28),
            Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
              TextButton(onPressed: _busy ? null : () => setState(() { _phoneMode = !_phoneMode; _legacyMode = false; _verificationId = null; _message = ''; }), child: Text(_phoneMode ? 'Use email account' : 'Use phone OTP')),
              TextButton(onPressed: _busy ? null : () => setState(() { _legacyMode = !_legacyMode; _phoneMode = false; _message = ''; }), child: Text(_legacyMode ? 'Use new email login' : 'Old username login')),
            ]),
          ]),
        ),
      ]),
    ))));
  }
}

// ===== COMMUNITIES =====
class CommunityScreen extends StatefulWidget {
  final String myName;
  const CommunityScreen({super.key, required this.myName});
  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  Future<void> _createCommunity() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New community'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(
            labelText: 'Community name',
            hintText: 'e.g. Family',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('CREATE')),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    try {
      final user = FirebaseAuth.instance.currentUser!;
      await FirebaseFirestore.instance.collection('communities').add({
        'name': name,
        'createdByUid': user.uid,
        'createdByName': widget.myName,
        'memberUids': [user.uid],
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not create community: $e')),
      );
    }
  }

  Future<void> _inviteMember(String communityId) async {
    final controller = TextEditingController();
    final username = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Invite by username'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.none,
          decoration: const InputDecoration(labelText: 'Hamza Jani username'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim().toLowerCase()), child: const Text('INVITE')),
        ],
      ),
    );
    controller.dispose();
    if (username == null || username.isEmpty || !mounted) return;
    try {
      final matches = await FirebaseFirestore.instance.collection('publicProfiles')
          .where('username', isEqualTo: username).limit(1).get();
      if (matches.docs.isEmpty) throw StateError('No verified user found with that username.');
      final targetUid = matches.docs.first.id;
      await FirebaseFirestore.instance.collection('communities').doc(communityId)
          .update({'memberUids': FieldValue.arrayUnion([targetUid])});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Invited @$username to the community.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not invite member: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const Center(child: Text('Please sign in again.'));
    return Scaffold(
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance.collection('communities')
            .where('memberUids', arrayContains: uid).snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text('Could not load communities: ${snapshot.error}'));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          if (snapshot.data!.docs.isEmpty) {
            return Center(child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: const [
                Icon(Icons.groups_outlined, size: 64, color: Colors.grey),
                SizedBox(height: 14),
                Text('Stay connected', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                SizedBox(height: 8),
                Text('Create a community to bring related groups together.', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
              ]),
            ));
          }
          return ListView(
            children: snapshot.data!.docs.map((doc) {
              final data = doc.data() as Map<String, dynamic>;
              return ListTile(
                leading: const CircleAvatar(backgroundColor: Color(0xFF2A2415), child: Icon(Icons.groups, color: Color(0xFFD4AF37))),
                title: Text((data['name'] ?? 'Community').toString()),
                subtitle: Text('${(data['memberUids'] as List?)?.length ?? 1} member(s) • Tap to chat'),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CommunityChatScreen(
                  communityId: doc.id,
                  communityName: (data['name'] ?? 'Community').toString(),
                  myName: widget.myName,
                ))),
                trailing: data['createdByUid'] == uid
                    ? IconButton(
                        tooltip: 'Invite member',
                        icon: const Icon(Icons.person_add_alt_1, color: Color(0xFFD4AF37)),
                        onPressed: () => _inviteMember(doc.id),
                      )
                    : null,
              );
            }).toList(),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createCommunity,
        backgroundColor: const Color(0xFFD4AF37),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('New community'),
      ),
    );
  }
}

// ===== COMMUNITY GROUP CHAT =====
class CommunityChatScreen extends StatefulWidget {
  final String communityId;
  final String communityName;
  final String myName;
  const CommunityChatScreen({
    super.key,
    required this.communityId,
    required this.communityName,
    required this.myName,
  });

  @override
  State<CommunityChatScreen> createState() => _CommunityChatScreenState();
}

class _CommunityChatScreenState extends State<CommunityChatScreen> {
  final _controller = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    setState(() => _sending = true);
    _controller.clear();
    try {
      final community = FirebaseFirestore.instance.collection('communities').doc(widget.communityId);
      await community.collection('messages').add({
        'senderUid': user.uid,
        'senderName': widget.myName,
        'text': text,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await community.set({
        'lastMessage': text,
        'lastMessageSenderUid': user.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      _controller.text = text;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send group message: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const Scaffold(body: Center(child: Text('Please sign in again.')));
    final messages = FirebaseFirestore.instance.collection('communities')
        .doc(widget.communityId).collection('messages').orderBy('createdAt').snapshots();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.communityName),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
      ),
      body: Column(children: [
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: messages,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Center(child: Text('Could not load group messages: ${snapshot.error}'));
              if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
              if (snapshot.data!.docs.isEmpty) return const Center(child: Text('Start the community conversation.'));
              return ListView(
                padding: const EdgeInsets.all(12),
                children: snapshot.data!.docs.map((doc) {
                  final data = doc.data() as Map<String, dynamic>;
                  final mine = data['senderUid'] == user.uid;
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 320),
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: mine ? const Color(0xFF332A16) : const Color(0xFF202020),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if (!mine) Text((data['senderName'] ?? 'Member').toString(),
                          style: const TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold)),
                        Text((data['text'] ?? '').toString()),
                      ]),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Row(children: [
              Expanded(child: TextField(
                controller: _controller,
                minLines: 1,
                maxLines: 4,
                maxLength: 4000,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(hintText: 'Message the community'),
              )),
              IconButton(
                onPressed: _sending ? null : _send,
                icon: const Icon(Icons.send, color: Color(0xFFD4AF37)),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ===== SETTINGS =====
class SettingsScreen extends StatelessWidget {
  final String myName;
  const SettingsScreen({super.key, required this.myName});

  @override
  Widget build(BuildContext context) {
    final userRef = FirebaseFirestore.instance.collection('users').doc(myName);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings'), backgroundColor: const Color(0xFFD4AF37), foregroundColor: Colors.white),
      body: ListView(
        children: [
          StreamBuilder<DocumentSnapshot>(
            stream: userRef.snapshots(),
            builder: (context, snapshot) {
              final data = snapshot.data?.data() as Map<String, dynamic>?;
              final displayName = (data?['displayName'] ?? data?['username'] ?? myName).toString();
              return ListTile(
                leading: CircleAvatar(radius: 27, child: Text(displayName.isNotEmpty ? displayName[0].toUpperCase() : '?')),
                title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: const Text('Profile and personal information'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(myName: myName))),
              );
            },
          ),
          const Divider(),
          const ListTile(title: Text('ACCOUNT', style: TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold))),
          ListTile(
            leading: const Icon(Icons.person_outline), title: const Text('Account'),
            subtitle: const Text('Your phone number and account details'),
            onTap: () => showDialog<void>(context: context, builder: (c) => AlertDialog(
              title: const Text('Account'), content: Text('Signed in as ${FirebaseAuth.instance.currentUser?.phoneNumber ?? myName}'),
              actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
            )),
          ),
          ListTile(
            leading: const Icon(Icons.lock_outline), title: const Text('Privacy'),
            subtitle: const Text('Control who can find you by phone number'),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PrivacySettingsScreen(myName: myName))),
          ),
          const Divider(),
          const ListTile(title: Text('CHATS', style: TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold))),
          const ListTile(leading: Icon(Icons.chat_outlined), title: Text('Chats'), subtitle: Text('Your conversations and message settings')),
          ListTile(
            leading: const Icon(Icons.translate, color: Color(0xFFD4AF37)),
            title: const Text('Message translation'),
            subtitle: const Text('Choose the language messages should be translated into'),
            onTap: () async {
              final current = await userRef.get();
              final initial = (current.data()?['preferredLanguage'] ?? 'English').toString();
              final controller = TextEditingController(text: initial);
              final chosen = await showDialog<String>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  backgroundColor: const Color(0xFF171717),
                  title: const Text('Preferred language'),
                  content: TextField(controller: controller, autofocus: true,
                    decoration: const InputDecoration(labelText: 'Language name', hintText: 'e.g. Arabic, English, Hindi')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
                    ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('SAVE')),
                  ],
                ),
              );
              controller.dispose();
              if (chosen == null || chosen.trim().isEmpty) return;
              try {
                await userRef.set({'preferredLanguage': chosen.trim()}, SetOptions(merge: true));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Translation language set to ' + chosen.trim())),
                );
              } catch (e) {
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Could not save language: $e')),
                );
              }
            },
          ),
          const Divider(),
          const ListTile(title: Text('NOTIFICATIONS'), leading: Icon(Icons.notifications_outlined), subtitle: Text('Call and message alerts')),
          const Divider(),
          const ListTile(title: Text('STORAGE AND DATA'), leading: Icon(Icons.storage_outlined), subtitle: Text('Media and data usage')),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.logout, color: Colors.red), title: const Text('Log out'),
            onTap: () async {
              await userRef.set({'online': false}, SetOptions(merge: true));
              await FirebaseAuth.instance.signOut();
              if (context.mounted) Navigator.pop(context);
            },
          ),
          const ListTile(title: Text('Hamza Jani', style: TextStyle(color: Colors.grey)), subtitle: Text('Messaging and calling')),
        ],
      ),
    );
  }
}

class PrivacySettingsScreen extends StatelessWidget {
  final String myName;
  const PrivacySettingsScreen({super.key, required this.myName});
  @override
  Widget build(BuildContext context) {
    final ref = FirebaseFirestore.instance.collection('users').doc(myName);
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy'), backgroundColor: const Color(0xFFD4AF37), foregroundColor: Colors.white),
      body: StreamBuilder<DocumentSnapshot>(
        stream: ref.snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final data = snapshot.data!.data() as Map<String, dynamic>? ?? {};
          final discoverable = data['discoverableByPhone'] != false;
          return SwitchListTile(
            title: const Text('Find me by phone number'),
            subtitle: const Text('When off, other users cannot find you using your phone number.'),
            value: discoverable,
            onChanged: (value) async {
              try {
                final user = FirebaseAuth.instance.currentUser;
                if (user == null) throw StateError('Please sign in again.');
                final firestore = FirebaseFirestore.instance;
                final batch = firestore.batch();
                batch.set(ref, {'discoverableByPhone': value}, SetOptions(merge: true));

                // Contact discovery reads publicProfiles, so keep the privacy
                // setting synchronized there as well as in the private user doc.
                final profileRef = firestore.collection('publicProfiles').doc(user.uid);
                final phoneNumber = user.phoneNumber;
                batch.set(profileRef, {
                  'uid': user.uid,
                  'discoverableByPhone': value,
                  if (value && phoneNumber != null && phoneNumber.isNotEmpty) ...{
                    'phoneNumber': phoneNumber,
                    'phoneSearch': phoneNumber.replaceAll(RegExp(r'[^0-9]'), ''),
                    'username': phoneNumber,
                  },
                  if (!value) ...{
                    'phoneNumber': FieldValue.delete(),
                    'phoneSearch': FieldValue.delete(),
                    'username': 'user_' + user.uid.substring(0, 8),
                  },
                }, SetOptions(merge: true));
                await batch.commit();
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not update contact privacy: $e')),
                  );
                }
              }
            },
          );
        },
      ),
    );
  }
}

// ===== HOME + INCOMING CALL LISTENER =====
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  bool _showHistory = false;
  final _searchCtrl = TextEditingController();
  String _search = '';
  StreamSubscription? _incomingSub;
  Set<String> _shownCalls = {};
  bool _contactsLoading = false;
  bool _contactsPermissionDenied = false;
  String? _contactsError;
  List<Map<String, dynamic>> _matchedContacts = [];
  Map<String, String> _contactNamesByUid = {};

  String get myName {
    final user = FirebaseAuth.instance.currentUser;
    final publicName = user?.displayName?.trim();
    if (publicName != null && publicName.isNotEmpty) return publicName;
    final email = user?.email ?? '';
    if (email.isNotEmpty) return email.replaceAll('@hamzajani.app', '').split('@').first;
    return user?.phoneNumber ?? user?.uid ?? 'user';
  }

  @override
  void initState() {
    super.initState();
    _setupPush();
    _listenIncoming();
  }

  Future<void> _setupPush() async {
    try {
      await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
      String? token = await FirebaseMessaging.instance.getToken();
      if (token != null) {
        final uid = FirebaseAuth.instance.currentUser?.uid;
        if (uid != null) {
          await FirebaseFirestore.instance.collection('privateUsers').doc(uid).set({'fcmToken': token}, SetOptions(merge: true));
        }
      }

      // Keep the server-side call destination current when FCM rotates a token.
      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) async {
        final uid = FirebaseAuth.instance.currentUser?.uid;
        if (uid == null || newToken.isEmpty) return;
        try {
          await FirebaseFirestore.instance.collection('privateUsers').doc(uid)
              .set({'fcmToken': newToken}, SetOptions(merge: true));
        } catch (e) {
          debugPrint('FCM token refresh save failed: $e');
        }
      });

      FirebaseMessaging.onMessage.listen((msg) {
        // App open but in background tab - show incoming screen
        if (msg.data['type'] == 'call') {
          _showIncoming(msg.data['callId'] ?? '', msg.data['caller'] ?? 'Unknown', msg.data['isVideo'] == 'true');
        }
      });
      FirebaseMessaging.onMessageOpenedApp.listen((msg) {
        if (msg.data['type'] == 'call') {
          _showIncoming(msg.data['callId'] ?? '', msg.data['caller'] ?? 'Unknown', msg.data['isVideo'] == 'true');
        }
      });

      // If Android launched the app from a call notification after it was
      // terminated, open the incoming-call flow once the app is ready.
      final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null && initialMessage.data['type'] == 'call') {
        _showIncoming(
          initialMessage.data['callId'] ?? '',
          initialMessage.data['caller'] ?? 'Unknown',
          initialMessage.data['isVideo'] == 'true',
        );
      }
    } catch (e) { debugPrint('Push setup: $e'); }
  }

  void _listenIncoming() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    // UID-based query is required by participant-only Firestore rules.
    _incomingSub = FirebaseFirestore.instance.collection('calls')
        .where('participantUids', arrayContains: uid)
        .snapshots().listen((snap) {
      for (final doc in snap.docs) {
        final data = doc.data();
        if (data['calleeUid'] == uid && data['status'] == 'calling') {
          _showIncoming(doc.id, (data['caller'] ?? 'Unknown').toString(), data['isVideo'] == true);
        }
      }
    }, onError: (Object error) {
      debugPrint('Incoming call listener failed: $error');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cannot receive calls: $error')),
      );
    });
  }

  Future<void> _showIncoming(String callId, String caller, bool isVideo) async {
    if (!mounted || callId.isEmpty || _shownCalls.contains(callId)) return;
    _shownCalls.add(callId);

    // Ignore stale push notifications or calls already answered elsewhere.
    try {
      final call = await FirebaseFirestore.instance.collection('calls').doc(callId).get();
      if (!mounted || !call.exists || call.data()?['status'] != 'calling') {
        _shownCalls.remove(callId);
        return;
      }
      final data = call.data()!;
      caller = (data['caller'] ?? caller).toString();
      isVideo = data['isVideo'] == true;
    } catch (e) {
      debugPrint('Checking incoming call failed: $e');
      _shownCalls.remove(callId);
      return;
    }

    // Put the Answer/Reject controls on screen immediately. Audio and
    // notification work must never delay the in-app incoming-call dialog.
    unawaited(playHamzaRingtone().catchError((Object e) {
      debugPrint('Incoming ringtone failed: $e');
    }));

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => IncomingCallDialog(
        callId: callId,
        caller: caller,
        myName: myName,
        isVideo: isVideo,
        onAnswered: () async { await stopRingtone(); },
        onRejected: () async { await stopRingtone(); },
      ),
    ).then((_) {
      _shownCalls.remove(callId);
    });

    // A notification is secondary while the app is already open. Run it
    // separately so a notification plugin error cannot hide call controls.
    unawaited(() async {
      try {
        await localNotif.show(
          999,
          'Hamza Jani - Incoming Call',
          '$caller is calling you...',
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'hamza_calls',
              'Hamza Jani Calls',
              importance: Importance.max,
              priority: Priority.max,
              playSound: true,
            ),
          ),
        );
      } catch (e) {
        debugPrint('Incoming call notification failed: $e');
      }
    }());
  }

  @override
  void dispose() { _incomingSub?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          const ['Chats', 'Updates', 'Communities', 'Calls'][_tab],
          style: const TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.w600),
        ),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.auto_awesome, color: Color(0xFFD4AF37)), tooltip: 'Hamza AI', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HamzaAIChatScreen()))),
          IconButton(icon: const Icon(Icons.settings), tooltip: 'Settings', onPressed: _openSettings),
          IconButton(icon: const Icon(Icons.logout), tooltip: 'Log out', onPressed: () async {
            await FirebaseFirestore.instance.collection('users').doc(myName).set({'online': false}, SetOptions(merge: true));
            await FirebaseFirestore.instance.collection('publicProfiles').doc(FirebaseAuth.instance.currentUser!.uid).set({'online':false},SetOptions(merge:true));
            await FirebaseAuth.instance.signOut();
          }),
        ],
      ),
      body: _tab == 1
          ? StatusScreen(myName: myName)
          : _tab == 2
              ? CommunityScreen(myName: myName)
              : Column(children: [
                  if (_tab == 0 || _tab == 3)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
                        decoration: InputDecoration(
                          hintText: _tab == 0 ? 'Search chats' : 'Search by username, name or phone',
                          prefixIcon: const Icon(Icons.search),
                          filled: true,
                          fillColor: Colors.grey.shade100,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                        ),
                      ),
                    ),
                  if (_tab == 3) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                      child: Row(children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _contactsLoading ? null : _loadDeviceContacts,
                            icon: const Icon(Icons.sync),
                            label: const Text('Sync Phonebook'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFB8860B),
                              foregroundColor: Colors.black,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _addContact,
                            icon: const Icon(Icons.person_add_alt_1),
                            label: const Text('Add Contact'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFD4AF37),
                              side: const BorderSide(color: Color(0xFFB8860B)),
                            ),
                          ),
                        ),
                      ]),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => setState(() => _showHistory = !_showHistory),
                        icon: const Icon(Icons.history),
                        label: Text(_showHistory ? 'Show contacts' : 'Call history'),
                      ),
                    ),
                  ],
                  Expanded(child: _tab == 0 ? _chatsList() : (_showHistory ? _historyList() : _usersList())),
                ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          setState(() {
            _tab = i; _search = ''; _searchCtrl.clear(); _showHistory = false;
          });
          if (i == 3) unawaited(_loadDeviceContacts());
        },
        backgroundColor: const Color(0xFF101010),
        indicatorColor: const Color(0xFF332A16),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            color: selected ? const Color(0xFFD4AF37) : Colors.white60,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          );
        }),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: 'Chats'),
          NavigationDestination(icon: Icon(Icons.circle_outlined), selectedIcon: Icon(Icons.circle), label: 'Updates'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Communities'),
          NavigationDestination(icon: Icon(Icons.contacts_outlined), selectedIcon: Icon(Icons.contacts), label: 'Contacts'),
        ],
      ),
    );
  }


  Future<void> _addContact() async {
    final nameController = TextEditingController();
    final phoneController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Add new contact', style: TextStyle(color: Color(0xFFD4AF37))),
        content: Form(
          key: formKey,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: nameController,
              decoration: const InputDecoration(labelText: 'Contact name'),
              validator: (value) => (value == null || value.trim().isEmpty)
                  ? 'Enter a contact name' : null,
            ),
            TextFormField(
              controller: phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Phone number',
                hintText: '+971501234567',
              ),
              validator: (value) {
                final digits = (value ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                return digits.length < 7 ? 'Enter a valid phone number' : null;
              },
            ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, null),
            child: const Text('CANCEL'),
          ),
          OutlinedButton.icon(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, 'phone');
              }
            },
            icon: const Icon(Icons.save_alt),
            label: const Text('SAVE TO PHONE'),
          ),
          ElevatedButton.icon(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, 'app');
              }
            },
            icon: const Icon(Icons.person_add),
            label: const Text('SAVE IN APP'),
          ),
        ],
      ),
    );
    if (result == null) {
      nameController.dispose();
      phoneController.dispose();
      return;
    }

    try {
      final raw = phoneController.text.trim();
      if (result == 'phone') {
        final permission = await FlutterContacts.permissions.request(PermissionType.write);
        if (permission != PermissionStatus.granted) {
          throw StateError('Contacts write permission is required. Please allow it in phone settings.');
        }
        // Ask for read access as well: the Contacts tab can only show
        // registered users whose numbers are actually in the phonebook.
        final readPermission = await FlutterContacts.permissions.request(PermissionType.read);
        if (readPermission != PermissionStatus.granted) {
          throw StateError('Read contacts permission is required to show this person in Hamza Jani.');
        }
        await FlutterContacts.create(Contact(
          name: Name(first: nameController.text.trim()),
          phones: [Phone(number: raw)],
        ));
        // Refresh the registered-user matches immediately after saving.
        await _loadDeviceContacts();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Number saved to your phone. Contacts list refreshed.')),
          );
        }
        return;
      }
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) throw StateError('Please sign in again.');
      final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
      await FirebaseFirestore.instance
          .collection('savedContacts').doc(uid).collection('contacts')
          .doc(digits).set({
        'name': nameController.text.trim(),
        'phoneNumber': raw,
        'phoneSearch': digits,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Contact saved in Hamza Jani.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save contact: $e')),
        );
      }
    } finally {
      nameController.dispose();
      phoneController.dispose();
    }
  }

  Future<void> _openSettings() async {
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => SettingsScreen(myName: myName),
    ));
  }

  Future<void> _loadDeviceContacts() async {
    if (_contactsLoading) return;
    if (mounted) setState(() {
      _contactsLoading = true;
      _contactsError = null;
    });
    try {
      final permission = await FlutterContacts.permissions.request(PermissionType.read);
      if (permission != PermissionStatus.granted) {
        if (mounted) setState(() {
          _contactsPermissionDenied = true;
          _matchedContacts = [];
          _contactNamesByUid = {};
        });
        return;
      }

      final deviceContacts = await FlutterContacts.getAll(
        properties: {ContactProperty.phone},
      );
      final signedInUid = FirebaseAuth.instance.currentUser?.uid;
      if (signedInUid == null) throw StateError('Please sign in again.');

      // Keep the user's phonebook private in their own account. Contact
      // discovery is performed by an authenticated callable function; this
      // device never downloads the complete publicProfiles collection.
      final savedContacts = FirebaseFirestore.instance
          .collection('savedContacts').doc(signedInUid).collection('contacts');
      final desired = <String, Map<String, dynamic>>{};
      final phoneOwners = <String, String>{};
      for (final contact in deviceContacts) {
        final contactName = (contact.displayName ?? '').trim();
        for (final phone in contact.phones) {
          final raw = phone.number.trim();
          final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
          if (digits.length < 7 || digits.length > 15) continue;
          final label = contactName.isNotEmpty ? contactName : raw;
          desired[digits] = {
            'name': label,
            'phoneNumber': raw,
            'phoneSearch': digits,
            'createdAt': FieldValue.serverTimestamp(),
          };
          phoneOwners.putIfAbsent(digits, () => label);
        }
      }

      final existing = await savedContacts.get();
      final operations = <void Function(WriteBatch)>[];
      for (final entry in desired.entries) {
        operations.add((batch) => batch.set(
          savedContacts.doc(entry.key), entry.value, SetOptions(merge: true)));
      }
      for (final doc in existing.docs) {
        if (!desired.containsKey(doc.id)) {
          operations.add((batch) => batch.delete(doc.reference));
        }
      }
      for (var start = 0; start < operations.length; start += 450) {
        final batch = FirebaseFirestore.instance.batch();
        for (final operation in operations.skip(start).take(450)) {
          operation(batch);
        }
        await batch.commit();
      }

      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('findContactsOnHamzaJani');
      final matches = <Map<String, dynamic>>[];
      final names = <String, String>{};
      final phoneNumbers = desired.keys.toList(growable: false);
      for (var start = 0; start < phoneNumbers.length; start += 300) {
        final response = await callable.call({
          'phoneNumbers': phoneNumbers.skip(start).take(300).toList(),
        });
        final returned = (response.data['matches'] as List<dynamic>? ?? []);
        for (final item in returned) {
          if (item is! Map) continue;
          final profile = Map<String, dynamic>.from(item);
          final uid = (profile['uid'] ?? '').toString();
          final matchedPhone = (profile['matchedPhone'] ?? '').toString();
          if (uid.isEmpty || uid == signedInUid) continue;
          final localName = phoneOwners[matchedPhone];
          if (localName == null) continue;
          profile.remove('matchedPhone');
          matches.add(profile);
          names[uid] = localName;
        }
      }
      matches.sort((a, b) =>
          (names[a['uid']] ?? '').toLowerCase().compareTo(
            (names[b['uid']] ?? '').toLowerCase()));
      if (mounted) setState(() {
        _contactsPermissionDenied = false;
        _matchedContacts = matches;
        _contactNamesByUid = names;
      });
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => _contactsError =
          e.message ?? 'Secure contact matching is not available yet.');
    } catch (e) {
      if (mounted) setState(() => _contactsError = e.toString());
    } finally {
      if (mounted) setState(() => _contactsLoading = false);
    }
  }

  Future<List<Map<String, dynamic>>> _searchPublicProfiles() async {
    final query = _search.trim().toLowerCase();
    if (query.isEmpty) return [];
    final profiles = FirebaseFirestore.instance.collection('publicProfiles');
    final searches = <Future<QuerySnapshot<Map<String, dynamic>>>>[
      profiles.where('username', isGreaterThanOrEqualTo: query)
          .where('username', isLessThanOrEqualTo: '$query\uf8ff').limit(20).get(),
      profiles.where('displayNameLower', isGreaterThanOrEqualTo: query)
          .where('displayNameLower', isLessThanOrEqualTo: '$query\uf8ff').limit(20).get(),
    ];
    final digits = query.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 3) {
      searches.add(profiles.where('phoneSearch', isGreaterThanOrEqualTo: digits)
          .where('phoneSearch', isLessThanOrEqualTo: '$digits\uf8ff').limit(20).get());
    }
    final results = await Future.wait(searches);
    final found = <String, Map<String, dynamic>>{};
    for (final result in results) {
      for (final doc in result.docs) {
        if (doc.id == FirebaseAuth.instance.currentUser?.uid) continue;
        final data = doc.data();
        found[doc.id] = {...data, 'uid': doc.id};
      }
    }
    return found.values.toList()
      ..sort((a, b) => (a['username'] ?? '').toString().compareTo((b['username'] ?? '').toString()));
  }

  Widget _publicProfileSearchList() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _searchPublicProfiles(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: Text('Search failed: ${snapshot.error}'));
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final people = snapshot.data!;
        if (people.isEmpty) return const Center(child: Text('No Hamza Jani users found.'));
        return ListView.builder(
          itemCount: people.length,
          itemBuilder: (context, index) {
            final person = people[index];
            final username = (person['username'] ?? '').toString();
            final displayName = (person['displayName'] ?? username).toString();
            final online = person['online'] == true;
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: const Color(0xFF332A16),
                child: Text(displayName.isNotEmpty ? displayName[0].toUpperCase() : '?',
                    style: const TextStyle(color: Color(0xFFD4AF37))),
              ),
              title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text('@$username • ${online ? 'Online' : 'Offline'}',
                  style: TextStyle(color: online ? const Color(0xFFD4AF37) : Colors.grey)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Message',
                  icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () => Navigator.push(context, MaterialPageRoute(
                    builder: (_) => ChatScreen(myName: myName, otherName: username),
                  )),
                ),
                IconButton(
                  tooltip: 'Voice call',
                  icon: const Icon(Icons.call, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () => _startCall(username, false),
                ),
                IconButton(
                  tooltip: 'Video call',
                  icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () => _startCall(username, true),
                ),
              ]),
            );
          },
        );
      },
    );
  }

  Widget _usersList() {
    if (_search.isNotEmpty) return _publicProfileSearchList();
    if (_contactsLoading) return const Center(child: CircularProgressIndicator());
    if (_contactsPermissionDenied) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.contacts_outlined, size: 48, color: Color(0xFFB8860B)),
          const SizedBox(height: 12),
          const Text('Allow contacts access to find people you know on Hamza Jani.',
              textAlign: TextAlign.center),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: () => FlutterContacts.permissions.openSettings(),
            child: const Text('OPEN PHONE SETTINGS'),
          ),
          TextButton(onPressed: _loadDeviceContacts, child: const Text('TRY AGAIN')),
        ]),
      ));
    }
    if (_contactsError != null) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Could not load contacts: $_contactsError', textAlign: TextAlign.center),
          TextButton(onPressed: _loadDeviceContacts, child: const Text('RETRY')),
        ]),
      ));
    }
    final docs = _matchedContacts.where((data) {
      final uid = (data['uid'] ?? '').toString();
      final localName = (_contactNamesByUid[uid] ?? '').toLowerCase();
      final displayName = (data['displayName'] ?? '').toString().toLowerCase();
      final username = (data['username'] ?? '').toString().toLowerCase();
      return _search.isEmpty || localName.contains(_search) ||
          displayName.contains(_search) || username.contains(_search);
    }).toList();
    return Column(children: [
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: _loadDeviceContacts,
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh contacts'),
        ),
      ),
      Expanded(child: docs.isEmpty
          ? Center(child: Text(_matchedContacts.isEmpty
              ? 'No saved phone contacts are using Hamza Jani yet.'
              : 'No matching contacts found.'))
          : ListView.builder(
              itemCount: docs.length,
              itemBuilder: (context, index) {
                final data = docs[index];
                final uid = (data['uid'] ?? '').toString();
                final username = (data['username'] ?? uid).toString();
                final localName = _contactNamesByUid[uid] ?? username;
                final online = data['online'] == true;
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: const Color(0xFF332A16),
                    child: Text(localName.isNotEmpty ? localName[0].toUpperCase() : '?',
                        style: const TextStyle(color: Color(0xFFD4AF37))),
                  ),
                  title: Text(localName, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    '${data['displayName'] ?? username} • ${online ? 'Online' : 'Offline'}',
                    style: TextStyle(color: online ? const Color(0xFFD4AF37) : Colors.grey),
                  ),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)),
                      onPressed: () => Navigator.push(context, MaterialPageRoute(
                        builder: (_) => ChatScreen(myName: myName, otherName: username),
                      )),
                    ),
                    IconButton(
                      icon: const Icon(Icons.call, color: Color(0xFFD4AF37)),
                      onPressed: () => _startCall(username, false),
                    ),
                    IconButton(
                      icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)),
                      onPressed: () => _startCall(username, true),
                    ),
                  ]),
                );
              },
            )),
    ]);
  }

  Widget _chatsList() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const Center(child: Text('Please sign in again.'));
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('chats')
          .where('participantUids', arrayContains: uid).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: Text('Could not load chats: ${snapshot.error}'));
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final docs = snapshot.data!.docs.where((doc) {
          final data = doc.data() as Map<String, dynamic>;
          final names = (data['participants'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final uids = (data['participantUids'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final myIndex = uids.indexOf(uid);
          final other = myIndex >= 0 && myIndex < names.length
              ? names[myIndex == 0 ? 1 : 0]
              : names.firstWhere((name) => name != myName, orElse: () => '');
          if (_search.isEmpty) return true;
          return other.toLowerCase().contains(_search) ||
              (data['lastMessage'] ?? '').toString().toLowerCase().contains(_search);
        }).toList()
          ..sort((a, b) {
            final ad = a.data() as Map<String, dynamic>;
            final bd = b.data() as Map<String, dynamic>;
            final at = ad['updatedAt'] as Timestamp?;
            final bt = bd['updatedAt'] as Timestamp?;
            if (at == null && bt == null) return 0;
            if (at == null) return 1;
            if (bt == null) return -1;
            return bt.compareTo(at);
          });
        if (docs.isEmpty) return const Center(child: Text('No chats yet. Find a contact in Calls to start chatting.'));
        return ListView.builder(itemCount: docs.length, itemBuilder: (context, index) {
          final doc = docs[index];
          final data = doc.data() as Map<String, dynamic>;
          final names = (data['participants'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final uids = (data['participantUids'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
          final myIndex = uids.indexOf(uid);
          final other = myIndex >= 0 && myIndex < names.length
              ? names[myIndex == 0 ? 1 : 0]
              : names.firstWhere((name) => name != myName, orElse: () => 'Contact');
          return ListTile(
            leading: CircleAvatar(child: Text(other.isNotEmpty ? other[0].toUpperCase() : '?')),
            title: Text(other),
            subtitle: Text((data['lastMessage'] ?? 'Tap to open chat').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(myName: myName, otherName: other))),
          );
        });
      },
    );
  }

  Widget _historyList() {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('calls').where('participantUids', arrayContains: FirebaseAuth.instance.currentUser?.uid).limit(100).snapshots(),
      builder: (c, s) {
        if (s.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.history, size: 44, color: Colors.grey),
                  const SizedBox(height: 12),
                  const Text('Call history could not be loaded.', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text('${s.error}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.red, fontSize: 12)),
                ],
              ),
            ),
          );
        }
        if (s.connectionState == ConnectionState.waiting && !s.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!s.hasData) return const Center(child: Text('No call history yet'));
        if (s.data!.docs.isEmpty) return const Center(child: Text('No call history yet'));
        final historyDocs = List<QueryDocumentSnapshot>.from(s.data!.docs);
        historyDocs.sort((a, b) {
          final aData = a.data() as Map<String, dynamic>;
          final bData = b.data() as Map<String, dynamic>;
          final aTime = aData['createdAt'] as Timestamp?;
          final bTime = bData['createdAt'] as Timestamp?;
          if (aTime == null && bTime == null) return 0;
          if (aTime == null) return 1;
          if (bTime == null) return -1;
          return bTime.compareTo(aTime);
        });
        return ListView.builder(
          itemCount: historyDocs.length,
          itemBuilder: (c, i) {
            final d = historyDocs[i];
            final other = (d['caller'] == myName) ? d['callee'] : d['caller'];
            return ListTile(
              leading: Icon(d['isVideo'] == true ? Icons.videocam : Icons.call, color: const Color(0xFFD4AF37)),
              title: Text(other.toString()),
              subtitle: Text('${d['caller']} → ${d['callee']} • ${d['status'] ?? ''}'),
              trailing: IconButton(icon: const Icon(Icons.call), onPressed: () => _startCall(other.toString(), d['isVideo'] == true)),
            );
          },
        );
      },
    );
  }

  Future<void> _startCall(String other, bool isVideo) async {
    final callId = '${myName}_to_${other}_${DateTime.now().millisecondsSinceEpoch}';
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    final matches = await FirebaseFirestore.instance.collection('publicProfiles')
        .where('username', isEqualTo: other).limit(1).get();
    if (matches.docs.isEmpty) throw StateError('This contact has no verified account identity yet.');
    final otherUid = matches.docs.first.id;
    await FirebaseFirestore.instance.collection('calls').doc(callId).set({
      'caller': myName, 'callee': other, 'participants': [myName, other],
      'callerUid': me.uid, 'calleeUid': otherUid, 'participantUids': [me.uid, otherUid],
      'isVideo': isVideo, 'status': 'calling', 'createdAt': FieldValue.serverTimestamp(),
    });
    // Ring the caller while the other phone is being alerted.
    unawaited(playOutgoingRingback());
    if (!mounted) { await stopRingtone(); return; }
    Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(callId: callId, myName: myName, otherName: other, isCaller: true, isVideo: isVideo)));
  }
}

// ===== INCOMING CALL DIALOG - WITH RINGTONE =====
class IncomingCallDialog extends StatelessWidget {
  final String callId; final String caller; final String myName; final bool isVideo;
  final VoidCallback onAnswered; final VoidCallback onRejected;
  const IncomingCallDialog({super.key, required this.callId, required this.caller, required this.myName, required this.isVideo, required this.onAnswered, required this.onRejected});
  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF101010),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('HAMZA JANI', style: TextStyle(color: Colors.white70, letterSpacing: 2)),
            const SizedBox(height: 12),
            CircleAvatar(radius: 55, backgroundColor: Colors.white, child: Text(caller.isNotEmpty ? caller[0].toUpperCase() : '?', style: const TextStyle(fontSize: 40, color: Color(0xFFD4AF37)))),
            const SizedBox(height: 12),
            Text(caller, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold)),
            Text(isVideo ? 'Video Call...' : 'Voice Call...', style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 8),
            const Text('Incoming call ringtone', style: TextStyle(color: Color(0xFFD4AF37))),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                FloatingActionButton.large(backgroundColor: Colors.red, onPressed: () async {
                  onRejected();
                  await FirebaseFirestore.instance.collection('calls').doc(callId).set({'status': 'ended'}, SetOptions(merge: true));
                  Navigator.pop(context);
                }, child: const Icon(Icons.call_end, color: Colors.white)),
                FloatingActionButton.large(backgroundColor: const Color(0xFFD4AF37), onPressed: () async {
                  onAnswered();
                  Navigator.pop(context);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(callId: callId, myName: myName, otherName: caller, isCaller: false, isVideo: isVideo)));
                }, child: const Icon(Icons.call, color: Colors.black)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ===== CHAT =====
class ChatScreen extends StatefulWidget {
  final String myName; final String otherName;
  const ChatScreen({super.key, required this.myName, required this.otherName});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _msgCtrl = TextEditingController();
  final _picker = img.ImagePicker();
  final AudioRecorder _voiceRecorder = AudioRecorder();
  final AudioPlayer _voicePlayer = AudioPlayer();
  late final StreamSubscription<void> _voiceCompleteSubscription;
  bool _uploading = false;
  bool _isRecordingVoice = false;
  bool _voicePaused = false;
  String? _playingVoiceId;
  Map<String, dynamic>? _replyTo;
  String? _replyToId;

  @override
  void initState() {
    super.initState();
    _voiceCompleteSubscription = _voicePlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() { _playingVoiceId = null; _voicePaused = false; });
    });
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    _voiceCompleteSubscription.cancel();
    unawaited(_voicePlayer.dispose());
    unawaited(_voiceRecorder.dispose());
    super.dispose();
  }

  Future<void> _startVoiceRecording() async {
    if (_uploading || _isRecordingVoice) return;
    try {
      if (!await _voiceRecorder.hasPermission()) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Microphone permission is required to record a voice message.')),
        );
        return;
      }
      final path = p.join(Directory.systemTemp.path,
          'hamza_voice_${DateTime.now().microsecondsSinceEpoch}.m4a');
      await _voiceRecorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100),
        path: path,
      );
      if (mounted) setState(() => _isRecordingVoice = true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start recording: $e')),
      );
    }
  }

  Future<void> _stopAndSendVoice() async {
    if (!_isRecordingVoice) return;
    String? path;
    try {
      path = await _voiceRecorder.stop();
      if (mounted) setState(() { _isRecordingVoice = false; _uploading = true; });
      if (path == null || !await File(path).exists() || await File(path).length() == 0) {
        throw StateError('No voice recording was created.');
      }
      final url = await uploadToCloudinary(File(path), 'video');
      if (url == null) throw StateError('Voice upload failed. Please try again.');
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({
        'participants': [widget.myName, widget.otherName],
        'participantUids': [me.uid, otherUid],
        'lastMessage': 'Voice message',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await chatRef.collection('messages').add({
        'from': widget.myName,
        'to': widget.otherName,
        'senderUid': me.uid,
        'recipientUid': otherUid,
        'type': 'voice',
        'text': '',
        'url': url,
        'fileName': p.basename(path),
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send voice message: $e')),
      );
    } finally {
      if (path != null) {
        try { await File(path).delete(); } catch (_) {}
      }
      if (mounted) setState(() { _isRecordingVoice = false; _uploading = false; });
    }
  }

  Future<void> _toggleVoicePlayback(String messageId, String url) async {
    if (url.isEmpty) return;
    try {
      if (_playingVoiceId == messageId) {
        if (_voicePaused) {
          await _voicePlayer.resume();
          setState(() => _voicePaused = false);
        } else {
          await _voicePlayer.pause();
          setState(() => _voicePaused = true);
        }
        return;
      }
      await _voicePlayer.stop();
      setState(() { _playingVoiceId = messageId; _voicePaused = false; });
      await _voicePlayer.play(UrlSource(url));
    } catch (e) {
      if (mounted) {
        setState(() { _playingVoiceId = null; _voicePaused = false; });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not play voice message: $e')),
        );
      }
    }
  }

  String get chatId {
    final names = [widget.myName.trim().toLowerCase(), widget.otherName.trim().toLowerCase()]..sort();
    return '${names[0]}_${names[1]}';
  }

  Future<String> _resolveOtherUid() async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    // Existing chats already contain the trusted participant UIDs. Use them
    // so a contact who hides their phone number can still receive a call.
    final chat = await FirebaseFirestore.instance.collection('chats').doc(chatId).get();
    final participantUids = (chat.data()?['participantUids'] as List?)
        ?.map((value) => value.toString()).toList() ?? <String>[];
    final existingOtherUid = participantUids.firstWhere(
      (value) => value != me.uid,
      orElse: () => '',
    );
    if (existingOtherUid.isNotEmpty) return existingOtherUid;
    final matches = await FirebaseFirestore.instance.collection('publicProfiles')
        .where('username', isEqualTo: widget.otherName).limit(1).get();
    if (matches.docs.isEmpty) {
      throw StateError('This contact has no verified account identity yet.');
    }
    return matches.docs.first.id;
  }

  Future<void> _startChatCall(bool isVideo) async {
    final callId = '${widget.myName}_to_${widget.otherName}_${DateTime.now().millisecondsSinceEpoch}';
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      await FirebaseFirestore.instance.collection('calls').doc(callId).set({
        'caller': widget.myName,
        'callee': widget.otherName,
        'callerUid': me.uid,
        'calleeUid': otherUid,
        'participantUids': [me.uid, otherUid],
        'participants': [widget.myName, widget.otherName],
        'isVideo': isVideo,
        'status': 'calling',
        'createdAt': FieldValue.serverTimestamp(),
      });
      unawaited(playOutgoingRingback());
      if (!mounted) { await stopRingtone(); return; }
      await Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(
        callId: callId,
        myName: widget.myName,
        otherName: widget.otherName,
        isCaller: true,
        isVideo: isVideo,
      )));
    } catch (e) {
      await stopRingtone();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start call: $e')),
      );
    }
  }

  Future<void> _sendText() async {
    final t = _msgCtrl.text.trim();
    if (t.isEmpty) return;
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      final chatRef=FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({'participants':[widget.myName,widget.otherName],'participantUids':[me.uid,otherUid],'lastMessage':t,'lastSender':widget.myName,'lastSenderUid':me.uid,'updatedAt':FieldValue.serverTimestamp()},SetOptions(merge:true));
      await chatRef.collection('messages').add({'from':widget.myName,'to':widget.otherName,'senderUid':me.uid,'recipientUid':otherUid,'type':'text','text':t,'url':'','createdAt':FieldValue.serverTimestamp(),if (_replyTo != null) 'replyTo': _replyTo,'replyToId': _replyToId});
      if(mounted) setState(() { _msgCtrl.clear(); _replyTo = null; _replyToId = null; });
    } catch (e) {
      debugPrint('Message send failed for $chatId: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Message not sent: $e')),
        );
      }
    }
  }

  void _setReply(QueryDocumentSnapshot message) {
    final data = message.data() as Map<String, dynamic>;
    setState(() {
      _replyToId = message.id;
      _replyTo = {
        'from': data['from'] ?? 'User',
        'text': data['type'] == 'text' ? (data['text'] ?? '') : '[${data['type'] ?? 'message'}]',
      };
    });
  }

  Future<void> _translateMessage(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    final original = (data['text'] ?? '').toString().trim();
    if (original.isEmpty) return;
    try {
      final settings = await FirebaseFirestore.instance.collection('users').doc(widget.myName).get();
      final language = (settings.data()?['preferredLanguage'] ?? 'English').toString();
      final callable = FirebaseFunctions.instance.httpsCallable('translateMessage');
      final result = await callable.call({'text': original, 'targetLanguage': language});
      final response = result.data;
      final translated = response is Map ? (response['translation'] ?? '').toString() : '';
      if (translated.trim().isEmpty) throw StateError('No translation was returned.');
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF171717),
          title: Text('Translation • $language', style: const TextStyle(color: Color(0xFFD4AF37))),
          content: SingleChildScrollView(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Original', style: TextStyle(color: Colors.white54, fontSize: 12)),
              const SizedBox(height: 4),
              SelectableText(original),
              const Divider(height: 24),
              const Text('Translated message', style: TextStyle(color: Color(0xFFD4AF37), fontSize: 12)),
              const SizedBox(height: 4),
              SelectableText(translated, style: const TextStyle(fontSize: 16)),
            ],
          )),
          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CLOSE'))],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Translation is not ready: $e')),
      );
    }
  }

  Future<void> _forwardMessage(QueryDocumentSnapshot message) async {
    final controller = TextEditingController();
    final target = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Forward message'),
        content: TextField(controller: controller, decoration: const InputDecoration(labelText: 'Recipient username')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('FORWARD')),
        ],
      ),
    );
    controller.dispose();
    if (target == null || target.isEmpty || !mounted) return;
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final result = await FirebaseFirestore.instance.collection('publicProfiles')
          .where('username', isEqualTo: target).limit(1).get();
      if (result.docs.isEmpty) throw StateError('No Hamza Jani user found with that username.');
      final recipient = result.docs.first;
      if (recipient.id == me.uid) throw StateError('Choose another user.');
      final names = [widget.myName.trim().toLowerCase(), target.toLowerCase()]..sort();
      final destinationId = '${names[0]}_${names[1]}';
      final destination = FirebaseFirestore.instance.collection('chats').doc(destinationId);
      final data = message.data() as Map<String, dynamic>;
      final type = (data['type'] ?? 'text').toString();
      await destination.set({
        'participants': [widget.myName, target],
        'participantUids': [me.uid, recipient.id],
        'lastMessage': type == 'text' ? (data['text'] ?? '') : 'Forwarded ${type}',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await destination.collection('messages').add({
        'from': widget.myName,
        'to': target,
        'senderUid': me.uid,
        'recipientUid': recipient.id,
        'type': type,
        'text': data['text'] ?? '',
        'url': data['url'] ?? '',
        'fileName': data['fileName'] ?? '',
        'forwarded': true,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Message forwarded.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Forward failed: $e')));
    }
  }

  Future<void> _markMessageRead(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null || data['recipientUid'] != me.uid || data['readAt'] != null) return;
    try {
      await message.reference.update({'readAt': FieldValue.serverTimestamp()});
    } catch (e) {
      debugPrint('Read receipt update failed: $e');
    }
  }

  Future<void> _editMessage(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    if (data['senderUid'] != FirebaseAuth.instance.currentUser?.uid ||
        data['type'] != 'text') return;
    final controller = TextEditingController(text: (data['text'] ?? '').toString());
    final edited = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Edit message', style: TextStyle(color: Color(0xFFD4AF37))),
        content: TextField(controller: controller, autofocus: true, maxLines: 4),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('SAVE')),
        ],
      ),
    );
    controller.dispose();
    if (edited == null || edited.isEmpty || edited == data['text']) return;
    try {
      await message.reference.update({
        'text': edited,
        'editedAt': FieldValue.serverTimestamp(),
      });
      await FirebaseFirestore.instance.collection('chats').doc(chatId).set({
        'lastMessage': edited,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not edit message: $e')),
      );
    }
  }

  Future<void> _deleteMessage(QueryDocumentSnapshot message) async {
    final data = message.data() as Map<String, dynamic>;
    if (data['senderUid'] != FirebaseAuth.instance.currentUser?.uid) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Delete message?'),
        content: const Text('This removes the message for everyone in this chat.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('CANCEL')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('DELETE')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await message.reference.delete();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete message: $e')),
      );
    }
  }

  Future<void> _pickAndSend(String kind) async {
    if (kind != 'image' && kind != 'video') return;
    final img.XFile? file = kind == 'image'
        ? await _picker.pickImage(source: img.ImageSource.gallery, imageQuality: 70)
        : await _picker.pickVideo(source: img.ImageSource.gallery);
    if (file == null || !mounted) return;

    setState(() => _uploading = true);
    try {
      final url = await uploadToCloudinary(File(file.path), kind);
      if (url == null) throw StateError('Upload failed - please try again.');

      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _resolveOtherUid();
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      final label = kind == 'image' ? 'Photo' : 'Video';
      await chatRef.set({
        'participants': [widget.myName, widget.otherName],
        'participantUids': [me.uid, otherUid],
        'lastMessage': label,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await chatRef.collection('messages').add({
        'from': widget.myName,
        'to': widget.otherName,
        'senderUid': me.uid,
        'recipientUid': otherUid,
        'type': kind,
        'text': '',
        'url': url,
        'fileName': p.basename(file.path),
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not send $kind: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.otherName),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
        actions: [
          IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call), onPressed: () => _startChatCall(false)),
          IconButton(tooltip: 'Video call', icon: const Icon(Icons.videocam), onPressed: () => _startChatCall(true)),
        ],
      ),
      body: Column(
        children: [
          if (_uploading) const LinearProgressIndicator(color: Color(0xFFD4AF37)),
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('chats').doc(chatId).collection('messages').snapshots(),
              builder: (c, s) {
                if (s.hasError) return Center(child: Padding(padding: const EdgeInsets.all(20), child: Text('Cannot load messages from Firebase: ${s.error}', textAlign: TextAlign.center)));
                if (s.connectionState == ConnectionState.waiting && !s.hasData) return const Center(child: CircularProgressIndicator());
                final msgs = List<QueryDocumentSnapshot>.from(s.data!.docs)
                  ..sort((a, b) {
                    final aTime = (a.data() as Map<String, dynamic>)['createdAt'] as Timestamp?;
                    final bTime = (b.data() as Map<String, dynamic>)['createdAt'] as Timestamp?;
                    if (aTime == null && bTime == null) return 0;
                    if (aTime == null) return -1;
                    if (bTime == null) return 1;
                    return aTime.compareTo(bTime);
                  });
                for (final message in msgs) { unawaited(_markMessageRead(message)); }
                return ListView.builder(
                  itemCount: msgs.length,
                  itemBuilder: (c, i) {
                    final m = msgs[i];
                    final mine = m['from'] == widget.myName;
                    final type = m['type'] ?? 'text';
                    return Align(
                      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: mine ? const Color(0xFF332A16) : const Color(0xFF242424), border: Border.all(color: mine ? const Color(0xFFD4AF37) : Colors.white12), borderRadius: BorderRadius.circular(14)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (m['replyTo'] is Map) Container(margin: const EdgeInsets.only(bottom: 5), padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: Colors.black26, border: const Border(left: BorderSide(color: Color(0xFFD4AF37), width: 3))), child: Text('Reply to ${m['replyTo']['from']}: ${m['replyTo']['text']}', style: const TextStyle(fontSize: 11, color: Colors.white70))),
                            if (type == 'text') Text(m['text'] ?? ''),
                            if (type == 'image') ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(m['url'] ?? '', width: 200, errorBuilder: (_, __, ___) => const Text('Image'))),
                            if (type == 'video') Text('🎥 Video: ${m['fileName'] ?? ''}\n${m['url'] ?? ''}', style: const TextStyle(fontSize: 12)),
                            if (type == 'voice') Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(_playingVoiceId == m.id && !_voicePaused ? Icons.pause_circle_filled : Icons.play_circle_fill, color: const Color(0xFFD4AF37), size: 32),
                                  onPressed: () => _toggleVoicePlayback(m.id, (m['url'] ?? '').toString()),
                                ),
                                const Text('Voice message'),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(mine ? 'You' : widget.otherName, style: const TextStyle(fontSize: 10, color: Colors.grey)),
                                if (mine && m['readAt'] != null) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.done_all, size: 13, color: Color(0xFF4FC3F7))),
                                if (m['forwarded'] == true) const Padding(padding: EdgeInsets.only(left: 5), child: Text('Forwarded', style: TextStyle(fontSize: 9, color: Colors.white54))),
                                if (m['editedAt'] != null) const Padding(
                                  padding: EdgeInsets.only(left: 6),
                                  child: Text('edited', style: TextStyle(fontSize: 9, color: Colors.white54)),
                                ),
                                PopupMenuButton<String>(
                                  padding: EdgeInsets.zero,
                                  iconSize: 18,
                                  onSelected: (action) {
                                    if (action == 'reply') _setReply(m);
                                    if (action == 'forward') _forwardMessage(m);
                                    if (action == 'translate') _translateMessage(m);
                                    if (action == 'edit') _editMessage(m);
                                    if (action == 'delete') _deleteMessage(m);
                                  },
                                  itemBuilder: (_) => [
                                    const PopupMenuItem(value: 'reply', child: Text('Reply')),
                                    const PopupMenuItem(value: 'forward', child: Text('Forward')),
                                    if (type == 'text') const PopupMenuItem(value: 'translate', child: Text('Translate')),
                                    if (mine && type == 'text') const PopupMenuItem(value: 'edit', child: Text('Edit')),
                                    if (mine) const PopupMenuItem(value: 'delete', child: Text('Delete')),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  IconButton(tooltip: 'Send photo', icon: const Icon(Icons.photo, color: Color(0xFFD4AF37)), onPressed: _uploading ? null : () => _pickAndSend('image')),
                  IconButton(tooltip: 'Send video', icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)), onPressed: _uploading ? null : () => _pickAndSend('video')),
                  IconButton(
                    tooltip: _isRecordingVoice ? 'Stop and send voice message' : 'Record voice message',
                    icon: Icon(_isRecordingVoice ? Icons.stop_circle : Icons.mic,
                        color: _isRecordingVoice ? Colors.redAccent : const Color(0xFFD4AF37)),
                    onPressed: _uploading ? null : (_isRecordingVoice ? _stopAndSendVoice : _startVoiceRecording),
                  ),
                                    Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (_replyTo != null) Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: const BoxDecoration(color: Color(0xFF332A16), border: Border(left: BorderSide(color: Color(0xFFD4AF37), width: 3))), child: Row(children: [Expanded(child: Text('Replying to ${_replyTo!['from']}: ${_replyTo!['text']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11))), IconButton(icon: const Icon(Icons.close, size: 16), onPressed: () => setState(() { _replyTo = null; _replyToId = null; }))])),
                    TextField(controller: _msgCtrl, enabled: !_isRecordingVoice, decoration: InputDecoration(hintText: _isRecordingVoice ? 'Recording voice message...' : 'Message...', border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)))),
                  ])),
                  const SizedBox(width: 6),
                  CircleAvatar(backgroundColor: const Color(0xFFD4AF37), child: IconButton(icon: const Icon(Icons.send, color: Colors.black), onPressed: _sendText)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ===== HAMZA AI ASSISTANT =====
class HamzaAIChatScreen extends StatefulWidget {
  const HamzaAIChatScreen({super.key});
  @override State<HamzaAIChatScreen> createState() => _HamzaAIChatScreenState();
}
class _HamzaAIChatScreenState extends State<HamzaAIChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final List<Map<String, String>> _messages = [];
  bool _sending = false;

  @override
  void dispose() { _controller.dispose(); _scrollController.dispose(); super.dispose(); }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(_scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _sendMessage() async {
    final prompt = _controller.text.trim();
    if (prompt.isEmpty || _sending) return;
    final previous = _messages.length > 10
        ? _messages.sublist(_messages.length - 10)
        : List<Map<String, String>>.from(_messages);
    final history = previous.map((item) => {
      'role': item['role'] == 'assistant' ? 'model' : 'user',
      'text': item['text'] ?? '',
    }).toList();
    _controller.clear();
    setState(() { _messages.add({'role': 'user', 'text': prompt}); _sending = true; });
    _scrollToBottom();
    try {
      final callable = FirebaseFunctions.instance.httpsCallable('askHamzaAI');
      final result = await callable.call({'message': prompt, 'history': history});
      final data = result.data;
      final reply = data is Map ? (data['reply'] ?? '').toString() : '';
      if (reply.trim().isEmpty) throw StateError('Hamza AI returned an empty answer.');
      if (!mounted) return;
      setState(() => _messages.add({'role': 'assistant', 'text': reply}));
    } catch (e) {
      if (mounted) setState(() => _messages.add({
        'role': 'assistant',
        'text': 'Hamza AI is not ready yet. The app administrator may need to configure its secure AI service. Details: $e',
      }));
    } finally {
      if (mounted) { setState(() => _sending = false); _scrollToBottom(); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(title: const Text('Hamza AI', style: TextStyle(color: Color(0xFFD4AF37))), backgroundColor: const Color(0xFF101010)),
      body: Column(children: [
        Expanded(
          child: _messages.isEmpty
            ? const Center(child: Padding(
                padding: EdgeInsets.all(28),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.auto_awesome, color: Color(0xFFD4AF37), size: 54),
                  SizedBox(height: 14),
                  Text('Hello! I’m Hamza AI.', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                  SizedBox(height: 8),
                  Text('Ask a question to get started.', style: TextStyle(color: Colors.white60)),
                ]),
              ))
            : ListView.builder(
                controller: _scrollController, padding: const EdgeInsets.all(14),
                itemCount: _messages.length + (_sending ? 1 : 0),
                itemBuilder: (context, index) {
                  if (_sending && index == _messages.length) {
                    return const Align(alignment: Alignment.centerLeft, child: Padding(
                      padding: EdgeInsets.all(12), child: Text('Hamza AI is thinking…', style: TextStyle(color: Color(0xFFD4AF37))),
                    ));
                  }
                  final item = _messages[index];
                  final mine = item['role'] == 'user';
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 320),
                      margin: const EdgeInsets.symmetric(vertical: 5),
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: mine ? const Color(0xFF332A16) : const Color(0xFF202020),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: mine ? const Color(0xFF8A6D1D) : const Color(0xFF333333)),
                      ),
                      child: SelectableText(item['text'] ?? ''),
                    ),
                  );
                },
              ),
        ),
        SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
          child: Row(children: [
            Expanded(child: TextField(
              controller: _controller, minLines: 1, maxLines: 4,
              textInputAction: TextInputAction.send, onSubmitted: (_) => _sendMessage(),
              decoration: InputDecoration(
                hintText: 'Ask Hamza AI…', filled: true, fillColor: const Color(0xFF171717),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
              ),
            )),
            const SizedBox(width: 8),
            CircleAvatar(backgroundColor: const Color(0xFFD4AF37), child: IconButton(
              onPressed: _sending ? null : _sendMessage,
              icon: const Icon(Icons.send, color: Colors.black),
            )),
          ]),
        )),
      ]),
    );
  }
}

// ===== PROFILE =====
class ProfileScreen extends StatefulWidget{final String myName;const ProfileScreen({super.key,required this.myName});@override State<ProfileScreen> createState()=>_ProfileScreenState();}
class _ProfileScreenState extends State<ProfileScreen>{
 final _name=TextEditingController();final _picker=img.ImagePicker();bool _loading=true,_discoverable=true;String? _photo,_phone;
 DocumentReference<Map<String,dynamic>> get _ref=>FirebaseFirestore.instance.collection('users').doc(widget.myName);
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final d=(await _ref.get()).data()??{};_name.text=(d['displayName']??d['username']??widget.myName).toString();_photo=d['photoUrl']?.toString();_phone=d['phoneNumber']?.toString()??FirebaseAuth.instance.currentUser?.phoneNumber;_discoverable=d['discoverableByPhone']!=false;if(mounted)setState(()=>_loading=false);}
 Future<void> _save() async {
  final n = _name.text.trim();
  if (n.isEmpty) return;
  await _ref.set({
   'displayName': n,
   'displayNameLower': n.toLowerCase(),
   'discoverableByPhone': _discoverable,
   if (_phone != null) 'phoneNumber': _phone,
   if (_phone != null) 'phoneSearch': _phone!.replaceAll(RegExp(r'[^0-9]'), ''),
  }, SetOptions(merge: true));
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw StateError('Please sign in again.');
  final isPhoneUsername = widget.myName.startsWith('+') && RegExp(r'^\\+[1-9][0-9]{7,14}').hasMatch(widget.myName) && widget.myName.length <= 16;
  final publicUsername = isPhoneUsername && !_discoverable ? 'user_' + user.uid.substring(0, 8) : widget.myName;
  await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({
   'uid': user.uid,
   'username': publicUsername,
   'displayName': n,
   'photoUrl': _photo,
   'discoverableByPhone': _discoverable,
   'online': true,
   if (_discoverable && _phone != null) 'phoneNumber': _phone,
   if (_discoverable && _phone != null) 'phoneSearch': _phone!.replaceAll(RegExp(r'[^0-9]'), ''),
   if (!_discoverable) 'phoneNumber': FieldValue.delete(),
   if (!_discoverable) 'phoneSearch': FieldValue.delete(),
  }, SetOptions(merge: true));
  if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile saved')));
 }
 Future<void> _changePhoto()async{final f=await _picker.pickImage(source:img.ImageSource.gallery,imageQuality:75);if(f==null)return;setState(()=>_loading=true);try{final u=await uploadToCloudinary(File(f.path),'image');if(u==null)throw StateError('Upload failed');await _ref.set({'photoUrl':u},SetOptions(merge:true));
  await FirebaseFirestore.instance.collection('publicProfiles').doc(FirebaseAuth.instance.currentUser!.uid).set({'photoUrl':u},SetOptions(merge:true));_photo=u;}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}if(mounted)setState(()=>_loading=false);}
 @override void dispose(){_name.dispose();super.dispose();}
 @override Widget build(BuildContext context){if(_loading)return const Center(child:CircularProgressIndicator());return ListView(padding:const EdgeInsets.all(22),children:[
  Center(child:GestureDetector(onTap:_changePhoto,child:CircleAvatar(radius:54,backgroundImage:_photo==null?null:NetworkImage(_photo!),child:_photo==null?const Icon(Icons.person,size:48):null))),
  const SizedBox(height:20),TextField(controller:_name,decoration:const InputDecoration(labelText:'Your name',border:OutlineInputBorder())),
  ListTile(leading:const Icon(Icons.phone),title:const Text('Verified phone'),subtitle:Text(_phone??'Not linked')),
  SwitchListTile(title:const Text('Allow people to find me by phone'),value:_discoverable,onChanged:(v)=>setState(()=>_discoverable=v)),
  ElevatedButton(onPressed:_save,child:const Text('SAVE PROFILE')),
 ]);}
}

// ===== STATUS: TEXT OR PHOTO, EXPIRES AFTER 24 HOURS =====
class StatusScreen extends StatefulWidget{final String myName;const StatusScreen({super.key,required this.myName});@override State<StatusScreen> createState()=>_StatusScreenState();}
class _StatusScreenState extends State<StatusScreen>{
 final _picker=img.ImagePicker();bool _uploading=false;
 Future<void> _save(String type,{String text='',String? url})async{final u=(await FirebaseFirestore.instance.collection('users').doc(widget.myName).get()).data()??{};final user=FirebaseAuth.instance.currentUser;if(user==null)throw StateError('Please sign in again.');final now=DateTime.now();await FirebaseFirestore.instance.collection('statuses').add({'owner':widget.myName,'ownerUid':user.uid,'displayName':u['displayName']??widget.myName,'photoUrl':u['photoUrl'],'type':type,'text':text,'mediaUrl':url,'createdAt':Timestamp.fromDate(now),'expiresAt':Timestamp.fromDate(now.add(const Duration(hours:24)))});}
 Future<void> _textStatus()async{final c=TextEditingController();final v=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Share text status'),content:TextField(controller:c,maxLength:500,maxLines:4,decoration:const InputDecoration(hintText:'What is happening?')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('CANCEL')),ElevatedButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('SHARE'))]));c.dispose();if(v!=null&&v.isNotEmpty){try{await _save('text',text:v);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}}}
 Future<void> _photoStatus()async{final f=await _picker.pickImage(source:img.ImageSource.gallery,imageQuality:80);if(f==null)return;setState(()=>_uploading=true);try{final u=await uploadToCloudinary(File(f.path),'image');if(u==null)throw StateError('Upload failed');await _save('image',url:u);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}finally{if(mounted)setState(()=>_uploading=false);}}
 @override Widget build(BuildContext context)=>Column(children:[
  Padding(padding:const EdgeInsets.all(12),child:Row(children:[Expanded(child:OutlinedButton.icon(onPressed:_uploading?null:_textStatus,icon:const Icon(Icons.edit),label:const Text('Text status'))),const SizedBox(width:8),Expanded(child:ElevatedButton.icon(onPressed:_uploading?null:_photoStatus,icon:const Icon(Icons.photo),label:Text(_uploading?'Uploading':'Photo status')))])),
  Expanded(child:StreamBuilder<QuerySnapshot>(stream:FirebaseFirestore.instance.collection('statuses').where('expiresAt',isGreaterThan:Timestamp.now()).snapshots(),builder:(context,s){
   if(s.hasError)return Center(child:Text('Status error: ${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());
   final docs=s.data!.docs.toList()..sort((a,b){final x=(a.data() as Map<String,dynamic>)['createdAt'] as Timestamp?,y=(b.data() as Map<String,dynamic>)['createdAt'] as Timestamp?;if(x==null&&y==null)return 0;if(x==null)return 1;if(y==null)return -1;return y.compareTo(x);});
   if(docs.isEmpty)return const Center(child:Text('No status yet. Share your first update.'));
   return ListView.builder(itemCount:docs.length,itemBuilder:(context,i){final d=docs[i].data() as Map<String,dynamic>;final n=(d['displayName']??d['owner']??'User').toString();final p=d['photoUrl']?.toString();final t=d['createdAt'] as Timestamp?;final age=t==null?'':DateTime.now().difference(t.toDate()).inHours.toString()+'h ago';
    return ListTile(leading:CircleAvatar(backgroundImage:p==null||p.isEmpty?null:NetworkImage(p),child:p==null||p.isEmpty?Text(n.isNotEmpty?n[0].toUpperCase():'?'):null),title:Text(d['owner']==widget.myName?'My status':n),subtitle:Text(d['type']=='image'?'Photo • $age':'${d['text']??''} • $age',maxLines:1,overflow:TextOverflow.ellipsis),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>StatusViewer(data:d))));
   });
  })),
 ]);}
class StatusViewer extends StatelessWidget{final Map<String,dynamic> data;const StatusViewer({super.key,required this.data});@override Widget build(BuildContext context){final image=data['type']=='image';return Scaffold(backgroundColor:Colors.black,appBar:AppBar(backgroundColor:Colors.black,foregroundColor:Colors.white,title:Text((data['displayName']??'Status').toString())),body:Center(child:image?InteractiveViewer(child:Image.network((data['mediaUrl']??'').toString(),fit:BoxFit.contain)):Padding(padding:const EdgeInsets.all(24),child:Text((data['text']??'').toString(),textAlign:TextAlign.center,style:const TextStyle(color:Colors.white,fontSize:26)))));}}
// ===== CALL SCREEN =====
class CallScreen extends StatefulWidget {
  final String callId; final String myName; final String otherName; final bool isCaller; final bool isVideo;
  const CallScreen({super.key, required this.callId, required this.myName, required this.otherName, required this.isCaller, required this.isVideo});
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  RTCPeerConnection? _pc;
  final _local = RTCVideoRenderer();
  final _remote = RTCVideoRenderer();
  MediaStream? _localStream;
  bool _muted = false; bool _speaker = false; bool _connected = false; bool _front = true;
  bool _localVideoExpanded = false;
  String _callStatus = 'Starting call...';
  StreamSubscription? _callSub; StreamSubscription? _candSub;
  Timer? _callTimeout;
  bool _remoteDescriptionReady = false;
  bool _handlingOffer = false;
  bool _handlingAnswer = false;
  bool _ending = false;
  final List<RTCIceCandidate> _pendingCandidates = [];

  @override
  void initState() {
    super.initState();
    _callTimeout = Timer(const Duration(seconds: 45), () async {
      if (!_connected && mounted) {
        try {
          await FirebaseFirestore.instance.collection('calls').doc(widget.callId)
              .set({'status': 'missed', 'endedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
        } catch (e) { debugPrint('Call timeout update failed: $e'); }
        _endLocal();
      }
    });
    _init();
  }

  Future<void> _init() async {
    try {
    if (mounted) setState(() => _callStatus = 'Preparing call...');
    await _local.initialize(); await _remote.initialize();
    // Start calls on the private earpiece; the in-call button can switch to loudspeaker.
    await Helper.setSpeakerphoneOn(false);
    _localStream = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': widget.isVideo ? {'facingMode': 'user'} : false});
    _local.srcObject = _localStream;
    final iceServers = await _loadIceServers();
    _pc = await createPeerConnection({
      'iceServers': iceServers,
      // Gather candidates early so direct peer-to-peer paths can be tested
      // quickly while TURN remains optional.
      'iceCandidatePoolSize': 10,
    });
    _pc!.onTrack = (e) {
      debugPrint('WebRTC remote track received: ${e.track.kind}, streams=${e.streams.length}');
      if (e.streams.isNotEmpty && mounted) {
        setState(() => _remote.srcObject = e.streams[0]);
      }
    };
    _pc!.onIceConnectionState = (state) {
      debugPrint('WebRTC ICE connection state: $state');
      if (!mounted) return;
      final label = state.toString().split('.').last;
      if (label.toLowerCase().contains('failed')) {
        setState(() => _callStatus = 'Direct network path failed. This network may require a TURN relay.');
      } else if (label.toLowerCase().contains('checking')) {
        setState(() => _callStatus = 'Checking network path...');
      } else if (label.toLowerCase().contains('connected') || label.toLowerCase().contains('completed')) {
        setState(() => _callStatus = 'Network path established; waiting for media...');
      }
    };
    _pc!.onIceCandidate = (c) async {
      if (c.candidate == null) return;
      try {
        await FirebaseFirestore.instance.collection('calls').doc(widget.callId).collection('candidates').add({
          'from': widget.myName,
          'fromUid': FirebaseAuth.instance.currentUser?.uid,
          'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex,
        });
      } catch (e) { debugPrint('Saving ICE candidate failed: $e'); }
    };
    _pc!.onConnectionState = (state) {
      if (!mounted) return;
      debugPrint('WebRTC peer connection state: $state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _callTimeout?.cancel();
        unawaited(stopRingtone());
        setState(() { _connected = true; _callStatus = 'Connected'; });
        unawaited(FirebaseFirestore.instance.collection('calls').doc(widget.callId)
            .set({'status': 'connected', 'connectedAt': FieldValue.serverTimestamp()},
                SetOptions(merge: true))
            .catchError((Object e) => debugPrint('Updating connected call status failed: $e')));
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnecting) {
        setState(() => _callStatus = 'Connecting audio and video...');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        setState(() => _callStatus = 'Connection failed. This network may require a TURN relay.');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        setState(() => _callStatus = 'Reconnecting...');
      }
    };
    // Wait for every local audio/video track to be attached before creating SDP.
    // Creating the offer too early can negotiate a call with no media tracks.
    for (final track in _localStream!.getTracks()) {
      await _pc!.addTrack(track, _localStream!);
    }
    if (widget.isCaller) {
      var offer = await _pc!.createOffer();
      await _pc!.setLocalDescription(offer);
      await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set({'offer': offer.toMap()}, SetOptions(merge: true));
    }
    _callSub = FirebaseFirestore.instance.collection('calls').doc(widget.callId).snapshots().listen((doc) async {
      if (!doc.exists) return;
      var d = doc.data()!;
      if (widget.isCaller && ['accepted','connected','ended','missed','rejected'].contains(d['status'])) unawaited(stopRingtone());
      if (d['status'] == 'ended' || d['status'] == 'missed' || d['status'] == 'rejected') { _endLocal(); return; }
      if (!widget.isCaller && d['offer'] != null && !_handlingOffer && !_remoteDescriptionReady) {
        _handlingOffer = true;
        try {
          await _pc!.setRemoteDescription(RTCSessionDescription(d['offer']['sdp'], d['offer']['type']));
          _remoteDescriptionReady = true;
          await _flushPendingCandidates();
          final answer = await _pc!.createAnswer();
          await _pc!.setLocalDescription(answer);
          await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set(
            {'answer': answer.toMap(), 'status': 'accepted'}, SetOptions(merge: true));
        } finally {
          _handlingOffer = false;
        }
      }
      if (widget.isCaller && d['answer'] != null && !_handlingAnswer && !_remoteDescriptionReady) {
        _handlingAnswer = true;
        try {
          await _pc!.setRemoteDescription(RTCSessionDescription(d['answer']['sdp'], d['answer']['type']));
          _remoteDescriptionReady = true;
          await _flushPendingCandidates();
        } finally {
          _handlingAnswer = false;
        }
      }
    }, onError: (e) { debugPrint('Call signaling listener failed: $e'); if (mounted) _endCall(); });
    _candSub = FirebaseFirestore.instance.collection('calls').doc(widget.callId).collection('candidates').snapshots().listen((snap) {
      for (var doc in snap.docChanges) {
        if (doc.type == DocumentChangeType.added) {
          var cd = doc.doc.data()!;
          final myUid = FirebaseAuth.instance.currentUser?.uid;
          final isOtherUser = cd['fromUid'] != null && myUid != null
              ? cd['fromUid'] != myUid
              : cd['from'] != widget.myName;
          if (isOtherUser && cd['candidate'] != null) {
            final candidate = RTCIceCandidate(
              cd['candidate'] as String?,
              cd['sdpMid'] as String?,
              (cd['sdpMLineIndex'] as num?)?.toInt(),
            );
            if (_remoteDescriptionReady) {
              _pc!.addCandidate(candidate).catchError((e) => debugPrint('Adding ICE candidate failed: $e'));
            } else {
              _pendingCandidates.add(candidate);
            }
          }
        }
      }
    }, onError: (e) {
      debugPrint('ICE candidate listener failed: $e');
      if (mounted) setState(() => _callStatus = 'Could not receive network candidates');
    });
    } catch (e, st) {
      debugPrint('Call setup failed: $e\\n$st');
      if (mounted) setState(() => _callStatus = 'Call setup failed: $e');
    }
  }

  // Public STUN fallback improves direct peer-to-peer discovery without
  // requiring billing or exposing any relay credentials in the mobile app.
  // STUN cannot relay media; some restrictive networks still require TURN.
  List<Map<String, dynamic>> _directIceServers() => [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {'urls': 'stun:stun2.l.google.com:19302'},
    {'urls': 'stun:stun3.l.google.com:19302'},
    {'urls': 'stun:stun4.l.google.com:19302'},
  ];

  // Fetch short-lived TURN credentials from our authenticated Worker.
  // The Cloudflare API secret must never be embedded in this mobile app.
  Future<List<Map<String, dynamic>>> _loadIceServers() async {
    const endpoint = String.fromEnvironment('TURN_CONFIG_URL');
    if (endpoint.isEmpty) {
      _callStatus = 'Trying a direct connection (TURN not set up)';
      debugPrint('TURN_CONFIG_URL is empty; trying multiple STUN servers. Some restrictive networks still require TURN.');
      return _directIceServers();
    }
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('You must be signed in to place a call');
      final token = await user.getIdToken();
      final response = await http.post(
        Uri.parse(endpoint),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw HttpException('TURN service returned ${response.statusCode}');
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final servers = body['iceServers'];
      if (servers is! List || servers.isEmpty) {
        throw const FormatException('TURN service returned no ICE servers');
      }
      _callStatus = 'Connecting securely...';
      return servers.map((server) => Map<String, dynamic>.from(server as Map)).toList();
    } catch (e) {
      debugPrint('TURN credentials unavailable: $e');
      _callStatus = 'TURN unavailable — trying direct connection';
      return _directIceServers();
    }
  }

  Future<void> _flushPendingCandidates() async {
    final pending = List<RTCIceCandidate>.from(_pendingCandidates);
    _pendingCandidates.clear();
    for (final candidate in pending) {
      try { await _pc?.addCandidate(candidate); }
      catch (e) { debugPrint('Queued ICE candidate failed: $e'); }
    }
  }

  Future<void> _toggleMute() async {
    _localStream?.getAudioTracks().forEach((t) => t.enabled = _muted);
    setState(() => _muted = !_muted);
  }
  Future<void> _toggleSpeaker() async {
    final nextSpeakerState = !_speaker;
    try {
      await Helper.setSpeakerphoneOn(nextSpeakerState);
      if (mounted) setState(() => _speaker = nextSpeakerState);
    } catch (e) {
      debugPrint('Changing call audio output failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not change audio output: $e')),
        );
      }
    }
  }
  Future<void> _switchCamera() async {
    try {
      final tracks = _localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
      if (tracks.isEmpty) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera is not available in this call')),
        );
        return;
      }
      await Helper.switchCamera(tracks.first);
      if (mounted) setState(() => _front = !_front);
    } catch (e) {
      debugPrint('Camera switch failed: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not switch camera: $e')),
      );
    }
  }
  Future<void> _endCall() async {
    await stopRingtone();
    await FirebaseFirestore.instance.collection('calls').doc(widget.callId).set({'status': 'ended'}, SetOptions(merge: true));
    _endLocal();
  }
  void _endLocal() async {
    if (_ending) return;
    _ending = true;
    await stopRingtone();
    _callTimeout?.cancel();
    await _callSub?.cancel(); await _candSub?.cancel();
    await _pc?.close(); await _localStream?.dispose();
    _local.dispose(); _remote.dispose();
    if (mounted && Navigator.of(context).canPop()) Navigator.pop(context);
  }
  @override
  void dispose() {
    _callTimeout?.cancel();
    _callSub?.cancel(); _candSub?.cancel();
    _pc?.close(); _localStream?.dispose(); _local.dispose(); _remote.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            if (widget.isVideo)
              Positioned.fill(
                child: GestureDetector(
                  onTap: () => setState(() => _localVideoExpanded = !_localVideoExpanded),
                  child: RTCVideoView(
                    _localVideoExpanded ? _local : _remote,
                    mirror: _localVideoExpanded ? _front : false,
                  ),
                ),
              )
            else
              Positioned.fill(
                child: Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  CircleAvatar(radius: 60, child: Text(widget.otherName[0].toUpperCase(), style: const TextStyle(fontSize: 40))),
                  const SizedBox(height: 16),
                  Text(widget.otherName, style: const TextStyle(color: Colors.white, fontSize: 24)),
                  Text(_callStatus, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                ])),
              ),
            if (widget.isVideo)
              Positioned(
                top: 16, right: 16, width: 120, height: 170,
                child: GestureDetector(
                  onTap: () => setState(() => _localVideoExpanded = !_localVideoExpanded),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        RTCVideoView(
                          _localVideoExpanded ? _remote : _local,
                          mirror: _localVideoExpanded ? false : _front,
                        ),
                        Positioned(
                          right: 6, bottom: 6,
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Icon(Icons.swap_horiz, color: Colors.white, size: 18),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (widget.isVideo) Positioned(
              top: 16, left: 16, right: 150,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                child: Text(_callStatus, style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),
            Positioned(bottom: 30, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              FloatingActionButton(backgroundColor: _muted ? Colors.white : Colors.grey.shade800, onPressed: _toggleMute, child: Icon(_muted ? Icons.mic_off : Icons.mic, color: _muted ? Colors.black : Colors.white)),
              FloatingActionButton(backgroundColor: _speaker ? Colors.white : Colors.grey.shade800, onPressed: _toggleSpeaker, child: Icon(Icons.volume_up, color: _speaker ? Colors.black : Colors.white)),
              if (widget.isVideo) FloatingActionButton(backgroundColor: Colors.grey.shade800, onPressed: _switchCamera, child: const Icon(Icons.switch_camera, color: Colors.white)),
              FloatingActionButton(backgroundColor: Colors.red, onPressed: _endCall, child: const Icon(Icons.call_end, color: Colors.white)),
            ])),
          ],
        ),
      ),
    );
  }
}
