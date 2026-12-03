import 'package:country_picker/country_picker.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show cos, pi, sin;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:image_picker/image_picker.dart' as img;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';


// Resolve the signed-in account's public username from its canonical records.
// Auth displayName is a display label (for example "Hamza Jani"), not a
// username, so it must never be used to construct a private chat ID.
Future<String> resolveCurrentUsername() async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw StateError('Please sign in again.');
  final db = FirebaseFirestore.instance;
  final profileRef = db.collection('publicProfiles').doc(user.uid);
  final profileSnapshot = await profileRef.get();
  final profile = profileSnapshot.data() ?? <String, dynamic>{};
  var username = (profile['username'] ?? '').toString().trim().toLowerCase();

  final email = (user.email ?? '').trim().toLowerCase();
  if (username.isEmpty && user.emailVerified && email.isNotEmpty) {
    try {
      final directory = await db.collection('emailDirectory').doc(email).get();
      username = (directory.data()?['username'] ?? '').toString().trim().toLowerCase();
    } catch (e) {
      debugPrint('Email username recovery skipped: $e');
    }
  }

  if (username.isEmpty) {
    try {
      final legacy = await db.collection('users')
          .where('uid', isEqualTo: user.uid).limit(1).get();
      if (legacy.docs.isNotEmpty) {
        final data = legacy.docs.first.data();
        username = (data['username'] ?? legacy.docs.first.id).toString().trim().toLowerCase();
      }
    } catch (e) {
      debugPrint('Legacy username recovery skipped: $e');
    }
  }

  if (username.isEmpty && user.emailVerified && email.contains('@')) {
    final localPart = email.split('@').first
        .toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '');
    if (localPart.length >= 3) username = localPart;
  }
  if (username.isEmpty) username = 'user_${user.uid.substring(0, 8)}';

  // Never overwrite another account's exact username directory entry.
  final directoryRef = db.collection('usernameDirectory').doc(username);
  if (user.emailVerified) {
    try {
      final existing = await directoryRef.get();
      final existingUid = (existing.data()?['uid'] ?? '').toString();
      if (existing.exists && existingUid.isNotEmpty && existingUid != user.uid) {
        username = 'user_${user.uid.substring(0, 8)}';
      }
    } catch (e) {
      debugPrint('Username directory check skipped: $e');
    }
  }

  await profileRef.set({
    'uid': user.uid,
    'username': username,
    'displayName': (profile['displayName'] ?? user.displayName ?? username).toString(),
  }, SetOptions(merge: true));

  if (user.emailVerified) {
    await db.collection('usernameDirectory').doc(username).set({
      'uid': user.uid,
      'username': username,
      'displayName': (profile['displayName'] ?? user.displayName ?? username).toString(),
      'photoUrl': (profile['photoUrl'] ?? '').toString(),
      'online': profile['online'] == true,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    if (email.isNotEmpty) {
      await db.collection('emailDirectory').doc(email).set({
        'uid': user.uid,
        'email': email,
        'username': username,
        'displayName': (profile['displayName'] ?? user.displayName ?? username).toString(),
        'photoUrl': (profile['photoUrl'] ?? '').toString(),
        'online': profile['online'] == true,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }
  }
  return username;
}

// ===== HAMZA JANI - CLOUDINARY =====
const String cloudName = 'ajritqmx';
const String uploadPreset = 'hamza_jani';

// ===== DISTINCT CALL SOUNDS =====
// Incoming calls use the app's ringtone. Outgoing calls use a separate
// standard telephone-style ringback (2 seconds ringing, 4 seconds pause).
final AudioPlayer incomingRingPlayer = AudioPlayer();
final AudioPlayer outgoingRingPlayer = AudioPlayer();
final AudioPlayer messageTonePlayer = AudioPlayer();

Future<void> playMessageTone() async {
  try {
    await messageTonePlayer.stop();
    await messageTonePlayer.setReleaseMode(ReleaseMode.release);
    await messageTonePlayer.play(BytesSource(_makeMessageToneWav()));
  } catch (e) {
    debugPrint('Message tone failed: $e');
  }
}

Uint8List _makeMessageToneWav() {
  const sampleRate = 16000;
  const seconds = 0.85;
  const sampleCount = 13600;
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
    final first = t < 0.20;
    final second = t >= 0.30 && t < 0.56;
    final active = first || second;
    final frequency = first ? 988.0 : 1318.5;
    final envelope = active ? (0.5 - 0.5 * cos(2 * pi * (t % 0.26) / 0.26)) : 0.0;
    final sample = active ? 0.16 * envelope * sin(2 * pi * frequency * t) : 0.0;
    header.setInt16(44 + i * 2, (sample * 32767).round(), Endian.little);
  }
  return bytes;
}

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
@pragma('vm:entry-point')
Future<void> _firebaseBgHandler(RemoteMessage msg) async {
  await Firebase.initializeApp();

  // Data-only FCM messages do not display themselves in Android's tray.
  // Render them locally when the app is in the background or terminated.
  if (msg.notification != null) return; // Android displays notification payloads.
  final data = msg.data;
  final type = (data['type'] ?? '').toString();
  final isMessage = type == 'message' || data.containsKey('messageId');
  final isCall = type == 'call' || data.containsKey('callId');
  if (!isMessage && !isCall) return;

  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  await localNotif.initialize(
    const InitializationSettings(android: androidInit),
  );
  const channel = AndroidNotificationChannel(
    'hamza_messages_v2',
    'Hamza Jani Messages',
    description: 'New chat messages',
    importance: Importance.high,
    playSound: true,
  );
  await localNotif
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(channel);
  const callsChannel = AndroidNotificationChannel(
    'hamza_calls',
    'Hamza Jani Calls',
    description: 'Incoming calls',
    importance: Importance.max,
    playSound: true,
  );
  await localNotif
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.createNotificationChannel(callsChannel);

  final title = isCall
      ? 'Hamza Jani - Incoming Call'
      : (data['senderName'] ?? data['title'] ?? 'New message').toString();
  final body = isCall
      ? '${data['caller'] ?? data['senderName'] ?? 'Someone'} is calling you'
      : (data['body'] ?? data['text'] ?? 'You received a message').toString();
  final idSource = (data['messageId'] ?? data['callId'] ??
      DateTime.now().millisecondsSinceEpoch).toString();
  await localNotif.show(
    idSource.hashCode & 0x7fffffff,
    title,
    body,
    NotificationDetails(
      android: AndroidNotificationDetails(
        isCall ? 'hamza_calls' : 'hamza_messages_v2',
        isCall ? 'Hamza Jani Calls' : 'Hamza Jani Messages',
        importance: isCall ? Importance.max : Importance.high,
        priority: isCall ? Priority.max : Priority.high,
        playSound: true,
      ),
    ),
    payload: jsonEncode(data),
  );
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
        const messageChannel = AndroidNotificationChannel(
          'hamza_messages_v2',
          'Hamza Jani Messages',
          description: 'New chat messages',
          importance: Importance.high,
          playSound: true,
        );
        await localNotif
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.createNotificationChannel(messageChannel);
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
  final email = (verifiedUser.email ?? '').trim().toLowerCase();
  final publicRef = db.collection('publicProfiles').doc(verifiedUser.uid);
  final emailDirectoryRef = db.collection('emailDirectory').doc(email);

  // Repair older verified accounts too: some have a legacy users/{username}
  // record but no publicProfiles/{uid} or pendingUsername. The owner can read
  // their own legacy record by UID under the Firestore rules.
  final existingProfile = await publicRef.get();
  final profile = existingProfile.data() ?? <String, dynamic>{};
  Map<String, dynamic> legacyData = {};
  if (username.isEmpty || !existingProfile.exists) {
    // Legacy users/{username} is not query-readable under the private-user
    // security rules. Treat migration lookup as best-effort; it must never
    // prevent publishing this account's verified email directory record.
    try {
      final legacySnapshot = await db.collection('users')
          .where('uid', isEqualTo: verifiedUser.uid).limit(1).get();
      if (legacySnapshot.docs.isNotEmpty) {
        legacyData = legacySnapshot.docs.first.data();
      }
    } on FirebaseException catch (e) {
      debugPrint('Legacy username lookup skipped: ${e.code}');
    }
  }

  // Existing verified accounts may not have pendingUsername anymore.
  // Always derive a stable fallback so a valid verified email can still be
  // published to the exact-email directory.
  final resolvedUsername = (username.isNotEmpty
      ? username
      : (profile['username'] ?? legacyData['username'] ?? verifiedUser.displayName ?? '')
          .toString().trim().toLowerCase()).isNotEmpty
      ? (username.isNotEmpty
          ? username
          : (profile['username'] ?? legacyData['username'] ?? verifiedUser.displayName ?? '')
              .toString().trim().toLowerCase())
      : 'user_${verifiedUser.uid.substring(0, 8)}';

  final displayName = (privateData['pendingDisplayName'] ??
      profile['displayName'] ??
      legacyData['displayName'] ??
      verifiedUser.displayName ??
      resolvedUsername).toString().trim();

  // Publish the email directory entry first. A failure updating a legacy
  // username/profile document must not prevent exact-email discovery.
  await emailDirectoryRef.set({
    'uid': verifiedUser.uid,
    'email': email,
    'username': resolvedUsername,
    'displayName': displayName.isEmpty ? resolvedUsername : displayName,
    'photoUrl': (profile['photoUrl'] ?? '').toString(),
    'online': profile['online'] == true,
    'updatedAt': FieldValue.serverTimestamp(),
  }, SetOptions(merge: true));

  // Keep the original public user-ID discovery feature alongside email lookup.
  // This is an exact-key directory: clients can GET one username but cannot list it.
  await db.collection('usernameDirectory').doc(resolvedUsername).set({
    'uid': verifiedUser.uid,
    'username': resolvedUsername,
    'displayName': displayName.isEmpty ? resolvedUsername : displayName,
    'photoUrl': (profile['photoUrl'] ?? '').toString(),
    'online': profile['online'] == true,
    'updatedAt': FieldValue.serverTimestamp(),
  }, SetOptions(merge: true));

  if (username.isEmpty) {
    await publicRef.set({
      'uid': verifiedUser.uid,
      'username': resolvedUsername,
      'displayName': displayName.isEmpty ? resolvedUsername : displayName,
      'displayNameLower': (displayName.isEmpty ? resolvedUsername : displayName).toLowerCase(),
      'online': profile['online'] == true,
      'discoverableByPhone': profile['discoverableByPhone'] == true,
      if ((profile['photoUrl'] ?? '').toString().isNotEmpty)
        'photoUrl': profile['photoUrl'],
    }, SetOptions(merge: true));
    await emailDirectoryRef.set({
      'uid': verifiedUser.uid,
      'email': email,
      'username': resolvedUsername,
      'displayName': displayName.isEmpty ? resolvedUsername : displayName,
      'photoUrl': (profile['photoUrl'] ?? '').toString(),
      'online': profile['online'] == true,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    return;
  }

  final claimRef = db.collection('usernameClaims').doc(username);
  final userRef = db.collection('users').doc(username);

  await db.runTransaction((transaction) async {
    final claim = await transaction.get(claimRef);
    if (claim.exists && claim.data()?['uid'] != verifiedUser.uid) {
      throw StateError('That username was just taken. Please create the account again with a different username.');
    }
    transaction.set(claimRef, {
      'uid': verifiedUser.uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    transaction.set(userRef, {
      'uid': verifiedUser.uid,
      'username': resolvedUsername,
      'displayName': displayName,
      'displayNameLower': displayName.toLowerCase(),
      'online': true,
      'discoverableByPhone': false,
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    transaction.set(publicRef, {
      'uid': verifiedUser.uid,
      'username': resolvedUsername,
      'displayName': displayName,
      'displayNameLower': displayName.toLowerCase(),
      'online': true,
      'discoverableByPhone': false,
    });
    transaction.set(emailDirectoryRef, {
      'uid': verifiedUser.uid,
      'email': email,
      'username': resolvedUsername,
      'displayName': displayName,
      'photoUrl': '',
      'online': true,
      'updatedAt': FieldValue.serverTimestamp(),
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

// Publish a verified account before signing out, then reveal the AuthGate's
// sign-in screen instead of leaving a pushed Settings/verification page open.
Future<void> _signOutAndReturnToLogin(BuildContext context) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user != null) {
    try {
      await user.reload();
      final refreshed = FirebaseAuth.instance.currentUser;
      if (refreshed != null && refreshed.emailVerified &&
          !(refreshed.email ?? '').toLowerCase().endsWith('@hamzajani.app')) {
        await refreshed.getIdToken(true);
        await _publishVerifiedEmailProfile(refreshed);
      }
    } catch (e) {
      // A directory sync failure must never prevent the user from signing out.
      debugPrint('Pre-logout profile sync skipped: $e');
    }
  }
  await FirebaseAuth.instance.signOut();
  if (context.mounted) {
    Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
  }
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
                TextButton(onPressed: _busy ? null : () => _signOutAndReturnToLogin(context), child: const Text('LOG OUT')),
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
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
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

      // Check availability while signed in, before sending the verification
      // email. The username is claimed again transactionally after verification.
      final existingClaim = await FirebaseFirestore.instance
          .collection('usernameClaims').doc(username).get();
      if (existingClaim.exists) {
        throw StateError('That username is already taken. Please choose a different username.');
      }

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
class SettingsScreen extends StatefulWidget {
  final String myName;
  const SettingsScreen({super.key, required this.myName});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _notReady(String feature) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$feature settings are not available yet.')),
    );
  }

  Future<void> _showAccount() async {
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => AccountSettingsScreen(myName: widget.myName),
    ));
  }

  Future<void> _invite() async {
    await Clipboard.setData(ClipboardData(text: 'Join me on Hamza Jani! My username is @${widget.myName}.'));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Invitation text copied.')),
    );
  }

  Widget _tile(IconData icon, String title, {VoidCallback? onTap, String? subtitle, Widget? trailing}) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 3),
      leading: Icon(icon, color: Colors.white, size: 25),
      title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w500)),
      subtitle: subtitle == null ? null : Text(subtitle, style: const TextStyle(color: Colors.white54, height: 1.35)),
      trailing: trailing ?? const Icon(Icons.chevron_right, color: Colors.white60, size: 25),
      onTap: onTap,
    );
  }

  Widget _group(List<Widget> children) => Container(
    decoration: BoxDecoration(color: const Color(0xFF242424), borderRadius: BorderRadius.circular(28)),
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );

  Widget _divider() => const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF414141));

  @override
  Widget build(BuildContext context) {
    final userRef = FirebaseFirestore.instance.collection('users').doc(widget.myName);
    final sections = <Widget>[];
    final q = _query.trim().toLowerCase();
    bool show(String text) => q.isEmpty || text.toLowerCase().contains(q);

    final primary = <Widget>[];
    if (show('Account')) primary.add(_tile(Icons.key_outlined, 'Account', onTap: _showAccount));
    if (show('Privacy')) primary.add(_tile(Icons.lock_outline, 'Privacy', onTap: () =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => PrivacySettingsScreen(myName: widget.myName)))));
    if (show('Chats')) primary.add(_tile(Icons.chat_bubble_outline, 'Chats', onTap: () => _notReady('Chat preferences')));
    if (show('Appearance')) primary.add(_tile(Icons.palette_outlined, 'Appearance', onTap: () => _notReady('Appearance')));
    if (show('Notifications')) primary.add(_tile(Icons.notifications_outlined, 'Notifications', onTap: () => _notReady('Notifications')));
    if (show('Storage and data')) primary.add(_tile(Icons.swap_vert, 'Storage and data', onTap: () => _notReady('Storage and data')));
    if (show('Parental controls')) primary.add(_tile(Icons.shield_outlined, 'Parental controls', onTap: () => _notReady('Parental controls')));
    if (primary.isNotEmpty) {
      sections.add(_group([for (int i=0;i<primary.length;i++) ...[if(i>0)_divider(), primary[i]]]));
    }
    final help = <Widget>[];
    if (show('Help and feedback')) {
      help.add(_tile(
        Icons.help_outline,
        'Help and feedback',
        onTap: () {
          showDialog<void>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              backgroundColor: const Color(0xFF242424),
              title: const Text('Help and feedback', style: TextStyle(color: Colors.white)),
              content: const Text(
                'For help with Hamza Jani, contact the app support team.',
                style: TextStyle(color: Colors.white70),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('CLOSE'),
                ),
              ],
            ),
          );
        },
      ));
    }
    if (show('Invite a friend')) help.add(_tile(Icons.favorite_border, 'Invite a friend', onTap: _invite));
    if (help.isNotEmpty) sections.add(_group([for(int i=0;i<help.length;i++) ...[if(i>0)_divider(),help[i]]]));
    if (show('Accounts Center')) sections.add(_group([_tile(Icons.all_inclusive, 'Accounts Center',
      subtitle: 'Manage your Hamza Jani account details.', onTap: _showAccount)]));
    if (q.isEmpty && sections.isNotEmpty) {
      sections.add(const SizedBox(height: 24));
      sections.add(_group([
        const Padding(padding: EdgeInsets.fromLTRB(20,18,20,8), child: Align(alignment: Alignment.centerLeft,
          child: Text('Hamza Jani', style: TextStyle(color: Colors.white70, fontSize: 15, fontWeight: FontWeight.w600)))),
        _tile(Icons.logout, 'Log out', onTap: () async {
          try { await _signOutAndReturnToLogin(context); }
          catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not log out: $e'))); }
        }, trailing: const SizedBox.shrink()),
      ]));
    }

    return Scaffold(
      backgroundColor: const Color(0xFF111111),
      body: SafeArea(child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
          child: SizedBox(height: 58, child: Row(children: [
            IconButton(
              tooltip: 'Close settings', onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close, color: Colors.white, size: 30),
              style: IconButton.styleFrom(backgroundColor: const Color(0xFF303030), shape: const CircleBorder(), padding: const EdgeInsets.all(13)),
            ),
            const Expanded(child: Center(child: Text('Settings', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.bold)))),
            const SizedBox(width: 52),
          ])),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          child: TextField(
            controller: _searchController,
            onChanged: (v) => setState(() => _query = v),
            style: const TextStyle(color: Colors.white, fontSize: 17),
            decoration: InputDecoration(
              hintText: 'Search', hintStyle: const TextStyle(color: Colors.white54, fontSize: 18),
              prefixIcon: const Icon(Icons.search, color: Colors.white, size: 28),
              filled: true, fillColor: const Color(0xFF242424),
              contentPadding: const EdgeInsets.symmetric(vertical: 18),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(32), borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          children: [
            for (int i=0;i<sections.length;i++) ...[
              if (i>0) const SizedBox(height: 28),
              sections[i],
            ],
            if (sections.isEmpty) const Padding(
              padding: EdgeInsets.only(top: 50),
              child: Center(child: Text('No settings found', style: TextStyle(color: Colors.white60))),
            ),
          ],
        )),
      ])),
    );
  }
}

class AccountSettingsScreen extends StatelessWidget {
  final String myName;
  const AccountSettingsScreen({super.key, required this.myName});

