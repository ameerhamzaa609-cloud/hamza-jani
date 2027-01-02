import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

const String _pairingWorkerUrl = String.fromEnvironment('CALL_PUSH_WORKER_URL', defaultValue: 'https://hamza-jani-call-push.ameerhamzaa609.workers.dev');

Future<Map<String, dynamic>> _pairingWorkerPost(String path, Map<String, dynamic> body) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw Exception('Please sign in again.');
  final idToken = await user.getIdToken();
  final response = await http.post(
    Uri.parse('${_pairingWorkerUrl.replaceFirst(RegExp(r'/\
import 'package:mobile_scanner/mobile_scanner.dart';

class LinkedDevicesScreen extends StatelessWidget {
  const LinkedDevicesScreen({super.key});
  static const Color _gold = Color(0xFFD4AF37);
  static const Color _background = Color(0xFF101010);

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(backgroundColor: _background, foregroundColor: _gold, title: const Text('Linked devices')),
      body: user == null
          ? const Center(child: Text('Please sign in again.', style: TextStyle(color: Colors.white70)))
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(vertical: 14)),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _LinkDeviceScannerScreen())),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Link a device'),
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 4, 18, 14),
                child: Align(alignment: Alignment.centerLeft, child: Text('Computers linked to your Hamza Jani account', style: TextStyle(color: Colors.white60, fontSize: 13))),
              ),
              Expanded(
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance.collection('linkedDevices').where('uid', isEqualTo: user.uid).snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Could not load linked devices. Please try again later.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70))));
                    if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: _gold));
                    final devices = snapshot.data!.docs.toList()..sort((a, b) {
                      final aTime = a.data()['createdAt'];
                      final bTime = b.data()['createdAt'];
                      final aDate = aTime is Timestamp ? aTime.toDate() : DateTime.fromMillisecondsSinceEpoch(0);
                      final bDate = bTime is Timestamp ? bTime.toDate() : DateTime.fromMillisecondsSinceEpoch(0);
                      return bDate.compareTo(aDate);
                    });
                    if (devices.isEmpty) return const Center(child: Padding(padding: EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.devices_other, size: 48, color: Colors.white38), SizedBox(height: 12),
                      Text('No linked computers', style: TextStyle(color: Colors.white)), SizedBox(height: 6),
                      Text('Scan the QR code shown on Hamza Jani Web to link a computer.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white54)),
                    ])));
                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                      itemCount: devices.length,
                      separatorBuilder: (_, __) => const Divider(color: Colors.white12, height: 1),
                      itemBuilder: (context, index) {
                        final doc = devices[index];
                        final data = doc.data();
                        final active = data['status'] == 'active';
                        final label = (data['label'] ?? 'Web browser').toString();
                        final created = data['createdAt'];
                        final dateText = created is Timestamp ? _formatDate(created.toDate()) : 'Recently linked';
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                          leading: const CircleAvatar(backgroundColor: Color(0xFF292929), child: Icon(Icons.computer, color: _gold)),
                          title: Text(label, style: const TextStyle(color: Colors.white)),
                          subtitle: Text(active ? 'Linked · $dateText' : 'Revoked · $dateText', style: const TextStyle(color: Colors.white54, fontSize: 12)),
                          trailing: active ? IconButton(tooltip: 'Unlink device', icon: const Icon(Icons.link_off, color: Colors.redAccent), onPressed: () => _revokeDevice(context, doc.id)) : const Icon(Icons.block, color: Colors.white30, size: 20),
                        );
                      },
                    );
                  },
                ),
              ),
            ]),
    );
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final year = local.year.toString();
    final hour = (local.hour % 12 == 0 ? 12 : local.hour % 12).toString();
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day/$month/$year, $hour:$minute ' + (local.hour >= 12 ? 'PM' : 'AM');
  }

  static Future<void> _revokeDevice(BuildContext context, String deviceId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF202020),
        title: const Text('Unlink this computer?', style: TextStyle(color: Colors.white)),
        content: const Text('It will lose access to your Hamza Jani account.', style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Unlink', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _pairingWorkerPost('/web-pairing/revoke', <String, dynamic>{'deviceId': deviceId});
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Computer unlinked.')));
    } catch (error) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
    }
  }
}

class _LinkDeviceScannerScreen extends StatefulWidget {
  const _LinkDeviceScannerScreen();
  @override
  State<_LinkDeviceScannerScreen> createState() => _LinkDeviceScannerScreenState();
}

class _LinkDeviceScannerScreenState extends State<_LinkDeviceScannerScreen> {
  final MobileScannerController _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _handlingScan = false;

  @override
  void dispose() { _controller.dispose(); super.dispose(); }