  void _message(BuildContext context, String title, String message) {
    showDialog<void>(context: context, builder: (c) => AlertDialog(
      backgroundColor: const Color(0xFF242424),
      title: Text(title, style: const TextStyle(color: Colors.white)),
      content: Text(message, style: const TextStyle(color: Colors.white70)),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('CLOSE'))],
    ));
  }

  Widget _row(BuildContext context, String title, {VoidCallback? onTap, bool danger = false}) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      title: Text(title, style: TextStyle(color: danger ? const Color(0xFFFF5267) : Colors.white, fontSize: 17, fontWeight: FontWeight.w500)),
      trailing: danger ? null : const Icon(Icons.chevron_right, color: Colors.white60, size: 25),
      onTap: onTap,
    );
  }

  Widget _group(List<Widget> children) => Container(
    decoration: BoxDecoration(color: const Color(0xFF242424), borderRadius: BorderRadius.circular(28)),
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );

  Widget _divider() => const Divider(height: 1, indent: 20, endIndent: 18, color: Color(0xFF414141));

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final email = user?.email ?? 'No email address added';
    final phone = user?.phoneNumber ?? 'No phone number linked';
    return Scaffold(
      backgroundColor: const Color(0xFF111111),
      body: SafeArea(child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        children: [
          Row(children: [
            IconButton(
              tooltip: 'Back', onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 25),
              style: IconButton.styleFrom(backgroundColor: const Color(0xFF303030), shape: const CircleBorder(), padding: const EdgeInsets.all(14)),
            ),
            const Expanded(child: Center(child: Text('Account', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.bold)))),
            IconButton(
              tooltip: 'More options', onPressed: () => _message(context, 'Account options', 'More account options will be available in a future update.'),
              icon: const Icon(Icons.more_horiz, color: Colors.white, size: 27),
              style: IconButton.styleFrom(backgroundColor: const Color(0xFF303030), shape: const CircleBorder(), padding: const EdgeInsets.all(14)),
            ),
          ]),
          const SizedBox(height: 58),
          _group([_row(context, 'Switch account', onTap: () => _message(context, 'Switch account', 'To use another account, log out first and sign in with the other account.'))]),
          const SizedBox(height: 34),
          const Padding(padding: EdgeInsets.only(left: 20, bottom: 16),
            child: Text('Login and security', style: TextStyle(color: Colors.white60, fontSize: 17, fontWeight: FontWeight.bold))),
          _group([
            _row(context, 'Passkeys', onTap: () => _message(context, 'Passkeys', 'Passkey sign-in is not configured in Hamza Jani yet.')),
            _divider(),
            _row(context, 'Password', onTap: () => _message(context, 'Password', 'Hamza Jani uses your current sign-in provider. Password management is not available in this screen yet.')),
            _divider(),
            _row(context, 'Email address', onTap: () => _message(context, 'Email address', '$email\n\nVerification: ${user?.emailVerified == true ? 'Verified' : 'Not verified'}')),
            _divider(),
            _row(context, 'Two-step verification', onTap: () => _message(context, 'Two-step verification', 'Two-step verification is not implemented yet.')),
            _divider(),
            _row(context, 'Security notifications', onTap: () => _message(context, 'Security notifications', 'Security notification preferences are not implemented yet.')),
          ]),
          const SizedBox(height: 34),
          const Padding(padding: EdgeInsets.only(left: 20, bottom: 16),
            child: Text('Your account', style: TextStyle(color: Colors.white60, fontSize: 17, fontWeight: FontWeight.bold))),
          _group([
            _row(context, 'Username', onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(myName: myName)))),
            _divider(),
            _row(context, 'Change phone number', onTap: () => _message(context, 'Change phone number', 'Current linked phone: $phone\n\nPhone number changing is not implemented yet.')),
            _divider(),
            _row(context, 'Ad preferences for Status & Channels', onTap: () => _message(context, 'Ad preferences', 'Ad preferences are not available yet.')),
            _divider(),
            _row(context, 'Log out', danger: true, onTap: () async {
              try { await FirebaseAuth.instance.signOut(); }
              catch (e) { if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not log out: $e'))); }
            }),
          ]),
        ],
      )),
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

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _tab = 0;
  bool _showHistory = false;
  String _chatFilter = 'All';
  final _searchCtrl = TextEditingController();
  String _search = '';
  StreamSubscription? _incomingSub;
  Set<String> _shownCalls = {};
  bool _contactsLoading = false;
  bool _contactsPermissionDenied = false;
  String? _contactsError;
  List<Map<String, dynamic>> _matchedContacts = [];
  List<Map<String, dynamic>> _savedPhoneContacts = [];
  Map<String, String> _contactNamesByUid = {};
  Future<List<Map<String, dynamic>>>? _emailSearchFuture;
  String? _emailSearchValue;
  Timer? _presenceHeartbeat;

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
    WidgetsBinding.instance.addObserver(this);
    unawaited(_updatePresence(true));
    _presenceHeartbeat = Timer.periodic(
      const Duration(seconds: 45),
      (_) => unawaited(_updatePresence(true)),
    );
    _setupPush();
    _listenIncoming();
    unawaited(_ensureEmailDirectoryEntry());
  }

  Future<void> _updatePresence(bool online) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).set({
        'online': online,
        'lastSeen': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Presence update failed: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_updatePresence(true));
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_updatePresence(false));
    }
  }

  // Publish pending registrations after verification, even when the user
  // opens the verification link outside the app and never taps the old
  // "I HAVE VERIFIED" button. Also backfill the directory for existing users.
  Future<void> _ensureEmailDirectoryEntry() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      await user.reload();
      final refreshed = FirebaseAuth.instance.currentUser;
      if (refreshed == null || !refreshed.emailVerified) return;
      final email = (refreshed.email ?? '').trim().toLowerCase();
      if (email.isEmpty || email.endsWith('@hamzajani.app')) return;
      await refreshed.getIdToken(true);
      await _publishVerifiedEmailProfile(refreshed);
    } catch (e) {
      debugPrint('Verified email profile publishing failed: $e');
    }
  }

  Future<void> _setupPush() async {
    try {
      await FirebaseMessaging.instance.setAutoInitEnabled(true);
      final permission = await FirebaseMessaging.instance.requestPermission(
        alert: true, badge: true, sound: true,
      );
      debugPrint('Notification permission: ${permission.authorizationStatus}');
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) {
        debugPrint('FCM token is not available on this device yet.');
      } else if (uid != null) {
        await FirebaseFirestore.instance.collection('privateUsers').doc(uid)
            .set({'fcmToken': token}, SetOptions(merge: true));
        debugPrint('FCM token saved for signed-in user.');
      } else {
        debugPrint('Cannot save FCM token: no signed-in Firebase user.');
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
        if (msg.data['type'] == 'call') {
          _showIncoming(msg.data['callId'] ?? '', msg.data['caller'] ?? 'Unknown', msg.data['isVideo'] == 'true');
        } else if (msg.data['type'] == 'message' || msg.data.containsKey('messageId')) {
          // Play the app's short two-note message tone while the app is open.
          unawaited(playMessageTone());
          unawaited(() async {
            try {
              const silentChannel = AndroidNotificationChannel(
                'hamza_messages_foreground',
                'Hamza Jani Messages (while open)',
                description: 'Message alerts while Hamza Jani is open',
                importance: Importance.high,
                playSound: false,
              );
              await localNotif
                  .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
                  ?.createNotificationChannel(silentChannel);
              final title = msg.notification?.title ?? msg.data['senderName'] ?? 'New message';
              final body = msg.notification?.body ?? msg.data['body'] ?? 'You received a message';
              await localNotif.show(
                (msg.data['messageId'] ?? DateTime.now().millisecondsSinceEpoch.toString()).hashCode,
                title,
                body,
                const NotificationDetails(
                  android: AndroidNotificationDetails(
                    'hamza_messages_foreground',
                    'Hamza Jani Messages (while open)',
                    channelDescription: 'Message alerts while Hamza Jani is open',
                    importance: Importance.high,
                    priority: Priority.high,
                    playSound: false,
                  ),
                ),
              );
            } catch (e) {
              debugPrint('Message notification failed: $e');
            }
          }());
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
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _presenceHeartbeat?.cancel();
    unawaited(_updatePresence(false));
    _incomingSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF050505);
    const gold = Color(0xFFD4AF37);
    final isChats = _tab == 0;
    final isContacts = _tab == 3 && !_showHistory;
    final title = _tab == 0 ? 'Chats' : _tab == 1 ? 'Updates' : _tab == 2 ? 'Tools' : _tab == 4 ? 'You' : (_showHistory ? 'Calls' : 'Contacts');
    return Scaffold(
      backgroundColor: bg,
      appBar: null,
      body: SafeArea(
        child: Column(children: [
          if (_tab != 4) Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
            child: SizedBox(height: 54, child: Row(children: [
              if (isChats || _tab == 4)
                IconButton(
                  tooltip: _tab == 4 ? 'Settings' : 'More options',
                  onPressed: _tab == 4 ? _openSettings : _openSettings,
                  icon: Icon(_tab == 4 ? Icons.settings : Icons.more_horiz, size: 30, color: Colors.white),
                  style: IconButton.styleFrom(backgroundColor: const Color(0xFF202020), shape: const CircleBorder()),
                )
              else
                IconButton(
                  tooltip: 'Back to chats',
                  onPressed: () => setState(() { _tab = 0; _showHistory = false; }),
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                ),
              Expanded(child: Center(child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)))),
              if (isChats) ...[
                IconButton(
                  tooltip: 'Camera',
                  onPressed: () => setState(() => _tab = 1),
                  icon: const Icon(Icons.camera_alt, color: Colors.white, size: 25),
                  style: IconButton.styleFrom(backgroundColor: const Color(0xFF202020), shape: const CircleBorder()),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'New chat',
                  onPressed: () => setState(() { _tab = 3; _showHistory = false; _search = ''; _searchCtrl.clear(); }),
                  icon: const Icon(Icons.add, color: Colors.black, size: 30),
                  style: IconButton.styleFrom(backgroundColor: Colors.white, shape: const CircleBorder()),
                ),
              ] else
                IconButton(
                  tooltip: 'Hamza AI',
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HamzaAIChatScreen())),
                  icon: const Icon(Icons.auto_awesome, color: gold),
                ),
            ])),
          ),
          if (isChats) ...[
            SizedBox(height: 48, child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              children: [
                for (final filter in ['All', 'Unread', 'Favorites', 'Groups'])
                  Padding(
                    padding: const EdgeInsets.only(right: 9),
                    child: ChoiceChip(
                      label: Text(filter),
                      selected: _chatFilter == filter,
                      onSelected: (_) => setState(() => _chatFilter = filter),
                      selectedColor: const Color(0xFF3A3322),
                      backgroundColor: const Color(0xFF151515),
                      side: BorderSide(color: _chatFilter == filter ? gold : const Color(0xFF333333)),
                      labelStyle: TextStyle(color: _chatFilter == filter ? Colors.white : Colors.white70, fontWeight: FontWeight.w600),
                      showCheckmark: false,
                    ),
                  ),
                ActionChip(
                  label: const Icon(Icons.add, color: Colors.white),
                  backgroundColor: const Color(0xFF151515),
                  side: const BorderSide(color: Color(0xFF333333)),
                  onPressed: () => setState(() { _tab = 3; _showHistory = false; }),
                ),
              ],
            )),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 8),
              child: Row(children: [
                const Icon(Icons.archive_outlined, color: Colors.white60, size: 22),
                const SizedBox(width: 22),
                const Expanded(child: Text('Archived', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600, fontSize: 16))),
                TextButton(onPressed: () => setState(() => _chatFilter = _chatFilter == 'Archived' ? 'All' : 'Archived'),
                  child: Text(_chatFilter == 'Archived' ? 'Show all' : 'View', style: const TextStyle(color: gold))),
              ]),
            ),
          ],
          if (isChats || isContacts)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: SizedBox(height: 46, child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() {
                  _search = v.trim().toLowerCase();
                  if (!_search.contains('@')) {
                    _emailSearchFuture = null;
                    _emailSearchValue = null;
                  }
                }),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: isChats ? 'Search chats' : 'Search by email or saved contact',
                  hintStyle: const TextStyle(color: Colors.white54),
                  prefixIcon: const Icon(Icons.search, color: Colors.white54),
                  filled: true, fillColor: const Color(0xFF171717),
                  contentPadding: EdgeInsets.zero,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                ),
              )),
            ),
          if (isContacts)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: Row(children: [
                Expanded(child: OutlinedButton.icon(onPressed: _contactsLoading ? null : _loadDeviceContacts,
                  icon: const Icon(Icons.sync), label: const Text('Sync phonebook'),
                  style: OutlinedButton.styleFrom(foregroundColor: gold, side: const BorderSide(color: gold)))),
                const SizedBox(width: 8),
                Expanded(child: OutlinedButton.icon(onPressed: _addContact,
                  icon: const Icon(Icons.person_add_alt_1), label: const Text('Add by email'),
                  style: OutlinedButton.styleFrom(foregroundColor: gold, side: const BorderSide(color: gold)))),
              ]),
            ),
          Expanded(
            child: _tab == 4
                ? ProfileHubScreen(myName: myName)
                : _tab == 1
                    ? StatusScreen(myName: myName)
                    : _tab == 2
                        ? CommunityScreen(myName: myName)
                        : _tab == 3
                            ? (_showHistory ? _historyList() : _usersList())
                            : _chatsList(),
          ),
        ]),
      ),
      bottomNavigationBar: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        decoration: BoxDecoration(
          color: const Color(0xFF191919),
          borderRadius: BorderRadius.circular(38),
          border: Border.all(color: const Color(0xFF303030)),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 16, offset: Offset(0, 4))],
        ),
        child: SafeArea(top: false, child: SizedBox(height: 68, child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _bottomItem(Icons.circle_outlined, 'Updates', 1, _tab == 1),
            _bottomItem(Icons.call_outlined, 'Calls', 3, _tab == 3 && _showHistory, onTap: () => setState(() { _tab = 3; _showHistory = true; _search = ''; _searchCtrl.clear(); })),
            _bottomItem(Icons.storefront_outlined, 'Tools', 2, _tab == 2),
            _bottomItem(Icons.chat_bubble_outline, 'Chats', 0, _tab == 0),
            _bottomItem(Icons.person_outline, 'You', 4, _tab == 4),
          ],
        ))),
      ),
    );
  }

  Widget _bottomItem(IconData icon, String label, int destination, bool selected, {VoidCallback? onTap}) {
    final color = selected ? Colors.white : Colors.white70;
    return Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(30),
      onTap: onTap ?? () => setState(() {
        _tab = destination;
        _showHistory = destination == 3;
        _search = '';
        _searchCtrl.clear();
      }),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF090909) : Colors.transparent,
          borderRadius: BorderRadius.circular(28),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, color: selected ? const Color(0xFFD4AF37) : color, size: 25),
          const SizedBox(height: 3),
          Text(label, maxLines: 1, style: TextStyle(color: selected ? Colors.white : Colors.white70, fontSize: 10, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
        ]),
      ),
    ));
  }

  Future<void> _addContact() async {
    final emailController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final email = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF171717),
        title: const Text('Add contact by email',
            style: TextStyle(color: Color(0xFFD4AF37))),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: emailController,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            textCapitalization: TextCapitalization.none,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Email address',
              hintText: 'person@example.com',
              prefixIcon: Icon(Icons.email_outlined),
            ),
            validator: (value) {
              final address = (value ?? '').trim().toLowerCase();
              return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(address)
                  ? null : 'Enter a valid email address';
            },
            onFieldSubmitted: (_) {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, emailController.text.trim().toLowerCase());
              }
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('CANCEL'),
          ),
          ElevatedButton.icon(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, emailController.text.trim().toLowerCase());
              }
            },
            icon: const Icon(Icons.person_add),
            label: const Text('FIND & ADD'),
          ),
        ],
      ),
    );
    emailController.dispose();
    if (email == null || email.isEmpty) return;

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('Please sign in again.');
      if (!user.emailVerified) {
        throw StateError('Verify your email before adding contacts.');
      }
      await user.getIdToken(true);
      // Free client-side exact-email lookup. Firestore rules permit a
      // verified account to GET only the exact emailDirectory document;
      // directory listing/enumeration remains disabled.
      final directoryDoc = await FirebaseFirestore.instance
          .collection('emailDirectory').doc(email).get();
      final profile = directoryDoc.data() ?? <String, dynamic>{};
      if (!directoryDoc.exists ||
          (profile['email'] ?? '').toString().trim().toLowerCase() != email) {
        throw StateError('No verified Hamza Jani account was found for this email.');
      }
      final otherUid = (profile['uid'] ?? '').toString();
      final username = (profile['username'] ?? '').toString().trim().toLowerCase();
      if (otherUid.isEmpty || otherUid == user.uid || username.isEmpty) {
        throw StateError('This email does not belong to another complete Hamza Jani account.');
      }

      await FirebaseFirestore.instance
          .collection('savedContacts').doc(user.uid).collection('contacts')
          .doc(otherUid).set({
        'contactType': 'email',
        'email': email,
        'uid': otherUid,
        'username': username,
        'name': (profile['displayName'] ?? profile['username'] ?? email).toString(),
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (!mounted) return;
      setState(() {
        _search = email;
        _searchCtrl.text = email;
        _emailSearchFuture = null;
        _emailSearchValue = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Email contact added.')),
      );
    } on FirebaseException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add contact: ${e.message ?? e.code}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add contact: ${e.toString().replaceFirst('Bad state: ', '')}')),
        );
      }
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
          _savedPhoneContacts = [];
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
        final contactType = (doc.data()['contactType'] ?? '').toString();
        final isEmailOrMatchedAccount =
            contactType == 'email' || contactType == 'phone_match';
        // Refreshing the phone book must never delete manually added email
        // contacts or their private UID/username mapping.
        if (!desired.containsKey(doc.id) && !isEmailOrMatchedAccount) {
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
          matches.add(profile);
          names[uid] = localName;
        }
      }
      matches.sort((a, b) =>
          (names[a['uid']] ?? '').toLowerCase().compareTo(
            (names[b['uid']] ?? '').toLowerCase()));

      // Keep a private UID-to-username mapping in the signed-in user's own
      // saved contacts. Chat and call setup must not query the protected
      // publicProfiles collection by username.
      final identityBatch = FirebaseFirestore.instance.batch();
      for (final profile in matches) {
        final uid = (profile['uid'] ?? '').toString();
        final username = (profile['username'] ?? '').toString().trim().toLowerCase();
        if (uid.isEmpty || username.isEmpty || uid == signedInUid) continue;
        identityBatch.set(savedContacts.doc(uid), {
          'contactType': 'phone_match',
          'uid': uid,
          'username': username,
          'name': names[uid] ?? username,
          'createdAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
      await identityBatch.commit();

      if (mounted) setState(() {
        _contactsPermissionDenied = false;
        _matchedContacts = matches;
        _savedPhoneContacts = desired.values.toList()
          ..sort((a, b) => (a['name'] ?? '').toString().toLowerCase()
              .compareTo((b['name'] ?? '').toString().toLowerCase()));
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

    // Resolve exact email through the trusted callable, checking Firebase
    // Authentication directly instead of relying on a client-synced directory.
    if (query.contains('@')) {
      var user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('Please sign in again.');
      await user.reload();
      user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('Please sign in again.');
      if (!user.emailVerified) {
        throw StateError('Verify your email before searching for users.');
      }
      await user.getIdToken(true);
      // Resolve the exact address against Firebase Authentication on the
      // trusted server. This also repairs older verified accounts whose
      // emailDirectory document was never created by a previous app build.
      Map<String, dynamic>? profile;
      try {
        final lookup = FirebaseFunctions.instanceFor(region: 'us-central1')
            .httpsCallable('findUserByEmail');
        final response = await lookup.call({'email': query.trim().toLowerCase()});
        final payload = response.data;
        final rawProfile = payload is Map ? payload['profile'] : null;
        if (rawProfile is Map) {
          profile = Map<String, dynamic>.from(rawProfile);
        }
      } on FirebaseFunctionsException catch (e) {
        // Until the trusted Auth lookup function is deployed, fall back to an
        // exact, rules-protected GET for accounts already in emailDirectory.
        debugPrint('Trusted email lookup unavailable; trying emailDirectory: ${e.code}');
      }
      if (profile == null) {
        final emailDoc = await FirebaseFirestore.instance
            .collection('emailDirectory').doc(query).get();
        if (emailDoc.exists) profile = emailDoc.data();
      }
      if (profile == null) return [];
      final uid = (profile['uid'] ?? '').toString();
      final username = (profile['username'] ?? '').toString().trim().toLowerCase();
      if (uid.isEmpty || uid == user.uid || username.isEmpty) return [];
      return [{
        'uid': uid,
        'username': username,
        'displayName': (profile['displayName'] ?? username).toString(),
        'photoUrl': (profile['photoUrl'] ?? '').toString(),
        'online': profile['online'] == true,
      }];
    }

    // Restore exact public user-ID lookup without requiring phone contacts.
    // Firestore rules allow GET by username but deny directory listing.
    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    final usernameDoc = await FirebaseFirestore.instance
        .collection('usernameDirectory').doc(query).get();
    if (usernameDoc.exists) {
      final profile = usernameDoc.data() ?? <String, dynamic>{};
      final uid = (profile['uid'] ?? '').toString();
      final username = (profile['username'] ?? '').toString().trim().toLowerCase();
      if (uid.isNotEmpty && uid != currentUid && username.isNotEmpty) {
        return [{
          'uid': uid,
          'username': username,
          'displayName': (profile['displayName'] ?? username).toString(),
          'photoUrl': (profile['photoUrl'] ?? '').toString(),
          'online': profile['online'] == true,
        }];
      }
    }

    // Exact phone-number search is privacy-filtered by the trusted function:
    // only users who opted into phone discovery are returned.
    final phoneDigits = query.replaceAll(RegExp(r'[^0-9]'), '');
    if (phoneDigits.length >= 7 && phoneDigits.length <= 15 && query.split('').every((character) => '0123456789+(). -'.contains(character))) {
      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('findContactsOnHamzaJani');
      final response = await callable.call({'phoneNumbers': [phoneDigits]});
      final payload = response.data;
      final rawMatches = payload is Map ? payload['matches'] : null;
      if (rawMatches is List) {
        return rawMatches.whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) => (item['uid'] ?? '').toString() != currentUid)
            .toList();
      }
      return [];
    }

    // Search public display names through a bounded, authenticated callable.
    // This avoids exposing or listing the full publicProfiles collection.
    if (query.length >= 3) {
      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('searchUsersByDisplayName');
      final response = await callable.call({'query': query});
      final payload = response.data;
      final rawMatches = payload is Map ? payload['profiles'] : null;
      if (rawMatches is List) {
        final serverMatches = rawMatches.whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) => (item['uid'] ?? '').toString() != currentUid)
            .toList();
        if (serverMatches.isNotEmpty) return serverMatches;
      }
    }

    // Also include names from already-matched phonebook contacts.
    final found = _matchedContacts.where((profile) {
      final uid = (profile['uid'] ?? '').toString();
      if (uid.isEmpty || uid == currentUid) return false;
      final localName = (_contactNamesByUid[uid] ?? '').toLowerCase();
      final displayName = (profile['displayName'] ?? '').toString().toLowerCase();
      final username = (profile['username'] ?? '').toString().toLowerCase();
      return localName.contains(query) ||
          displayName.contains(query) ||
          username.contains(query);
    }).toList();

    return found
      ..sort((a, b) => (a['username'] ?? '').toString().compareTo(
        (b['username'] ?? '').toString()));
  }

  Future<void> _saveEmailSearchResult(Map<String, dynamic> person) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Please sign in again.');
    if (!user.emailVerified) {
      throw StateError('Verify your email before adding contacts.');
    }
    final uid = (person['uid'] ?? '').toString();
    final username = (person['username'] ?? '').toString().trim().toLowerCase();
    final searchTerm = _search.trim().toLowerCase();
    final isEmailSearch = searchTerm.contains('@');
    if (uid.isEmpty || uid == user.uid || username.isEmpty) {
      throw StateError('This account does not have a complete public profile yet.');
    }
    await FirebaseFirestore.instance
        .collection('savedContacts').doc(user.uid).collection('contacts')
        .doc(uid).set({
      'contactType': isEmailSearch ? 'email' : 'username',
      if (isEmailSearch) 'email': searchTerm,
      'uid': uid,
      'username': username,
      'name': (person['displayName'] ?? username).toString(),
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Widget _publicProfileSearchList() {
    final query = _search.trim().toLowerCase();
    // Reuse one request for the current address. Recreating the Future during
    // unrelated widget rebuilds can restart the lookup and keep the spinner up.
    if (_emailSearchFuture == null || _emailSearchValue != query) {
      _emailSearchValue = query;
      _emailSearchFuture = _searchPublicProfiles();
    }
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _emailSearchFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          final error = snapshot.error;
          final message = error is FirebaseFunctionsException
              ? (error.message ?? 'Email search is temporarily unavailable.')
              : error is FirebaseException
                  ? (error.message ?? 'Email search is temporarily unavailable.')
                  : error.toString().replaceFirst('Bad state: ', '');
          return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(message, textAlign: TextAlign.center),
          ));
        }
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final people = snapshot.data!;
        if (people.isEmpty) return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No matching account found. Search by username, display name from your saved contacts, email, or phone number.', textAlign: TextAlign.center)));
        return ListView.builder(
          itemCount: people.length,
          itemBuilder: (context, index) {
            final person = people[index];
            final username = (person['username'] ?? '').toString();
            final uid = (person['uid'] ?? '').toString();
            final storedDisplayName = (person['displayName'] ?? '').toString().trim();
            final displayName = storedDisplayName.isNotEmpty && storedDisplayName != uid
                ? storedDisplayName : username;
            final fallbackOnline = person['online'] == true;
            final photoUrl = (person['photoUrl'] ?? '').toString().trim();
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: const Color(0xFF332A16),
                backgroundImage: photoUrl.startsWith('https://') ? NetworkImage(photoUrl) : null,
                child: photoUrl.startsWith('https://') ? null : Text(
                  displayName.isNotEmpty ? displayName[0].toUpperCase() : '?',
                  style: const TextStyle(color: Color(0xFFD4AF37))),
              ),
              title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: uid.isEmpty ? null : FirebaseFirestore.instance
                    .collection('publicProfiles').doc(uid).snapshots(),
                builder: (context, statusSnapshot) {
                  final data = statusSnapshot.data?.data();
                  final lastSeen = data?['lastSeen'];
                  final liveOnline = data != null && data['online'] == true &&
                      lastSeen is Timestamp &&
                      DateTime.now().difference(lastSeen.toDate()) <= const Duration(minutes: 2);
                  final online = data == null || statusSnapshot.hasError
                      ? fallbackOnline : liveOnline;
                  return Text('User ID: @$username • ${online ? 'Online' : 'Offline'}',
                    style: TextStyle(color: online ? const Color(0xFFD4AF37) : Colors.grey));
                },
              ),
              onTap: username.isEmpty || uid.isEmpty ? null : () async {
                try {
                  final ownUsername = await resolveCurrentUsername();
                  await _saveEmailSearchResult(person);
                  if (!mounted) return;
                  await Navigator.push(context, MaterialPageRoute(
                    builder: (_) => ChatScreen(myName: ownUsername, otherName: username, otherUid: uid),
                  ));
                } catch (e) {
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not open chat: $e')),
                  );
                }
              },
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Add contact',
                  icon: const Icon(Icons.person_add_alt_1, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Contact added. You can now message or call this person.')),
                      );
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not add contact: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Message',
                  icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      final myUsername = await resolveCurrentUsername();
                      if (!mounted) return;
                      await Navigator.push(context, MaterialPageRoute(
                        builder: (_) => ChatScreen(myName: myUsername, otherName: username, otherUid: uid),
                      ));
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not open chat: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Voice call',
                  icon: const Icon(Icons.call, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) await _startCall(username, false, targetUid: uid);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not start call: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Video call',
                  icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) await _startCall(username, true, targetUid: uid);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not start video call: $e')),
                      );
                    }
                  },
                ),
              ]),
            );
          },
        );
      },
    );
  }

  Widget _usersList() {
    final query = _search.trim().toLowerCase();
    // Email lookup is independent of phonebook permissions and contact sync.
    // Check it before any phone-contact loading/error/permission states.
    if (query.contains('@')) return _publicProfileSearchList();

    if (_contactsLoading) return const Center(child: CircularProgressIndicator());
    if (_contactsPermissionDenied) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.contacts_outlined, size: 48, color: Color(0xFFB8860B)),
          const SizedBox(height: 12),
          const Text('Allow contacts access to see your saved phone numbers and find who uses Hamza Jani.', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: () => FlutterContacts.permissions.openSettings(), child: const Text('OPEN PHONE SETTINGS')),
          TextButton(onPressed: _loadDeviceContacts, child: const Text('TRY AGAIN')),
        ]),
      ));
    }
    if (_contactsError != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Could not load contacts: $_contactsError', textAlign: TextAlign.center),
        TextButton(onPressed: _loadDeviceContacts, child: const Text('RETRY')),
      ])));
    }
    final digitsQuery = query.replaceAll(RegExp(r'[^0-9]'), '');
    final contacts = _savedPhoneContacts.where((contact) {
      final name = (contact['name'] ?? '').toString().toLowerCase();
      final number = (contact['phoneNumber'] ?? '').toString().toLowerCase();
      final digits = (contact['phoneSearch'] ?? '').toString();
      return query.isEmpty || name.contains(query) || number.contains(query) ||
          (digitsQuery.isNotEmpty && digits.contains(digitsQuery));
    }).toList();
    final profilesByPhone = <String, Map<String, dynamic>>{
      for (final profile in _matchedContacts)
        if ((profile['matchedPhone'] ?? '').toString().isNotEmpty)
          (profile['matchedPhone'] ?? '').toString(): profile,
    };
    return Column(children: [
      Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: _loadDeviceContacts, icon: const Icon(Icons.refresh), label: const Text('Refresh phone contacts'))),
      Expanded(child: contacts.isEmpty
          ? Center(child: Text(_savedPhoneContacts.isEmpty ? 'No saved phone numbers found on this phone.' : 'No matching saved contacts found.'))
          : ListView.builder(
              itemCount: contacts.length,
              itemBuilder: (context, index) {
                final contact = contacts[index];
                final phone = (contact['phoneSearch'] ?? '').toString();
                final localName = (contact['name'] ?? phone).toString();
                final profile = profilesByPhone[phone];
                final isUser = profile != null;
                final username = (profile?['username'] ?? '').toString();
                final matchedUid = (profile?['uid'] ?? '').toString();
                final displayName = (profile?['displayName'] ?? '').toString();
                final online = profile?['online'] == true;
                return ListTile(
                  leading: CircleAvatar(backgroundColor: const Color(0xFF332A16), child: Text(localName.isNotEmpty ? localName[0].toUpperCase() : '?', style: const TextStyle(color: Color(0xFFD4AF37)))),
                  title: Text(localName, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(isUser
                      ? 'Hamza Jani user${displayName.isNotEmpty ? ' • $displayName' : ''} • ${online ? 'Online' : 'Offline'}'
                      : (contact['phoneNumber'] ?? '').toString() + ' • Not on Hamza Jani',
                    style: TextStyle(color: isUser ? const Color(0xFFD4AF37) : Colors.grey)),
                  onTap: isUser && username.isNotEmpty && matchedUid.isNotEmpty ? () async {
                    try {
                      final ownUsername = await resolveCurrentUsername();
                      if (!context.mounted) return;
                      await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                        ChatScreen(myName: ownUsername, otherName: username, otherUid: matchedUid)));
                    } catch (e) {
                      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not open chat: $e')));
                    }
                  } : null,
                  trailing: isUser ? Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: 'Message', icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)), onPressed: username.isEmpty ? null : () async {
                      try {
                        final ownUsername = await resolveCurrentUsername();
                        if (!context.mounted) return;
                        await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                          ChatScreen(myName: ownUsername, otherName: username, otherUid: matchedUid)));
                      } catch (e) {
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Could not open chat: $e')));
                      }
                    }),
                    IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call, color: Color(0xFFD4AF37)), onPressed: username.isEmpty ? null : () => _startCall(username, false)),
                  ]) : const Icon(Icons.person_outline, color: Colors.grey),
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
          if (_chatFilter == 'Archived' && data['archived'] != true) return false;
          if (_chatFilter != 'Archived' && data['archived'] == true) return false;
          if (_chatFilter == 'Groups' && data['isGroup'] != true) return false;
          if (_chatFilter == 'Favorites' && data['isFavorite'] != true) return false;
          if (_chatFilter == 'Unread' && ((data['unreadCount'] is num ? data['unreadCount'] as num : 0) <= 0)) return false;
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
          final unread = (data['unreadCount'] is num ? data['unreadCount'] as num : 0).toInt();
          final preview = (data['lastMessage'] ?? 'Tap to open chat').toString();
          final updated = data['updatedAt'] as Timestamp?;
          final time = updated == null ? '' : TimeOfDay.fromDateTime(updated.toDate()).format(context);
          final otherUid = uids.firstWhere((value) => value != uid, orElse: () => '');
          return Column(children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              minVerticalPadding: 8,
              leading: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future: otherUid.isEmpty ? null : FirebaseFirestore.instance.collection('publicProfiles').doc(otherUid).get(),
                builder: (context, profile) {
                  final p = profile.data?.data() ?? <String, dynamic>{};
                  final photo = (p['photoURL'] ?? p['photoUrl'] ?? p['avatarUrl'] ?? '').toString();
                  return CircleAvatar(
                    radius: 29,
                    backgroundColor: const Color(0xFF332A16),
                    backgroundImage: photo.startsWith('http') ? NetworkImage(photo) : null,
                    child: photo.startsWith('http') ? null : Text(other.isNotEmpty ? other[0].toUpperCase() : '?',
                      style: const TextStyle(color: Color(0xFFD4AF37), fontSize: 21, fontWeight: FontWeight.bold)),
                  );
                },
              ),
              title: Row(children: [
                Expanded(child: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  future: otherUid.isEmpty ? null : FirebaseFirestore.instance.collection('publicProfiles').doc(otherUid).get(),
                  builder: (context, profile) {
                    final p = profile.data?.data() ?? <String, dynamic>{};
                    final displayName = (p['displayName'] ?? '').toString().trim();
                    final safeName = displayName.isNotEmpty && displayName != otherUid
                        ? displayName : other;
                    return Text(safeName, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white, fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600, fontSize: 16));
                  },
                )),
                if (time.isNotEmpty) Text(time, style: TextStyle(color: unread > 0 ? const Color(0xFF25D366) : Colors.white54, fontSize: 12)),
              ]),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Row(children: [
                  Expanded(child: Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: unread > 0 ? Colors.white70 : Colors.white54, fontSize: 14))),
                  if (unread > 0) Container(
                    padding: const EdgeInsets.all(5),
                    decoration: const BoxDecoration(color: Color(0xFF25D366), shape: BoxShape.circle),
                    child: Text('$unread', style: const TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ]),
              ),
              onTap: () async {
                try {
                  final me = FirebaseAuth.instance.currentUser;
                  if (me == null) throw StateError('Please sign in again.');
                  final ownUsername = await resolveCurrentUsername();
                  if (otherUid.isEmpty) throw StateError('This chat has no linked user account. Search and add this user again.');
                  if (!context.mounted) return;
                  await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                    ChatScreen(myName: ownUsername, otherName: other, otherUid: otherUid)));
                } catch (e) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not open chat: $e')));
                }
              },
            ),
            const Divider(height: 1, indent: 88, endIndent: 14, color: Color(0xFF252525)),
          ]);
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

  Future<String> _resolveSavedContactUid(String username) async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    final normalized = username.trim().toLowerCase();
    Map<String, dynamic>? localMatch;
    for (final profile in _matchedContacts) {
      if ((profile['username'] ?? '').toString().trim().toLowerCase() == normalized &&
          (profile['uid'] ?? '').toString().isNotEmpty) {
        localMatch = profile;
        break;
      }
    }
    if (localMatch != null) return localMatch['uid'].toString();

    final saved = await FirebaseFirestore.instance
        .collection('savedContacts').doc(me.uid).collection('contacts')
        .where('username', isEqualTo: normalized).limit(1).get();
    if (saved.docs.isEmpty) {
      throw StateError('Add this person by email or refresh your phone contacts first.');
    }
    final uid = (saved.docs.first.data()['uid'] ?? '').toString();
    if (uid.isEmpty || uid == me.uid) {
      throw StateError('This saved contact has no valid account identity.');
    }
    return uid;
  }

  Future<void> _startCall(String other, bool isVideo, {String? targetUid}) async {
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final ownUsername = await resolveCurrentUsername();
      final otherUid = targetUid?.trim().isNotEmpty == true
          ? targetUid!.trim()
          : await _resolveSavedContactUid(other);
      if (otherUid == me.uid) throw StateError('You cannot call your own account.');
      final callId = '${ownUsername}_to_${other}_${DateTime.now().millisecondsSinceEpoch}';
      await FirebaseFirestore.instance.collection('calls').doc(callId).set({
        'caller': ownUsername,
        'callee': other,
        'callerUsername': ownUsername,
        'calleeUsername': other.trim().toLowerCase(),
        'participants': [ownUsername, other],
        'callerUid': me.uid,
        'calleeUid': otherUid,
        'participantUids': [me.uid, otherUid],
        'isVideo': isVideo,
        'status': 'calling',
        'createdAt': FieldValue.serverTimestamp(),
      });
      unawaited(playOutgoingRingback());
      if (!mounted) { await stopRingtone(); return; }
      await Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(
        callId: callId, myName: ownUsername, otherName: other.trim().toLowerCase(),
        isCaller: true, isVideo: isVideo,
      )));
    } catch (e) {
      await stopRingtone();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start call: $e')),
      );
    }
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
  final String myName; final String otherName; final String? otherUid;
  const ChatScreen({super.key, required this.myName, required this.otherName, this.otherUid});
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
  bool _chatReady = false;
  bool _sendingText = false;
  String? _chatSetupError;
  bool _isRecordingVoice = false;
  bool _voicePaused = false;
  String? _playingVoiceId;
  Map<String, dynamic>? _replyTo;
  String? _replyToId;
  late final Future<String> _otherUidFuture;
  Timer? _presenceRefreshTimer;

  @override
  void initState() {
    super.initState();
    _otherUidFuture = _resolveOtherUid();
    _presenceRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    _voiceCompleteSubscription = _voicePlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() { _playingVoiceId = null; _voicePaused = false; });
    });
    // Create/upgrade the parent chat before subscribing to its messages.
    // Firestore rules require participant UIDs on the parent document.
    unawaited(_ensureChatReady());
  }

  Future<void> _ensureChatReady() async {
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      // Keep participant order identical on both devices for this chat ID.
      final ordered = <MapEntry<String, String>>[
        MapEntry(widget.myName.trim().toLowerCase(), me.uid),
        MapEntry(widget.otherName.trim().toLowerCase(), otherUid),
      ]..sort((a, b) => a.key.compareTo(b.key));
      await FirebaseFirestore.instance.collection('chats').doc(chatId).set({
        'participants': ordered.map((entry) => entry.key).toList(),
        'participantUids': ordered.map((entry) => entry.value).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) {
        setState(() {
          _chatReady = true;
          _chatSetupError = null;
        });
      }
    } catch (e) {
      debugPrint('Chat setup failed for $chatId: $e');
      if (mounted) {
        setState(() {
          _chatReady = false;
          _chatSetupError = e.toString().replaceFirst('Bad state: ', '');
        });
      }
    }
  }

  @override
  void dispose() {
    _presenceRefreshTimer?.cancel();
    _msgCtrl.dispose();
    _voiceCompleteSubscription.cancel();
    unawaited(_voicePlayer.dispose());
    unawaited(_voiceRecorder.dispose());
    super.dispose();
  }

  Future<void> _notifyNewMessage(String targetChatId, String messageId) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final firebaseIdToken = await user.getIdToken();
      if (firebaseIdToken == null || firebaseIdToken.isEmpty) return;

      final response = await http.post(
        Uri.parse('https://sqbbyxeocapubkjhtojj.supabase.co/functions/v1/swift-service'),
        headers: {
          'Authorization': 'Bearer $firebaseIdToken',
          'apikey': 'sb_publishable_FzcCZURrUIy0CifPCJgp1w_I45k2CMP',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'chatId': targetChatId,
          'messageId': messageId,
        }),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint('Push notification request failed (${response.statusCode}): ${response.body}');
      }
    } catch (e) {
      // The message is already saved; a notification failure must not undo sending.
      debugPrint('Push notification request error: $e');
    }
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
        'lastMessage': 'Voice message',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final messageRef = await chatRef.collection('messages').add({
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
      await _notifyNewMessage(chatId, messageRef.id);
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
    final directUid = widget.otherUid?.trim() ?? '';
    if (directUid.isNotEmpty) {
      if (directUid == me.uid) throw StateError('You cannot chat with your own account.');
      return directUid;
    }
    // For phonebook contacts, resolve through this user's saved contacts.
    final saved = await FirebaseFirestore.instance
        .collection('savedContacts').doc(me.uid).collection('contacts')
        .where('username', isEqualTo: widget.otherName.trim().toLowerCase())
        .limit(1).get();
    if (saved.docs.isEmpty) {
      throw StateError('This person is not in your saved contacts. Add them by email first.');
    }
    final otherUid = (saved.docs.first.data()['uid'] ?? '').toString();
    if (otherUid.isEmpty || otherUid == me.uid) {
      throw StateError('This saved contact has no valid account identity.');
    }
    return otherUid;
  }

  Future<void> _startChatCall(bool isVideo) async {
    final callId = '${widget.myName}_to_${widget.otherName}_${DateTime.now().millisecondsSinceEpoch}';
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      if (otherUid == me.uid) throw StateError('You cannot call your own account.');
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
    if (t.isEmpty || _sendingText || !_chatReady) return;
    setState(() => _sendingText = true);
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      final chatRef=FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({'lastMessage':t,'lastSender':widget.myName,'lastSenderUid':me.uid,'updatedAt':FieldValue.serverTimestamp()},SetOptions(merge:true));
      final messageRef = await chatRef.collection('messages').add({'from':widget.myName,'to':widget.otherName,'senderUid':me.uid,'recipientUid':otherUid,'type':'text','text':t,'url':'','createdAt':FieldValue.serverTimestamp(),if (_replyTo != null) 'replyTo': _replyTo,'replyToId': _replyToId});
      await _notifyNewMessage(chatId, messageRef.id);
      if(mounted) setState(() { _msgCtrl.clear(); _replyTo = null; _replyToId = null; });
    } catch (e) {
      debugPrint('Message send failed for $chatId: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Message not sent: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingText = false);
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
      final orderedForwardParticipants = <MapEntry<String, String>>[
        MapEntry(widget.myName.trim().toLowerCase(), me.uid),
        MapEntry(target.trim().toLowerCase(), recipient.id),
      ]..sort((a, b) => a.key.compareTo(b.key));
      await destination.set({
        'participants': orderedForwardParticipants.map((entry) => entry.key).toList(),
        'participantUids': orderedForwardParticipants.map((entry) => entry.value).toList(),
        'lastMessage': type == 'text' ? (data['text'] ?? '') : 'Forwarded ${type}',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final forwardedRef = await destination.collection('messages').add({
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
      await _notifyNewMessage(destinationId, forwardedRef.id);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Message forwarded.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Forward failed: $e')));
    }
  }

  String _formatMessageTime(dynamic value) {
    if (value is Timestamp) {
      final local = value.toDate().toLocal();
      final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final minute = local.minute.toString().padLeft(2, '0');
      final period = local.hour < 12 ? 'AM' : 'PM';
      return '$hour:$minute $period';
    }
    if (value is DateTime) {
      final local = value.toLocal();
      final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final minute = local.minute.toString().padLeft(2, '0');
      return '$hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
    }
    return 'Sending…';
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
        'lastMessage': label,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final messageRef = await chatRef.collection('messages').add({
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
      await _notifyNewMessage(chatId, messageRef.id);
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
      backgroundColor: const Color(0xFF101010),
      appBar: AppBar(
        title: FutureBuilder<String>(
          future: _otherUidFuture,
          builder: (context, uidSnapshot) {
            if (!uidSnapshot.hasData) return Text(widget.otherName);
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance.collection('publicProfiles')
                  .doc(uidSnapshot.data!).snapshots(),
              builder: (context, profileSnapshot) {
                final profile = profileSnapshot.data?.data();
                final lastSeen = profile?['lastSeen'];
                final online = profile != null && profile['online'] == true &&
                    lastSeen is Timestamp &&
                    DateTime.now().difference(lastSeen.toDate()) <= const Duration(minutes: 2);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      ((profile?['displayName'] ?? '').toString().trim().isNotEmpty &&
                              (profile?['displayName'] ?? '').toString().trim() != uidSnapshot.data)
                          ? (profile?['displayName'] ?? widget.otherName).toString()
                          : widget.otherName,
                      style: const TextStyle(fontSize: 18),
                    ),
                    Text(online ? 'Online' : 'Offline',
                      style: TextStyle(fontSize: 11, color: online ? const Color(0xFFD4AF37) : Colors.white54)),
                  ],
                );
              },
            );
          },
        ),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
        actions: [
          IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call), onPressed: () => _startChatCall(false)),
          IconButton(tooltip: 'Video call', icon: const Icon(Icons.videocam), onPressed: () => _startChatCall(true)),
        ],
      ),
      body: ColoredBox(
        color: const Color(0xFF101010),
        child: Column(
        children: [
          if (_uploading) const LinearProgressIndicator(color: Color(0xFFD4AF37)),
          Expanded(
            child: !_chatReady
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_chatSetupError == null)
                            const CircularProgressIndicator(color: Color(0xFFD4AF37))
                          else
                            const Icon(Icons.cloud_off, color: Colors.orangeAccent, size: 36),
                          const SizedBox(height: 12),
                          Text(
                            _chatSetupError == null
                                ? 'Preparing your secure chat…'
                                : 'Could not prepare this chat: $_chatSetupError',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70),
                          ),
                          if (_chatSetupError != null)
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  _chatReady = false;
                                  _chatSetupError = null;
                                });
                                unawaited(_ensureChatReady());
                              },
                              child: const Text('TRY AGAIN'),
                            ),
                        ],
                      ),
                    ),
                  )
                : StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('chats').doc(chatId).collection('messages').snapshots(),
              builder: (c, s) {
                if (s.hasError) return Center(child: Padding(padding: const EdgeInsets.all(20), child: Text('Cannot load messages from Firebase: ${s.error}', textAlign: TextAlign.center)));
                if (s.connectionState == ConnectionState.waiting && !s.hasData) {
                  return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
                }
                if (!s.hasData) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Messages are not available yet. Check your connection and try again.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70)),
                    ),
                  );
                }
                final msgs = List<QueryDocumentSnapshot>.from(s.data!.docs)
                  ..sort((a, b) {
                    final aData = a.data() as Map<String, dynamic>;
                    final bData = b.data() as Map<String, dynamic>;
                    final aValue = aData['createdAt'];
                    final bValue = bData['createdAt'];
                    final aTime = aValue is Timestamp ? aValue : null;
                    final bTime = bValue is Timestamp ? bValue : null;
                    if (aTime == null && bTime == null) return 0;
                    if (aTime == null) return -1;
                    if (bTime == null) return 1;
                    return aTime.compareTo(bTime);
                  });
                if (msgs.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.chat_bubble_outline, color: Color(0xFFD4AF37), size: 42),
                          SizedBox(height: 12),
                          Text('No messages yet', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                          SizedBox(height: 6),
                          Text('Send a message to start this conversation.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                        ],
                      ),
                    ),
                  );
                }
                for (final message in msgs) { unawaited(_markMessageRead(message)); }
                return ColoredBox(
                  color: const Color(0xFF101010),
                  child: ListView.builder(
                  itemCount: msgs.length,
                  itemBuilder: (c, i) {
                    final message = msgs[i];
                    try {
                      final raw = message.data();
                      if (raw is! Map) {
                        return const ListTile(
                          title: Text('Unsupported message format', style: TextStyle(color: Colors.white70)),
                        );
                      }
                      final data = Map<String, dynamic>.from(raw);
                      final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
                      final senderUid = (data['senderUid'] ?? '').toString();
                      final mine = senderUid.isNotEmpty
                          ? senderUid == currentUid
                          : (data['from'] ?? '').toString().trim().toLowerCase() == widget.myName.trim().toLowerCase();
                      final type = (data['type'] ?? 'text').toString().toLowerCase();
                      final replyRaw = data['replyTo'];
                      final reply = replyRaw is Map ? Map<String, dynamic>.from(replyRaw) : null;
                      final textValue = (data['text'] ?? '').toString();
                      final url = (data['url'] ?? '').toString();
                      final fileName = (data['fileName'] ?? '').toString();
                      final children = <Widget>[];
                      if (reply != null) {
                        children.add(Container(
                          margin: const EdgeInsets.only(bottom: 5),
                          padding: const EdgeInsets.all(6),
                          decoration: const BoxDecoration(
                            color: Colors.black26,
                            border: Border(left: BorderSide(color: Color(0xFFD4AF37), width: 3)),
                          ),
                          child: Text(
                            'Reply to ${(reply['from'] ?? 'message').toString()}: ${(reply['text'] ?? '').toString()}',
                            style: const TextStyle(fontSize: 11, color: Colors.white70),
                          ),
                        ));
                      }
                      if (type == 'text') {
                        children.add(Text(textValue, style: const TextStyle(color: Colors.white, fontSize: 15)));
                      } else if (type == 'image') {
                        children.add(ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: url.isEmpty
                              ? const Text('Image unavailable', style: TextStyle(color: Colors.white70))
                              : Image.network(url, width: 200, errorBuilder: (_, __, ___) =>
                                  const Text('Image could not be loaded', style: TextStyle(color: Colors.white70))),
                        ));
                      } else if (type == 'video') {
                        children.add(Text('🎥 Video: $fileName\n$url', style: const TextStyle(fontSize: 12, color: Colors.white)));
                      } else if (type == 'voice') {
                        children.add(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                _playingVoiceId == message.id && !_voicePaused
                                    ? Icons.pause_circle_filled
                                    : Icons.play_circle_fill,
                                color: const Color(0xFFD4AF37),
                                size: 32,
                              ),
                              onPressed: url.isEmpty ? null : () => _toggleVoicePlayback(message.id, url),
                            ),
                            const Text('Voice message', style: TextStyle(color: Colors.white)),
                          ],
                        ));
                      } else {
                        children.add(Text('Unsupported message type: $type',
                            style: const TextStyle(color: Colors.white70)));
                      }
                      children.add(const SizedBox(height: 4));
                      children.add(Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(mine ? 'You' : widget.otherName,
                              style: const TextStyle(fontSize: 10, color: Colors.grey)),
                          const SizedBox(width: 7),
                          Text(_formatMessageTime(data['createdAt']),
                              style: const TextStyle(fontSize: 10, color: Colors.white54)),
                          if (mine && data['readAt'] != null)
                            const Padding(
                              padding: EdgeInsets.only(left: 5),
                              child: Icon(Icons.done_all, size: 13, color: Color(0xFF4FC3F7)),
                            ),
                          if (data['forwarded'] == true)
                            const Padding(
                              padding: EdgeInsets.only(left: 5),
                              child: Text('Forwarded', style: TextStyle(fontSize: 9, color: Colors.white54)),
                            ),
                          if (data['editedAt'] != null)
                            const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: Text('edited', style: TextStyle(fontSize: 9, color: Colors.white54)),
                            ),
                          PopupMenuButton<String>(
                            padding: EdgeInsets.zero,
                            iconSize: 18,
                            onSelected: (action) {
                              if (action == 'reply') _setReply(message);
                              if (action == 'forward') _forwardMessage(message);
                              if (action == 'translate') _translateMessage(message);
                              if (action == 'edit') _editMessage(message);
                              if (action == 'delete') _deleteMessage(message);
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
                      ));
                      return Align(
                        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: mine ? const Color(0xFF332A16) : const Color(0xFF242424),
                            border: Border.all(color: mine ? const Color(0xFFD4AF37) : Colors.white12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: children,
                          ),
                        ),
                      );
                    } catch (e, stack) {
                      debugPrint('Chat message render failed for ${message.id}: $e');
                      debugPrintStack(stackTrace: stack);
                      return Container(
                        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF242424),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.orangeAccent.withValues(alpha: 0.5)),
                        ),
                        child: Text(
                          'Message display error: ${e.toString()}',
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      );
                    }
                  },
                  ),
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
                    TextField(controller: _msgCtrl, enabled: _chatReady && !_isRecordingVoice && !_sendingText, style: const TextStyle(color: Colors.white), decoration: InputDecoration(hintText: _isRecordingVoice ? 'Recording voice message...' : 'Message...', border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)))),
                  ])),
                  const SizedBox(width: 6),
                  CircleAvatar(backgroundColor: const Color(0xFFD4AF37), child: IconButton(icon: Icon(_sendingText ? Icons.hourglass_top : Icons.send, color: Colors.black), onPressed: (_chatReady && !_sendingText) ? _sendText : null)),
                ],
              ),
            ),
          ),
        ],
      ),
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

// ===== PROFILE HUB (WHATSAPP-STYLE "YOU" TAB) =====
class ProfileHubScreen extends StatelessWidget {
  final String myName;
  const ProfileHubScreen({super.key, required this.myName});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final uid = user?.uid;
    final profileStream = uid == null ? null :
        FirebaseFirestore.instance.collection('publicProfiles').doc(uid).snapshots();
    const cardColor = Color(0xFF171717);
    const gold = Color(0xFFD4AF37);

    Widget row(IconData icon, String title, {String? trailing, VoidCallback? onTap, bool external = false}) {
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
        leading: Icon(icon, color: Colors.white, size: 27),
        title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w500)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (trailing != null) Text(trailing, style: const TextStyle(color: Colors.white54, fontSize: 15)),
          Icon(external ? Icons.north_east : Icons.chevron_right, color: Colors.white54, size: 23),
        ]),
        onTap: onTap,
      );
    }

    void comingSoon(String feature) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$feature is not available yet.')),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
          children: [
            Row(children: [
              const Spacer(),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(myName: myName))),
                icon: const Icon(Icons.add_circle_outline, color: Color(0xFF25D366)),
                label: const Text('Account', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  backgroundColor: cardColor, side: const BorderSide(color: Color(0xFF333333)),
                  shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                tooltip: 'Settings',
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(myName: myName))),
                icon: const Icon(Icons.settings, color: Colors.white, size: 29),
                style: IconButton.styleFrom(backgroundColor: cardColor, shape: const CircleBorder(), padding: const EdgeInsets.all(14)),
              ),
            ]),
            const SizedBox(height: 18),
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: profileStream,
              builder: (context, snapshot) {
                final data = snapshot.data?.data() ?? <String, dynamic>{};
                final displayName = (data['displayName'] ?? user?.displayName ?? myName).toString();
                final photo = (data['photoUrl'] ?? user?.photoURL)?.toString();
                final about = (data['about'] ?? 'Hey there! I am using Hamza Jani.').toString();
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Align(alignment: Alignment.centerLeft, child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(28)),
                    child: Text(about, style: const TextStyle(color: Colors.white60, fontSize: 14)),
                  )),
                  const SizedBox(height: 22),
                  Row(children: [
                    CircleAvatar(
                      radius: 49, backgroundColor: const Color(0xFF292929),
                      backgroundImage: photo == null || photo.isEmpty ? null : NetworkImage(photo),
                      child: photo == null || photo.isEmpty ? const Icon(Icons.person, color: Colors.white70, size: 48) : null,
                    ),
                    const SizedBox(width: 20),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(displayName, style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 5),
                      Text('@$myName', style: const TextStyle(color: Colors.white70, fontSize: 16)),
                      if (user?.email != null) Text(user!.email!, style: const TextStyle(color: Colors.white54, fontSize: 13)),
                    ])),
                  ]),
                ]);
              },
            ),
            const SizedBox(height: 26),
            Row(children: [
              Expanded(child: _profileAction(context, 'Edit', Icons.edit_outlined, () =>
                Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(myName: myName))))),
              const SizedBox(width: 12),
              Expanded(child: _profileAction(context, 'Share', Icons.share_outlined, () async {
                final link = 'Hamza Jani profile: @$myName';
                await Clipboard.setData(ClipboardData(text: link));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Profile link copied to clipboard.')),
                );
              })),
            ]),
            const SizedBox(height: 28),
            _profileGroup([row(Icons.workspace_premium_outlined, 'Subscriptions', onTap: () => comingSoon('Subscriptions'), external: true)]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.near_me_outlined, 'Live location', trailing: 'None', onTap: () => comingSoon('Live location')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.devices_outlined, 'Linked devices', trailing: 'None', onTap: () => comingSoon('Linked devices')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.star_border, 'Starred', onTap: () => comingSoon('Starred messages')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.event_outlined, 'Events', onTap: () => comingSoon('Events')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.contact_page_outlined, 'Lists', onTap: () => comingSoon('Lists')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.campaign_outlined, 'Broadcasts', onTap: () => comingSoon('Broadcasts')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([row(Icons.newspaper_outlined, 'What’s new on Hamza Jani', onTap: () => comingSoon('News'), external: true)]),
            const SizedBox(height: 24),
            const Center(child: Text('Settings are available at the top of this screen.', style: TextStyle(color: Colors.white54))),
          ],
        ),
      ),
    );
  }

  Widget _profileGroup(List<Widget> children) => Container(
    decoration: BoxDecoration(color: const Color(0xFF171717), borderRadius: BorderRadius.circular(28)),
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );

  Widget _profileAction(BuildContext context, String label, IconData icon, VoidCallback onTap) =>
    OutlinedButton.icon(
      onPressed: onTap, icon: Icon(icon, color: Colors.white), label: Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      style: OutlinedButton.styleFrom(
        backgroundColor: const Color(0xFF171717), side: BorderSide.none,
        shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(vertical: 15),
      ),
    );
}

// ===== PROFILE =====
class ProfileScreen extends StatefulWidget {
  final String myName;
  const ProfileScreen({super.key, required this.myName});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _name = TextEditingController();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  final _picker = img.ImagePicker();
  bool _loading = true;
  bool _saving = false;
  bool _discoverable = true;
  bool _phoneBusy = false;
  String? _verificationId;
  String _phoneMessage = '';
  String? _photo;
  String? _phone;
  String? _loadError;
  String _profileUsername = '';