  Future<void> _handleCapture(BarcodeCapture capture) async {
    if (_handlingScan) return;
    final raw = capture.barcodes.map((barcode) => barcode.rawValue).whereType<String>().firstWhere((value) => value.isNotEmpty, orElse: () => '');
    if (raw.isEmpty) return;
    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const FormatException();
      payload = Map<String, dynamic>.from(decoded);
    } catch (_) { return; }
    final pairingId = payload['pairingId'];
    final pairingSecret = payload['pairingSecret'];
    if (payload['v'] != 1 || pairingId is! String || !RegExp(r'^[0-9a-f-]{36}$', caseSensitive: false).hasMatch(pairingId) || pairingSecret is! String || pairingSecret.length < 32 || pairingSecret.length > 128) return;
    _handlingScan = true;
    await _controller.stop();
    if (!mounted) return;
    final approved = await showDialog<bool>(
      context: context, barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF202020),
        title: const Text('Link this computer?', style: TextStyle(color: Colors.white)),
        content: const Text('Only approve this if you are looking at the QR code on your own computer.', style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD4AF37)), onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Approve', style: TextStyle(color: Colors.black))),
        ],
      ),
    );
    if (!mounted) return;
    if (approved != true) { _handlingScan = false; await _controller.start(); return; }
    try {
      await _pairingWorkerPost('/web-pairing/approve', <String, dynamic>{'pairingId': pairingId, 'pairingSecret': pairingSecret, 'deviceLabel': 'Desktop browser'});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Computer linked successfully.')));
        Navigator.pop(context, true);
      }
    } catch (error) {
      _handlingScan = false;
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(error.toString().replaceFirst('Exception: ', '')))); await _controller.start(); }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF101010),
    appBar: AppBar(backgroundColor: const Color(0xFF101010), foregroundColor: const Color(0xFFD4AF37), title: const Text('Scan QR code')),
    body: Column(children: [
      const Padding(padding: EdgeInsets.fromLTRB(24, 22, 24, 18), child: Text('Open Hamza Jani Web on your computer and scan its QR code.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, fontSize: 15))),
      Expanded(child: Padding(padding: const EdgeInsets.all(22), child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(fit: StackFit.expand, children: [
          MobileScanner(controller: _controller, onDetect: (capture) => unawaited(_handleCapture(capture))),
          IgnorePointer(child: Center(child: Container(width: 250, height: 250, decoration: BoxDecoration(border: Border.all(color: const Color(0xFFD4AF37), width: 4), borderRadius: BorderRadius.circular(22))))),
        ]),
      ))),
      const Padding(padding: EdgeInsets.fromLTRB(24, 0, 24, 28), child: Text('Keep the QR code inside the frame.', style: TextStyle(color: Colors.white54))),
    ]),
  );
}
), '')}$path'),
    headers: {'content-type': 'application/json', 'authorization': 'Bearer $idToken'},
    body: jsonEncode(body),
  ).timeout(const Duration(seconds: 20));
  Map<String, dynamic> data = {};
  try { data = Map<String, dynamic>.from(jsonDecode(response.body) as Map); } catch (_) {}
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw Exception(data['error']?.toString() ?? 'Device linking request failed.');
  }
  return data;
}
import 'package:mobile_scanner/mobile_scanner.dart';

class LinkedDevicesScreen extends StatelessWidget {
  const LinkedDevicesScreen({super.key});
  static const Color _gold = Color(0xFFD4AF37);
  static const Color _background = Color(0xFF101010);

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(backgroundColor: _background, foregroundColor: _gold, title: const Text('Linked devices')),
      body: user == null
          ? const Center(child: Text('Please sign in again.', style: TextStyle(color: Colors.white70)))
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(vertical: 14)),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _LinkDeviceScannerScreen())),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Link a device'),
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 4, 18, 14),
                child: Align(alignment: Alignment.centerLeft, child: Text('Computers linked to your Hamza Jani account', style: TextStyle(color: Colors.white60, fontSize: 13))),
              ),
              Expanded(
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance.collection('linkedDevices').where('uid', isEqualTo: user.uid).snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Could not load linked devices. Please try again later.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70))));
                    if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: _gold));
                    final devices = snapshot.data!.docs.toList()..sort((a, b) {
                      final aTime = a.data()['createdAt'];
                      final bTime = b.data()['createdAt'];
                      final aDate = aTime is Timestamp ? aTime.toDate() : DateTime.fromMillisecondsSinceEpoch(0);
                      final bDate = bTime is Timestamp ? bTime.toDate() : DateTime.fromMillisecondsSinceEpoch(0);
                      return bDate.compareTo(aDate);
                    });
                    if (devices.isEmpty) return const Center(child: Padding(padding: EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.devices_other, size: 48, color: Colors.white38), SizedBox(height: 12),
                      Text('No linked computers', style: TextStyle(color: Colors.white)), SizedBox(height: 6),
                      Text('Scan the QR code shown on Hamza Jani Web to link a computer.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white54)),
                    ])));
                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                      itemCount: devices.length,
                      separatorBuilder: (_, __) => const Divider(color: Colors.white12, height: 1),
                      itemBuilder: (context, index) {
                        final doc = devices[index];
                        final data = doc.data();
                        final active = data['status'] == 'active';
                        final label = (data['label'] ?? 'Web browser').toString();
                        final created = data['createdAt'];
                        final dateText = created is Timestamp ? _formatDate(created.toDate()) : 'Recently linked';
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                          leading: const CircleAvatar(backgroundColor: Color(0xFF292929), child: Icon(Icons.computer, color: _gold)),
                          title: Text(label, style: const TextStyle(color: Colors.white)),
                          subtitle: Text(active ? 'Linked · $dateText' : 'Revoked · $dateText', style: const TextStyle(color: Colors.white54, fontSize: 12)),
                          trailing: active ? IconButton(tooltip: 'Unlink device', icon: const Icon(Icons.link_off, color: Colors.redAccent), onPressed: () => _revokeDevice(context, doc.id)) : const Icon(Icons.block, color: Colors.white30, size: 20),
                        );
                      },
                    );
                  },
                ),
              ),
            ]),
    );
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final year = local.year.toString();
    final hour = (local.hour % 12 == 0 ? 12 : local.hour % 12).toString();
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day/$month/$year, $hour:$minute ' + (local.hour >= 12 ? 'PM' : 'AM');
  }

  static Future<void> _revokeDevice(BuildContext context, String deviceId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF202020),
        title: const Text('Unlink this computer?', style: TextStyle(color: Colors.white)),
        content: const Text('It will lose access to your Hamza Jani account.', style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Unlink', style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await FirebaseFunctions.instance.httpsCallable('revokeWebDevice').call(<String, dynamic>{'deviceId': deviceId});
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Computer unlinked.')));
    } on FirebaseFunctionsException catch (error) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message ?? 'Could not unlink this computer.')));
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not unlink this computer. Please try again.')));
    }
  }
}