  User? get _user => FirebaseAuth.instance.currentUser;
  DocumentReference<Map<String, dynamic>> get _userRef =>
      FirebaseFirestore.instance.collection('users').doc(
        _profileUsername.isNotEmpty ? _profileUsername : widget.myName);
  DocumentReference<Map<String, dynamic>>? get _publicRef {
    final uid = _user?.uid;
    if (uid == null) return null;
    return FirebaseFirestore.instance.collection('publicProfiles').doc(uid);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final user = _user;
      if (user == null) throw StateError('Please sign in again.');
      // Resolve the stable username before reading users/{username}; Auth
      // displayName is a display label and is not the account username.
      _profileUsername = await resolveCurrentUsername();
      final results = await Future.wait([
        _userRef.get(),
        FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).get(),
      ]);
      final userData = results[0].data() ?? <String, dynamic>{};
      final publicData = results[1].data() ?? <String, dynamic>{};
      final data = <String, dynamic>{...publicData, ...userData};
      _name.text = (data['displayName'] ?? data['username'] ?? user.displayName ?? widget.myName).toString();
      _photo = (data['photoUrl'] ?? user.photoURL)?.toString();
      _phone = (data['phoneNumber'] ?? user.phoneNumber)?.toString();
      _phoneController.text = _phone ?? '';
      _discoverable = data['discoverableByPhone'] != false;
    } catch (e) {
      _loadError = e.toString();
      _name.text = _user?.displayName ?? widget.myName;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _sendPhoneOtp() async {
    if (_phoneBusy) return;
    final number = _phoneController.text.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (!RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(number)) {
      setState(() => _phoneMessage = 'Enter the full number with country code, for example +971501234567.');
      return;
    }
    final user = _user;
    if (user == null) {
      setState(() => _phoneMessage = 'Please sign in again.');
      return;
    }
    setState(() { _phoneBusy = true; _phoneMessage = 'Sending verification code…'; });
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: number,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) async {
          try {
            final linked = await user.linkWithCredential(credential);
            await _storeLinkedPhone(linked.user!, number);
            if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Phone number linked and verified.'; });
          } catch (e) {
            if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not link phone: $e'; });
          }
        },
        verificationFailed: (error) {
          if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Phone verification failed: ${error.message ?? error.code}'; });
        },
        codeSent: (id, _) {
          if (mounted) setState(() { _verificationId = id; _phoneBusy = false; _phoneMessage = 'Code sent. Enter the 6-digit code.'; });
        },
        codeAutoRetrievalTimeout: (id) { _verificationId = id; if (mounted) setState(() => _phoneBusy = false); },
      );
    } catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not send code: $e'; });
    }
  }

  Future<void> _verifyAndLinkPhone() async {
    final id = _verificationId;
    final code = _otpController.text.trim();
    final number = _phoneController.text.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (id == null || code.length != 6) {
      setState(() => _phoneMessage = 'Enter the 6-digit verification code.');
      return;
    }
    final user = _user;
    if (user == null) return;
    setState(() => _phoneBusy = true);
    try {
      final credential = PhoneAuthProvider.credential(verificationId: id, smsCode: code);
      final linked = await user.linkWithCredential(credential);
      await _storeLinkedPhone(linked.user!, number);
      if (mounted) setState(() { _verificationId = null; _otpController.clear(); _phoneBusy = false; _phoneMessage = 'Phone number linked and verified.'; });
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = e.code == 'credential-already-in-use' ? 'This phone number is already linked to another account.' : (e.message ?? 'Phone verification failed.'); });
    } catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not link phone: $e'; });
    }
  }

  Future<void> _storeLinkedPhone(User user, String number) async {
    _phone = number;
    await FirebaseFirestore.instance.collection('privateUsers').doc(user.uid)
        .set({'phoneNumber': number}, SetOptions(merge: true));
    final digits = number.replaceAll(RegExp(r'[^0-9]'), '');
    if (_discoverable) {
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'phoneNumber': number, 'phoneSearch': digits, 'discoverableByPhone': true}, SetOptions(merge: true));
      await _userRef.set({'phoneNumber': number, 'phoneSearch': digits, 'discoverableByPhone': true}, SetOptions(merge: true));
    } else {
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'phoneNumber': FieldValue.delete(), 'phoneSearch': FieldValue.delete(), 'discoverableByPhone': false}, SetOptions(merge: true));
      await _userRef.set({'phoneNumber': FieldValue.delete(), 'phoneSearch': FieldValue.delete(), 'discoverableByPhone': false}, SetOptions(merge: true));
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final user = _user;
    if (name.isEmpty || user == null) return;
    setState(() => _saving = true);
    try {
      final phoneDigits = _phone?.replaceAll(RegExp(r'[^0-9]'), '');
      final currentUsername = _profileUsername.isNotEmpty
          ? _profileUsername : widget.myName.trim().toLowerCase();
      final isPhoneUsername = currentUsername.startsWith('+') &&
          RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(currentUsername);
      final publicUsername = isPhoneUsername && !_discoverable
          ? 'user_${user.uid.substring(0, 8)}'
          : currentUsername;
      await _userRef.set({
        'uid': user.uid,
        'username': publicUsername,
        'displayName': name,
        'displayNameLower': name.toLowerCase(),
        'photoUrl': _photo,
        'discoverableByPhone': _discoverable,
        if (_discoverable && _phone != null) 'phoneNumber': _phone,
        if (_discoverable && phoneDigits != null && phoneDigits.isNotEmpty)
          'phoneSearch': phoneDigits,
        if (!_discoverable) 'phoneNumber': FieldValue.delete(),
        if (!_discoverable) 'phoneSearch': FieldValue.delete(),
      }, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('privateUsers').doc(user.uid)
          .set({if (_phone != null) 'phoneNumber': _phone}, SetOptions(merge: true));
      await _publicRef!.set({
        'uid': user.uid,
        'username': publicUsername,
        'displayName': name,
        'displayNameLower': name.toLowerCase(),
        'photoUrl': _photo,
        'discoverableByPhone': _discoverable,
        'online': true,
        if (_discoverable && _phone != null) 'phoneNumber': _phone,
        if (_discoverable && phoneDigits != null && phoneDigits.isNotEmpty)
          'phoneSearch': phoneDigits,
        if (!_discoverable) 'phoneNumber': FieldValue.delete(),
        if (!_discoverable) 'phoneSearch': FieldValue.delete(),
      }, SetOptions(merge: true));
      // Keep both exact-key discovery directories in sync with profile edits.
      // Otherwise changing a display name/photo or repairing an older profile
      // can leave the username directory pointing at stale profile data.
      final db = FirebaseFirestore.instance;
      await db.collection('usernameDirectory').doc(publicUsername.toLowerCase()).set({
        'uid': user.uid,
        'username': publicUsername.toLowerCase(),
        'displayName': name,
        'photoUrl': _photo ?? '',
        'online': true,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      final verifiedEmail = user.email?.trim().toLowerCase();
      if (verifiedEmail != null && verifiedEmail.isNotEmpty && user.emailVerified) {
        await db.collection('emailDirectory').doc(verifiedEmail).set({
          'uid': user.uid,
          'email': verifiedEmail,
          'username': publicUsername.toLowerCase(),
          'displayName': name,
          'photoUrl': _photo ?? '',
          'online': true,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
      _profileUsername = publicUsername.toLowerCase();
      await user.updateDisplayName(name);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile saved successfully')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save profile: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _changePhoto() async {
    try {
      final file = await _picker.pickImage(
        source: img.ImageSource.gallery,
        imageQuality: 75,
      );
      if (file == null) return;
      setState(() => _loading = true);
      final url = await uploadToCloudinary(File(file.path), 'image');
      if (url == null) throw StateError('Photo upload failed. Please try again.');
      final user = _user;
      if (user == null) throw StateError('Please sign in again.');
      await _userRef.set({'photoUrl': url}, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'photoUrl': url}, SetOptions(merge: true));
      final verifiedEmail = user.email?.trim().toLowerCase();
      if (verifiedEmail != null && verifiedEmail.isNotEmpty && user.emailVerified) {
        await FirebaseFirestore.instance.collection('emailDirectory').doc(verifiedEmail)
            .set({'photoUrl': url, 'updatedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
      }
      if (mounted) setState(() { _photo = url; _loading = false; });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update photo: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
        title: const Text('My Profile'),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)))
          : ListView(
              padding: const EdgeInsets.all(22),
              children: [
                if (_loadError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text('Some profile details could not be loaded. You can still update your profile. ($_loadError)',
                      style: const TextStyle(color: Colors.orangeAccent)),
                  ),
                Center(
                  child: GestureDetector(
                    onTap: _changePhoto,
                    child: CircleAvatar(
                      radius: 54,
                      backgroundColor: const Color(0xFF332A16),
                      backgroundImage: _photo == null || _photo!.isEmpty
                          ? null : NetworkImage(_photo!),
                      child: _photo == null || _photo!.isEmpty
                          ? const Icon(Icons.add_a_photo, size: 38, color: Color(0xFFD4AF37))
                          : null,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                const Center(child: Text('Tap photo to change it', style: TextStyle(color: Colors.white60))),
                const SizedBox(height: 24),
                TextField(
                  controller: _name,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Display name',
                    prefixIcon: Icon(Icons.person_outline),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.alternate_email, color: Color(0xFFD4AF37)),
                  title: const Text('Username'),
                  subtitle: Text('@${widget.myName}'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.email_outlined, color: Color(0xFFD4AF37)),
                  title: const Text('Email'),
                  subtitle: Text(_user?.email ?? 'Not linked'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Link phone number',
                    hintText: '+971501234567',
                    helperText: 'Include your country code. We will verify it by SMS.',
                    prefixIcon: Icon(Icons.phone, color: Color(0xFFD4AF37)),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                if (_verificationId != null) ...[
                  TextField(
                    controller: _otpController,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'SMS verification code',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _phoneBusy ? null : (_verificationId == null ? _sendPhoneOtp : _verifyAndLinkPhone),
                    child: Text(_phoneBusy ? 'PLEASE WAIT…' : (_verificationId == null ? 'SEND SMS CODE' : 'VERIFY & LINK PHONE')),
                  ),
                ),
                if (_phoneMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 8),
                    child: Text(_phoneMessage, style: const TextStyle(color: Colors.orangeAccent)),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Allow people to find me by phone'),
                  value: _discoverable,
                  onChanged: (value) => setState(() => _discoverable = value),
                  activeThumbColor: const Color(0xFFD4AF37),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'SAVING…' : 'SAVE PROFILE'),
                ),
              ],
            ),
    );
  }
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
class StatusViewer extends StatelessWidget {
  final Map<String, dynamic> data;
  const StatusViewer({super.key, required this.data});

  Future<void> _messagePoster(BuildContext context) async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please sign in to message this person.')),
      );
      return;
    }
    final ownerUid = (data['ownerUid'] ?? '').toString();
    if (ownerUid.isNotEmpty && ownerUid == me.uid) return;

    try {
      var username = (data['owner'] ?? '').toString().trim();
      if (ownerUid.isNotEmpty) {
        final profile = await FirebaseFirestore.instance
            .collection('publicProfiles').doc(ownerUid).get();
        final verifiedUsername = profile.data()?['username']?.toString().trim();
        if (verifiedUsername != null && verifiedUsername.isNotEmpty) {
          username = verifiedUsername;
        }
      }
      if (username.isEmpty) {
        throw StateError('This status owner has no available chat username.');
      }
      final myName = await resolveCurrentUsername();
      if (!context.mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChatScreen(myName: myName, otherName: username,
          otherUid: ownerUid.isEmpty ? null : ownerUid),
      ));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open chat: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = data['type'] == 'image';
    final me = FirebaseAuth.instance.currentUser;
    final ownerUid = (data['ownerUid'] ?? '').toString();
    final isMine = (ownerUid.isNotEmpty && ownerUid == me?.uid) ||
        (ownerUid.isEmpty && (data['owner'] ?? '') == me?.displayName);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text((data['displayName'] ?? 'Status').toString()),
      ),
      body: Center(
        child: image
            ? InteractiveViewer(child: Image.network(
                (data['mediaUrl'] ?? '').toString(), fit: BoxFit.contain))
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Text((data['text'] ?? '').toString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 26)),
              ),
      ),
      bottomNavigationBar: isMine
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: ElevatedButton.icon(
                  onPressed: () => _messagePoster(context),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Message'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD4AF37),
                    foregroundColor: Colors.black,
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
            ),
    );
  }
}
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
  final TextEditingController _inCallMsgController = TextEditingController();
  bool _showInCallChat = false;
  bool _inCallChatLoading = false;
  bool _sendingInCallMessage = false;
  String? _inCallChatId;
  String? _inCallOtherUid;
  String? _inCallChatError;

  @override
  void initState() {
    super.initState();
    // Keep the display awake while the user is actively on a call.
    unawaited(WakelockPlus.enable().catchError((Object e) {
      debugPrint('Could not keep call screen awake: $e');
    }));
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
  Future<void> _openInCallChat() async {
    if (_showInCallChat) {
      if (mounted) setState(() => _showInCallChat = false);
      return;
    }
    if (_inCallChatId != null) {
      if (mounted) setState(() => _showInCallChat = true);
      return;
    }
    if (mounted) setState(() { _inCallChatLoading = true; _inCallChatError = null; });
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final call = await FirebaseFirestore.instance.collection('calls').doc(widget.callId).get();
      final data = call.data();
      if (!call.exists || data == null) throw StateError('Call details are unavailable.');
      final callerUid = (data['callerUid'] ?? '').toString();
      final calleeUid = (data['calleeUid'] ?? '').toString();
      if (me.uid != callerUid && me.uid != calleeUid) {
        throw StateError('You are not a participant in this call.');
      }
      final otherUid = me.uid == callerUid ? calleeUid : callerUid;
      if (otherUid.isEmpty || otherUid == me.uid) throw StateError('The other caller account could not be identified.');
      final ownUsername = await resolveCurrentUsername();
      final otherUsername = (me.uid == callerUid
          ? data['calleeUsername'] : data['callerUsername'])
          ?.toString().trim().toLowerCase();
      final chatOtherUsername = (otherUsername == null || otherUsername.isEmpty)
          ? widget.otherName.trim().toLowerCase() : otherUsername;
      final pairs = <MapEntry<String, String>>[
        MapEntry(ownUsername, me.uid),
        MapEntry(chatOtherUsername, otherUid),
      ]..sort((a, b) => a.key.compareTo(b.key));
      final chatId = '${pairs[0].key}_${pairs[1].key}';
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({
        'participants': pairs.map((p) => p.key).toList(),
        'participantUids': pairs.map((p) => p.value).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) setState(() {
        _inCallChatId = chatId;
        _inCallOtherUid = otherUid;
        _showInCallChat = true;
      });
    } catch (e) {
      if (mounted) setState(() => _inCallChatError = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _inCallChatLoading = false);
    }
  }

  Future<void> _sendInCallMessage() async {
    final text = _inCallMsgController.text.trim();
    if (text.isEmpty || _sendingInCallMessage || _inCallChatId == null || _inCallOtherUid == null) return;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) return;
    setState(() => _sendingInCallMessage = true);
    try {
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(_inCallChatId);
      await chatRef.collection('messages').add({
        'from': widget.myName,
        'to': widget.otherName,
        'senderUid': me.uid,
        'recipientUid': _inCallOtherUid,
        'type': 'text',
        'text': text,
        'url': '',
        'createdAt': FieldValue.serverTimestamp(),
      });
      await chatRef.set({
        'lastMessage': text,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) _inCallMsgController.clear();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Message not sent: $e')),
      );
    } finally {
      if (mounted) setState(() => _sendingInCallMessage = false);
    }
  }

  Widget _buildInCallChatPanel() {
    final user = FirebaseAuth.instance.currentUser;
    if (_inCallChatError != null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFF171717), borderRadius: BorderRadius.circular(16)),
        child: Text(_inCallChatError!, style: const TextStyle(color: Colors.white)),
      );
    }
    if (_inCallChatId == null || user == null) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
    }
    final stream = FirebaseFirestore.instance.collection('chats').doc(_inCallChatId)
        .collection('messages').orderBy('createdAt').snapshots();
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF171717),
        border: Border.all(color: const Color(0xFF80651F)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(children: [
            const Icon(Icons.chat_bubble_outline, color: Color(0xFFD4AF37), size: 18),
            const SizedBox(width: 8),
            const Expanded(child: Text('In-call messages', style: TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold))),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _showInCallChat = false),
              icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white),
            ),
          ]),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: stream,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Center(child: Text('Could not load messages: ${snapshot.error}', style: const TextStyle(color: Colors.white70, fontSize: 12)));
              if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) return const Center(child: Text('Say hello while you talk.', style: TextStyle(color: Colors.white54)));
              return ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                itemCount: docs.length,
                itemBuilder: (context, index) {
                  final data = docs[index].data() as Map<String, dynamic>;
                  final mine = data['senderUid'] == user.uid;
                  final created = data['createdAt'];
                  final time = created is Timestamp
                      ? TimeOfDay.fromDateTime(created.toDate()).format(context)
                      : 'Sending…';
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 250),
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: mine ? const Color(0xFF493A16) : const Color(0xFF292929),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Align(alignment: Alignment.centerLeft, child: Text((data['text'] ?? '').toString(), style: const TextStyle(color: Colors.white))),
                        Text(time, style: const TextStyle(color: Colors.white54, fontSize: 10)),
                      ]),
                    ),
                  );
                },
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(children: [
            Expanded(child: TextField(
              controller: _inCallMsgController,
              style: const TextStyle(color: Colors.white),
              minLines: 1,
              maxLines: 2,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendInCallMessage(),
              decoration: InputDecoration(
                hintText: 'Message…',
                hintStyle: const TextStyle(color: Colors.white54),
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF292929),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
              ),
            )),
            IconButton(
              onPressed: _sendingInCallMessage ? null : _sendInCallMessage,
              icon: _sendingInCallMessage
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFD4AF37)))
                  : const Icon(Icons.send, color: Color(0xFFD4AF37)),
            ),
          ]),
        ),
      ]),
    );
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
    unawaited(WakelockPlus.disable().catchError((Object e) {
      debugPrint('Could not release call screen wakelock: $e');
    }));
    _callTimeout?.cancel();
    _callSub?.cancel(); _candSub?.cancel();
    _pc?.close(); _localStream?.dispose(); _local.dispose(); _remote.dispose();
    _inCallMsgController.dispose();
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
            if (_showInCallChat)
              Positioned(
                left: 12, right: 12, bottom: 104, height: 260,
                child: _buildInCallChatPanel(),
              ),
            Positioned(bottom: 30, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              FloatingActionButton(
                heroTag: 'in_call_chat_${widget.callId}',
                backgroundColor: _showInCallChat ? const Color(0xFFD4AF37) : Colors.grey.shade800,
                onPressed: _inCallChatLoading ? null : _openInCallChat,
                child: _inCallChatLoading
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                    : Icon(_showInCallChat ? Icons.chat : Icons.chat_bubble_outline, color: _showInCallChat ? Colors.black : Colors.white),
              ),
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
).hasMatch(query)) {
      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('findContactsOnHamzaJani');
      final response = await callable.call({'phoneNumbers': [phoneDigits]});
      final payload = response.data;
      final rawMatches = payload is Map ? payload['matches'] : null;
      if (rawMatches is List) {
        return rawMatches.whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) => (item['uid'] ?? '').toString() != currentUid)
            .toList();
      }
      return [];
    }

    // Search public display names through a bounded, authenticated callable.
    // This avoids exposing or listing the full publicProfiles collection.
    if (query.length >= 3) {
      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('searchUsersByDisplayName');
      final response = await callable.call({'query': query});
      final payload = response.data;
      final rawMatches = payload is Map ? payload['profiles'] : null;
      if (rawMatches is List) {
        final serverMatches = rawMatches.whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) => (item['uid'] ?? '').toString() != currentUid)
            .toList();
        if (serverMatches.isNotEmpty) return serverMatches;
      }
    }

    // Also include names from already-matched phonebook contacts.
    final found = _matchedContacts.where((profile) {
      final uid = (profile['uid'] ?? '').toString();
      if (uid.isEmpty || uid == currentUid) return false;
      final localName = (_contactNamesByUid[uid] ?? '').toLowerCase();
      final displayName = (profile['displayName'] ?? '').toString().toLowerCase();
      final username = (profile['username'] ?? '').toString().toLowerCase();
      return localName.contains(query) ||
          displayName.contains(query) ||
          username.contains(query);
    }).toList();

    return found
      ..sort((a, b) => (a['username'] ?? '').toString().compareTo(
        (b['username'] ?? '').toString()));
  }

  Future<void> _saveEmailSearchResult(Map<String, dynamic> person) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Please sign in again.');
    if (!user.emailVerified) {
      throw StateError('Verify your email before adding contacts.');
    }
    final uid = (person['uid'] ?? '').toString();
    final username = (person['username'] ?? '').toString().trim().toLowerCase();
    final searchTerm = _search.trim().toLowerCase();
    final isEmailSearch = searchTerm.contains('@');
    if (uid.isEmpty || uid == user.uid || username.isEmpty) {
      throw StateError('This account does not have a complete public profile yet.');
    }
    await FirebaseFirestore.instance
        .collection('savedContacts').doc(user.uid).collection('contacts')
        .doc(uid).set({
      'contactType': isEmailSearch ? 'email' : 'username',
      if (isEmailSearch) 'email': searchTerm,
      'uid': uid,
      'username': username,
      'name': (person['displayName'] ?? username).toString(),
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Widget _publicProfileSearchList() {
    final query = _search.trim().toLowerCase();
    // Reuse one request for the current address. Recreating the Future during
    // unrelated widget rebuilds can restart the lookup and keep the spinner up.
    if (_emailSearchFuture == null || _emailSearchValue != query) {
      _emailSearchValue = query;
      _emailSearchFuture = _searchPublicProfiles();
    }
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _emailSearchFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          final error = snapshot.error;
          final message = error is FirebaseFunctionsException
              ? (error.message ?? 'Email search is temporarily unavailable.')
              : error is FirebaseException
                  ? (error.message ?? 'Email search is temporarily unavailable.')
                  : error.toString().replaceFirst('Bad state: ', '');
          return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(message, textAlign: TextAlign.center),
          ));
        }
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final people = snapshot.data!;
        if (people.isEmpty) return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No matching account found. Search by username, display name from your saved contacts, email, or phone number.', textAlign: TextAlign.center)));
        return ListView.builder(
          itemCount: people.length,
          itemBuilder: (context, index) {
            final person = people[index];
            final username = (person['username'] ?? '').toString();
            final uid = (person['uid'] ?? '').toString();
            final storedDisplayName = (person['displayName'] ?? '').toString().trim();
            final displayName = storedDisplayName.isNotEmpty && storedDisplayName != uid
                ? storedDisplayName : username;
            final fallbackOnline = person['online'] == true;
            final photoUrl = (person['photoUrl'] ?? '').toString().trim();
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: const Color(0xFF332A16),
                backgroundImage: photoUrl.startsWith('https://') ? NetworkImage(photoUrl) : null,
                child: photoUrl.startsWith('https://') ? null : Text(
                  displayName.isNotEmpty ? displayName[0].toUpperCase() : '?',
                  style: const TextStyle(color: Color(0xFFD4AF37))),
              ),
              title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: uid.isEmpty ? null : FirebaseFirestore.instance
                    .collection('publicProfiles').doc(uid).snapshots(),
                builder: (context, statusSnapshot) {
                  final data = statusSnapshot.data?.data();
                  final lastSeen = data?['lastSeen'];
                  final liveOnline = data != null && data['online'] == true &&
                      lastSeen is Timestamp &&
                      DateTime.now().difference(lastSeen.toDate()) <= const Duration(minutes: 2);
                  final online = data == null || statusSnapshot.hasError
                      ? fallbackOnline : liveOnline;
                  return Text('User ID: @$username • ${online ? 'Online' : 'Offline'}',
                    style: TextStyle(color: online ? const Color(0xFFD4AF37) : Colors.grey));
                },
              ),
              onTap: username.isEmpty || uid.isEmpty ? null : () async {
                try {
                  final ownUsername = await resolveCurrentUsername();
                  await _saveEmailSearchResult(person);
                  if (!mounted) return;
                  await Navigator.push(context, MaterialPageRoute(
                    builder: (_) => ChatScreen(myName: ownUsername, otherName: username, otherUid: uid),
                  ));
                } catch (e) {
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not open chat: $e')),
                  );
                }
              },
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Add contact',
                  icon: const Icon(Icons.person_add_alt_1, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Contact added. You can now message or call this person.')),
                      );
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not add contact: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Message',
                  icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      final myUsername = await resolveCurrentUsername();
                      if (!mounted) return;
                      await Navigator.push(context, MaterialPageRoute(
                        builder: (_) => ChatScreen(myName: myUsername, otherName: username, otherUid: uid),
                      ));
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not open chat: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Voice call',
                  icon: const Icon(Icons.call, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) await _startCall(username, false, targetUid: uid);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not start call: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Video call',
                  icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) await _startCall(username, true, targetUid: uid);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not start video call: $e')),
                      );
                    }
                  },
                ),
              ]),
            );
          },
        );
      },
    );
  }

  Widget _usersList() {
    final query = _search.trim().toLowerCase();
    // Email lookup is independent of phonebook permissions and contact sync.
    // Check it before any phone-contact loading/error/permission states.
    if (query.contains('@')) return _publicProfileSearchList();

    if (_contactsLoading) return const Center(child: CircularProgressIndicator());
    if (_contactsPermissionDenied) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.contacts_outlined, size: 48, color: Color(0xFFB8860B)),
          const SizedBox(height: 12),
          const Text('Allow contacts access to see your saved phone numbers and find who uses Hamza Jani.', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: () => FlutterContacts.permissions.openSettings(), child: const Text('OPEN PHONE SETTINGS')),
          TextButton(onPressed: _loadDeviceContacts, child: const Text('TRY AGAIN')),
        ]),
      ));
    }
    if (_contactsError != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Could not load contacts: $_contactsError', textAlign: TextAlign.center),
        TextButton(onPressed: _loadDeviceContacts, child: const Text('RETRY')),
      ])));
    }
    final digitsQuery = query.replaceAll(RegExp(r'[^0-9]'), '');
    final contacts = _savedPhoneContacts.where((contact) {
      final name = (contact['name'] ?? '').toString().toLowerCase();
      final number = (contact['phoneNumber'] ?? '').toString().toLowerCase();
      final digits = (contact['phoneSearch'] ?? '').toString();
      return query.isEmpty || name.contains(query) || number.contains(query) ||
          (digitsQuery.isNotEmpty && digits.contains(digitsQuery));
    }).toList();
    final profilesByPhone = <String, Map<String, dynamic>>{
      for (final profile in _matchedContacts)
        if ((profile['matchedPhone'] ?? '').toString().isNotEmpty)
          (profile['matchedPhone'] ?? '').toString(): profile,
    };
    return Column(children: [
      Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: _loadDeviceContacts, icon: const Icon(Icons.refresh), label: const Text('Refresh phone contacts'))),
      Expanded(child: contacts.isEmpty
          ? Center(child: Text(_savedPhoneContacts.isEmpty ? 'No saved phone numbers found on this phone.' : 'No matching saved contacts found.'))
          : ListView.builder(
              itemCount: contacts.length,
              itemBuilder: (context, index) {
                final contact = contacts[index];
                final phone = (contact['phoneSearch'] ?? '').toString();
                final localName = (contact['name'] ?? phone).toString();
                final profile = profilesByPhone[phone];
                final isUser = profile != null;
                final username = (profile?['username'] ?? '').toString();
                final matchedUid = (profile?['uid'] ?? '').toString();
                final displayName = (profile?['displayName'] ?? '').toString();
                final online = profile?['online'] == true;
                return ListTile(
                  leading: CircleAvatar(backgroundColor: const Color(0xFF332A16), child: Text(localName.isNotEmpty ? localName[0].toUpperCase() : '?', style: const TextStyle(color: Color(0xFFD4AF37)))),
                  title: Text(localName, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(isUser
                      ? 'Hamza Jani user${displayName.isNotEmpty ? ' • $displayName' : ''} • ${online ? 'Online' : 'Offline'}'
                      : (contact['phoneNumber'] ?? '').toString() + ' • Not on Hamza Jani',
                    style: TextStyle(color: isUser ? const Color(0xFFD4AF37) : Colors.grey)),
                  onTap: isUser && username.isNotEmpty && matchedUid.isNotEmpty ? () async {
                    try {
                      final ownUsername = await resolveCurrentUsername();
                      if (!context.mounted) return;
                      await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                        ChatScreen(myName: ownUsername, otherName: username, otherUid: matchedUid)));
                    } catch (e) {
                      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not open chat: $e')));
                    }
                  } : null,
                  trailing: isUser ? Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: 'Message', icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)), onPressed: username.isEmpty ? null : () async {
                      try {
                        final ownUsername = await resolveCurrentUsername();
                        if (!context.mounted) return;
                        await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                          ChatScreen(myName: ownUsername, otherName: username, otherUid: matchedUid)));
                      } catch (e) {
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Could not open chat: $e')));
                      }
                    }),
                    IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call, color: Color(0xFFD4AF37)), onPressed: username.isEmpty ? null : () => _startCall(username, false)),
                  ]) : const Icon(Icons.person_outline, color: Colors.grey),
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
          if (_chatFilter == 'Archived' && data['archived'] != true) return false;
          if (_chatFilter != 'Archived' && data['archived'] == true) return false;
          if (_chatFilter == 'Groups' && data['isGroup'] != true) return false;
          if (_chatFilter == 'Favorites' && data['isFavorite'] != true) return false;
          if (_chatFilter == 'Unread' && ((data['unreadCount'] is num ? data['unreadCount'] as num : 0) <= 0)) return false;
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
          final unread = (data['unreadCount'] is num ? data['unreadCount'] as num : 0).toInt();
          final preview = (data['lastMessage'] ?? 'Tap to open chat').toString();
          final updated = data['updatedAt'] as Timestamp?;
          final time = updated == null ? '' : TimeOfDay.fromDateTime(updated.toDate()).format(context);
          final otherUid = uids.firstWhere((value) => value != uid, orElse: () => '');
          return Column(children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              minVerticalPadding: 8,
              leading: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future: otherUid.isEmpty ? null : FirebaseFirestore.instance.collection('publicProfiles').doc(otherUid).get(),
                builder: (context, profile) {
                  final p = profile.data?.data() ?? <String, dynamic>{};
                  final photo = (p['photoURL'] ?? p['photoUrl'] ?? p['avatarUrl'] ?? '').toString();
                  return CircleAvatar(
                    radius: 29,
                    backgroundColor: const Color(0xFF332A16),
                    backgroundImage: photo.startsWith('http') ? NetworkImage(photo) : null,
                    child: photo.startsWith('http') ? null : Text(other.isNotEmpty ? other[0].toUpperCase() : '?',
                      style: const TextStyle(color: Color(0xFFD4AF37), fontSize: 21, fontWeight: FontWeight.bold)),
                  );
                },
              ),
              title: Row(children: [
                Expanded(child: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  future: otherUid.isEmpty ? null : FirebaseFirestore.instance.collection('publicProfiles').doc(otherUid).get(),
                  builder: (context, profile) {
                    final p = profile.data?.data() ?? <String, dynamic>{};
                    final displayName = (p['displayName'] ?? '').toString().trim();
                    final safeName = displayName.isNotEmpty && displayName != otherUid
                        ? displayName : other;
                    return Text(safeName, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white, fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600, fontSize: 16));
                  },
                )),
                if (time.isNotEmpty) Text(time, style: TextStyle(color: unread > 0 ? const Color(0xFF25D366) : Colors.white54, fontSize: 12)),
              ]),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Row(children: [
                  Expanded(child: Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: unread > 0 ? Colors.white70 : Colors.white54, fontSize: 14))),
                  if (unread > 0) Container(
                    padding: const EdgeInsets.all(5),
                    decoration: const BoxDecoration(color: Color(0xFF25D366), shape: BoxShape.circle),
                    child: Text('$unread', style: const TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ]),
              ),
              onTap: () async {
                try {
                  final me = FirebaseAuth.instance.currentUser;
                  if (me == null) throw StateError('Please sign in again.');
                  final ownUsername = await resolveCurrentUsername();
                  if (otherUid.isEmpty) throw StateError('This chat has no linked user account. Search and add this user again.');
                  if (!context.mounted) return;
                  await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                    ChatScreen(myName: ownUsername, otherName: other, otherUid: otherUid)));
                } catch (e) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not open chat: $e')));
                }
              },
            ),
            const Divider(height: 1, indent: 88, endIndent: 14, color: Color(0xFF252525)),
          ]);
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

  Future<String> _resolveSavedContactUid(String username) async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    final normalized = username.trim().toLowerCase();
    Map<String, dynamic>? localMatch;
    for (final profile in _matchedContacts) {
      if ((profile['username'] ?? '').toString().trim().toLowerCase() == normalized &&
          (profile['uid'] ?? '').toString().isNotEmpty) {
        localMatch = profile;
        break;
      }
    }
    if (localMatch != null) return localMatch['uid'].toString();

    final saved = await FirebaseFirestore.instance
        .collection('savedContacts').doc(me.uid).collection('contacts')
        .where('username', isEqualTo: normalized).limit(1).get();
    if (saved.docs.isEmpty) {
      throw StateError('Add this person by email or refresh your phone contacts first.');
    }
    final uid = (saved.docs.first.data()['uid'] ?? '').toString();
    if (uid.isEmpty || uid == me.uid) {
      throw StateError('This saved contact has no valid account identity.');
    }
    return uid;
  }

  Future<void> _startCall(String other, bool isVideo, {String? targetUid}) async {
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final ownUsername = await resolveCurrentUsername();
      final otherUid = targetUid?.trim().isNotEmpty == true
          ? targetUid!.trim()
          : await _resolveSavedContactUid(other);
      if (otherUid == me.uid) throw StateError('You cannot call your own account.');
      final callId = '${ownUsername}_to_${other}_${DateTime.now().millisecondsSinceEpoch}';
      await FirebaseFirestore.instance.collection('calls').doc(callId).set({
        'caller': ownUsername,
        'callee': other,
        'callerUsername': ownUsername,
        'calleeUsername': other.trim().toLowerCase(),
        'participants': [ownUsername, other],
        'callerUid': me.uid,
        'calleeUid': otherUid,
        'participantUids': [me.uid, otherUid],
        'isVideo': isVideo,
        'status': 'calling',
        'createdAt': FieldValue.serverTimestamp(),
      });
      unawaited(playOutgoingRingback());
      if (!mounted) { await stopRingtone(); return; }
      await Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(
        callId: callId, myName: ownUsername, otherName: other.trim().toLowerCase(),
        isCaller: true, isVideo: isVideo,
      )));
    } catch (e) {
      await stopRingtone();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start call: $e')),
      );
    }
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
  final String myName; final String otherName; final String? otherUid;
  const ChatScreen({super.key, required this.myName, required this.otherName, this.otherUid});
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
  bool _chatReady = false;
  bool _sendingText = false;
  String? _chatSetupError;
  bool _isRecordingVoice = false;
  bool _voicePaused = false;
  String? _playingVoiceId;
  Map<String, dynamic>? _replyTo;
  String? _replyToId;
  late final Future<String> _otherUidFuture;
  Timer? _presenceRefreshTimer;

  @override
  void initState() {
    super.initState();
    _otherUidFuture = _resolveOtherUid();
    _presenceRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    _voiceCompleteSubscription = _voicePlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() { _playingVoiceId = null; _voicePaused = false; });
    });
    // Create/upgrade the parent chat before subscribing to its messages.
    // Firestore rules require participant UIDs on the parent document.
    unawaited(_ensureChatReady());
  }

  Future<void> _ensureChatReady() async {
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      // Keep participant order identical on both devices for this chat ID.
      final ordered = <MapEntry<String, String>>[
        MapEntry(widget.myName.trim().toLowerCase(), me.uid),
        MapEntry(widget.otherName.trim().toLowerCase(), otherUid),
      ]..sort((a, b) => a.key.compareTo(b.key));
      await FirebaseFirestore.instance.collection('chats').doc(chatId).set({
        'participants': ordered.map((entry) => entry.key).toList(),
        'participantUids': ordered.map((entry) => entry.value).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) {
        setState(() {
          _chatReady = true;
          _chatSetupError = null;
        });
      }
    } catch (e) {
      debugPrint('Chat setup failed for $chatId: $e');
      if (mounted) {
        setState(() {
          _chatReady = false;
          _chatSetupError = e.toString().replaceFirst('Bad state: ', '');
        });
      }
    }
  }

  @override
  void dispose() {
    _presenceRefreshTimer?.cancel();
    _msgCtrl.dispose();
    _voiceCompleteSubscription.cancel();
    unawaited(_voicePlayer.dispose());
    unawaited(_voiceRecorder.dispose());
    super.dispose();
  }

  Future<void> _notifyNewMessage(String targetChatId, String messageId) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final firebaseIdToken = await user.getIdToken();
      if (firebaseIdToken == null || firebaseIdToken.isEmpty) return;

      final response = await http.post(
        Uri.parse('https://sqbbyxeocapubkjhtojj.supabase.co/functions/v1/swift-service'),
        headers: {
          'Authorization': 'Bearer $firebaseIdToken',
          'apikey': 'sb_publishable_FzcCZURrUIy0CifPCJgp1w_I45k2CMP',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'chatId': targetChatId,
          'messageId': messageId,
        }),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint('Push notification request failed (${response.statusCode}): ${response.body}');
      }
    } catch (e) {
      // The message is already saved; a notification failure must not undo sending.
      debugPrint('Push notification request error: $e');
    }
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
        'lastMessage': 'Voice message',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final messageRef = await chatRef.collection('messages').add({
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
      await _notifyNewMessage(chatId, messageRef.id);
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
    final directUid = widget.otherUid?.trim() ?? '';
    if (directUid.isNotEmpty) {
      if (directUid == me.uid) throw StateError('You cannot chat with your own account.');
      return directUid;
    }
    // For phonebook contacts, resolve through this user's saved contacts.
    final saved = await FirebaseFirestore.instance
        .collection('savedContacts').doc(me.uid).collection('contacts')
        .where('username', isEqualTo: widget.otherName.trim().toLowerCase())
        .limit(1).get();
    if (saved.docs.isEmpty) {
      throw StateError('This person is not in your saved contacts. Add them by email first.');
    }
    final otherUid = (saved.docs.first.data()['uid'] ?? '').toString();
    if (otherUid.isEmpty || otherUid == me.uid) {
      throw StateError('This saved contact has no valid account identity.');
    }
    return otherUid;
  }

  Future<void> _startChatCall(bool isVideo) async {
    final callId = '${widget.myName}_to_${widget.otherName}_${DateTime.now().millisecondsSinceEpoch}';
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      if (otherUid == me.uid) throw StateError('You cannot call your own account.');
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
    if (t.isEmpty || _sendingText || !_chatReady) return;
    setState(() => _sendingText = true);
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      final chatRef=FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({'lastMessage':t,'lastSender':widget.myName,'lastSenderUid':me.uid,'updatedAt':FieldValue.serverTimestamp()},SetOptions(merge:true));
      final messageRef = await chatRef.collection('messages').add({'from':widget.myName,'to':widget.otherName,'senderUid':me.uid,'recipientUid':otherUid,'type':'text','text':t,'url':'','createdAt':FieldValue.serverTimestamp(),if (_replyTo != null) 'replyTo': _replyTo,'replyToId': _replyToId});
      await _notifyNewMessage(chatId, messageRef.id);
      if(mounted) setState(() { _msgCtrl.clear(); _replyTo = null; _replyToId = null; });
    } catch (e) {
      debugPrint('Message send failed for $chatId: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Message not sent: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingText = false);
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
      final orderedForwardParticipants = <MapEntry<String, String>>[
        MapEntry(widget.myName.trim().toLowerCase(), me.uid),
        MapEntry(target.trim().toLowerCase(), recipient.id),
      ]..sort((a, b) => a.key.compareTo(b.key));
      await destination.set({
        'participants': orderedForwardParticipants.map((entry) => entry.key).toList(),
        'participantUids': orderedForwardParticipants.map((entry) => entry.value).toList(),
        'lastMessage': type == 'text' ? (data['text'] ?? '') : 'Forwarded ${type}',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final forwardedRef = await destination.collection('messages').add({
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
      await _notifyNewMessage(destinationId, forwardedRef.id);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Message forwarded.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Forward failed: $e')));
    }
  }

  String _formatMessageTime(dynamic value) {
    if (value is Timestamp) {
      final local = value.toDate().toLocal();
      final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final minute = local.minute.toString().padLeft(2, '0');
      final period = local.hour < 12 ? 'AM' : 'PM';
      return '$hour:$minute $period';
    }
    if (value is DateTime) {
      final local = value.toLocal();
      final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final minute = local.minute.toString().padLeft(2, '0');
      return '$hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
    }
    return 'Sending…';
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
        'lastMessage': label,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final messageRef = await chatRef.collection('messages').add({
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
      await _notifyNewMessage(chatId, messageRef.id);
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
      backgroundColor: const Color(0xFF101010),
      appBar: AppBar(
        title: FutureBuilder<String>(
          future: _otherUidFuture,
          builder: (context, uidSnapshot) {
            if (!uidSnapshot.hasData) return Text(widget.otherName);
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance.collection('publicProfiles')
                  .doc(uidSnapshot.data!).snapshots(),
              builder: (context, profileSnapshot) {
                final profile = profileSnapshot.data?.data();
                final lastSeen = profile?['lastSeen'];
                final online = profile != null && profile['online'] == true &&
                    lastSeen is Timestamp &&
                    DateTime.now().difference(lastSeen.toDate()) <= const Duration(minutes: 2);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      ((profile?['displayName'] ?? '').toString().trim().isNotEmpty &&
                              (profile?['displayName'] ?? '').toString().trim() != uidSnapshot.data)
                          ? (profile?['displayName'] ?? widget.otherName).toString()
                          : widget.otherName,
                      style: const TextStyle(fontSize: 18),
                    ),
                    Text(online ? 'Online' : 'Offline',
                      style: TextStyle(fontSize: 11, color: online ? const Color(0xFFD4AF37) : Colors.white54)),
                  ],
                );
              },
            );
          },
        ),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
        actions: [
          IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call), onPressed: () => _startChatCall(false)),
          IconButton(tooltip: 'Video call', icon: const Icon(Icons.videocam), onPressed: () => _startChatCall(true)),
        ],
      ),
      body: ColoredBox(
        color: const Color(0xFF101010),
        child: Column(
        children: [
          if (_uploading) const LinearProgressIndicator(color: Color(0xFFD4AF37)),
          Expanded(
            child: !_chatReady
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_chatSetupError == null)
                            const CircularProgressIndicator(color: Color(0xFFD4AF37))
                          else
                            const Icon(Icons.cloud_off, color: Colors.orangeAccent, size: 36),
                          const SizedBox(height: 12),
                          Text(
                            _chatSetupError == null
                                ? 'Preparing your secure chat…'
                                : 'Could not prepare this chat: $_chatSetupError',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70),
                          ),
                          if (_chatSetupError != null)
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  _chatReady = false;
                                  _chatSetupError = null;
                                });
                                unawaited(_ensureChatReady());
                              },
                              child: const Text('TRY AGAIN'),
                            ),
                        ],
                      ),
                    ),
                  )
                : StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('chats').doc(chatId).collection('messages').snapshots(),
              builder: (c, s) {
                if (s.hasError) return Center(child: Padding(padding: const EdgeInsets.all(20), child: Text('Cannot load messages from Firebase: ${s.error}', textAlign: TextAlign.center)));
                if (s.connectionState == ConnectionState.waiting && !s.hasData) {
                  return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
                }
                if (!s.hasData) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Messages are not available yet. Check your connection and try again.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70)),
                    ),
                  );
                }
                final msgs = List<QueryDocumentSnapshot>.from(s.data!.docs)
                  ..sort((a, b) {
                    final aData = a.data() as Map<String, dynamic>;
                    final bData = b.data() as Map<String, dynamic>;
                    final aValue = aData['createdAt'];
                    final bValue = bData['createdAt'];
                    final aTime = aValue is Timestamp ? aValue : null;
                    final bTime = bValue is Timestamp ? bValue : null;
                    if (aTime == null && bTime == null) return 0;
                    if (aTime == null) return -1;
                    if (bTime == null) return 1;
                    return aTime.compareTo(bTime);
                  });
                if (msgs.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.chat_bubble_outline, color: Color(0xFFD4AF37), size: 42),
                          SizedBox(height: 12),
                          Text('No messages yet', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                          SizedBox(height: 6),
                          Text('Send a message to start this conversation.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                        ],
                      ),
                    ),
                  );
                }
                for (final message in msgs) { unawaited(_markMessageRead(message)); }
                return ColoredBox(
                  color: const Color(0xFF101010),
                  child: ListView.builder(
                  itemCount: msgs.length,
                  itemBuilder: (c, i) {
                    final message = msgs[i];
                    try {
                      final raw = message.data();
                      if (raw is! Map) {
                        return const ListTile(
                          title: Text('Unsupported message format', style: TextStyle(color: Colors.white70)),
                        );
                      }
                      final data = Map<String, dynamic>.from(raw);
                      final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
                      final senderUid = (data['senderUid'] ?? '').toString();
                      final mine = senderUid.isNotEmpty
                          ? senderUid == currentUid
                          : (data['from'] ?? '').toString().trim().toLowerCase() == widget.myName.trim().toLowerCase();
                      final type = (data['type'] ?? 'text').toString().toLowerCase();
                      final replyRaw = data['replyTo'];
                      final reply = replyRaw is Map ? Map<String, dynamic>.from(replyRaw) : null;
                      final textValue = (data['text'] ?? '').toString();
                      final url = (data['url'] ?? '').toString();
                      final fileName = (data['fileName'] ?? '').toString();
                      final children = <Widget>[];
                      if (reply != null) {
                        children.add(Container(
                          margin: const EdgeInsets.only(bottom: 5),
                          padding: const EdgeInsets.all(6),
                          decoration: const BoxDecoration(
                            color: Colors.black26,
                            border: Border(left: BorderSide(color: Color(0xFFD4AF37), width: 3)),
                          ),
                          child: Text(
                            'Reply to ${(reply['from'] ?? 'message').toString()}: ${(reply['text'] ?? '').toString()}',
                            style: const TextStyle(fontSize: 11, color: Colors.white70),
                          ),
                        ));
                      }
                      if (type == 'text') {
                        children.add(Text(textValue, style: const TextStyle(color: Colors.white, fontSize: 15)));
                      } else if (type == 'image') {
                        children.add(ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: url.isEmpty
                              ? const Text('Image unavailable', style: TextStyle(color: Colors.white70))
                              : Image.network(url, width: 200, errorBuilder: (_, __, ___) =>
                                  const Text('Image could not be loaded', style: TextStyle(color: Colors.white70))),
                        ));
                      } else if (type == 'video') {
                        children.add(Text('🎥 Video: $fileName\n$url', style: const TextStyle(fontSize: 12, color: Colors.white)));
                      } else if (type == 'voice') {
                        children.add(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                _playingVoiceId == message.id && !_voicePaused
                                    ? Icons.pause_circle_filled
                                    : Icons.play_circle_fill,
                                color: const Color(0xFFD4AF37),
                                size: 32,
                              ),
                              onPressed: url.isEmpty ? null : () => _toggleVoicePlayback(message.id, url),
                            ),
                            const Text('Voice message', style: TextStyle(color: Colors.white)),
                          ],
                        ));
                      } else {
                        children.add(Text('Unsupported message type: $type',
                            style: const TextStyle(color: Colors.white70)));
                      }
                      children.add(const SizedBox(height: 4));
                      children.add(Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(mine ? 'You' : widget.otherName,
                              style: const TextStyle(fontSize: 10, color: Colors.grey)),
                          const SizedBox(width: 7),
                          Text(_formatMessageTime(data['createdAt']),
                              style: const TextStyle(fontSize: 10, color: Colors.white54)),
                          if (mine && data['readAt'] != null)
                            const Padding(
                              padding: EdgeInsets.only(left: 5),
                              child: Icon(Icons.done_all, size: 13, color: Color(0xFF4FC3F7)),
                            ),
                          if (data['forwarded'] == true)
                            const Padding(
                              padding: EdgeInsets.only(left: 5),
                              child: Text('Forwarded', style: TextStyle(fontSize: 9, color: Colors.white54)),
                            ),
                          if (data['editedAt'] != null)
                            const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: Text('edited', style: TextStyle(fontSize: 9, color: Colors.white54)),
                            ),
                          PopupMenuButton<String>(
                            padding: EdgeInsets.zero,
                            iconSize: 18,
                            onSelected: (action) {
                              if (action == 'reply') _setReply(message);
                              if (action == 'forward') _forwardMessage(message);
                              if (action == 'translate') _translateMessage(message);
                              if (action == 'edit') _editMessage(message);
                              if (action == 'delete') _deleteMessage(message);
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
                      ));
                      return Align(
                        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: mine ? const Color(0xFF332A16) : const Color(0xFF242424),
                            border: Border.all(color: mine ? const Color(0xFFD4AF37) : Colors.white12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: children,
                          ),
                        ),
                      );
                    } catch (e, stack) {
                      debugPrint('Chat message render failed for ${message.id}: $e');
                      debugPrintStack(stackTrace: stack);
                      return Container(
                        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF242424),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.orangeAccent.withValues(alpha: 0.5)),
                        ),
                        child: Text(
                          'Message display error: ${e.toString()}',
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      );
                    }
                  },
                  ),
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
                    TextField(controller: _msgCtrl, enabled: _chatReady && !_isRecordingVoice && !_sendingText, style: const TextStyle(color: Colors.white), decoration: InputDecoration(hintText: _isRecordingVoice ? 'Recording voice message...' : 'Message...', border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)))),
                  ])),
                  const SizedBox(width: 6),
                  CircleAvatar(backgroundColor: const Color(0xFFD4AF37), child: IconButton(icon: Icon(_sendingText ? Icons.hourglass_top : Icons.send, color: Colors.black), onPressed: (_chatReady && !_sendingText) ? _sendText : null)),
                ],
              ),
            ),
          ),
        ],
      ),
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

// ===== PROFILE HUB (WHATSAPP-STYLE "YOU" TAB) =====
class ProfileHubScreen extends StatelessWidget {
  final String myName;
  const ProfileHubScreen({super.key, required this.myName});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final uid = user?.uid;
    final profileStream = uid == null ? null :
        FirebaseFirestore.instance.collection('publicProfiles').doc(uid).snapshots();
    const cardColor = Color(0xFF171717);
    const gold = Color(0xFFD4AF37);

    Widget row(IconData icon, String title, {String? trailing, VoidCallback? onTap, bool external = false}) {
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
        leading: Icon(icon, color: Colors.white, size: 27),
        title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w500)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (trailing != null) Text(trailing, style: const TextStyle(color: Colors.white54, fontSize: 15)),
          Icon(external ? Icons.north_east : Icons.chevron_right, color: Colors.white54, size: 23),
        ]),
        onTap: onTap,
      );
    }

    void comingSoon(String feature) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$feature is not available yet.')),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
          children: [
            Row(children: [
              const Spacer(),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(myName: myName))),
                icon: const Icon(Icons.add_circle_outline, color: Color(0xFF25D366)),
                label: const Text('Account', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  backgroundColor: cardColor, side: const BorderSide(color: Color(0xFF333333)),
                  shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                tooltip: 'Settings',
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(myName: myName))),
                icon: const Icon(Icons.settings, color: Colors.white, size: 29),
                style: IconButton.styleFrom(backgroundColor: cardColor, shape: const CircleBorder(), padding: const EdgeInsets.all(14)),
              ),
            ]),
            const SizedBox(height: 18),
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: profileStream,
              builder: (context, snapshot) {
                final data = snapshot.data?.data() ?? <String, dynamic>{};
                final displayName = (data['displayName'] ?? user?.displayName ?? myName).toString();
                final photo = (data['photoUrl'] ?? user?.photoURL)?.toString();
                final about = (data['about'] ?? 'Hey there! I am using Hamza Jani.').toString();
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Align(alignment: Alignment.centerLeft, child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(28)),
                    child: Text(about, style: const TextStyle(color: Colors.white60, fontSize: 14)),
                  )),
                  const SizedBox(height: 22),
                  Row(children: [
                    CircleAvatar(
                      radius: 49, backgroundColor: const Color(0xFF292929),
                      backgroundImage: photo == null || photo.isEmpty ? null : NetworkImage(photo),
                      child: photo == null || photo.isEmpty ? const Icon(Icons.person, color: Colors.white70, size: 48) : null,
                    ),
                    const SizedBox(width: 20),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(displayName, style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 5),
                      Text('@$myName', style: const TextStyle(color: Colors.white70, fontSize: 16)),
                      if (user?.email != null) Text(user!.email!, style: const TextStyle(color: Colors.white54, fontSize: 13)),
                    ])),
                  ]),
                ]);
              },
            ),
            const SizedBox(height: 26),
            Row(children: [
              Expanded(child: _profileAction(context, 'Edit', Icons.edit_outlined, () =>
                Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(myName: myName))))),
              const SizedBox(width: 12),
              Expanded(child: _profileAction(context, 'Share', Icons.share_outlined, () async {
                final link = 'Hamza Jani profile: @$myName';
                await Clipboard.setData(ClipboardData(text: link));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Profile link copied to clipboard.')),
                );
              })),
            ]),
            const SizedBox(height: 28),
            _profileGroup([row(Icons.workspace_premium_outlined, 'Subscriptions', onTap: () => comingSoon('Subscriptions'), external: true)]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.near_me_outlined, 'Live location', trailing: 'None', onTap: () => comingSoon('Live location')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.devices_outlined, 'Linked devices', trailing: 'None', onTap: () => comingSoon('Linked devices')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.star_border, 'Starred', onTap: () => comingSoon('Starred messages')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.event_outlined, 'Events', onTap: () => comingSoon('Events')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.contact_page_outlined, 'Lists', onTap: () => comingSoon('Lists')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.campaign_outlined, 'Broadcasts', onTap: () => comingSoon('Broadcasts')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([row(Icons.newspaper_outlined, 'What’s new on Hamza Jani', onTap: () => comingSoon('News'), external: true)]),
            const SizedBox(height: 24),
            const Center(child: Text('Settings are available at the top of this screen.', style: TextStyle(color: Colors.white54))),
          ],
        ),
      ),
    );
  }

  Widget _profileGroup(List<Widget> children) => Container(
    decoration: BoxDecoration(color: const Color(0xFF171717), borderRadius: BorderRadius.circular(28)),
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );

  Widget _profileAction(BuildContext context, String label, IconData icon, VoidCallback onTap) =>
    OutlinedButton.icon(
      onPressed: onTap, icon: Icon(icon, color: Colors.white), label: Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      style: OutlinedButton.styleFrom(
        backgroundColor: const Color(0xFF171717), side: BorderSide.none,
        shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(vertical: 15),
      ),
    );
}

// ===== PROFILE =====
class ProfileScreen extends StatefulWidget {
  final String myName;
  const ProfileScreen({super.key, required this.myName});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _name = TextEditingController();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  final _picker = img.ImagePicker();
  bool _loading = true;
  bool _saving = false;
  bool _discoverable = true;
  bool _phoneBusy = false;
  String? _verificationId;
  String _phoneMessage = '';
  String? _photo;
  String? _phone;
  String? _loadError;
  String _profileUsername = '';

  User? get _user => FirebaseAuth.instance.currentUser;
  DocumentReference<Map<String, dynamic>> get _userRef =>
      FirebaseFirestore.instance.collection('users').doc(
        _profileUsername.isNotEmpty ? _profileUsername : widget.myName);
  DocumentReference<Map<String, dynamic>>? get _publicRef {
    final uid = _user?.uid;
    if (uid == null) return null;
    return FirebaseFirestore.instance.collection('publicProfiles').doc(uid);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final user = _user;
      if (user == null) throw StateError('Please sign in again.');
      // Resolve the stable username before reading users/{username}; Auth
      // displayName is a display label and is not the account username.
      _profileUsername = await resolveCurrentUsername();
      final results = await Future.wait([
        _userRef.get(),
        FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).get(),
      ]);
      final userData = results[0].data() ?? <String, dynamic>{};
      final publicData = results[1].data() ?? <String, dynamic>{};
      final data = <String, dynamic>{...publicData, ...userData};
      _name.text = (data['displayName'] ?? data['username'] ?? user.displayName ?? widget.myName).toString();
      _photo = (data['photoUrl'] ?? user.photoURL)?.toString();
      _phone = (data['phoneNumber'] ?? user.phoneNumber)?.toString();
      _phoneController.text = _phone ?? '';
      _discoverable = data['discoverableByPhone'] != false;
    } catch (e) {
      _loadError = e.toString();
      _name.text = _user?.displayName ?? widget.myName;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _sendPhoneOtp() async {
    if (_phoneBusy) return;
    final number = _phoneController.text.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (!RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(number)) {
      setState(() => _phoneMessage = 'Enter the full number with country code, for example +971501234567.');
      return;
    }
    final user = _user;
    if (user == null) {
      setState(() => _phoneMessage = 'Please sign in again.');
      return;
    }
    setState(() { _phoneBusy = true; _phoneMessage = 'Sending verification code…'; });
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: number,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) async {
          try {
            final linked = await user.linkWithCredential(credential);
            await _storeLinkedPhone(linked.user!, number);
            if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Phone number linked and verified.'; });
          } catch (e) {
            if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not link phone: $e'; });
          }
        },
        verificationFailed: (error) {
          if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Phone verification failed: ${error.message ?? error.code}'; });
        },
        codeSent: (id, _) {
          if (mounted) setState(() { _verificationId = id; _phoneBusy = false; _phoneMessage = 'Code sent. Enter the 6-digit code.'; });
        },
        codeAutoRetrievalTimeout: (id) { _verificationId = id; if (mounted) setState(() => _phoneBusy = false); },
      );
    } catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not send code: $e'; });
    }
  }

  Future<void> _verifyAndLinkPhone() async {
    final id = _verificationId;
    final code = _otpController.text.trim();
    final number = _phoneController.text.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (id == null || code.length != 6) {
      setState(() => _phoneMessage = 'Enter the 6-digit verification code.');
      return;
    }
    final user = _user;
    if (user == null) return;
    setState(() => _phoneBusy = true);
    try {
      final credential = PhoneAuthProvider.credential(verificationId: id, smsCode: code);
      final linked = await user.linkWithCredential(credential);
      await _storeLinkedPhone(linked.user!, number);
      if (mounted) setState(() { _verificationId = null; _otpController.clear(); _phoneBusy = false; _phoneMessage = 'Phone number linked and verified.'; });
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = e.code == 'credential-already-in-use' ? 'This phone number is already linked to another account.' : (e.message ?? 'Phone verification failed.'); });
    } catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not link phone: $e'; });
    }
  }

  Future<void> _storeLinkedPhone(User user, String number) async {
    _phone = number;
    await FirebaseFirestore.instance.collection('privateUsers').doc(user.uid)
        .set({'phoneNumber': number}, SetOptions(merge: true));
    final digits = number.replaceAll(RegExp(r'[^0-9]'), '');
    if (_discoverable) {
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'phoneNumber': number, 'phoneSearch': digits, 'discoverableByPhone': true}, SetOptions(merge: true));
      await _userRef.set({'phoneNumber': number, 'phoneSearch': digits, 'discoverableByPhone': true}, SetOptions(merge: true));
    } else {
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'phoneNumber': FieldValue.delete(), 'phoneSearch': FieldValue.delete(), 'discoverableByPhone': false}, SetOptions(merge: true));
      await _userRef.set({'phoneNumber': FieldValue.delete(), 'phoneSearch': FieldValue.delete(), 'discoverableByPhone': false}, SetOptions(merge: true));
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final user = _user;
    if (name.isEmpty || user == null) return;
    setState(() => _saving = true);
    try {
      final phoneDigits = _phone?.replaceAll(RegExp(r'[^0-9]'), '');
      final currentUsername = _profileUsername.isNotEmpty
          ? _profileUsername : widget.myName.trim().toLowerCase();
      final isPhoneUsername = currentUsername.startsWith('+') &&
          RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(currentUsername);
      final publicUsername = isPhoneUsername && !_discoverable
          ? 'user_${user.uid.substring(0, 8)}'
          : currentUsername;
      await _userRef.set({
        'uid': user.uid,
        'username': publicUsername,
        'displayName': name,
        'displayNameLower': name.toLowerCase(),
        'photoUrl': _photo,
        'discoverableByPhone': _discoverable,
        if (_discoverable && _phone != null) 'phoneNumber': _phone,
        if (_discoverable && phoneDigits != null && phoneDigits.isNotEmpty)
          'phoneSearch': phoneDigits,
        if (!_discoverable) 'phoneNumber': FieldValue.delete(),
        if (!_discoverable) 'phoneSearch': FieldValue.delete(),
      }, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('privateUsers').doc(user.uid)
          .set({if (_phone != null) 'phoneNumber': _phone}, SetOptions(merge: true));
      await _publicRef!.set({
        'uid': user.uid,
        'username': publicUsername,
        'displayName': name,
        'displayNameLower': name.toLowerCase(),
        'photoUrl': _photo,
        'discoverableByPhone': _discoverable,
        'online': true,
        if (_discoverable && _phone != null) 'phoneNumber': _phone,
        if (_discoverable && phoneDigits != null && phoneDigits.isNotEmpty)
          'phoneSearch': phoneDigits,
        if (!_discoverable) 'phoneNumber': FieldValue.delete(),
        if (!_discoverable) 'phoneSearch': FieldValue.delete(),
      }, SetOptions(merge: true));
      // Keep both exact-key discovery directories in sync with profile edits.
      // Otherwise changing a display name/photo or repairing an older profile
      // can leave the username directory pointing at stale profile data.
      final db = FirebaseFirestore.instance;
      await db.collection('usernameDirectory').doc(publicUsername.toLowerCase()).set({
        'uid': user.uid,
        'username': publicUsername.toLowerCase(),
        'displayName': name,
        'photoUrl': _photo ?? '',
        'online': true,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      final verifiedEmail = user.email?.trim().toLowerCase();
      if (verifiedEmail != null && verifiedEmail.isNotEmpty && user.emailVerified) {
        await db.collection('emailDirectory').doc(verifiedEmail).set({
          'uid': user.uid,
          'email': verifiedEmail,
          'username': publicUsername.toLowerCase(),
          'displayName': name,
          'photoUrl': _photo ?? '',
          'online': true,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
      _profileUsername = publicUsername.toLowerCase();
      await user.updateDisplayName(name);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile saved successfully')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save profile: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _changePhoto() async {
    try {
      final file = await _picker.pickImage(
        source: img.ImageSource.gallery,
        imageQuality: 75,
      );
      if (file == null) return;
      setState(() => _loading = true);
      final url = await uploadToCloudinary(File(file.path), 'image');
      if (url == null) throw StateError('Photo upload failed. Please try again.');
      final user = _user;
      if (user == null) throw StateError('Please sign in again.');
      await _userRef.set({'photoUrl': url}, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'photoUrl': url}, SetOptions(merge: true));
      final verifiedEmail = user.email?.trim().toLowerCase();
      if (verifiedEmail != null && verifiedEmail.isNotEmpty && user.emailVerified) {
        await FirebaseFirestore.instance.collection('emailDirectory').doc(verifiedEmail)
            .set({'photoUrl': url, 'updatedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
      }
      if (mounted) setState(() { _photo = url; _loading = false; });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update photo: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
        title: const Text('My Profile'),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)))
          : ListView(
              padding: const EdgeInsets.all(22),
              children: [
                if (_loadError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text('Some profile details could not be loaded. You can still update your profile. ($_loadError)',
                      style: const TextStyle(color: Colors.orangeAccent)),
                  ),
                Center(
                  child: GestureDetector(
                    onTap: _changePhoto,
                    child: CircleAvatar(
                      radius: 54,
                      backgroundColor: const Color(0xFF332A16),
                      backgroundImage: _photo == null || _photo!.isEmpty
                          ? null : NetworkImage(_photo!),
                      child: _photo == null || _photo!.isEmpty
                          ? const Icon(Icons.add_a_photo, size: 38, color: Color(0xFFD4AF37))
                          : null,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                const Center(child: Text('Tap photo to change it', style: TextStyle(color: Colors.white60))),
                const SizedBox(height: 24),
                TextField(
                  controller: _name,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Display name',
                    prefixIcon: Icon(Icons.person_outline),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.alternate_email, color: Color(0xFFD4AF37)),
                  title: const Text('Username'),
                  subtitle: Text('@${widget.myName}'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.email_outlined, color: Color(0xFFD4AF37)),
                  title: const Text('Email'),
                  subtitle: Text(_user?.email ?? 'Not linked'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Link phone number',
                    hintText: '+971501234567',
                    helperText: 'Include your country code. We will verify it by SMS.',
                    prefixIcon: Icon(Icons.phone, color: Color(0xFFD4AF37)),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                if (_verificationId != null) ...[
                  TextField(
                    controller: _otpController,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'SMS verification code',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _phoneBusy ? null : (_verificationId == null ? _sendPhoneOtp : _verifyAndLinkPhone),
                    child: Text(_phoneBusy ? 'PLEASE WAIT…' : (_verificationId == null ? 'SEND SMS CODE' : 'VERIFY & LINK PHONE')),
                  ),
                ),
                if (_phoneMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 8),
                    child: Text(_phoneMessage, style: const TextStyle(color: Colors.orangeAccent)),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Allow people to find me by phone'),
                  value: _discoverable,
                  onChanged: (value) => setState(() => _discoverable = value),
                  activeThumbColor: const Color(0xFFD4AF37),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'SAVING…' : 'SAVE PROFILE'),
                ),
              ],
            ),
    );
  }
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
class StatusViewer extends StatelessWidget {
  final Map<String, dynamic> data;
  const StatusViewer({super.key, required this.data});

  Future<void> _messagePoster(BuildContext context) async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please sign in to message this person.')),
      );
      return;
    }
    final ownerUid = (data['ownerUid'] ?? '').toString();
    if (ownerUid.isNotEmpty && ownerUid == me.uid) return;

    try {
      var username = (data['owner'] ?? '').toString().trim();
      if (ownerUid.isNotEmpty) {
        final profile = await FirebaseFirestore.instance
            .collection('publicProfiles').doc(ownerUid).get();
        final verifiedUsername = profile.data()?['username']?.toString().trim();
        if (verifiedUsername != null && verifiedUsername.isNotEmpty) {
          username = verifiedUsername;
        }
      }
      if (username.isEmpty) {
        throw StateError('This status owner has no available chat username.');
      }
      final myName = await resolveCurrentUsername();
      if (!context.mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChatScreen(myName: myName, otherName: username,
          otherUid: ownerUid.isEmpty ? null : ownerUid),
      ));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open chat: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = data['type'] == 'image';
    final me = FirebaseAuth.instance.currentUser;
    final ownerUid = (data['ownerUid'] ?? '').toString();
    final isMine = (ownerUid.isNotEmpty && ownerUid == me?.uid) ||
        (ownerUid.isEmpty && (data['owner'] ?? '') == me?.displayName);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text((data['displayName'] ?? 'Status').toString()),
      ),
      body: Center(
        child: image
            ? InteractiveViewer(child: Image.network(
                (data['mediaUrl'] ?? '').toString(), fit: BoxFit.contain))
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Text((data['text'] ?? '').toString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 26)),
              ),
      ),
      bottomNavigationBar: isMine
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: ElevatedButton.icon(
                  onPressed: () => _messagePoster(context),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Message'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD4AF37),
                    foregroundColor: Colors.black,
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
            ),
    );
  }
}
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
  final TextEditingController _inCallMsgController = TextEditingController();
  bool _showInCallChat = false;
  bool _inCallChatLoading = false;
  bool _sendingInCallMessage = false;
  String? _inCallChatId;
  String? _inCallOtherUid;
  String? _inCallChatError;

  @override
  void initState() {
    super.initState();
    // Keep the display awake while the user is actively on a call.
    unawaited(WakelockPlus.enable().catchError((Object e) {
      debugPrint('Could not keep call screen awake: $e');
    }));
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
  Future<void> _openInCallChat() async {
    if (_showInCallChat) {
      if (mounted) setState(() => _showInCallChat = false);
      return;
    }
    if (_inCallChatId != null) {
      if (mounted) setState(() => _showInCallChat = true);
      return;
    }
    if (mounted) setState(() { _inCallChatLoading = true; _inCallChatError = null; });
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final call = await FirebaseFirestore.instance.collection('calls').doc(widget.callId).get();
      final data = call.data();
      if (!call.exists || data == null) throw StateError('Call details are unavailable.');
      final callerUid = (data['callerUid'] ?? '').toString();
      final calleeUid = (data['calleeUid'] ?? '').toString();
      if (me.uid != callerUid && me.uid != calleeUid) {
        throw StateError('You are not a participant in this call.');
      }
      final otherUid = me.uid == callerUid ? calleeUid : callerUid;
      if (otherUid.isEmpty || otherUid == me.uid) throw StateError('The other caller account could not be identified.');
      final ownUsername = await resolveCurrentUsername();
      final otherUsername = (me.uid == callerUid
          ? data['calleeUsername'] : data['callerUsername'])
          ?.toString().trim().toLowerCase();
      final chatOtherUsername = (otherUsername == null || otherUsername.isEmpty)
          ? widget.otherName.trim().toLowerCase() : otherUsername;
      final pairs = <MapEntry<String, String>>[
        MapEntry(ownUsername, me.uid),
        MapEntry(chatOtherUsername, otherUid),
      ]..sort((a, b) => a.key.compareTo(b.key));
      final chatId = '${pairs[0].key}_${pairs[1].key}';
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({
        'participants': pairs.map((p) => p.key).toList(),
        'participantUids': pairs.map((p) => p.value).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) setState(() {
        _inCallChatId = chatId;
        _inCallOtherUid = otherUid;
        _showInCallChat = true;
      });
    } catch (e) {
      if (mounted) setState(() => _inCallChatError = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _inCallChatLoading = false);
    }
  }

  Future<void> _sendInCallMessage() async {
    final text = _inCallMsgController.text.trim();
    if (text.isEmpty || _sendingInCallMessage || _inCallChatId == null || _inCallOtherUid == null) return;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) return;
    setState(() => _sendingInCallMessage = true);
    try {
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(_inCallChatId);
      await chatRef.collection('messages').add({
        'from': widget.myName,
        'to': widget.otherName,
        'senderUid': me.uid,
        'recipientUid': _inCallOtherUid,
        'type': 'text',
        'text': text,
        'url': '',
        'createdAt': FieldValue.serverTimestamp(),
      });
      await chatRef.set({
        'lastMessage': text,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) _inCallMsgController.clear();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Message not sent: $e')),
      );
    } finally {
      if (mounted) setState(() => _sendingInCallMessage = false);
    }
  }

  Widget _buildInCallChatPanel() {
    final user = FirebaseAuth.instance.currentUser;
    if (_inCallChatError != null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFF171717), borderRadius: BorderRadius.circular(16)),
        child: Text(_inCallChatError!, style: const TextStyle(color: Colors.white)),
      );
    }
    if (_inCallChatId == null || user == null) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
    }
    final stream = FirebaseFirestore.instance.collection('chats').doc(_inCallChatId)
        .collection('messages').orderBy('createdAt').snapshots();
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF171717),
        border: Border.all(color: const Color(0xFF80651F)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(children: [
            const Icon(Icons.chat_bubble_outline, color: Color(0xFFD4AF37), size: 18),
            const SizedBox(width: 8),
            const Expanded(child: Text('In-call messages', style: TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold))),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _showInCallChat = false),
              icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white),
            ),
          ]),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: stream,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Center(child: Text('Could not load messages: ${snapshot.error}', style: const TextStyle(color: Colors.white70, fontSize: 12)));
              if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) return const Center(child: Text('Say hello while you talk.', style: TextStyle(color: Colors.white54)));
              return ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                itemCount: docs.length,
                itemBuilder: (context, index) {
                  final data = docs[index].data() as Map<String, dynamic>;
                  final mine = data['senderUid'] == user.uid;
                  final created = data['createdAt'];
                  final time = created is Timestamp
                      ? TimeOfDay.fromDateTime(created.toDate()).format(context)
                      : 'Sending…';
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 250),
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: mine ? const Color(0xFF493A16) : const Color(0xFF292929),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Align(alignment: Alignment.centerLeft, child: Text((data['text'] ?? '').toString(), style: const TextStyle(color: Colors.white))),
                        Text(time, style: const TextStyle(color: Colors.white54, fontSize: 10)),
                      ]),
                    ),
                  );
                },
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(children: [
            Expanded(child: TextField(
              controller: _inCallMsgController,
              style: const TextStyle(color: Colors.white),
              minLines: 1,
              maxLines: 2,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendInCallMessage(),
              decoration: InputDecoration(
                hintText: 'Message…',
                hintStyle: const TextStyle(color: Colors.white54),
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF292929),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
              ),
            )),
            IconButton(
              onPressed: _sendingInCallMessage ? null : _sendInCallMessage,
              icon: _sendingInCallMessage
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFD4AF37)))
                  : const Icon(Icons.send, color: Color(0xFFD4AF37)),
            ),
          ]),
        ),
      ]),
    );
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
    unawaited(WakelockPlus.disable().catchError((Object e) {
      debugPrint('Could not release call screen wakelock: $e');
    }));
    _callTimeout?.cancel();
    _callSub?.cancel(); _candSub?.cancel();
    _pc?.close(); _localStream?.dispose(); _local.dispose(); _remote.dispose();
    _inCallMsgController.dispose();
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
            if (_showInCallChat)
              Positioned(
                left: 12, right: 12, bottom: 104, height: 260,
                child: _buildInCallChatPanel(),
              ),
            Positioned(bottom: 30, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              FloatingActionButton(
                heroTag: 'in_call_chat_${widget.callId}',
                backgroundColor: _showInCallChat ? const Color(0xFFD4AF37) : Colors.grey.shade800,
                onPressed: _inCallChatLoading ? null : _openInCallChat,
                child: _inCallChatLoading
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                    : Icon(_showInCallChat ? Icons.chat : Icons.chat_bubble_outline, color: _showInCallChat ? Colors.black : Colors.white),
              ),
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
).hasMatch(query)) {
      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('findContactsOnHamzaJani');
      final response = await callable.call({'phoneNumbers': [phoneDigits]});
      final payload = response.data;
      final rawMatches = payload is Map ? payload['matches'] : null;
      if (rawMatches is List) {
        return rawMatches.whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) => (item['uid'] ?? '').toString() != currentUid)
            .toList();
      }
      return [];
    }

    // Search public display names through a bounded, authenticated callable.
    // This avoids exposing or listing the full publicProfiles collection.
    if (query.length >= 3) {
      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('searchUsersByDisplayName');
      final response = await callable.call({'query': query});
      final payload = response.data;
      final rawMatches = payload is Map ? payload['profiles'] : null;
      if (rawMatches is List) {
        final serverMatches = rawMatches.whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) => (item['uid'] ?? '').toString() != currentUid)
            .toList();
        if (serverMatches.isNotEmpty) return serverMatches;
      }
    }

    // Also include names from already-matched phonebook contacts.
    final found = _matchedContacts.where((profile) {
      final uid = (profile['uid'] ?? '').toString();
      if (uid.isEmpty || uid == currentUid) return false;
      final localName = (_contactNamesByUid[uid] ?? '').toLowerCase();
      final displayName = (profile['displayName'] ?? '').toString().toLowerCase();
      final username = (profile['username'] ?? '').toString().toLowerCase();
      return localName.contains(query) ||
          displayName.contains(query) ||
          username.contains(query);
    }).toList();

    return found
      ..sort((a, b) => (a['username'] ?? '').toString().compareTo(
        (b['username'] ?? '').toString()));
  }

  Future<void> _saveEmailSearchResult(Map<String, dynamic> person) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Please sign in again.');
    if (!user.emailVerified) {
      throw StateError('Verify your email before adding contacts.');
    }
    final uid = (person['uid'] ?? '').toString();
    final username = (person['username'] ?? '').toString().trim().toLowerCase();
    final searchTerm = _search.trim().toLowerCase();
    final isEmailSearch = searchTerm.contains('@');
    if (uid.isEmpty || uid == user.uid || username.isEmpty) {
      throw StateError('This account does not have a complete public profile yet.');
    }
    await FirebaseFirestore.instance
        .collection('savedContacts').doc(user.uid).collection('contacts')
        .doc(uid).set({
      'contactType': isEmailSearch ? 'email' : 'username',
      if (isEmailSearch) 'email': searchTerm,
      'uid': uid,
      'username': username,
      'name': (person['displayName'] ?? username).toString(),
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Widget _publicProfileSearchList() {
    final query = _search.trim().toLowerCase();
    // Reuse one request for the current address. Recreating the Future during
    // unrelated widget rebuilds can restart the lookup and keep the spinner up.
    if (_emailSearchFuture == null || _emailSearchValue != query) {
      _emailSearchValue = query;
      _emailSearchFuture = _searchPublicProfiles();
    }
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _emailSearchFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          final error = snapshot.error;
          final message = error is FirebaseFunctionsException
              ? (error.message ?? 'Email search is temporarily unavailable.')
              : error is FirebaseException
                  ? (error.message ?? 'Email search is temporarily unavailable.')
                  : error.toString().replaceFirst('Bad state: ', '');
          return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(message, textAlign: TextAlign.center),
          ));
        }
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final people = snapshot.data!;
        if (people.isEmpty) return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No matching account found. Search by username, display name from your saved contacts, email, or phone number.', textAlign: TextAlign.center)));
        return ListView.builder(
          itemCount: people.length,
          itemBuilder: (context, index) {
            final person = people[index];
            final username = (person['username'] ?? '').toString();
            final uid = (person['uid'] ?? '').toString();
            final storedDisplayName = (person['displayName'] ?? '').toString().trim();
            final displayName = storedDisplayName.isNotEmpty && storedDisplayName != uid
                ? storedDisplayName : username;
            final fallbackOnline = person['online'] == true;
            final photoUrl = (person['photoUrl'] ?? '').toString().trim();
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: const Color(0xFF332A16),
                backgroundImage: photoUrl.startsWith('https://') ? NetworkImage(photoUrl) : null,
                child: photoUrl.startsWith('https://') ? null : Text(
                  displayName.isNotEmpty ? displayName[0].toUpperCase() : '?',
                  style: const TextStyle(color: Color(0xFFD4AF37))),
              ),
              title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: uid.isEmpty ? null : FirebaseFirestore.instance
                    .collection('publicProfiles').doc(uid).snapshots(),
                builder: (context, statusSnapshot) {
                  final data = statusSnapshot.data?.data();
                  final lastSeen = data?['lastSeen'];
                  final liveOnline = data != null && data['online'] == true &&
                      lastSeen is Timestamp &&
                      DateTime.now().difference(lastSeen.toDate()) <= const Duration(minutes: 2);
                  final online = data == null || statusSnapshot.hasError
                      ? fallbackOnline : liveOnline;
                  return Text('User ID: @$username • ${online ? 'Online' : 'Offline'}',
                    style: TextStyle(color: online ? const Color(0xFFD4AF37) : Colors.grey));
                },
              ),
              onTap: username.isEmpty || uid.isEmpty ? null : () async {
                try {
                  final ownUsername = await resolveCurrentUsername();
                  await _saveEmailSearchResult(person);
                  if (!mounted) return;
                  await Navigator.push(context, MaterialPageRoute(
                    builder: (_) => ChatScreen(myName: ownUsername, otherName: username, otherUid: uid),
                  ));
                } catch (e) {
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not open chat: $e')),
                  );
                }
              },
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Add contact',
                  icon: const Icon(Icons.person_add_alt_1, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Contact added. You can now message or call this person.')),
                      );
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not add contact: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Message',
                  icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      final myUsername = await resolveCurrentUsername();
                      if (!mounted) return;
                      await Navigator.push(context, MaterialPageRoute(
                        builder: (_) => ChatScreen(myName: myUsername, otherName: username, otherUid: uid),
                      ));
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not open chat: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Voice call',
                  icon: const Icon(Icons.call, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) await _startCall(username, false, targetUid: uid);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not start call: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Video call',
                  icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) await _startCall(username, true, targetUid: uid);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not start video call: $e')),
                      );
                    }
                  },
                ),
              ]),
            );
          },
        );
      },
    );
  }

  Widget _usersList() {
    final query = _search.trim().toLowerCase();
    // Email lookup is independent of phonebook permissions and contact sync.
    // Check it before any phone-contact loading/error/permission states.
    if (query.contains('@')) return _publicProfileSearchList();

    if (_contactsLoading) return const Center(child: CircularProgressIndicator());
    if (_contactsPermissionDenied) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.contacts_outlined, size: 48, color: Color(0xFFB8860B)),
          const SizedBox(height: 12),
          const Text('Allow contacts access to see your saved phone numbers and find who uses Hamza Jani.', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: () => FlutterContacts.permissions.openSettings(), child: const Text('OPEN PHONE SETTINGS')),
          TextButton(onPressed: _loadDeviceContacts, child: const Text('TRY AGAIN')),
        ]),
      ));
    }
    if (_contactsError != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Could not load contacts: $_contactsError', textAlign: TextAlign.center),
        TextButton(onPressed: _loadDeviceContacts, child: const Text('RETRY')),
      ])));
    }
    final digitsQuery = query.replaceAll(RegExp(r'[^0-9]'), '');
    final contacts = _savedPhoneContacts.where((contact) {
      final name = (contact['name'] ?? '').toString().toLowerCase();
      final number = (contact['phoneNumber'] ?? '').toString().toLowerCase();
      final digits = (contact['phoneSearch'] ?? '').toString();
      return query.isEmpty || name.contains(query) || number.contains(query) ||
          (digitsQuery.isNotEmpty && digits.contains(digitsQuery));
    }).toList();
    final profilesByPhone = <String, Map<String, dynamic>>{
      for (final profile in _matchedContacts)
        if ((profile['matchedPhone'] ?? '').toString().isNotEmpty)
          (profile['matchedPhone'] ?? '').toString(): profile,
    };
    return Column(children: [
      Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: _loadDeviceContacts, icon: const Icon(Icons.refresh), label: const Text('Refresh phone contacts'))),
      Expanded(child: contacts.isEmpty
          ? Center(child: Text(_savedPhoneContacts.isEmpty ? 'No saved phone numbers found on this phone.' : 'No matching saved contacts found.'))
          : ListView.builder(
              itemCount: contacts.length,
              itemBuilder: (context, index) {
                final contact = contacts[index];
                final phone = (contact['phoneSearch'] ?? '').toString();
                final localName = (contact['name'] ?? phone).toString();
                final profile = profilesByPhone[phone];
                final isUser = profile != null;
                final username = (profile?['username'] ?? '').toString();
                final matchedUid = (profile?['uid'] ?? '').toString();
                final displayName = (profile?['displayName'] ?? '').toString();
                final online = profile?['online'] == true;
                return ListTile(
                  leading: CircleAvatar(backgroundColor: const Color(0xFF332A16), child: Text(localName.isNotEmpty ? localName[0].toUpperCase() : '?', style: const TextStyle(color: Color(0xFFD4AF37)))),
                  title: Text(localName, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(isUser
                      ? 'Hamza Jani user${displayName.isNotEmpty ? ' • $displayName' : ''} • ${online ? 'Online' : 'Offline'}'
                      : (contact['phoneNumber'] ?? '').toString() + ' • Not on Hamza Jani',
                    style: TextStyle(color: isUser ? const Color(0xFFD4AF37) : Colors.grey)),
                  onTap: isUser && username.isNotEmpty && matchedUid.isNotEmpty ? () async {
                    try {
                      final ownUsername = await resolveCurrentUsername();
                      if (!context.mounted) return;
                      await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                        ChatScreen(myName: ownUsername, otherName: username, otherUid: matchedUid)));
                    } catch (e) {
                      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not open chat: $e')));
                    }
                  } : null,
                  trailing: isUser ? Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: 'Message', icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)), onPressed: username.isEmpty ? null : () async {
                      try {
                        final ownUsername = await resolveCurrentUsername();
                        if (!context.mounted) return;
                        await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                          ChatScreen(myName: ownUsername, otherName: username, otherUid: matchedUid)));
                      } catch (e) {
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Could not open chat: $e')));
                      }
                    }),
                    IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call, color: Color(0xFFD4AF37)), onPressed: username.isEmpty ? null : () => _startCall(username, false)),
                  ]) : const Icon(Icons.person_outline, color: Colors.grey),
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
          if (_chatFilter == 'Archived' && data['archived'] != true) return false;
          if (_chatFilter != 'Archived' && data['archived'] == true) return false;
          if (_chatFilter == 'Groups' && data['isGroup'] != true) return false;
          if (_chatFilter == 'Favorites' && data['isFavorite'] != true) return false;
          if (_chatFilter == 'Unread' && ((data['unreadCount'] is num ? data['unreadCount'] as num : 0) <= 0)) return false;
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
          final unread = (data['unreadCount'] is num ? data['unreadCount'] as num : 0).toInt();
          final preview = (data['lastMessage'] ?? 'Tap to open chat').toString();
          final updated = data['updatedAt'] as Timestamp?;
          final time = updated == null ? '' : TimeOfDay.fromDateTime(updated.toDate()).format(context);
          final otherUid = uids.firstWhere((value) => value != uid, orElse: () => '');
          return Column(children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              minVerticalPadding: 8,
              leading: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future: otherUid.isEmpty ? null : FirebaseFirestore.instance.collection('publicProfiles').doc(otherUid).get(),
                builder: (context, profile) {
                  final p = profile.data?.data() ?? <String, dynamic>{};
                  final photo = (p['photoURL'] ?? p['photoUrl'] ?? p['avatarUrl'] ?? '').toString();
                  return CircleAvatar(
                    radius: 29,
                    backgroundColor: const Color(0xFF332A16),
                    backgroundImage: photo.startsWith('http') ? NetworkImage(photo) : null,
                    child: photo.startsWith('http') ? null : Text(other.isNotEmpty ? other[0].toUpperCase() : '?',
                      style: const TextStyle(color: Color(0xFFD4AF37), fontSize: 21, fontWeight: FontWeight.bold)),
                  );
                },
              ),
              title: Row(children: [
                Expanded(child: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  future: otherUid.isEmpty ? null : FirebaseFirestore.instance.collection('publicProfiles').doc(otherUid).get(),
                  builder: (context, profile) {
                    final p = profile.data?.data() ?? <String, dynamic>{};
                    final displayName = (p['displayName'] ?? '').toString().trim();
                    final safeName = displayName.isNotEmpty && displayName != otherUid
                        ? displayName : other;
                    return Text(safeName, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white, fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600, fontSize: 16));
                  },
                )),
                if (time.isNotEmpty) Text(time, style: TextStyle(color: unread > 0 ? const Color(0xFF25D366) : Colors.white54, fontSize: 12)),
              ]),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Row(children: [
                  Expanded(child: Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: unread > 0 ? Colors.white70 : Colors.white54, fontSize: 14))),
                  if (unread > 0) Container(
                    padding: const EdgeInsets.all(5),
                    decoration: const BoxDecoration(color: Color(0xFF25D366), shape: BoxShape.circle),
                    child: Text('$unread', style: const TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ]),
              ),
              onTap: () async {
                try {
                  final me = FirebaseAuth.instance.currentUser;
                  if (me == null) throw StateError('Please sign in again.');
                  final ownUsername = await resolveCurrentUsername();
                  if (otherUid.isEmpty) throw StateError('This chat has no linked user account. Search and add this user again.');
                  if (!context.mounted) return;
                  await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                    ChatScreen(myName: ownUsername, otherName: other, otherUid: otherUid)));
                } catch (e) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not open chat: $e')));
                }
              },
            ),
            const Divider(height: 1, indent: 88, endIndent: 14, color: Color(0xFF252525)),
          ]);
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

  Future<String> _resolveSavedContactUid(String username) async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    final normalized = username.trim().toLowerCase();
    Map<String, dynamic>? localMatch;
    for (final profile in _matchedContacts) {
      if ((profile['username'] ?? '').toString().trim().toLowerCase() == normalized &&
          (profile['uid'] ?? '').toString().isNotEmpty) {
        localMatch = profile;
        break;
      }
    }
    if (localMatch != null) return localMatch['uid'].toString();

    final saved = await FirebaseFirestore.instance
        .collection('savedContacts').doc(me.uid).collection('contacts')
        .where('username', isEqualTo: normalized).limit(1).get();
    if (saved.docs.isEmpty) {
      throw StateError('Add this person by email or refresh your phone contacts first.');
    }
    final uid = (saved.docs.first.data()['uid'] ?? '').toString();
    if (uid.isEmpty || uid == me.uid) {
      throw StateError('This saved contact has no valid account identity.');
    }
    return uid;
  }

  Future<void> _startCall(String other, bool isVideo, {String? targetUid}) async {
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final ownUsername = await resolveCurrentUsername();
      final otherUid = targetUid?.trim().isNotEmpty == true
          ? targetUid!.trim()
          : await _resolveSavedContactUid(other);
      if (otherUid == me.uid) throw StateError('You cannot call your own account.');
      final callId = '${ownUsername}_to_${other}_${DateTime.now().millisecondsSinceEpoch}';
      await FirebaseFirestore.instance.collection('calls').doc(callId).set({
        'caller': ownUsername,
        'callee': other,
        'callerUsername': ownUsername,
        'calleeUsername': other.trim().toLowerCase(),
        'participants': [ownUsername, other],
        'callerUid': me.uid,
        'calleeUid': otherUid,
        'participantUids': [me.uid, otherUid],
        'isVideo': isVideo,
        'status': 'calling',
        'createdAt': FieldValue.serverTimestamp(),
      });
      unawaited(playOutgoingRingback());
      if (!mounted) { await stopRingtone(); return; }
      await Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(
        callId: callId, myName: ownUsername, otherName: other.trim().toLowerCase(),
        isCaller: true, isVideo: isVideo,
      )));
    } catch (e) {
      await stopRingtone();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start call: $e')),
      );
    }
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
  final String myName; final String otherName; final String? otherUid;
  const ChatScreen({super.key, required this.myName, required this.otherName, this.otherUid});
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
  bool _chatReady = false;
  bool _sendingText = false;
  String? _chatSetupError;
  bool _isRecordingVoice = false;
  bool _voicePaused = false;
  String? _playingVoiceId;
  Map<String, dynamic>? _replyTo;
  String? _replyToId;
  late final Future<String> _otherUidFuture;
  Timer? _presenceRefreshTimer;

  @override
  void initState() {
    super.initState();
    _otherUidFuture = _resolveOtherUid();
    _presenceRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    _voiceCompleteSubscription = _voicePlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() { _playingVoiceId = null; _voicePaused = false; });
    });
    // Create/upgrade the parent chat before subscribing to its messages.
    // Firestore rules require participant UIDs on the parent document.
    unawaited(_ensureChatReady());
  }

  Future<void> _ensureChatReady() async {
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      // Keep participant order identical on both devices for this chat ID.
      final ordered = <MapEntry<String, String>>[
        MapEntry(widget.myName.trim().toLowerCase(), me.uid),
        MapEntry(widget.otherName.trim().toLowerCase(), otherUid),
      ]..sort((a, b) => a.key.compareTo(b.key));
      await FirebaseFirestore.instance.collection('chats').doc(chatId).set({
        'participants': ordered.map((entry) => entry.key).toList(),
        'participantUids': ordered.map((entry) => entry.value).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) {
        setState(() {
          _chatReady = true;
          _chatSetupError = null;
        });
      }
    } catch (e) {
      debugPrint('Chat setup failed for $chatId: $e');
      if (mounted) {
        setState(() {
          _chatReady = false;
          _chatSetupError = e.toString().replaceFirst('Bad state: ', '');
        });
      }
    }
  }

  @override
  void dispose() {
    _presenceRefreshTimer?.cancel();
    _msgCtrl.dispose();
    _voiceCompleteSubscription.cancel();
    unawaited(_voicePlayer.dispose());
    unawaited(_voiceRecorder.dispose());
    super.dispose();
  }

  Future<void> _notifyNewMessage(String targetChatId, String messageId) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final firebaseIdToken = await user.getIdToken();
      if (firebaseIdToken == null || firebaseIdToken.isEmpty) return;

      final response = await http.post(
        Uri.parse('https://sqbbyxeocapubkjhtojj.supabase.co/functions/v1/swift-service'),
        headers: {
          'Authorization': 'Bearer $firebaseIdToken',
          'apikey': 'sb_publishable_FzcCZURrUIy0CifPCJgp1w_I45k2CMP',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'chatId': targetChatId,
          'messageId': messageId,
        }),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint('Push notification request failed (${response.statusCode}): ${response.body}');
      }
    } catch (e) {
      // The message is already saved; a notification failure must not undo sending.
      debugPrint('Push notification request error: $e');
    }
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
        'lastMessage': 'Voice message',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final messageRef = await chatRef.collection('messages').add({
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
      await _notifyNewMessage(chatId, messageRef.id);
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
    final directUid = widget.otherUid?.trim() ?? '';
    if (directUid.isNotEmpty) {
      if (directUid == me.uid) throw StateError('You cannot chat with your own account.');
      return directUid;
    }
    // For phonebook contacts, resolve through this user's saved contacts.
    final saved = await FirebaseFirestore.instance
        .collection('savedContacts').doc(me.uid).collection('contacts')
        .where('username', isEqualTo: widget.otherName.trim().toLowerCase())
        .limit(1).get();
    if (saved.docs.isEmpty) {
      throw StateError('This person is not in your saved contacts. Add them by email first.');
    }
    final otherUid = (saved.docs.first.data()['uid'] ?? '').toString();
    if (otherUid.isEmpty || otherUid == me.uid) {
      throw StateError('This saved contact has no valid account identity.');
    }
    return otherUid;
  }

  Future<void> _startChatCall(bool isVideo) async {
    final callId = '${widget.myName}_to_${widget.otherName}_${DateTime.now().millisecondsSinceEpoch}';
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      if (otherUid == me.uid) throw StateError('You cannot call your own account.');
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
    if (t.isEmpty || _sendingText || !_chatReady) return;
    setState(() => _sendingText = true);
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      final chatRef=FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({'lastMessage':t,'lastSender':widget.myName,'lastSenderUid':me.uid,'updatedAt':FieldValue.serverTimestamp()},SetOptions(merge:true));
      final messageRef = await chatRef.collection('messages').add({'from':widget.myName,'to':widget.otherName,'senderUid':me.uid,'recipientUid':otherUid,'type':'text','text':t,'url':'','createdAt':FieldValue.serverTimestamp(),if (_replyTo != null) 'replyTo': _replyTo,'replyToId': _replyToId});
      await _notifyNewMessage(chatId, messageRef.id);
      if(mounted) setState(() { _msgCtrl.clear(); _replyTo = null; _replyToId = null; });
    } catch (e) {
      debugPrint('Message send failed for $chatId: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Message not sent: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingText = false);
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
      final orderedForwardParticipants = <MapEntry<String, String>>[
        MapEntry(widget.myName.trim().toLowerCase(), me.uid),
        MapEntry(target.trim().toLowerCase(), recipient.id),
      ]..sort((a, b) => a.key.compareTo(b.key));
      await destination.set({
        'participants': orderedForwardParticipants.map((entry) => entry.key).toList(),
        'participantUids': orderedForwardParticipants.map((entry) => entry.value).toList(),
        'lastMessage': type == 'text' ? (data['text'] ?? '') : 'Forwarded ${type}',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final forwardedRef = await destination.collection('messages').add({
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
      await _notifyNewMessage(destinationId, forwardedRef.id);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Message forwarded.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Forward failed: $e')));
    }
  }

  String _formatMessageTime(dynamic value) {
    if (value is Timestamp) {
      final local = value.toDate().toLocal();
      final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final minute = local.minute.toString().padLeft(2, '0');
      final period = local.hour < 12 ? 'AM' : 'PM';
      return '$hour:$minute $period';
    }
    if (value is DateTime) {
      final local = value.toLocal();
      final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final minute = local.minute.toString().padLeft(2, '0');
      return '$hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
    }
    return 'Sending…';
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
        'lastMessage': label,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final messageRef = await chatRef.collection('messages').add({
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
      await _notifyNewMessage(chatId, messageRef.id);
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
      backgroundColor: const Color(0xFF101010),
      appBar: AppBar(
        title: FutureBuilder<String>(
          future: _otherUidFuture,
          builder: (context, uidSnapshot) {
            if (!uidSnapshot.hasData) return Text(widget.otherName);
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance.collection('publicProfiles')
                  .doc(uidSnapshot.data!).snapshots(),
              builder: (context, profileSnapshot) {
                final profile = profileSnapshot.data?.data();
                final lastSeen = profile?['lastSeen'];
                final online = profile != null && profile['online'] == true &&
                    lastSeen is Timestamp &&
                    DateTime.now().difference(lastSeen.toDate()) <= const Duration(minutes: 2);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      ((profile?['displayName'] ?? '').toString().trim().isNotEmpty &&
                              (profile?['displayName'] ?? '').toString().trim() != uidSnapshot.data)
                          ? (profile?['displayName'] ?? widget.otherName).toString()
                          : widget.otherName,
                      style: const TextStyle(fontSize: 18),
                    ),
                    Text(online ? 'Online' : 'Offline',
                      style: TextStyle(fontSize: 11, color: online ? const Color(0xFFD4AF37) : Colors.white54)),
                  ],
                );
              },
            );
          },
        ),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
        actions: [
          IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call), onPressed: () => _startChatCall(false)),
          IconButton(tooltip: 'Video call', icon: const Icon(Icons.videocam), onPressed: () => _startChatCall(true)),
        ],
      ),
      body: ColoredBox(
        color: const Color(0xFF101010),
        child: Column(
        children: [
          if (_uploading) const LinearProgressIndicator(color: Color(0xFFD4AF37)),
          Expanded(
            child: !_chatReady
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_chatSetupError == null)
                            const CircularProgressIndicator(color: Color(0xFFD4AF37))
                          else
                            const Icon(Icons.cloud_off, color: Colors.orangeAccent, size: 36),
                          const SizedBox(height: 12),
                          Text(
                            _chatSetupError == null
                                ? 'Preparing your secure chat…'
                                : 'Could not prepare this chat: $_chatSetupError',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70),
                          ),
                          if (_chatSetupError != null)
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  _chatReady = false;
                                  _chatSetupError = null;
                                });
                                unawaited(_ensureChatReady());
                              },
                              child: const Text('TRY AGAIN'),
                            ),
                        ],
                      ),
                    ),
                  )
                : StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('chats').doc(chatId).collection('messages').snapshots(),
              builder: (c, s) {
                if (s.hasError) return Center(child: Padding(padding: const EdgeInsets.all(20), child: Text('Cannot load messages from Firebase: ${s.error}', textAlign: TextAlign.center)));
                if (s.connectionState == ConnectionState.waiting && !s.hasData) {
                  return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
                }
                if (!s.hasData) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Messages are not available yet. Check your connection and try again.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70)),
                    ),
                  );
                }
                final msgs = List<QueryDocumentSnapshot>.from(s.data!.docs)
                  ..sort((a, b) {
                    final aData = a.data() as Map<String, dynamic>;
                    final bData = b.data() as Map<String, dynamic>;
                    final aValue = aData['createdAt'];
                    final bValue = bData['createdAt'];
                    final aTime = aValue is Timestamp ? aValue : null;
                    final bTime = bValue is Timestamp ? bValue : null;
                    if (aTime == null && bTime == null) return 0;
                    if (aTime == null) return -1;
                    if (bTime == null) return 1;
                    return aTime.compareTo(bTime);
                  });
                if (msgs.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.chat_bubble_outline, color: Color(0xFFD4AF37), size: 42),
                          SizedBox(height: 12),
                          Text('No messages yet', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                          SizedBox(height: 6),
                          Text('Send a message to start this conversation.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                        ],
                      ),
                    ),
                  );
                }
                for (final message in msgs) { unawaited(_markMessageRead(message)); }
                return ColoredBox(
                  color: const Color(0xFF101010),
                  child: ListView.builder(
                  itemCount: msgs.length,
                  itemBuilder: (c, i) {
                    final message = msgs[i];
                    try {
                      final raw = message.data();
                      if (raw is! Map) {
                        return const ListTile(
                          title: Text('Unsupported message format', style: TextStyle(color: Colors.white70)),
                        );
                      }
                      final data = Map<String, dynamic>.from(raw);
                      final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
                      final senderUid = (data['senderUid'] ?? '').toString();
                      final mine = senderUid.isNotEmpty
                          ? senderUid == currentUid
                          : (data['from'] ?? '').toString().trim().toLowerCase() == widget.myName.trim().toLowerCase();
                      final type = (data['type'] ?? 'text').toString().toLowerCase();
                      final replyRaw = data['replyTo'];
                      final reply = replyRaw is Map ? Map<String, dynamic>.from(replyRaw) : null;
                      final textValue = (data['text'] ?? '').toString();
                      final url = (data['url'] ?? '').toString();
                      final fileName = (data['fileName'] ?? '').toString();
                      final children = <Widget>[];
                      if (reply != null) {
                        children.add(Container(
                          margin: const EdgeInsets.only(bottom: 5),
                          padding: const EdgeInsets.all(6),
                          decoration: const BoxDecoration(
                            color: Colors.black26,
                            border: Border(left: BorderSide(color: Color(0xFFD4AF37), width: 3)),
                          ),
                          child: Text(
                            'Reply to ${(reply['from'] ?? 'message').toString()}: ${(reply['text'] ?? '').toString()}',
                            style: const TextStyle(fontSize: 11, color: Colors.white70),
                          ),
                        ));
                      }
                      if (type == 'text') {
                        children.add(Text(textValue, style: const TextStyle(color: Colors.white, fontSize: 15)));
                      } else if (type == 'image') {
                        children.add(ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: url.isEmpty
                              ? const Text('Image unavailable', style: TextStyle(color: Colors.white70))
                              : Image.network(url, width: 200, errorBuilder: (_, __, ___) =>
                                  const Text('Image could not be loaded', style: TextStyle(color: Colors.white70))),
                        ));
                      } else if (type == 'video') {
                        children.add(Text('🎥 Video: $fileName\n$url', style: const TextStyle(fontSize: 12, color: Colors.white)));
                      } else if (type == 'voice') {
                        children.add(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                _playingVoiceId == message.id && !_voicePaused
                                    ? Icons.pause_circle_filled
                                    : Icons.play_circle_fill,
                                color: const Color(0xFFD4AF37),
                                size: 32,
                              ),
                              onPressed: url.isEmpty ? null : () => _toggleVoicePlayback(message.id, url),
                            ),
                            const Text('Voice message', style: TextStyle(color: Colors.white)),
                          ],
                        ));
                      } else {
                        children.add(Text('Unsupported message type: $type',
                            style: const TextStyle(color: Colors.white70)));
                      }
                      children.add(const SizedBox(height: 4));
                      children.add(Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(mine ? 'You' : widget.otherName,
                              style: const TextStyle(fontSize: 10, color: Colors.grey)),
                          const SizedBox(width: 7),
                          Text(_formatMessageTime(data['createdAt']),
                              style: const TextStyle(fontSize: 10, color: Colors.white54)),
                          if (mine && data['readAt'] != null)
                            const Padding(
                              padding: EdgeInsets.only(left: 5),
                              child: Icon(Icons.done_all, size: 13, color: Color(0xFF4FC3F7)),
                            ),
                          if (data['forwarded'] == true)
                            const Padding(
                              padding: EdgeInsets.only(left: 5),
                              child: Text('Forwarded', style: TextStyle(fontSize: 9, color: Colors.white54)),
                            ),
                          if (data['editedAt'] != null)
                            const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: Text('edited', style: TextStyle(fontSize: 9, color: Colors.white54)),
                            ),
                          PopupMenuButton<String>(
                            padding: EdgeInsets.zero,
                            iconSize: 18,
                            onSelected: (action) {
                              if (action == 'reply') _setReply(message);
                              if (action == 'forward') _forwardMessage(message);
                              if (action == 'translate') _translateMessage(message);
                              if (action == 'edit') _editMessage(message);
                              if (action == 'delete') _deleteMessage(message);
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
                      ));
                      return Align(
                        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: mine ? const Color(0xFF332A16) : const Color(0xFF242424),
                            border: Border.all(color: mine ? const Color(0xFFD4AF37) : Colors.white12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: children,
                          ),
                        ),
                      );
                    } catch (e, stack) {
                      debugPrint('Chat message render failed for ${message.id}: $e');
                      debugPrintStack(stackTrace: stack);
                      return Container(
                        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF242424),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.orangeAccent.withValues(alpha: 0.5)),
                        ),
                        child: Text(
                          'Message display error: ${e.toString()}',
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      );
                    }
                  },
                  ),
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
                    TextField(controller: _msgCtrl, enabled: _chatReady && !_isRecordingVoice && !_sendingText, style: const TextStyle(color: Colors.white), decoration: InputDecoration(hintText: _isRecordingVoice ? 'Recording voice message...' : 'Message...', border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)))),
                  ])),
                  const SizedBox(width: 6),
                  CircleAvatar(backgroundColor: const Color(0xFFD4AF37), child: IconButton(icon: Icon(_sendingText ? Icons.hourglass_top : Icons.send, color: Colors.black), onPressed: (_chatReady && !_sendingText) ? _sendText : null)),
                ],
              ),
            ),
          ),
        ],
      ),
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