class _LinkDeviceScannerScreen extends StatefulWidget {
  const _LinkDeviceScannerScreen();
  @override
  State<_LinkDeviceScannerScreen> createState() => _LinkDeviceScannerScreenState();
}

class _LinkDeviceScannerScreenState extends State<_LinkDeviceScannerScreen> {
  final MobileScannerController _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _handlingScan = false;

  @override
  void dispose() { _controller.dispose(); super.dispose(); }

  Future<void> _handleCapture(BarcodeCapture capture) async {
    if (_handlingScan) return;
    final raw = capture.barcodes.map((barcode) => barcode.rawValue).whereType<String>().firstWhere((value) => value.isNotEmpty, orElse: () => '');
    if (raw.isEmpty) return;
    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const FormatException();
      payload = Map<String, dynamic>.from(decoded);
    } catch (_) { return; }
    final pairingId = payload['pairingId'];
    final pairingSecret = payload['pairingSecret'];
    if (payload['v'] != 1 || pairingId is! String || !RegExp(r'^[0-9a-f-]{36}$', caseSensitive: false).hasMatch(pairingId) || pairingSecret is! String || pairingSecret.length < 32 || pairingSecret.length > 128) return;
    _handlingScan = true;
    await _controller.stop();
    if (!mounted) return;
    final approved = await showDialog<bool>(
      context: context, barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF202020),
        title: const Text('Link this computer?', style: TextStyle(color: Colors.white)),
        content: const Text('Only approve this if you are looking at the QR code on your own computer.', style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD4AF37)), onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Approve', style: TextStyle(color: Colors.black))),
        ],
      ),
    );
    if (!mounted) return;
    if (approved != true) { _handlingScan = false; await _controller.start(); return; }
    try {
      await FirebaseFunctions.instance.httpsCallable('approveWebPairing').call(<String, dynamic>{'pairingId': pairingId, 'pairingSecret': pairingSecret, 'deviceLabel': 'Desktop browser'});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Computer linked successfully.')));
        Navigator.pop(context, true);
      }
    } on FirebaseFunctionsException catch (error) {
      _handlingScan = false;
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message ?? 'Could not link this computer.'))); await _controller.start(); }
    } catch (_) {
      _handlingScan = false;
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not link this computer. Please try again.'))); await _controller.start(); }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF101010),
    appBar: AppBar(backgroundColor: const Color(0xFF101010), foregroundColor: const Color(0xFFD4AF37), title: const Text('Scan QR code')),
    body: Column(children: [
      const Padding(padding: EdgeInsets.fromLTRB(24, 22, 24, 18), child: Text('Open Hamza Jani Web on your computer and scan its QR code.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, fontSize: 15))),
      Expanded(child: Padding(padding: const EdgeInsets.all(22), child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(fit: StackFit.expand, children: [
          MobileScanner(controller: _controller, onDetect: (capture) => unawaited(_handleCapture(capture))),
          IgnorePointer(child: Center(child: Container(width: 250, height: 250, decoration: BoxDecoration(border: Border.all(color: const Color(0xFFD4AF37), width: 4), borderRadius: BorderRadius.circular(22))))),
        ]),
      ))),
      const Padding(padding: EdgeInsets.fromLTRB(24, 0, 24, 28), child: Text('Keep the QR code inside the frame.', style: TextStyle(color: Colors.white54))),
    ]),
  );
}