// ===== PROFILE HUB (WHATSAPP-STYLE "YOU" TAB) =====
class ProfileHubScreen extends StatelessWidget {
  final String myName;
  const ProfileHubScreen({super.key, required this.myName});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final uid = user?.uid;
    final profileStream = uid == null ? null :
        FirebaseFirestore.instance.collection('publicProfiles').doc(uid).snapshots();
    const cardColor = Color(0xFF171717);
    const gold = Color(0xFFD4AF37);

    Widget row(IconData icon, String title, {String? trailing, VoidCallback? onTap, bool external = false}) {
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
        leading: Icon(icon, color: Colors.white, size: 27),
        title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w500)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (trailing != null) Text(trailing, style: const TextStyle(color: Colors.white54, fontSize: 15)),
          Icon(external ? Icons.north_east : Icons.chevron_right, color: Colors.white54, size: 23),
        ]),
        onTap: onTap,
      );
    }

    void comingSoon(String feature) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$feature is not available yet.')),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
          children: [
            Row(children: [
              const Spacer(),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(myName: myName))),
                icon: const Icon(Icons.add_circle_outline, color: Color(0xFF25D366)),
                label: const Text('Account', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  backgroundColor: cardColor, side: const BorderSide(color: Color(0xFF333333)),
                  shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                tooltip: 'Settings',
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(myName: myName))),
                icon: const Icon(Icons.settings, color: Colors.white, size: 29),
                style: IconButton.styleFrom(backgroundColor: cardColor, shape: const CircleBorder(), padding: const EdgeInsets.all(14)),
              ),
            ]),
            const SizedBox(height: 18),
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: profileStream,
              builder: (context, snapshot) {
                final data = snapshot.data?.data() ?? <String, dynamic>{};
                final displayName = (data['displayName'] ?? user?.displayName ?? myName).toString();
                final photo = (data['photoUrl'] ?? user?.photoURL)?.toString();
                final about = (data['about'] ?? 'Hey there! I am using Hamza Jani.').toString();
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Align(alignment: Alignment.centerLeft, child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(28)),
                    child: Text(about, style: const TextStyle(color: Colors.white60, fontSize: 14)),
                  )),
                  const SizedBox(height: 22),
                  Row(children: [
                    CircleAvatar(
                      radius: 49, backgroundColor: const Color(0xFF292929),
                      backgroundImage: photo == null || photo.isEmpty ? null : NetworkImage(photo),
                      child: photo == null || photo.isEmpty ? const Icon(Icons.person, color: Colors.white70, size: 48) : null,
                    ),
                    const SizedBox(width: 20),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(displayName, style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 5),
                      Text('@$myName', style: const TextStyle(color: Colors.white70, fontSize: 16)),
                      if (user?.email != null) Text(user!.email!, style: const TextStyle(color: Colors.white54, fontSize: 13)),
                    ])),
                  ]),
                ]);
              },
            ),
            const SizedBox(height: 26),
            Row(children: [
              Expanded(child: _profileAction(context, 'Edit', Icons.edit_outlined, () =>
                Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(myName: myName))))),
              const SizedBox(width: 12),
              Expanded(child: _profileAction(context, 'Share', Icons.share_outlined, () async {
                final link = 'Hamza Jani profile: @$myName';
                await Clipboard.setData(ClipboardData(text: link));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Profile link copied to clipboard.')),
                );
              })),
            ]),
            const SizedBox(height: 28),
            _profileGroup([row(Icons.workspace_premium_outlined, 'Subscriptions', onTap: () => comingSoon('Subscriptions'), external: true)]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.near_me_outlined, 'Live location', trailing: 'None', onTap: () => comingSoon('Live location')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.devices_outlined, 'Linked devices', trailing: 'None', onTap: () => comingSoon('Linked devices')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.star_border, 'Starred', onTap: () => comingSoon('Starred messages')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.event_outlined, 'Events', onTap: () => comingSoon('Events')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.contact_page_outlined, 'Lists', onTap: () => comingSoon('Lists')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.campaign_outlined, 'Broadcasts', onTap: () => comingSoon('Broadcasts')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([row(Icons.newspaper_outlined, 'What’s new on Hamza Jani', onTap: () => comingSoon('News'), external: true)]),
            const SizedBox(height: 24),
            const Center(child: Text('Settings are available at the top of this screen.', style: TextStyle(color: Colors.white54))),
          ],
        ),
      ),
    );
  }

  Widget _profileGroup(List<Widget> children) => Container(
    decoration: BoxDecoration(color: const Color(0xFF171717), borderRadius: BorderRadius.circular(28)),
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );

  Widget _profileAction(BuildContext context, String label, IconData icon, VoidCallback onTap) =>
    OutlinedButton.icon(
      onPressed: onTap, icon: Icon(icon, color: Colors.white), label: Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      style: OutlinedButton.styleFrom(
        backgroundColor: const Color(0xFF171717), side: BorderSide.none,
        shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(vertical: 15),
      ),
    );
}

// ===== PROFILE =====
class ProfileScreen extends StatefulWidget {
  final String myName;
  const ProfileScreen({super.key, required this.myName});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _name = TextEditingController();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  final _picker = img.ImagePicker();
  bool _loading = true;
  bool _saving = false;
  bool _discoverable = true;
  bool _phoneBusy = false;
  String? _verificationId;
  String _phoneMessage = '';
  String? _photo;
  String? _phone;
  String? _loadError;
  String _profileUsername = '';

  User? get _user => FirebaseAuth.instance.currentUser;
  DocumentReference<Map<String, dynamic>> get _userRef =>
      FirebaseFirestore.instance.collection('users').doc(
        _profileUsername.isNotEmpty ? _profileUsername : widget.myName);
  DocumentReference<Map<String, dynamic>>? get _publicRef {
    final uid = _user?.uid;
    if (uid == null) return null;
    return FirebaseFirestore.instance.collection('publicProfiles').doc(uid);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final user = _user;
      if (user == null) throw StateError('Please sign in again.');
      // Resolve the stable username before reading users/{username}; Auth
      // displayName is a display label and is not the account username.
      _profileUsername = await resolveCurrentUsername();
      final results = await Future.wait([
        _userRef.get(),
        FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).get(),
      ]);
      final userData = results[0].data() ?? <String, dynamic>{};
      final publicData = results[1].data() ?? <String, dynamic>{};
      final data = <String, dynamic>{...publicData, ...userData};
      _name.text = (data['displayName'] ?? data['username'] ?? user.displayName ?? widget.myName).toString();
      _photo = (data['photoUrl'] ?? user.photoURL)?.toString();
      _phone = (data['phoneNumber'] ?? user.phoneNumber)?.toString();
      _phoneController.text = _phone ?? '';
      _discoverable = data['discoverableByPhone'] != false;
    } catch (e) {
      _loadError = e.toString();
      _name.text = _user?.displayName ?? widget.myName;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _sendPhoneOtp() async {
    if (_phoneBusy) return;
    final number = _phoneController.text.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (!RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(number)) {
      setState(() => _phoneMessage = 'Enter the full number with country code, for example +971501234567.');
      return;
    }
    final user = _user;
    if (user == null) {
      setState(() => _phoneMessage = 'Please sign in again.');
      return;
    }
    setState(() { _phoneBusy = true; _phoneMessage = 'Sending verification code…'; });
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: number,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) async {
          try {
            final linked = await user.linkWithCredential(credential);
            await _storeLinkedPhone(linked.user!, number);
            if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Phone number linked and verified.'; });
          } catch (e) {
            if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not link phone: $e'; });
          }
        },
        verificationFailed: (error) {
          if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Phone verification failed: ${error.message ?? error.code}'; });
        },
        codeSent: (id, _) {
          if (mounted) setState(() { _verificationId = id; _phoneBusy = false; _phoneMessage = 'Code sent. Enter the 6-digit code.'; });
        },
        codeAutoRetrievalTimeout: (id) { _verificationId = id; if (mounted) setState(() => _phoneBusy = false); },
      );
    } catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not send code: $e'; });
    }
  }

  Future<void> _verifyAndLinkPhone() async {
    final id = _verificationId;
    final code = _otpController.text.trim();
    final number = _phoneController.text.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (id == null || code.length != 6) {
      setState(() => _phoneMessage = 'Enter the 6-digit verification code.');
      return;
    }
    final user = _user;
    if (user == null) return;
    setState(() => _phoneBusy = true);
    try {
      final credential = PhoneAuthProvider.credential(verificationId: id, smsCode: code);
      final linked = await user.linkWithCredential(credential);
      await _storeLinkedPhone(linked.user!, number);
      if (mounted) setState(() { _verificationId = null; _otpController.clear(); _phoneBusy = false; _phoneMessage = 'Phone number linked and verified.'; });
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = e.code == 'credential-already-in-use' ? 'This phone number is already linked to another account.' : (e.message ?? 'Phone verification failed.'); });
    } catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not link phone: $e'; });
    }
  }

  Future<void> _storeLinkedPhone(User user, String number) async {
    _phone = number;
    await FirebaseFirestore.instance.collection('privateUsers').doc(user.uid)
        .set({'phoneNumber': number}, SetOptions(merge: true));
    final digits = number.replaceAll(RegExp(r'[^0-9]'), '');
    if (_discoverable) {
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'phoneNumber': number, 'phoneSearch': digits, 'discoverableByPhone': true}, SetOptions(merge: true));
      await _userRef.set({'phoneNumber': number, 'phoneSearch': digits, 'discoverableByPhone': true}, SetOptions(merge: true));
    } else {
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'phoneNumber': FieldValue.delete(), 'phoneSearch': FieldValue.delete(), 'discoverableByPhone': false}, SetOptions(merge: true));
      await _userRef.set({'phoneNumber': FieldValue.delete(), 'phoneSearch': FieldValue.delete(), 'discoverableByPhone': false}, SetOptions(merge: true));
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final user = _user;
    if (name.isEmpty || user == null) return;
    setState(() => _saving = true);
    try {
      final phoneDigits = _phone?.replaceAll(RegExp(r'[^0-9]'), '');
      final currentUsername = _profileUsername.isNotEmpty
          ? _profileUsername : widget.myName.trim().toLowerCase();
      final isPhoneUsername = currentUsername.startsWith('+') &&
          RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(currentUsername);
      final publicUsername = isPhoneUsername && !_discoverable
          ? 'user_${user.uid.substring(0, 8)}'
          : currentUsername;
      await _userRef.set({
        'uid': user.uid,
        'username': publicUsername,
        'displayName': name,
        'displayNameLower': name.toLowerCase(),
        'photoUrl': _photo,
        'discoverableByPhone': _discoverable,
        if (_discoverable && _phone != null) 'phoneNumber': _phone,
        if (_discoverable && phoneDigits != null && phoneDigits.isNotEmpty)
          'phoneSearch': phoneDigits,
        if (!_discoverable) 'phoneNumber': FieldValue.delete(),
        if (!_discoverable) 'phoneSearch': FieldValue.delete(),
      }, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('privateUsers').doc(user.uid)
          .set({if (_phone != null) 'phoneNumber': _phone}, SetOptions(merge: true));
      await _publicRef!.set({
        'uid': user.uid,
        'username': publicUsername,
        'displayName': name,
        'displayNameLower': name.toLowerCase(),
        'photoUrl': _photo,
        'discoverableByPhone': _discoverable,
        'online': true,
        if (_discoverable && _phone != null) 'phoneNumber': _phone,
        if (_discoverable && phoneDigits != null && phoneDigits.isNotEmpty)
          'phoneSearch': phoneDigits,
        if (!_discoverable) 'phoneNumber': FieldValue.delete(),
        if (!_discoverable) 'phoneSearch': FieldValue.delete(),
      }, SetOptions(merge: true));
      // Keep both exact-key discovery directories in sync with profile edits.
      // Otherwise changing a display name/photo or repairing an older profile
      // can leave the username directory pointing at stale profile data.
      final db = FirebaseFirestore.instance;
      await db.collection('usernameDirectory').doc(publicUsername.toLowerCase()).set({
        'uid': user.uid,
        'username': publicUsername.toLowerCase(),
        'displayName': name,
        'photoUrl': _photo ?? '',
        'online': true,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      final verifiedEmail = user.email?.trim().toLowerCase();
      if (verifiedEmail != null && verifiedEmail.isNotEmpty && user.emailVerified) {
        await db.collection('emailDirectory').doc(verifiedEmail).set({
          'uid': user.uid,
          'email': verifiedEmail,
          'username': publicUsername.toLowerCase(),
          'displayName': name,
          'photoUrl': _photo ?? '',
          'online': true,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
      _profileUsername = publicUsername.toLowerCase();
      await user.updateDisplayName(name);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile saved successfully')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save profile: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _changePhoto() async {
    try {
      final file = await _picker.pickImage(
        source: img.ImageSource.gallery,
        imageQuality: 75,
      );
      if (file == null) return;
      setState(() => _loading = true);
      final url = await uploadToCloudinary(File(file.path), 'image');
      if (url == null) throw StateError('Photo upload failed. Please try again.');
      final user = _user;
      if (user == null) throw StateError('Please sign in again.');
      await _userRef.set({'photoUrl': url}, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'photoUrl': url}, SetOptions(merge: true));
      final verifiedEmail = user.email?.trim().toLowerCase();
      if (verifiedEmail != null && verifiedEmail.isNotEmpty && user.emailVerified) {
        await FirebaseFirestore.instance.collection('emailDirectory').doc(verifiedEmail)
            .set({'photoUrl': url, 'updatedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
      }
      if (mounted) setState(() { _photo = url; _loading = false; });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update photo: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
        title: const Text('My Profile'),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)))
          : ListView(
              padding: const EdgeInsets.all(22),
              children: [
                if (_loadError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text('Some profile details could not be loaded. You can still update your profile. ($_loadError)',
                      style: const TextStyle(color: Colors.orangeAccent)),
                  ),
                Center(
                  child: GestureDetector(
                    onTap: _changePhoto,
                    child: CircleAvatar(
                      radius: 54,
                      backgroundColor: const Color(0xFF332A16),
                      backgroundImage: _photo == null || _photo!.isEmpty
                          ? null : NetworkImage(_photo!),
                      child: _photo == null || _photo!.isEmpty
                          ? const Icon(Icons.add_a_photo, size: 38, color: Color(0xFFD4AF37))
                          : null,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                const Center(child: Text('Tap photo to change it', style: TextStyle(color: Colors.white60))),
                const SizedBox(height: 24),
                TextField(
                  controller: _name,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Display name',
                    prefixIcon: Icon(Icons.person_outline),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.alternate_email, color: Color(0xFFD4AF37)),
                  title: const Text('Username'),
                  subtitle: Text('@${widget.myName}'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.email_outlined, color: Color(0xFFD4AF37)),
                  title: const Text('Email'),
                  subtitle: Text(_user?.email ?? 'Not linked'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Link phone number',
                    hintText: '+971501234567',
                    helperText: 'Include your country code. We will verify it by SMS.',
                    prefixIcon: Icon(Icons.phone, color: Color(0xFFD4AF37)),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                if (_verificationId != null) ...[
                  TextField(
                    controller: _otpController,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'SMS verification code',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _phoneBusy ? null : (_verificationId == null ? _sendPhoneOtp : _verifyAndLinkPhone),
                    child: Text(_phoneBusy ? 'PLEASE WAIT…' : (_verificationId == null ? 'SEND SMS CODE' : 'VERIFY & LINK PHONE')),
                  ),
                ),
                if (_phoneMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 8),
                    child: Text(_phoneMessage, style: const TextStyle(color: Colors.orangeAccent)),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Allow people to find me by phone'),
                  value: _discoverable,
                  onChanged: (value) => setState(() => _discoverable = value),
                  activeThumbColor: const Color(0xFFD4AF37),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'SAVING…' : 'SAVE PROFILE'),
                ),
              ],
            ),
    );
  }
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
class StatusViewer extends StatelessWidget {
  final Map<String, dynamic> data;
  const StatusViewer({super.key, required this.data});

  Future<void> _messagePoster(BuildContext context) async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please sign in to message this person.')),
      );
      return;
    }
    final ownerUid = (data['ownerUid'] ?? '').toString();
    if (ownerUid.isNotEmpty && ownerUid == me.uid) return;

    try {
      var username = (data['owner'] ?? '').toString().trim();
      if (ownerUid.isNotEmpty) {
        final profile = await FirebaseFirestore.instance
            .collection('publicProfiles').doc(ownerUid).get();
        final verifiedUsername = profile.data()?['username']?.toString().trim();
        if (verifiedUsername != null && verifiedUsername.isNotEmpty) {
          username = verifiedUsername;
        }
      }
      if (username.isEmpty) {
        throw StateError('This status owner has no available chat username.');
      }
      final myName = await resolveCurrentUsername();
      if (!context.mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChatScreen(myName: myName, otherName: username,
          otherUid: ownerUid.isEmpty ? null : ownerUid),
      ));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open chat: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = data['type'] == 'image';
    final me = FirebaseAuth.instance.currentUser;
    final ownerUid = (data['ownerUid'] ?? '').toString();
    final isMine = (ownerUid.isNotEmpty && ownerUid == me?.uid) ||
        (ownerUid.isEmpty && (data['owner'] ?? '') == me?.displayName);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text((data['displayName'] ?? 'Status').toString()),
      ),
      body: Center(
        child: image
            ? InteractiveViewer(child: Image.network(
                (data['mediaUrl'] ?? '').toString(), fit: BoxFit.contain))
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Text((data['text'] ?? '').toString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 26)),
              ),
      ),
      bottomNavigationBar: isMine
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: ElevatedButton.icon(
                  onPressed: () => _messagePoster(context),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Message'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD4AF37),
                    foregroundColor: Colors.black,
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
            ),
    );
  }
}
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
  final TextEditingController _inCallMsgController = TextEditingController();
  bool _showInCallChat = false;
  bool _inCallChatLoading = false;
  bool _sendingInCallMessage = false;
  String? _inCallChatId;
  String? _inCallOtherUid;
  String? _inCallChatError;

  @override
  void initState() {
    super.initState();
    // Keep the display awake while the user is actively on a call.
    unawaited(WakelockPlus.enable().catchError((Object e) {
      debugPrint('Could not keep call screen awake: $e');
    }));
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
  Future<void> _openInCallChat() async {
    if (_showInCallChat) {
      if (mounted) setState(() => _showInCallChat = false);
      return;
    }
    if (_inCallChatId != null) {
      if (mounted) setState(() => _showInCallChat = true);
      return;
    }
    if (mounted) setState(() { _inCallChatLoading = true; _inCallChatError = null; });
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final call = await FirebaseFirestore.instance.collection('calls').doc(widget.callId).get();
      final data = call.data();
      if (!call.exists || data == null) throw StateError('Call details are unavailable.');
      final callerUid = (data['callerUid'] ?? '').toString();
      final calleeUid = (data['calleeUid'] ?? '').toString();
      if (me.uid != callerUid && me.uid != calleeUid) {
        throw StateError('You are not a participant in this call.');
      }
      final otherUid = me.uid == callerUid ? calleeUid : callerUid;
      if (otherUid.isEmpty || otherUid == me.uid) throw StateError('The other caller account could not be identified.');
      final ownUsername = await resolveCurrentUsername();
      final otherUsername = (me.uid == callerUid
          ? data['calleeUsername'] : data['callerUsername'])
          ?.toString().trim().toLowerCase();
      final chatOtherUsername = (otherUsername == null || otherUsername.isEmpty)
          ? widget.otherName.trim().toLowerCase() : otherUsername;
      final pairs = <MapEntry<String, String>>[
        MapEntry(ownUsername, me.uid),
        MapEntry(chatOtherUsername, otherUid),
      ]..sort((a, b) => a.key.compareTo(b.key));
      final chatId = '${pairs[0].key}_${pairs[1].key}';
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({
        'participants': pairs.map((p) => p.key).toList(),
        'participantUids': pairs.map((p) => p.value).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) setState(() {
        _inCallChatId = chatId;
        _inCallOtherUid = otherUid;
        _showInCallChat = true;
      });
    } catch (e) {
      if (mounted) setState(() => _inCallChatError = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _inCallChatLoading = false);
    }
  }

  Future<void> _sendInCallMessage() async {
    final text = _inCallMsgController.text.trim();
    if (text.isEmpty || _sendingInCallMessage || _inCallChatId == null || _inCallOtherUid == null) return;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) return;
    setState(() => _sendingInCallMessage = true);
    try {
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(_inCallChatId);
      await chatRef.collection('messages').add({
        'from': widget.myName,
        'to': widget.otherName,
        'senderUid': me.uid,
        'recipientUid': _inCallOtherUid,
        'type': 'text',
        'text': text,
        'url': '',
        'createdAt': FieldValue.serverTimestamp(),
      });
      await chatRef.set({
        'lastMessage': text,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) _inCallMsgController.clear();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Message not sent: $e')),
      );
    } finally {
      if (mounted) setState(() => _sendingInCallMessage = false);
    }
  }

  Widget _buildInCallChatPanel() {
    final user = FirebaseAuth.instance.currentUser;
    if (_inCallChatError != null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFF171717), borderRadius: BorderRadius.circular(16)),
        child: Text(_inCallChatError!, style: const TextStyle(color: Colors.white)),
      );
    }
    if (_inCallChatId == null || user == null) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
    }
    final stream = FirebaseFirestore.instance.collection('chats').doc(_inCallChatId)
        .collection('messages').orderBy('createdAt').snapshots();
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF171717),
        border: Border.all(color: const Color(0xFF80651F)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(children: [
            const Icon(Icons.chat_bubble_outline, color: Color(0xFFD4AF37), size: 18),
            const SizedBox(width: 8),
            const Expanded(child: Text('In-call messages', style: TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold))),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _showInCallChat = false),
              icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white),
            ),
          ]),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: stream,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Center(child: Text('Could not load messages: ${snapshot.error}', style: const TextStyle(color: Colors.white70, fontSize: 12)));
              if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) return const Center(child: Text('Say hello while you talk.', style: TextStyle(color: Colors.white54)));
              return ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                itemCount: docs.length,
                itemBuilder: (context, index) {
                  final data = docs[index].data() as Map<String, dynamic>;
                  final mine = data['senderUid'] == user.uid;
                  final created = data['createdAt'];
                  final time = created is Timestamp
                      ? TimeOfDay.fromDateTime(created.toDate()).format(context)
                      : 'Sending…';
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 250),
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: mine ? const Color(0xFF493A16) : const Color(0xFF292929),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Align(alignment: Alignment.centerLeft, child: Text((data['text'] ?? '').toString(), style: const TextStyle(color: Colors.white))),
                        Text(time, style: const TextStyle(color: Colors.white54, fontSize: 10)),
                      ]),
                    ),
                  );
                },
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(children: [
            Expanded(child: TextField(
              controller: _inCallMsgController,
              style: const TextStyle(color: Colors.white),
              minLines: 1,
              maxLines: 2,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendInCallMessage(),
              decoration: InputDecoration(
                hintText: 'Message…',
                hintStyle: const TextStyle(color: Colors.white54),
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF292929),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
              ),
            )),
            IconButton(
              onPressed: _sendingInCallMessage ? null : _sendInCallMessage,
              icon: _sendingInCallMessage
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFD4AF37)))
                  : const Icon(Icons.send, color: Color(0xFFD4AF37)),
            ),
          ]),
        ),
      ]),
    );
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
    unawaited(WakelockPlus.disable().catchError((Object e) {
      debugPrint('Could not release call screen wakelock: $e');
    }));
    _callTimeout?.cancel();
    _callSub?.cancel(); _candSub?.cancel();
    _pc?.close(); _localStream?.dispose(); _local.dispose(); _remote.dispose();
    _inCallMsgController.dispose();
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
            if (_showInCallChat)
              Positioned(
                left: 12, right: 12, bottom: 104, height: 260,
                child: _buildInCallChatPanel(),
              ),
            Positioned(bottom: 30, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              FloatingActionButton(
                heroTag: 'in_call_chat_${widget.callId}',
                backgroundColor: _showInCallChat ? const Color(0xFFD4AF37) : Colors.grey.shade800,
                onPressed: _inCallChatLoading ? null : _openInCallChat,
                child: _inCallChatLoading
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                    : Icon(_showInCallChat ? Icons.chat : Icons.chat_bubble_outline, color: _showInCallChat ? Colors.black : Colors.white),
              ),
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
).hasMatch(query)) {
      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('findContactsOnHamzaJani');
      final response = await callable.call({'phoneNumbers': [phoneDigits]});
      final payload = response.data;
      final rawMatches = payload is Map ? payload['matches'] : null;
      if (rawMatches is List) {
        return rawMatches.whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) => (item['uid'] ?? '').toString() != currentUid)
            .toList();
      }
      return [];
    }

    // Search public display names through a bounded, authenticated callable.
    // This avoids exposing or listing the full publicProfiles collection.
    if (query.length >= 3) {
      final callable = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('searchUsersByDisplayName');
      final response = await callable.call({'query': query});
      final payload = response.data;
      final rawMatches = payload is Map ? payload['profiles'] : null;
      if (rawMatches is List) {
        final serverMatches = rawMatches.whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .where((item) => (item['uid'] ?? '').toString() != currentUid)
            .toList();
        if (serverMatches.isNotEmpty) return serverMatches;
      }
    }

    // Also include names from already-matched phonebook contacts.
    final found = _matchedContacts.where((profile) {
      final uid = (profile['uid'] ?? '').toString();
      if (uid.isEmpty || uid == currentUid) return false;
      final localName = (_contactNamesByUid[uid] ?? '').toLowerCase();
      final displayName = (profile['displayName'] ?? '').toString().toLowerCase();
      final username = (profile['username'] ?? '').toString().toLowerCase();
      return localName.contains(query) ||
          displayName.contains(query) ||
          username.contains(query);
    }).toList();

    return found
      ..sort((a, b) => (a['username'] ?? '').toString().compareTo(
        (b['username'] ?? '').toString()));
  }

  Future<void> _saveEmailSearchResult(Map<String, dynamic> person) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Please sign in again.');
    if (!user.emailVerified) {
      throw StateError('Verify your email before adding contacts.');
    }
    final uid = (person['uid'] ?? '').toString();
    final username = (person['username'] ?? '').toString().trim().toLowerCase();
    final searchTerm = _search.trim().toLowerCase();
    final isEmailSearch = searchTerm.contains('@');
    if (uid.isEmpty || uid == user.uid || username.isEmpty) {
      throw StateError('This account does not have a complete public profile yet.');
    }
    await FirebaseFirestore.instance
        .collection('savedContacts').doc(user.uid).collection('contacts')
        .doc(uid).set({
      'contactType': isEmailSearch ? 'email' : 'username',
      if (isEmailSearch) 'email': searchTerm,
      'uid': uid,
      'username': username,
      'name': (person['displayName'] ?? username).toString(),
      'createdAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Widget _publicProfileSearchList() {
    final query = _search.trim().toLowerCase();
    // Reuse one request for the current address. Recreating the Future during
    // unrelated widget rebuilds can restart the lookup and keep the spinner up.
    if (_emailSearchFuture == null || _emailSearchValue != query) {
      _emailSearchValue = query;
      _emailSearchFuture = _searchPublicProfiles();
    }
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _emailSearchFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          final error = snapshot.error;
          final message = error is FirebaseFunctionsException
              ? (error.message ?? 'Email search is temporarily unavailable.')
              : error is FirebaseException
                  ? (error.message ?? 'Email search is temporarily unavailable.')
                  : error.toString().replaceFirst('Bad state: ', '');
          return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(message, textAlign: TextAlign.center),
          ));
        }
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final people = snapshot.data!;
        if (people.isEmpty) return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No matching account found. Search by username, display name from your saved contacts, email, or phone number.', textAlign: TextAlign.center)));
        return ListView.builder(
          itemCount: people.length,
          itemBuilder: (context, index) {
            final person = people[index];
            final username = (person['username'] ?? '').toString();
            final uid = (person['uid'] ?? '').toString();
            final storedDisplayName = (person['displayName'] ?? '').toString().trim();
            final displayName = storedDisplayName.isNotEmpty && storedDisplayName != uid
                ? storedDisplayName : username;
            final fallbackOnline = person['online'] == true;
            final photoUrl = (person['photoUrl'] ?? '').toString().trim();
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: const Color(0xFF332A16),
                backgroundImage: photoUrl.startsWith('https://') ? NetworkImage(photoUrl) : null,
                child: photoUrl.startsWith('https://') ? null : Text(
                  displayName.isNotEmpty ? displayName[0].toUpperCase() : '?',
                  style: const TextStyle(color: Color(0xFFD4AF37))),
              ),
              title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: uid.isEmpty ? null : FirebaseFirestore.instance
                    .collection('publicProfiles').doc(uid).snapshots(),
                builder: (context, statusSnapshot) {
                  final data = statusSnapshot.data?.data();
                  final lastSeen = data?['lastSeen'];
                  final liveOnline = data != null && data['online'] == true &&
                      lastSeen is Timestamp &&
                      DateTime.now().difference(lastSeen.toDate()) <= const Duration(minutes: 2);
                  final online = data == null || statusSnapshot.hasError
                      ? fallbackOnline : liveOnline;
                  return Text('User ID: @$username • ${online ? 'Online' : 'Offline'}',
                    style: TextStyle(color: online ? const Color(0xFFD4AF37) : Colors.grey));
                },
              ),
              onTap: username.isEmpty || uid.isEmpty ? null : () async {
                try {
                  final ownUsername = await resolveCurrentUsername();
                  await _saveEmailSearchResult(person);
                  if (!mounted) return;
                  await Navigator.push(context, MaterialPageRoute(
                    builder: (_) => ChatScreen(myName: ownUsername, otherName: username, otherUid: uid),
                  ));
                } catch (e) {
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not open chat: $e')),
                  );
                }
              },
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Add contact',
                  icon: const Icon(Icons.person_add_alt_1, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Contact added. You can now message or call this person.')),
                      );
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not add contact: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Message',
                  icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      final myUsername = await resolveCurrentUsername();
                      if (!mounted) return;
                      await Navigator.push(context, MaterialPageRoute(
                        builder: (_) => ChatScreen(myName: myUsername, otherName: username, otherUid: uid),
                      ));
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not open chat: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Voice call',
                  icon: const Icon(Icons.call, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) await _startCall(username, false, targetUid: uid);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not start call: $e')),
                      );
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Video call',
                  icon: const Icon(Icons.videocam, color: Color(0xFFD4AF37)),
                  onPressed: username.isEmpty ? null : () async {
                    try {
                      await _saveEmailSearchResult(person);
                      if (mounted) await _startCall(username, true, targetUid: uid);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not start video call: $e')),
                      );
                    }
                  },
                ),
              ]),
            );
          },
        );
      },
    );
  }

  Widget _usersList() {
    final query = _search.trim().toLowerCase();
    // Email lookup is independent of phonebook permissions and contact sync.
    // Check it before any phone-contact loading/error/permission states.
    if (query.contains('@')) return _publicProfileSearchList();

    if (_contactsLoading) return const Center(child: CircularProgressIndicator());
    if (_contactsPermissionDenied) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.contacts_outlined, size: 48, color: Color(0xFFB8860B)),
          const SizedBox(height: 12),
          const Text('Allow contacts access to see your saved phone numbers and find who uses Hamza Jani.', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: () => FlutterContacts.permissions.openSettings(), child: const Text('OPEN PHONE SETTINGS')),
          TextButton(onPressed: _loadDeviceContacts, child: const Text('TRY AGAIN')),
        ]),
      ));
    }
    if (_contactsError != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Could not load contacts: $_contactsError', textAlign: TextAlign.center),
        TextButton(onPressed: _loadDeviceContacts, child: const Text('RETRY')),
      ])));
    }
    final digitsQuery = query.replaceAll(RegExp(r'[^0-9]'), '');
    final contacts = _savedPhoneContacts.where((contact) {
      final name = (contact['name'] ?? '').toString().toLowerCase();
      final number = (contact['phoneNumber'] ?? '').toString().toLowerCase();
      final digits = (contact['phoneSearch'] ?? '').toString();
      return query.isEmpty || name.contains(query) || number.contains(query) ||
          (digitsQuery.isNotEmpty && digits.contains(digitsQuery));
    }).toList();
    final profilesByPhone = <String, Map<String, dynamic>>{
      for (final profile in _matchedContacts)
        if ((profile['matchedPhone'] ?? '').toString().isNotEmpty)
          (profile['matchedPhone'] ?? '').toString(): profile,
    };
    return Column(children: [
      Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: _loadDeviceContacts, icon: const Icon(Icons.refresh), label: const Text('Refresh phone contacts'))),
      Expanded(child: contacts.isEmpty
          ? Center(child: Text(_savedPhoneContacts.isEmpty ? 'No saved phone numbers found on this phone.' : 'No matching saved contacts found.'))
          : ListView.builder(
              itemCount: contacts.length,
              itemBuilder: (context, index) {
                final contact = contacts[index];
                final phone = (contact['phoneSearch'] ?? '').toString();
                final localName = (contact['name'] ?? phone).toString();
                final profile = profilesByPhone[phone];
                final isUser = profile != null;
                final username = (profile?['username'] ?? '').toString();
                final matchedUid = (profile?['uid'] ?? '').toString();
                final displayName = (profile?['displayName'] ?? '').toString();
                final online = profile?['online'] == true;
                return ListTile(
                  leading: CircleAvatar(backgroundColor: const Color(0xFF332A16), child: Text(localName.isNotEmpty ? localName[0].toUpperCase() : '?', style: const TextStyle(color: Color(0xFFD4AF37)))),
                  title: Text(localName, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(isUser
                      ? 'Hamza Jani user${displayName.isNotEmpty ? ' • $displayName' : ''} • ${online ? 'Online' : 'Offline'}'
                      : (contact['phoneNumber'] ?? '').toString() + ' • Not on Hamza Jani',
                    style: TextStyle(color: isUser ? const Color(0xFFD4AF37) : Colors.grey)),
                  onTap: isUser && username.isNotEmpty && matchedUid.isNotEmpty ? () async {
                    try {
                      final ownUsername = await resolveCurrentUsername();
                      if (!context.mounted) return;
                      await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                        ChatScreen(myName: ownUsername, otherName: username, otherUid: matchedUid)));
                    } catch (e) {
                      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not open chat: $e')));
                    }
                  } : null,
                  trailing: isUser ? Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: 'Message', icon: const Icon(Icons.chat, color: Color(0xFFD4AF37)), onPressed: username.isEmpty ? null : () async {
                      try {
                        final ownUsername = await resolveCurrentUsername();
                        if (!context.mounted) return;
                        await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                          ChatScreen(myName: ownUsername, otherName: username, otherUid: matchedUid)));
                      } catch (e) {
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Could not open chat: $e')));
                      }
                    }),
                    IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call, color: Color(0xFFD4AF37)), onPressed: username.isEmpty ? null : () => _startCall(username, false)),
                  ]) : const Icon(Icons.person_outline, color: Colors.grey),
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
          if (_chatFilter == 'Archived' && data['archived'] != true) return false;
          if (_chatFilter != 'Archived' && data['archived'] == true) return false;
          if (_chatFilter == 'Groups' && data['isGroup'] != true) return false;
          if (_chatFilter == 'Favorites' && data['isFavorite'] != true) return false;
          if (_chatFilter == 'Unread' && ((data['unreadCount'] is num ? data['unreadCount'] as num : 0) <= 0)) return false;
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
          final unread = (data['unreadCount'] is num ? data['unreadCount'] as num : 0).toInt();
          final preview = (data['lastMessage'] ?? 'Tap to open chat').toString();
          final updated = data['updatedAt'] as Timestamp?;
          final time = updated == null ? '' : TimeOfDay.fromDateTime(updated.toDate()).format(context);
          final otherUid = uids.firstWhere((value) => value != uid, orElse: () => '');
          return Column(children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              minVerticalPadding: 8,
              leading: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                future: otherUid.isEmpty ? null : FirebaseFirestore.instance.collection('publicProfiles').doc(otherUid).get(),
                builder: (context, profile) {
                  final p = profile.data?.data() ?? <String, dynamic>{};
                  final photo = (p['photoURL'] ?? p['photoUrl'] ?? p['avatarUrl'] ?? '').toString();
                  return CircleAvatar(
                    radius: 29,
                    backgroundColor: const Color(0xFF332A16),
                    backgroundImage: photo.startsWith('http') ? NetworkImage(photo) : null,
                    child: photo.startsWith('http') ? null : Text(other.isNotEmpty ? other[0].toUpperCase() : '?',
                      style: const TextStyle(color: Color(0xFFD4AF37), fontSize: 21, fontWeight: FontWeight.bold)),
                  );
                },
              ),
              title: Row(children: [
                Expanded(child: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  future: otherUid.isEmpty ? null : FirebaseFirestore.instance.collection('publicProfiles').doc(otherUid).get(),
                  builder: (context, profile) {
                    final p = profile.data?.data() ?? <String, dynamic>{};
                    final displayName = (p['displayName'] ?? '').toString().trim();
                    final safeName = displayName.isNotEmpty && displayName != otherUid
                        ? displayName : other;
                    return Text(safeName, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white, fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600, fontSize: 16));
                  },
                )),
                if (time.isNotEmpty) Text(time, style: TextStyle(color: unread > 0 ? const Color(0xFF25D366) : Colors.white54, fontSize: 12)),
              ]),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Row(children: [
                  Expanded(child: Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: unread > 0 ? Colors.white70 : Colors.white54, fontSize: 14))),
                  if (unread > 0) Container(
                    padding: const EdgeInsets.all(5),
                    decoration: const BoxDecoration(color: Color(0xFF25D366), shape: BoxShape.circle),
                    child: Text('$unread', style: const TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ]),
              ),
              onTap: () async {
                try {
                  final me = FirebaseAuth.instance.currentUser;
                  if (me == null) throw StateError('Please sign in again.');
                  final ownUsername = await resolveCurrentUsername();
                  if (otherUid.isEmpty) throw StateError('This chat has no linked user account. Search and add this user again.');
                  if (!context.mounted) return;
                  await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                    ChatScreen(myName: ownUsername, otherName: other, otherUid: otherUid)));
                } catch (e) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not open chat: $e')));
                }
              },
            ),
            const Divider(height: 1, indent: 88, endIndent: 14, color: Color(0xFF252525)),
          ]);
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

  Future<String> _resolveSavedContactUid(String username) async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    final normalized = username.trim().toLowerCase();
    Map<String, dynamic>? localMatch;
    for (final profile in _matchedContacts) {
      if ((profile['username'] ?? '').toString().trim().toLowerCase() == normalized &&
          (profile['uid'] ?? '').toString().isNotEmpty) {
        localMatch = profile;
        break;
      }
    }
    if (localMatch != null) return localMatch['uid'].toString();

    final saved = await FirebaseFirestore.instance
        .collection('savedContacts').doc(me.uid).collection('contacts')
        .where('username', isEqualTo: normalized).limit(1).get();
    if (saved.docs.isEmpty) {
      throw StateError('Add this person by email or refresh your phone contacts first.');
    }
    final uid = (saved.docs.first.data()['uid'] ?? '').toString();
    if (uid.isEmpty || uid == me.uid) {
      throw StateError('This saved contact has no valid account identity.');
    }
    return uid;
  }

  Future<void> _startCall(String other, bool isVideo, {String? targetUid}) async {
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final ownUsername = await resolveCurrentUsername();
      final otherUid = targetUid?.trim().isNotEmpty == true
          ? targetUid!.trim()
          : await _resolveSavedContactUid(other);
      if (otherUid == me.uid) throw StateError('You cannot call your own account.');
      final callId = '${ownUsername}_to_${other}_${DateTime.now().millisecondsSinceEpoch}';
      await FirebaseFirestore.instance.collection('calls').doc(callId).set({
        'caller': ownUsername,
        'callee': other,
        'callerUsername': ownUsername,
        'calleeUsername': other.trim().toLowerCase(),
        'participants': [ownUsername, other],
        'callerUid': me.uid,
        'calleeUid': otherUid,
        'participantUids': [me.uid, otherUid],
        'isVideo': isVideo,
        'status': 'calling',
        'createdAt': FieldValue.serverTimestamp(),
      });
      unawaited(playOutgoingRingback());
      if (!mounted) { await stopRingtone(); return; }
      await Navigator.push(context, MaterialPageRoute(builder: (_) => CallScreen(
        callId: callId, myName: ownUsername, otherName: other.trim().toLowerCase(),
        isCaller: true, isVideo: isVideo,
      )));
    } catch (e) {
      await stopRingtone();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start call: $e')),
      );
    }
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
  final String myName; final String otherName; final String? otherUid;
  const ChatScreen({super.key, required this.myName, required this.otherName, this.otherUid});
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
  bool _chatReady = false;
  bool _sendingText = false;
  String? _chatSetupError;
  bool _isRecordingVoice = false;
  bool _voicePaused = false;
  String? _playingVoiceId;
  Map<String, dynamic>? _replyTo;
  String? _replyToId;
  late final Future<String> _otherUidFuture;
  Timer? _presenceRefreshTimer;

  @override
  void initState() {
    super.initState();
    _otherUidFuture = _resolveOtherUid();
    _presenceRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    _voiceCompleteSubscription = _voicePlayer.onPlayerComplete.listen((_) {
      if (mounted) setState(() { _playingVoiceId = null; _voicePaused = false; });
    });
    // Create/upgrade the parent chat before subscribing to its messages.
    // Firestore rules require participant UIDs on the parent document.
    unawaited(_ensureChatReady());
  }

  Future<void> _ensureChatReady() async {
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      // Keep participant order identical on both devices for this chat ID.
      final ordered = <MapEntry<String, String>>[
        MapEntry(widget.myName.trim().toLowerCase(), me.uid),
        MapEntry(widget.otherName.trim().toLowerCase(), otherUid),
      ]..sort((a, b) => a.key.compareTo(b.key));
      await FirebaseFirestore.instance.collection('chats').doc(chatId).set({
        'participants': ordered.map((entry) => entry.key).toList(),
        'participantUids': ordered.map((entry) => entry.value).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) {
        setState(() {
          _chatReady = true;
          _chatSetupError = null;
        });
      }
    } catch (e) {
      debugPrint('Chat setup failed for $chatId: $e');
      if (mounted) {
        setState(() {
          _chatReady = false;
          _chatSetupError = e.toString().replaceFirst('Bad state: ', '');
        });
      }
    }
  }

  @override
  void dispose() {
    _presenceRefreshTimer?.cancel();
    _msgCtrl.dispose();
    _voiceCompleteSubscription.cancel();
    unawaited(_voicePlayer.dispose());
    unawaited(_voiceRecorder.dispose());
    super.dispose();
  }

  Future<void> _notifyNewMessage(String targetChatId, String messageId) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final firebaseIdToken = await user.getIdToken();
      if (firebaseIdToken == null || firebaseIdToken.isEmpty) return;

      final response = await http.post(
        Uri.parse('https://sqbbyxeocapubkjhtojj.supabase.co/functions/v1/swift-service'),
        headers: {
          'Authorization': 'Bearer $firebaseIdToken',
          'apikey': 'sb_publishable_FzcCZURrUIy0CifPCJgp1w_I45k2CMP',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'chatId': targetChatId,
          'messageId': messageId,
        }),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint('Push notification request failed (${response.statusCode}): ${response.body}');
      }
    } catch (e) {
      // The message is already saved; a notification failure must not undo sending.
      debugPrint('Push notification request error: $e');
    }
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
        'lastMessage': 'Voice message',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final messageRef = await chatRef.collection('messages').add({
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
      await _notifyNewMessage(chatId, messageRef.id);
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
    final directUid = widget.otherUid?.trim() ?? '';
    if (directUid.isNotEmpty) {
      if (directUid == me.uid) throw StateError('You cannot chat with your own account.');
      return directUid;
    }
    // For phonebook contacts, resolve through this user's saved contacts.
    final saved = await FirebaseFirestore.instance
        .collection('savedContacts').doc(me.uid).collection('contacts')
        .where('username', isEqualTo: widget.otherName.trim().toLowerCase())
        .limit(1).get();
    if (saved.docs.isEmpty) {
      throw StateError('This person is not in your saved contacts. Add them by email first.');
    }
    final otherUid = (saved.docs.first.data()['uid'] ?? '').toString();
    if (otherUid.isEmpty || otherUid == me.uid) {
      throw StateError('This saved contact has no valid account identity.');
    }
    return otherUid;
  }

  Future<void> _startChatCall(bool isVideo) async {
    final callId = '${widget.myName}_to_${widget.otherName}_${DateTime.now().millisecondsSinceEpoch}';
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      if (otherUid == me.uid) throw StateError('You cannot call your own account.');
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
    if (t.isEmpty || _sendingText || !_chatReady) return;
    setState(() => _sendingText = true);
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final otherUid = await _otherUidFuture;
      final chatRef=FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({'lastMessage':t,'lastSender':widget.myName,'lastSenderUid':me.uid,'updatedAt':FieldValue.serverTimestamp()},SetOptions(merge:true));
      final messageRef = await chatRef.collection('messages').add({'from':widget.myName,'to':widget.otherName,'senderUid':me.uid,'recipientUid':otherUid,'type':'text','text':t,'url':'','createdAt':FieldValue.serverTimestamp(),if (_replyTo != null) 'replyTo': _replyTo,'replyToId': _replyToId});
      await _notifyNewMessage(chatId, messageRef.id);
      if(mounted) setState(() { _msgCtrl.clear(); _replyTo = null; _replyToId = null; });
    } catch (e) {
      debugPrint('Message send failed for $chatId: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Message not sent: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingText = false);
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
      final orderedForwardParticipants = <MapEntry<String, String>>[
        MapEntry(widget.myName.trim().toLowerCase(), me.uid),
        MapEntry(target.trim().toLowerCase(), recipient.id),
      ]..sort((a, b) => a.key.compareTo(b.key));
      await destination.set({
        'participants': orderedForwardParticipants.map((entry) => entry.key).toList(),
        'participantUids': orderedForwardParticipants.map((entry) => entry.value).toList(),
        'lastMessage': type == 'text' ? (data['text'] ?? '') : 'Forwarded ${type}',
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final forwardedRef = await destination.collection('messages').add({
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
      await _notifyNewMessage(destinationId, forwardedRef.id);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Message forwarded.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Forward failed: $e')));
    }
  }

  String _formatMessageTime(dynamic value) {
    if (value is Timestamp) {
      final local = value.toDate().toLocal();
      final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final minute = local.minute.toString().padLeft(2, '0');
      final period = local.hour < 12 ? 'AM' : 'PM';
      return '$hour:$minute $period';
    }
    if (value is DateTime) {
      final local = value.toLocal();
      final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final minute = local.minute.toString().padLeft(2, '0');
      return '$hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
    }
    return 'Sending…';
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
        'lastMessage': label,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      final messageRef = await chatRef.collection('messages').add({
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
      await _notifyNewMessage(chatId, messageRef.id);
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
      backgroundColor: const Color(0xFF101010),
      appBar: AppBar(
        title: FutureBuilder<String>(
          future: _otherUidFuture,
          builder: (context, uidSnapshot) {
            if (!uidSnapshot.hasData) return Text(widget.otherName);
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance.collection('publicProfiles')
                  .doc(uidSnapshot.data!).snapshots(),
              builder: (context, profileSnapshot) {
                final profile = profileSnapshot.data?.data();
                final lastSeen = profile?['lastSeen'];
                final online = profile != null && profile['online'] == true &&
                    lastSeen is Timestamp &&
                    DateTime.now().difference(lastSeen.toDate()) <= const Duration(minutes: 2);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      ((profile?['displayName'] ?? '').toString().trim().isNotEmpty &&
                              (profile?['displayName'] ?? '').toString().trim() != uidSnapshot.data)
                          ? (profile?['displayName'] ?? widget.otherName).toString()
                          : widget.otherName,
                      style: const TextStyle(fontSize: 18),
                    ),
                    Text(online ? 'Online' : 'Offline',
                      style: TextStyle(fontSize: 11, color: online ? const Color(0xFFD4AF37) : Colors.white54)),
                  ],
                );
              },
            );
          },
        ),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
        actions: [
          IconButton(tooltip: 'Voice call', icon: const Icon(Icons.call), onPressed: () => _startChatCall(false)),
          IconButton(tooltip: 'Video call', icon: const Icon(Icons.videocam), onPressed: () => _startChatCall(true)),
        ],
      ),
      body: ColoredBox(
        color: const Color(0xFF101010),
        child: Column(
        children: [
          if (_uploading) const LinearProgressIndicator(color: Color(0xFFD4AF37)),
          Expanded(
            child: !_chatReady
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_chatSetupError == null)
                            const CircularProgressIndicator(color: Color(0xFFD4AF37))
                          else
                            const Icon(Icons.cloud_off, color: Colors.orangeAccent, size: 36),
                          const SizedBox(height: 12),
                          Text(
                            _chatSetupError == null
                                ? 'Preparing your secure chat…'
                                : 'Could not prepare this chat: $_chatSetupError',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70),
                          ),
                          if (_chatSetupError != null)
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  _chatReady = false;
                                  _chatSetupError = null;
                                });
                                unawaited(_ensureChatReady());
                              },
                              child: const Text('TRY AGAIN'),
                            ),
                        ],
                      ),
                    ),
                  )
                : StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('chats').doc(chatId).collection('messages').snapshots(),
              builder: (c, s) {
                if (s.hasError) return Center(child: Padding(padding: const EdgeInsets.all(20), child: Text('Cannot load messages from Firebase: ${s.error}', textAlign: TextAlign.center)));
                if (s.connectionState == ConnectionState.waiting && !s.hasData) {
                  return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
                }
                if (!s.hasData) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Messages are not available yet. Check your connection and try again.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70)),
                    ),
                  );
                }
                final msgs = List<QueryDocumentSnapshot>.from(s.data!.docs)
                  ..sort((a, b) {
                    final aData = a.data() as Map<String, dynamic>;
                    final bData = b.data() as Map<String, dynamic>;
                    final aValue = aData['createdAt'];
                    final bValue = bData['createdAt'];
                    final aTime = aValue is Timestamp ? aValue : null;
                    final bTime = bValue is Timestamp ? bValue : null;
                    if (aTime == null && bTime == null) return 0;
                    if (aTime == null) return -1;
                    if (bTime == null) return 1;
                    return aTime.compareTo(bTime);
                  });
                if (msgs.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.chat_bubble_outline, color: Color(0xFFD4AF37), size: 42),
                          SizedBox(height: 12),
                          Text('No messages yet', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                          SizedBox(height: 6),
                          Text('Send a message to start this conversation.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                        ],
                      ),
                    ),
                  );
                }
                for (final message in msgs) { unawaited(_markMessageRead(message)); }
                return ColoredBox(
                  color: const Color(0xFF101010),
                  child: ListView.builder(
                  itemCount: msgs.length,
                  itemBuilder: (c, i) {
                    final message = msgs[i];
                    try {
                      final raw = message.data();
                      if (raw is! Map) {
                        return const ListTile(
                          title: Text('Unsupported message format', style: TextStyle(color: Colors.white70)),
                        );
                      }
                      final data = Map<String, dynamic>.from(raw);
                      final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
                      final senderUid = (data['senderUid'] ?? '').toString();
                      final mine = senderUid.isNotEmpty
                          ? senderUid == currentUid
                          : (data['from'] ?? '').toString().trim().toLowerCase() == widget.myName.trim().toLowerCase();
                      final type = (data['type'] ?? 'text').toString().toLowerCase();
                      final replyRaw = data['replyTo'];
                      final reply = replyRaw is Map ? Map<String, dynamic>.from(replyRaw) : null;
                      final textValue = (data['text'] ?? '').toString();
                      final url = (data['url'] ?? '').toString();
                      final fileName = (data['fileName'] ?? '').toString();
                      final children = <Widget>[];
                      if (reply != null) {
                        children.add(Container(
                          margin: const EdgeInsets.only(bottom: 5),
                          padding: const EdgeInsets.all(6),
                          decoration: const BoxDecoration(
                            color: Colors.black26,
                            border: Border(left: BorderSide(color: Color(0xFFD4AF37), width: 3)),
                          ),
                          child: Text(
                            'Reply to ${(reply['from'] ?? 'message').toString()}: ${(reply['text'] ?? '').toString()}',
                            style: const TextStyle(fontSize: 11, color: Colors.white70),
                          ),
                        ));
                      }
                      if (type == 'text') {
                        children.add(Text(textValue, style: const TextStyle(color: Colors.white, fontSize: 15)));
                      } else if (type == 'image') {
                        children.add(ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: url.isEmpty
                              ? const Text('Image unavailable', style: TextStyle(color: Colors.white70))
                              : Image.network(url, width: 200, errorBuilder: (_, __, ___) =>
                                  const Text('Image could not be loaded', style: TextStyle(color: Colors.white70))),
                        ));
                      } else if (type == 'video') {
                        children.add(Text('🎥 Video: $fileName\n$url', style: const TextStyle(fontSize: 12, color: Colors.white)));
                      } else if (type == 'voice') {
                        children.add(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                _playingVoiceId == message.id && !_voicePaused
                                    ? Icons.pause_circle_filled
                                    : Icons.play_circle_fill,
                                color: const Color(0xFFD4AF37),
                                size: 32,
                              ),
                              onPressed: url.isEmpty ? null : () => _toggleVoicePlayback(message.id, url),
                            ),
                            const Text('Voice message', style: TextStyle(color: Colors.white)),
                          ],
                        ));
                      } else {
                        children.add(Text('Unsupported message type: $type',
                            style: const TextStyle(color: Colors.white70)));
                      }
                      children.add(const SizedBox(height: 4));
                      children.add(Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(mine ? 'You' : widget.otherName,
                              style: const TextStyle(fontSize: 10, color: Colors.grey)),
                          const SizedBox(width: 7),
                          Text(_formatMessageTime(data['createdAt']),
                              style: const TextStyle(fontSize: 10, color: Colors.white54)),
                          if (mine && data['readAt'] != null)
                            const Padding(
                              padding: EdgeInsets.only(left: 5),
                              child: Icon(Icons.done_all, size: 13, color: Color(0xFF4FC3F7)),
                            ),
                          if (data['forwarded'] == true)
                            const Padding(
                              padding: EdgeInsets.only(left: 5),
                              child: Text('Forwarded', style: TextStyle(fontSize: 9, color: Colors.white54)),
                            ),
                          if (data['editedAt'] != null)
                            const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: Text('edited', style: TextStyle(fontSize: 9, color: Colors.white54)),
                            ),
                          PopupMenuButton<String>(
                            padding: EdgeInsets.zero,
                            iconSize: 18,
                            onSelected: (action) {
                              if (action == 'reply') _setReply(message);
                              if (action == 'forward') _forwardMessage(message);
                              if (action == 'translate') _translateMessage(message);
                              if (action == 'edit') _editMessage(message);
                              if (action == 'delete') _deleteMessage(message);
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
                      ));
                      return Align(
                        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: mine ? const Color(0xFF332A16) : const Color(0xFF242424),
                            border: Border.all(color: mine ? const Color(0xFFD4AF37) : Colors.white12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: children,
                          ),
                        ),
                      );
                    } catch (e, stack) {
                      debugPrint('Chat message render failed for ${message.id}: $e');
                      debugPrintStack(stackTrace: stack);
                      return Container(
                        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF242424),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.orangeAccent.withValues(alpha: 0.5)),
                        ),
                        child: Text(
                          'Message display error: ${e.toString()}',
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      );
                    }
                  },
                  ),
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
                    TextField(controller: _msgCtrl, enabled: _chatReady && !_isRecordingVoice && !_sendingText, style: const TextStyle(color: Colors.white), decoration: InputDecoration(hintText: _isRecordingVoice ? 'Recording voice message...' : 'Message...', border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)))),
                  ])),
                  const SizedBox(width: 6),
                  CircleAvatar(backgroundColor: const Color(0xFFD4AF37), child: IconButton(icon: Icon(_sendingText ? Icons.hourglass_top : Icons.send, color: Colors.black), onPressed: (_chatReady && !_sendingText) ? _sendText : null)),
                ],
              ),
            ),
          ),
        ],
      ),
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

// ===== PROFILE HUB (WHATSAPP-STYLE "YOU" TAB) =====
class ProfileHubScreen extends StatelessWidget {
  final String myName;
  const ProfileHubScreen({super.key, required this.myName});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final uid = user?.uid;
    final profileStream = uid == null ? null :
        FirebaseFirestore.instance.collection('publicProfiles').doc(uid).snapshots();
    const cardColor = Color(0xFF171717);
    const gold = Color(0xFFD4AF37);

    Widget row(IconData icon, String title, {String? trailing, VoidCallback? onTap, bool external = false}) {
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
        leading: Icon(icon, color: Colors.white, size: 27),
        title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w500)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (trailing != null) Text(trailing, style: const TextStyle(color: Colors.white54, fontSize: 15)),
          Icon(external ? Icons.north_east : Icons.chevron_right, color: Colors.white54, size: 23),
        ]),
        onTap: onTap,
      );
    }

    void comingSoon(String feature) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$feature is not available yet.')),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
          children: [
            Row(children: [
              const Spacer(),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(myName: myName))),
                icon: const Icon(Icons.add_circle_outline, color: Color(0xFF25D366)),
                label: const Text('Account', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  backgroundColor: cardColor, side: const BorderSide(color: Color(0xFF333333)),
                  shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                tooltip: 'Settings',
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(myName: myName))),
                icon: const Icon(Icons.settings, color: Colors.white, size: 29),
                style: IconButton.styleFrom(backgroundColor: cardColor, shape: const CircleBorder(), padding: const EdgeInsets.all(14)),
              ),
            ]),
            const SizedBox(height: 18),
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: profileStream,
              builder: (context, snapshot) {
                final data = snapshot.data?.data() ?? <String, dynamic>{};
                final displayName = (data['displayName'] ?? user?.displayName ?? myName).toString();
                final photo = (data['photoUrl'] ?? user?.photoURL)?.toString();
                final about = (data['about'] ?? 'Hey there! I am using Hamza Jani.').toString();
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Align(alignment: Alignment.centerLeft, child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(28)),
                    child: Text(about, style: const TextStyle(color: Colors.white60, fontSize: 14)),
                  )),
                  const SizedBox(height: 22),
                  Row(children: [
                    CircleAvatar(
                      radius: 49, backgroundColor: const Color(0xFF292929),
                      backgroundImage: photo == null || photo.isEmpty ? null : NetworkImage(photo),
                      child: photo == null || photo.isEmpty ? const Icon(Icons.person, color: Colors.white70, size: 48) : null,
                    ),
                    const SizedBox(width: 20),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(displayName, style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 5),
                      Text('@$myName', style: const TextStyle(color: Colors.white70, fontSize: 16)),
                      if (user?.email != null) Text(user!.email!, style: const TextStyle(color: Colors.white54, fontSize: 13)),
                    ])),
                  ]),
                ]);
              },
            ),
            const SizedBox(height: 26),
            Row(children: [
              Expanded(child: _profileAction(context, 'Edit', Icons.edit_outlined, () =>
                Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(myName: myName))))),
              const SizedBox(width: 12),
              Expanded(child: _profileAction(context, 'Share', Icons.share_outlined, () async {
                final link = 'Hamza Jani profile: @$myName';
                await Clipboard.setData(ClipboardData(text: link));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Profile link copied to clipboard.')),
                );
              })),
            ]),
            const SizedBox(height: 28),
            _profileGroup([row(Icons.workspace_premium_outlined, 'Subscriptions', onTap: () => comingSoon('Subscriptions'), external: true)]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.near_me_outlined, 'Live location', trailing: 'None', onTap: () => comingSoon('Live location')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.devices_outlined, 'Linked devices', trailing: 'None', onTap: () => comingSoon('Linked devices')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.star_border, 'Starred', onTap: () => comingSoon('Starred messages')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.event_outlined, 'Events', onTap: () => comingSoon('Events')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([
              row(Icons.contact_page_outlined, 'Lists', onTap: () => comingSoon('Lists')),
              const Divider(height: 1, indent: 70, endIndent: 18, color: Color(0xFF333333)),
              row(Icons.campaign_outlined, 'Broadcasts', onTap: () => comingSoon('Broadcasts')),
            ]),
            const SizedBox(height: 18),
            _profileGroup([row(Icons.newspaper_outlined, 'What’s new on Hamza Jani', onTap: () => comingSoon('News'), external: true)]),
            const SizedBox(height: 24),
            const Center(child: Text('Settings are available at the top of this screen.', style: TextStyle(color: Colors.white54))),
          ],
        ),
      ),
    );
  }

  Widget _profileGroup(List<Widget> children) => Container(
    decoration: BoxDecoration(color: const Color(0xFF171717), borderRadius: BorderRadius.circular(28)),
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );

  Widget _profileAction(BuildContext context, String label, IconData icon, VoidCallback onTap) =>
    OutlinedButton.icon(
      onPressed: onTap, icon: Icon(icon, color: Colors.white), label: Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      style: OutlinedButton.styleFrom(
        backgroundColor: const Color(0xFF171717), side: BorderSide.none,
        shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(vertical: 15),
      ),
    );
}

// ===== PROFILE =====
class ProfileScreen extends StatefulWidget {
  final String myName;
  const ProfileScreen({super.key, required this.myName});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _name = TextEditingController();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();
  final _picker = img.ImagePicker();
  bool _loading = true;
  bool _saving = false;
  bool _discoverable = true;
  bool _phoneBusy = false;
  String? _verificationId;
  String _phoneMessage = '';
  String? _photo;
  String? _phone;
  String? _loadError;
  String _profileUsername = '';

  User? get _user => FirebaseAuth.instance.currentUser;
  DocumentReference<Map<String, dynamic>> get _userRef =>
      FirebaseFirestore.instance.collection('users').doc(
        _profileUsername.isNotEmpty ? _profileUsername : widget.myName);
  DocumentReference<Map<String, dynamic>>? get _publicRef {
    final uid = _user?.uid;
    if (uid == null) return null;
    return FirebaseFirestore.instance.collection('publicProfiles').doc(uid);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final user = _user;
      if (user == null) throw StateError('Please sign in again.');
      // Resolve the stable username before reading users/{username}; Auth
      // displayName is a display label and is not the account username.
      _profileUsername = await resolveCurrentUsername();
      final results = await Future.wait([
        _userRef.get(),
        FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid).get(),
      ]);
      final userData = results[0].data() ?? <String, dynamic>{};
      final publicData = results[1].data() ?? <String, dynamic>{};
      final data = <String, dynamic>{...publicData, ...userData};
      _name.text = (data['displayName'] ?? data['username'] ?? user.displayName ?? widget.myName).toString();
      _photo = (data['photoUrl'] ?? user.photoURL)?.toString();
      _phone = (data['phoneNumber'] ?? user.phoneNumber)?.toString();
      _phoneController.text = _phone ?? '';
      _discoverable = data['discoverableByPhone'] != false;
    } catch (e) {
      _loadError = e.toString();
      _name.text = _user?.displayName ?? widget.myName;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _sendPhoneOtp() async {
    if (_phoneBusy) return;
    final number = _phoneController.text.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (!RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(number)) {
      setState(() => _phoneMessage = 'Enter the full number with country code, for example +971501234567.');
      return;
    }
    final user = _user;
    if (user == null) {
      setState(() => _phoneMessage = 'Please sign in again.');
      return;
    }
    setState(() { _phoneBusy = true; _phoneMessage = 'Sending verification code…'; });
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: number,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) async {
          try {
            final linked = await user.linkWithCredential(credential);
            await _storeLinkedPhone(linked.user!, number);
            if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Phone number linked and verified.'; });
          } catch (e) {
            if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not link phone: $e'; });
          }
        },
        verificationFailed: (error) {
          if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Phone verification failed: ${error.message ?? error.code}'; });
        },
        codeSent: (id, _) {
          if (mounted) setState(() { _verificationId = id; _phoneBusy = false; _phoneMessage = 'Code sent. Enter the 6-digit code.'; });
        },
        codeAutoRetrievalTimeout: (id) { _verificationId = id; if (mounted) setState(() => _phoneBusy = false); },
      );
    } catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not send code: $e'; });
    }
  }

  Future<void> _verifyAndLinkPhone() async {
    final id = _verificationId;
    final code = _otpController.text.trim();
    final number = _phoneController.text.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (id == null || code.length != 6) {
      setState(() => _phoneMessage = 'Enter the 6-digit verification code.');
      return;
    }
    final user = _user;
    if (user == null) return;
    setState(() => _phoneBusy = true);
    try {
      final credential = PhoneAuthProvider.credential(verificationId: id, smsCode: code);
      final linked = await user.linkWithCredential(credential);
      await _storeLinkedPhone(linked.user!, number);
      if (mounted) setState(() { _verificationId = null; _otpController.clear(); _phoneBusy = false; _phoneMessage = 'Phone number linked and verified.'; });
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = e.code == 'credential-already-in-use' ? 'This phone number is already linked to another account.' : (e.message ?? 'Phone verification failed.'); });
    } catch (e) {
      if (mounted) setState(() { _phoneBusy = false; _phoneMessage = 'Could not link phone: $e'; });
    }
  }

  Future<void> _storeLinkedPhone(User user, String number) async {
    _phone = number;
    await FirebaseFirestore.instance.collection('privateUsers').doc(user.uid)
        .set({'phoneNumber': number}, SetOptions(merge: true));
    final digits = number.replaceAll(RegExp(r'[^0-9]'), '');
    if (_discoverable) {
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'phoneNumber': number, 'phoneSearch': digits, 'discoverableByPhone': true}, SetOptions(merge: true));
      await _userRef.set({'phoneNumber': number, 'phoneSearch': digits, 'discoverableByPhone': true}, SetOptions(merge: true));
    } else {
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'phoneNumber': FieldValue.delete(), 'phoneSearch': FieldValue.delete(), 'discoverableByPhone': false}, SetOptions(merge: true));
      await _userRef.set({'phoneNumber': FieldValue.delete(), 'phoneSearch': FieldValue.delete(), 'discoverableByPhone': false}, SetOptions(merge: true));
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final user = _user;
    if (name.isEmpty || user == null) return;
    setState(() => _saving = true);
    try {
      final phoneDigits = _phone?.replaceAll(RegExp(r'[^0-9]'), '');
      final currentUsername = _profileUsername.isNotEmpty
          ? _profileUsername : widget.myName.trim().toLowerCase();
      final isPhoneUsername = currentUsername.startsWith('+') &&
          RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(currentUsername);
      final publicUsername = isPhoneUsername && !_discoverable
          ? 'user_${user.uid.substring(0, 8)}'
          : currentUsername;
      await _userRef.set({
        'uid': user.uid,
        'username': publicUsername,
        'displayName': name,
        'displayNameLower': name.toLowerCase(),
        'photoUrl': _photo,
        'discoverableByPhone': _discoverable,
        if (_discoverable && _phone != null) 'phoneNumber': _phone,
        if (_discoverable && phoneDigits != null && phoneDigits.isNotEmpty)
          'phoneSearch': phoneDigits,
        if (!_discoverable) 'phoneNumber': FieldValue.delete(),
        if (!_discoverable) 'phoneSearch': FieldValue.delete(),
      }, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('privateUsers').doc(user.uid)
          .set({if (_phone != null) 'phoneNumber': _phone}, SetOptions(merge: true));
      await _publicRef!.set({
        'uid': user.uid,
        'username': publicUsername,
        'displayName': name,
        'displayNameLower': name.toLowerCase(),
        'photoUrl': _photo,
        'discoverableByPhone': _discoverable,
        'online': true,
        if (_discoverable && _phone != null) 'phoneNumber': _phone,
        if (_discoverable && phoneDigits != null && phoneDigits.isNotEmpty)
          'phoneSearch': phoneDigits,
        if (!_discoverable) 'phoneNumber': FieldValue.delete(),
        if (!_discoverable) 'phoneSearch': FieldValue.delete(),
      }, SetOptions(merge: true));
      // Keep both exact-key discovery directories in sync with profile edits.
      // Otherwise changing a display name/photo or repairing an older profile
      // can leave the username directory pointing at stale profile data.
      final db = FirebaseFirestore.instance;
      await db.collection('usernameDirectory').doc(publicUsername.toLowerCase()).set({
        'uid': user.uid,
        'username': publicUsername.toLowerCase(),
        'displayName': name,
        'photoUrl': _photo ?? '',
        'online': true,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      final verifiedEmail = user.email?.trim().toLowerCase();
      if (verifiedEmail != null && verifiedEmail.isNotEmpty && user.emailVerified) {
        await db.collection('emailDirectory').doc(verifiedEmail).set({
          'uid': user.uid,
          'email': verifiedEmail,
          'username': publicUsername.toLowerCase(),
          'displayName': name,
          'photoUrl': _photo ?? '',
          'online': true,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }
      _profileUsername = publicUsername.toLowerCase();
      await user.updateDisplayName(name);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile saved successfully')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save profile: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _changePhoto() async {
    try {
      final file = await _picker.pickImage(
        source: img.ImageSource.gallery,
        imageQuality: 75,
      );
      if (file == null) return;
      setState(() => _loading = true);
      final url = await uploadToCloudinary(File(file.path), 'image');
      if (url == null) throw StateError('Photo upload failed. Please try again.');
      final user = _user;
      if (user == null) throw StateError('Please sign in again.');
      await _userRef.set({'photoUrl': url}, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('publicProfiles').doc(user.uid)
          .set({'photoUrl': url}, SetOptions(merge: true));
      final verifiedEmail = user.email?.trim().toLowerCase();
      if (verifiedEmail != null && verifiedEmail.isNotEmpty && user.emailVerified) {
        await FirebaseFirestore.instance.collection('emailDirectory').doc(verifiedEmail)
            .set({'photoUrl': url, 'updatedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
      }
      if (mounted) setState(() { _photo = url; _loading = false; });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update photo: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
        title: const Text('My Profile'),
        backgroundColor: const Color(0xFF101010),
        foregroundColor: const Color(0xFFD4AF37),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)))
          : ListView(
              padding: const EdgeInsets.all(22),
              children: [
                if (_loadError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text('Some profile details could not be loaded. You can still update your profile. ($_loadError)',
                      style: const TextStyle(color: Colors.orangeAccent)),
                  ),
                Center(
                  child: GestureDetector(
                    onTap: _changePhoto,
                    child: CircleAvatar(
                      radius: 54,
                      backgroundColor: const Color(0xFF332A16),
                      backgroundImage: _photo == null || _photo!.isEmpty
                          ? null : NetworkImage(_photo!),
                      child: _photo == null || _photo!.isEmpty
                          ? const Icon(Icons.add_a_photo, size: 38, color: Color(0xFFD4AF37))
                          : null,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                const Center(child: Text('Tap photo to change it', style: TextStyle(color: Colors.white60))),
                const SizedBox(height: 24),
                TextField(
                  controller: _name,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Display name',
                    prefixIcon: Icon(Icons.person_outline),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.alternate_email, color: Color(0xFFD4AF37)),
                  title: const Text('Username'),
                  subtitle: Text('@${widget.myName}'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.email_outlined, color: Color(0xFFD4AF37)),
                  title: const Text('Email'),
                  subtitle: Text(_user?.email ?? 'Not linked'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Link phone number',
                    hintText: '+971501234567',
                    helperText: 'Include your country code. We will verify it by SMS.',
                    prefixIcon: Icon(Icons.phone, color: Color(0xFFD4AF37)),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                if (_verificationId != null) ...[
                  TextField(
                    controller: _otpController,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'SMS verification code',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _phoneBusy ? null : (_verificationId == null ? _sendPhoneOtp : _verifyAndLinkPhone),
                    child: Text(_phoneBusy ? 'PLEASE WAIT…' : (_verificationId == null ? 'SEND SMS CODE' : 'VERIFY & LINK PHONE')),
                  ),
                ),
                if (_phoneMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 8),
                    child: Text(_phoneMessage, style: const TextStyle(color: Colors.orangeAccent)),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Allow people to find me by phone'),
                  value: _discoverable,
                  onChanged: (value) => setState(() => _discoverable = value),
                  activeThumbColor: const Color(0xFFD4AF37),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'SAVING…' : 'SAVE PROFILE'),
                ),
              ],
            ),
    );
  }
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
class StatusViewer extends StatelessWidget {
  final Map<String, dynamic> data;
  const StatusViewer({super.key, required this.data});

  Future<void> _messagePoster(BuildContext context) async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please sign in to message this person.')),
      );
      return;
    }
    final ownerUid = (data['ownerUid'] ?? '').toString();
    if (ownerUid.isNotEmpty && ownerUid == me.uid) return;

    try {
      var username = (data['owner'] ?? '').toString().trim();
      if (ownerUid.isNotEmpty) {
        final profile = await FirebaseFirestore.instance
            .collection('publicProfiles').doc(ownerUid).get();
        final verifiedUsername = profile.data()?['username']?.toString().trim();
        if (verifiedUsername != null && verifiedUsername.isNotEmpty) {
          username = verifiedUsername;
        }
      }
      if (username.isEmpty) {
        throw StateError('This status owner has no available chat username.');
      }
      final myName = await resolveCurrentUsername();
      if (!context.mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChatScreen(myName: myName, otherName: username,
          otherUid: ownerUid.isEmpty ? null : ownerUid),
      ));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open chat: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = data['type'] == 'image';
    final me = FirebaseAuth.instance.currentUser;
    final ownerUid = (data['ownerUid'] ?? '').toString();
    final isMine = (ownerUid.isNotEmpty && ownerUid == me?.uid) ||
        (ownerUid.isEmpty && (data['owner'] ?? '') == me?.displayName);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text((data['displayName'] ?? 'Status').toString()),
      ),
      body: Center(
        child: image
            ? InteractiveViewer(child: Image.network(
                (data['mediaUrl'] ?? '').toString(), fit: BoxFit.contain))
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Text((data['text'] ?? '').toString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 26)),
              ),
      ),
      bottomNavigationBar: isMine
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: ElevatedButton.icon(
                  onPressed: () => _messagePoster(context),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Message'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD4AF37),
                    foregroundColor: Colors.black,
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
            ),
    );
  }
}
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
  final TextEditingController _inCallMsgController = TextEditingController();
  bool _showInCallChat = false;
  bool _inCallChatLoading = false;
  bool _sendingInCallMessage = false;
  String? _inCallChatId;
  String? _inCallOtherUid;
  String? _inCallChatError;

  @override
  void initState() {
    super.initState();
    // Keep the display awake while the user is actively on a call.
    unawaited(WakelockPlus.enable().catchError((Object e) {
      debugPrint('Could not keep call screen awake: $e');
    }));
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
  Future<void> _openInCallChat() async {
    if (_showInCallChat) {
      if (mounted) setState(() => _showInCallChat = false);
      return;
    }
    if (_inCallChatId != null) {
      if (mounted) setState(() => _showInCallChat = true);
      return;
    }
    if (mounted) setState(() { _inCallChatLoading = true; _inCallChatError = null; });
    try {
      final me = FirebaseAuth.instance.currentUser;
      if (me == null) throw StateError('Please sign in again.');
      final call = await FirebaseFirestore.instance.collection('calls').doc(widget.callId).get();
      final data = call.data();
      if (!call.exists || data == null) throw StateError('Call details are unavailable.');
      final callerUid = (data['callerUid'] ?? '').toString();
      final calleeUid = (data['calleeUid'] ?? '').toString();
      if (me.uid != callerUid && me.uid != calleeUid) {
        throw StateError('You are not a participant in this call.');
      }
      final otherUid = me.uid == callerUid ? calleeUid : callerUid;
      if (otherUid.isEmpty || otherUid == me.uid) throw StateError('The other caller account could not be identified.');
      final ownUsername = await resolveCurrentUsername();
      final otherUsername = (me.uid == callerUid
          ? data['calleeUsername'] : data['callerUsername'])
          ?.toString().trim().toLowerCase();
      final chatOtherUsername = (otherUsername == null || otherUsername.isEmpty)
          ? widget.otherName.trim().toLowerCase() : otherUsername;
      final pairs = <MapEntry<String, String>>[
        MapEntry(ownUsername, me.uid),
        MapEntry(chatOtherUsername, otherUid),
      ]..sort((a, b) => a.key.compareTo(b.key));
      final chatId = '${pairs[0].key}_${pairs[1].key}';
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      await chatRef.set({
        'participants': pairs.map((p) => p.key).toList(),
        'participantUids': pairs.map((p) => p.value).toList(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) setState(() {
        _inCallChatId = chatId;
        _inCallOtherUid = otherUid;
        _showInCallChat = true;
      });
    } catch (e) {
      if (mounted) setState(() => _inCallChatError = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _inCallChatLoading = false);
    }
  }

  Future<void> _sendInCallMessage() async {
    final text = _inCallMsgController.text.trim();
    if (text.isEmpty || _sendingInCallMessage || _inCallChatId == null || _inCallOtherUid == null) return;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) return;
    setState(() => _sendingInCallMessage = true);
    try {
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(_inCallChatId);
      await chatRef.collection('messages').add({
        'from': widget.myName,
        'to': widget.otherName,
        'senderUid': me.uid,
        'recipientUid': _inCallOtherUid,
        'type': 'text',
        'text': text,
        'url': '',
        'createdAt': FieldValue.serverTimestamp(),
      });
      await chatRef.set({
        'lastMessage': text,
        'lastSender': widget.myName,
        'lastSenderUid': me.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) _inCallMsgController.clear();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Message not sent: $e')),
      );
    } finally {
      if (mounted) setState(() => _sendingInCallMessage = false);
    }
  }

  Widget _buildInCallChatPanel() {
    final user = FirebaseAuth.instance.currentUser;
    if (_inCallChatError != null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFF171717), borderRadius: BorderRadius.circular(16)),
        child: Text(_inCallChatError!, style: const TextStyle(color: Colors.white)),
      );
    }
    if (_inCallChatId == null || user == null) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
    }
    final stream = FirebaseFirestore.instance.collection('chats').doc(_inCallChatId)
        .collection('messages').orderBy('createdAt').snapshots();
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF171717),
        border: Border.all(color: const Color(0xFF80651F)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(children: [
            const Icon(Icons.chat_bubble_outline, color: Color(0xFFD4AF37), size: 18),
            const SizedBox(width: 8),
            const Expanded(child: Text('In-call messages', style: TextStyle(color: Color(0xFFD4AF37), fontWeight: FontWeight.bold))),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _showInCallChat = false),
              icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white),
            ),
          ]),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: stream,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Center(child: Text('Could not load messages: ${snapshot.error}', style: const TextStyle(color: Colors.white70, fontSize: 12)));
              if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: Color(0xFFD4AF37)));
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) return const Center(child: Text('Say hello while you talk.', style: TextStyle(color: Colors.white54)));
              return ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                itemCount: docs.length,
                itemBuilder: (context, index) {
                  final data = docs[index].data() as Map<String, dynamic>;
                  final mine = data['senderUid'] == user.uid;
                  final created = data['createdAt'];
                  final time = created is Timestamp
                      ? TimeOfDay.fromDateTime(created.toDate()).format(context)
                      : 'Sending…';
                  return Align(
                    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 250),
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: mine ? const Color(0xFF493A16) : const Color(0xFF292929),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Align(alignment: Alignment.centerLeft, child: Text((data['text'] ?? '').toString(), style: const TextStyle(color: Colors.white))),
                        Text(time, style: const TextStyle(color: Colors.white54, fontSize: 10)),
                      ]),
                    ),
                  );
                },
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(children: [
            Expanded(child: TextField(
              controller: _inCallMsgController,
              style: const TextStyle(color: Colors.white),
              minLines: 1,
              maxLines: 2,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendInCallMessage(),
              decoration: InputDecoration(
                hintText: 'Message…',
                hintStyle: const TextStyle(color: Colors.white54),
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF292929),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
              ),
            )),
            IconButton(
              onPressed: _sendingInCallMessage ? null : _sendInCallMessage,
              icon: _sendingInCallMessage
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFD4AF37)))
                  : const Icon(Icons.send, color: Color(0xFFD4AF37)),
            ),
          ]),
        ),
      ]),
    );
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
    unawaited(WakelockPlus.disable().catchError((Object e) {
      debugPrint('Could not release call screen wakelock: $e');
    }));
    _callTimeout?.cancel();
    _callSub?.cancel(); _candSub?.cancel();
    _pc?.close(); _localStream?.dispose(); _local.dispose(); _remote.dispose();
    _inCallMsgController.dispose();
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
            if (_showInCallChat)
              Positioned(
                left: 12, right: 12, bottom: 104, height: 260,
                child: _buildInCallChatPanel(),
              ),
            Positioned(bottom: 30, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              FloatingActionButton(
                heroTag: 'in_call_chat_${widget.callId}',
                backgroundColor: _showInCallChat ? const Color(0xFFD4AF37) : Colors.grey.shade800,
                onPressed: _inCallChatLoading ? null : _openInCallChat,
                child: _inCallChatLoading
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                    : Icon(_showInCallChat ? Icons.chat : Icons.chat_bubble_outline, color: _showInCallChat ? Colors.black : Colors.white),
              ),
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
