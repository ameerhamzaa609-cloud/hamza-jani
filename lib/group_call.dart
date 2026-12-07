import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;
import 'package:wakelock_plus/wakelock_plus.dart';

const _groupTurnConfigUrl = String.fromEnvironment('TURN_CONFIG_URL');
const _gold = Color(0xFFD4AF37);
const _dark = Color(0xFF090909);

/// Separate six-person group-call flow. It deliberately does not reuse or
/// modify the existing one-to-one CallScreen or /calls signaling documents.
class GroupCallLobby extends StatefulWidget {
  final String myName;
  const GroupCallLobby({super.key, required this.myName});

  @override
  State<GroupCallLobby> createState() => _GroupCallLobbyState();
}

class _GroupCallLobbyState extends State<GroupCallLobby> {
  final Set<String> _selected = <String>{};
  bool _creating = false;
  bool _video = false;

  String get _uid => FirebaseAuth.instance.currentUser!.uid;

  Future<void> _startGroupCall(List<QueryDocumentSnapshot<Map<String, dynamic>>> contacts) async {
    if (_creating) return;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) return;
    final chosen = contacts.where((d) => _selected.contains((d.data()['uid'] ?? '').toString())).toList();
    if (chosen.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Select at least one saved Hamza Jani contact.')));
      return;
    }
    if (chosen.length > 5) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('A group call supports up to 6 people including you.')));
      return;
    }
    setState(() => _creating = true);
    try {
      final uids = <String>[me.uid];
      final names = <String>[widget.myName];
      for (final doc in chosen) {
        final data = doc.data();
        final uid = (data['uid'] ?? '').toString().trim();
        if (uid.isEmpty || uid == me.uid || uids.contains(uid)) continue;
        uids.add(uid);
        final name = (data['username'] ?? data['name'] ?? 'Contact').toString().trim();
        names.add(name.isEmpty ? 'Contact' : name);
      }
      if (uids.length < 2 || uids.length > 6) {
        throw StateError('Choose between 1 and 5 other saved users.');
      }
      final call = FirebaseFirestore.instance.collection('groupCalls').doc();
      await call.set({
        'hostUid': me.uid,
        'participantUids': uids,
        'participantNames': names,
        'isVideo': _video,
        'status': 'ringing',
        'createdAt': FieldValue.serverTimestamp(),
      });
      // Write member records after the parent exists so Firestore rules can
      // securely validate every member against the committed participant list.
      final batch = FirebaseFirestore.instance.batch();
      for (var i = 0; i < uids.length; i++) {
        batch.set(call.collection('members').doc(uids[i]), {
          'uid': uids[i],
          'displayName': names[i],
          'status': i == 0 ? 'joined' : 'invited',
          if (i == 0) 'joinedAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      await call.update({'invitesReadyAt': FieldValue.serverTimestamp()});
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => GroupCallScreen(
        callId: call.id,
        myName: widget.myName,
        participantUids: uids,
        participantNames: names,
        isVideo: _video,
        isHost: true,
      )));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not start group call: $e')));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _joinCall(QueryDocumentSnapshot<Map<String, dynamic>> doc) async {
    final data = doc.data();
    final uids = (data['participantUids'] as List? ?? const []).map((v) => v.toString()).toList();
    final names = (data['participantNames'] as List? ?? const []).map((v) => v.toString()).toList();
    final me = FirebaseAuth.instance.currentUser;
    if (me == null || !uids.contains(me.uid)) return;
    final index = uids.indexOf(me.uid);
    final myName = index >= 0 && index < names.length ? names[index] : widget.myName;
    try {
      await doc.reference.collection('members').doc(me.uid).set({
        'uid': me.uid, 'displayName': myName, 'status': 'joined',
        'joinedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => GroupCallScreen(
        callId: doc.id,
        myName: myName,
        participantUids: uids,
        participantNames: names,
        isVideo: data['isVideo'] == true,
        isHost: data['hostUid'] == me.uid,
      )));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not join group call: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final contactsStream = FirebaseFirestore.instance.collection('savedContacts')
        .doc(_uid).collection('contacts').snapshots();
    final incomingStream = FirebaseFirestore.instance.collection('groupCalls')
        .where('participantUids', arrayContains: _uid).limit(30).snapshots();
    return Scaffold(
      backgroundColor: _dark,
      appBar: AppBar(
        backgroundColor: _dark,
        foregroundColor: Colors.white,
        title: const Text('Group Calls'),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: incomingStream,
        builder: (context, callsSnapshot) {
          final activeCalls = (callsSnapshot.data?.docs ?? []).where((d) {
            final data = d.data();
            return data['status'] == 'ringing' || data['status'] == 'active';
          }).toList();
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: contactsStream,
            builder: (context, contactsSnapshot) {
              if (contactsSnapshot.hasError) return Center(child: Text('Contacts unavailable: ${contactsSnapshot.error}', style: const TextStyle(color: Colors.white70)));
              if (!contactsSnapshot.hasData) return const Center(child: CircularProgressIndicator(color: _gold));
              final contacts = contactsSnapshot.data!.docs.where((d) {
                final data = d.data();
                final uid = (data['uid'] ?? '').toString();
                return uid.isNotEmpty && uid != _uid;
              }).toList();
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text('Incoming / active group calls', style: TextStyle(color: _gold, fontWeight: FontWeight.bold, fontSize: 17)),
                  const SizedBox(height: 8),
                  if (callsSnapshot.hasError)
                    Text('Could not check group invitations: ${callsSnapshot.error}', style: const TextStyle(color: Colors.white70))
                  else if (activeCalls.isEmpty)
                    const Text('No group invitations right now.', style: TextStyle(color: Colors.white54))
                  else
                    ...activeCalls.map((d) {
                      final data = d.data();
                      final names = (data['participantNames'] as List? ?? const []).map((v) => v.toString()).toList();
                      final host = names.isNotEmpty ? names.first : 'Hamza Jani user';
                      final isVideo = data['isVideo'] == true;
                      return Card(
                        color: const Color(0xFF1A1A1A),
                        child: ListTile(
                          leading: Icon(isVideo ? Icons.video_call : Icons.groups, color: _gold),
                          title: Text('$host • ${uidsCount(data)} people', style: const TextStyle(color: Colors.white)),
                          subtitle: Text(isVideo ? 'Group video call' : 'Group voice call', style: const TextStyle(color: Colors.white60)),
                          trailing: TextButton(onPressed: () => _joinCall(d), child: const Text('JOIN', style: TextStyle(color: _gold))),
                        ),
                      );
                    }),
                  const Divider(color: Color(0xFF333333), height: 30),
                  const Text('Start a group call', style: TextStyle(color: _gold, fontWeight: FontWeight.bold, fontSize: 17)),
                  const SizedBox(height: 6),
                  const Text('Select 1–5 saved users. You are participant 1; 6 people maximum.', style: TextStyle(color: Colors.white54)),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Video call', style: TextStyle(color: Colors.white)),
                    subtitle: const Text('Off = voice-only call', style: TextStyle(color: Colors.white54)),
                    value: _video,
                    activeColor: _gold,
                    onChanged: (v) => setState(() => _video = v),
                  ),
                  if (contacts.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('No saved Hamza Jani contacts with linked accounts. Add contacts first.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)),
                    )
                  else
                    ...contacts.map((doc) {
                      final data = doc.data();
                      final uid = (data['uid'] ?? '').toString();
                      final label = (data['username'] ?? data['name'] ?? 'Contact').toString();
                      final checked = _selected.contains(uid);
                      return CheckboxListTile(
                        value: checked,
                        activeColor: _gold,
                        checkColor: Colors.black,
                        title: Text(label, style: const TextStyle(color: Colors.white)),
                        subtitle: const Text('Saved contact', style: TextStyle(color: Colors.white54)),
                        onChanged: (v) => setState(() {
                          if (v == true && _selected.length < 5) _selected.add(uid);
                          else _selected.remove(uid);
                        }),
                      );
                    }),
                  const SizedBox(height: 14),
                  ElevatedButton.icon(
                    onPressed: _creating ? null : () => _startGroupCall(contacts),
                    icon: _creating ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.groups),
                    label: Text(_creating ? 'Starting…' : 'Start group call (${_selected.length + 1}/6)'),
                    style: ElevatedButton.styleFrom(backgroundColor: _gold, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(vertical: 14)),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  int uidsCount(Map<String, dynamic> data) => (data['participantUids'] as List? ?? const []).length;
}

class GroupCallScreen extends StatefulWidget {
  final String callId;
  final String myName;
  final List<String> participantUids;
  final List<String> participantNames;
  final bool isVideo;
  final bool isHost;
  const GroupCallScreen({
    super.key,
    required this.callId,
    required this.myName,
    required this.participantUids,
    required this.participantNames,
    required this.isVideo,
    required this.isHost,
  });

  @override
  State<GroupCallScreen> createState() => _GroupCallScreenState();
}

class _GroupPeer {
  final String uid;
  final RTCPeerConnection pc;
  final RTCVideoRenderer renderer = RTCVideoRenderer();
  StreamSubscription? sessionSub;
  StreamSubscription? candidateSub;
  final List<RTCIceCandidate> pending = [];
  bool remoteReady = false;
  bool handlingOffer = false;
  bool handlingAnswer = false;
  bool rendererReady = false;
  _GroupPeer(this.uid, this.pc);
}

class _GroupCallScreenState extends State<GroupCallScreen> {
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final Map<String, _GroupPeer> _peers = {};
  final Map<String, String> _memberStates = {};
  final Set<String> _connectingPeers = <String>{};
  List<Map<String, dynamic>>? _iceServers;
  StreamSubscription? _callSub;
  StreamSubscription? _membersSub;
  MediaStream? _localStream;
  bool _muted = false;
  bool _speaker = false;
  bool _cameraOff = false;
  bool _ending = false;
  String _status = 'Preparing group call…';
  String? _turnDiagnostic;

  String get _uid => FirebaseAuth.instance.currentUser!.uid;
  DocumentReference<Map<String, dynamic>> get _callRef =>
      FirebaseFirestore.instance.collection('groupCalls').doc(widget.callId);

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<List<Map<String, dynamic>>> _loadIceServers() async {
    if (_groupTurnConfigUrl.isEmpty) {
      _turnDiagnostic = 'TURN_CONFIG_URL is empty; using STUN fallback.';
      return _directIceServers();
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Please sign in again.');
    try {
      final token = await user.getIdToken(true);
      final response = await http.post(
        Uri.parse(_groupTurnConfigUrl),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) throw StateError('TURN service returned HTTP ${response.statusCode}.');
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final raw = body['iceServers'];
      if (raw is! List || raw.isEmpty) throw const FormatException('TURN service returned no ICE servers.');
      final servers = raw.map((v) => Map<String, dynamic>.from(v as Map)).toList();
      final hasTurn = servers.any((s) {
        final urls = s['urls'];
        final values = urls is String ? [urls] : urls is List ? urls.whereType<String>().toList() : <String>[];
        return values.any((u) => u.startsWith('turn:') || u.startsWith('turns:'));
      });
      if (!hasTurn) throw const FormatException('TURN response has no relay URL.');
      return servers;
    } catch (e) {
      _turnDiagnostic = 'TURN unavailable: $e. Trying direct network connection.';
      return _directIceServers();
    }
  }

  List<Map<String, dynamic>> _directIceServers() => [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {'urls': 'stun:stun2.l.google.com:19302'},
  ];

  Future<void> _start() async {
    try {
      await WakelockPlus.enable();
      final me = FirebaseAuth.instance.currentUser;
      if (me == null || !widget.participantUids.contains(me.uid)) {
        throw StateError('Your account is not invited to this group call.');
      }
      if (widget.participantUids.length < 2 || widget.participantUids.length > 6) {
        throw StateError('This group call has an invalid participant count.');
      }
      await _localRenderer.initialize();
      await Helper.setSpeakerphoneOn(false);
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': widget.isVideo ? {'facingMode': 'user'} : false,
      });
      _localRenderer.srcObject = _localStream;
      if (widget.isHost) {
        await _callRef.set(
          {'status': 'active', 'startedAt': FieldValue.serverTimestamp()},
          SetOptions(merge: true),
        );
      }
      _callSub = _callRef.snapshots().listen((snapshot) {
        if (snapshot.exists && snapshot.data()?['status'] == 'ended' && mounted) {
          unawaited(_cleanup(pop: true));
        }
      }, onError: (e) => debugPrint('Group call state listener: $e'));
      _membersSub = _callRef.collection('members').snapshots().listen((snapshot) {
        final states = <String, String>{};
        for (final doc in snapshot.docs) {
          states[doc.id] = (doc.data()['status'] ?? 'invited').toString();
        }
        if (mounted) setState(() {
          _memberStates
            ..clear()
            ..addAll(states);
        });
        unawaited(_syncPeers());
      }, onError: (e) => debugPrint('Group members listener: $e'));
      _iceServers = await _loadIceServers();
      await _syncPeers();
      if (mounted) setState(() => _status = 'Waiting for invited people…');
    } catch (e, st) {
      debugPrint('Group call setup failed: $e\n$st');
      if (mounted) setState(() => _status = 'Could not start group call: $e');
    }
  }

  Future<void> _syncPeers() async {
    if (_ending) return;
    final me = FirebaseAuth.instance.currentUser;
    final iceServers = _iceServers;
    if (me == null || iceServers == null) return;

    for (final otherUid in widget.participantUids.where((uid) => uid != me.uid)) {
      if (_memberStates[otherUid] == 'joined') {
        if (_peers.containsKey(otherUid) || !_connectingPeers.add(otherUid)) continue;
        try {
          await _createPeer(otherUid, iceServers);
        } catch (e, st) {
          debugPrint('Could not connect group participant $otherUid: $e\n$st');
          await _removePeer(otherUid);
          if (mounted) setState(() => _status = 'Could not connect a participant: $e');
        } finally {
          _connectingPeers.remove(otherUid);
        }
        // A participant may have left while their peer connection was being
        // created. Reconcile against the latest membership state immediately.
        if (_memberStates[otherUid] != 'joined') {
          await _removePeer(otherUid);
        }
      } else if (_peers.containsKey(otherUid)) {
        await _removePeer(otherUid);
      }
    }
  }

  String _pairId(String a, String b) {
    final pair = [a, b]..sort();
    return '${pair[0]}__${pair[1]}';
  }

  Future<void> _createPeer(String otherUid, List<Map<String, dynamic>> iceServers) async {
    if (_peers.containsKey(otherUid) || _ending) return;
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) return;
    final pair = [me.uid, otherUid]..sort();
    final pairId = _pairId(me.uid, otherUid);
    final sessionRef = _callRef.collection('sessions').doc(pairId);
    // Ensure the pair document exists before either side subscribes to ICE.
    // Both pair members may safely initialize the same immutable pair record.
    await sessionRef.set({'participantUids': pair}, SetOptions(merge: true));
    final pc = await createPeerConnection({
      'iceServers': iceServers,
      'iceTransportPolicy': 'all',
      'iceCandidatePoolSize': 8,
    });
    final peer = _GroupPeer(otherUid, pc);
    _peers[otherUid] = peer;
    if (widget.isVideo) {
      await peer.renderer.initialize();
      peer.rendererReady = true;
    }
    for (final track in _localStream!.getTracks()) {
      await pc.addTrack(track, _localStream!);
    }
    pc.onTrack = (event) {
      if (event.streams.isNotEmpty && peer.rendererReady && mounted) {
        setState(() => peer.renderer.srcObject = event.streams.first);
      }
    };
    pc.onIceConnectionState = (state) {
      if (!mounted) return;
      final value = state.toString().split('.').last;
      if (value.toLowerCase().contains('failed')) {
        setState(() => _status = 'Network connection failed for one participant. ${_turnDiagnostic ?? ''}');
      }
    };
    pc.onConnectionState = (state) {
      if (!mounted) return;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        setState(() => _status = 'Group call connected');
      }
    };
    pc.onIceCandidate = (candidate) async {
      if (candidate.candidate == null) return;
      try {
        await sessionRef.collection('candidates').add({
          'fromUid': me.uid,
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
          'createdAt': FieldValue.serverTimestamp(),
        });
      } catch (e) {
        debugPrint('Group ICE candidate write failed: $e');
      }
    };

    peer.sessionSub = sessionRef.snapshots().listen((snapshot) async {
      if (!snapshot.exists || _ending) return;
      final data = snapshot.data()!;
      if (data['participantUids'] is! List ||
          !(data['participantUids'] as List).contains(me.uid) ||
          !(data['participantUids'] as List).contains(otherUid)) return;
      if (me.uid.compareTo(otherUid) < 0) {
        if (data['answer'] != null && !peer.handlingAnswer && !peer.remoteReady) {
          peer.handlingAnswer = true;
          try {
            final answer = Map<String, dynamic>.from(data['answer'] as Map);
            await pc.setRemoteDescription(RTCSessionDescription(answer['sdp'], answer['type']));
            peer.remoteReady = true;
            await _flushPeerCandidates(peer);
          } finally {
            peer.handlingAnswer = false;
          }
        }
      } else if (data['offer'] != null && !peer.handlingOffer && !peer.remoteReady) {
        peer.handlingOffer = true;
        try {
          final offer = Map<String, dynamic>.from(data['offer'] as Map);
          await pc.setRemoteDescription(RTCSessionDescription(offer['sdp'], offer['type']));
          peer.remoteReady = true;
          await _flushPeerCandidates(peer);
          final answer = await pc.createAnswer();
          await pc.setLocalDescription(answer);
          await sessionRef.set({'participantUids': pair, 'answer': answer.toMap()}, SetOptions(merge: true));
        } catch (e) {
          debugPrint('Group call answer negotiation failed: $e');
        } finally {
          peer.handlingOffer = false;
        }
      }
    }, onError: (e) => debugPrint('Group SDP listener failed: $e'));

    peer.candidateSub = sessionRef.collection('candidates').snapshots().listen((snapshot) {
      for (final change in snapshot.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final data = change.doc.data();
        if (data == null || data['fromUid'] == me.uid || data['candidate'] == null) continue;
        final candidate = RTCIceCandidate(
          data['candidate'] as String?,
          data['sdpMid'] as String?,
          (data['sdpMLineIndex'] as num?)?.toInt(),
        );
        if (peer.remoteReady) {
          unawaited(pc.addCandidate(candidate).catchError((e) => debugPrint('Group ICE candidate add failed: $e')));
        } else {
          peer.pending.add(candidate);
        }
      }
    }, onError: (e) => debugPrint('Group ICE listener failed: $e'));

    // Stable UID ordering selects one offerer for each pair and prevents glare.
    if (me.uid.compareTo(otherUid) < 0) {
      final offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      await sessionRef.set({'offer': offer.toMap()}, SetOptions(merge: true));
    }
  }

  Future<void> _flushPeerCandidates(_GroupPeer peer) async {
    final queued = List<RTCIceCandidate>.from(peer.pending);
    peer.pending.clear();
    for (final candidate in queued) {
      try { await peer.pc.addCandidate(candidate); }
      catch (e) { debugPrint('Queued group ICE candidate failed: $e'); }
    }
  }

  Future<void> _removePeer(String uid) async {
    final peer = _peers.remove(uid);
    if (peer == null) return;
    await peer.sessionSub?.cancel();
    await peer.candidateSub?.cancel();
    await peer.pc.close();
    if (peer.rendererReady) {
      peer.renderer.srcObject = null;
      await peer.renderer.dispose();
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleMute() async {
    final next = !_muted;
    for (final track in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !next;
    }
    if (mounted) setState(() => _muted = next);
  }

  Future<void> _toggleCamera() async {
    if (!widget.isVideo) return;
    final next = !_cameraOff;
    for (final track in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !next;
    }
    if (mounted) setState(() => _cameraOff = next);
  }

  Future<void> _toggleSpeaker() async {
    final next = !_speaker;
    try {
      await Helper.setSpeakerphoneOn(next);
      if (mounted) setState(() => _speaker = next);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not change audio output: $e')));
    }
  }

  Future<void> _leave() async {
    if (_ending) return;
    try {
      await _callRef.collection('members').doc(_uid).set({
        'uid': _uid, 'displayName': widget.myName, 'status': 'left',
        'leftAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (widget.isHost) {
        await _callRef.set({'status': 'ended', 'endedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
      }
    } catch (e) {
      debugPrint('Group call leave update failed: $e');
    }
    await _cleanup(pop: true);
  }

  Future<void> _cleanup({required bool pop}) async {
    if (_ending) return;
    _ending = true;
    await _callSub?.cancel();
    await _membersSub?.cancel();
    for (final uid in _peers.keys.toList()) {
      await _removePeer(uid);
    }
    await _localStream?.dispose();
    _localRenderer.srcObject = null;
    try { await WakelockPlus.disable(); } catch (_) {}
    if (mounted) {
      setState(() => _status = 'Call ended');
      if (pop && Navigator.of(context).canPop()) Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _callSub?.cancel();
    _membersSub?.cancel();
    for (final peer in _peers.values) {
      peer.sessionSub?.cancel();
      peer.candidateSub?.cancel();
      peer.pc.close();
      if (peer.rendererReady) peer.renderer.dispose();
    }
    _localStream?.dispose();
    _localRenderer.dispose();
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeNames = <String>[];
    for (var i = 0; i < widget.participantUids.length; i++) {
      final uid = widget.participantUids[i];
      final name = i < widget.participantNames.length ? widget.participantNames[i] : 'Participant';
      if (_memberStates[uid] == 'joined' || uid == _uid) activeNames.add(name);
    }
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: _dark,
        foregroundColor: Colors.white,
        title: Text(widget.isVideo ? 'Group video call' : 'Group voice call'),
        actions: [
          if (widget.isHost) IconButton(
            tooltip: 'End for everyone',
            onPressed: _leave,
            icon: const Icon(Icons.call_end, color: Colors.redAccent),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              Text(_status, style: const TextStyle(color: _gold, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
              if (_turnDiagnostic != null) Text(_turnDiagnostic!, style: const TextStyle(color: Colors.white38, fontSize: 11), textAlign: TextAlign.center),
              const SizedBox(height: 5),
              Text('${activeNames.length} of ${widget.participantUids.length} participants joined', style: const TextStyle(color: Colors.white70)),
            ]),
          ),
          Expanded(
            child: widget.isVideo
                ? GridView.count(
                    crossAxisCount: 2,
                    padding: const EdgeInsets.all(8),
                    children: [
                      _videoTile(_localRenderer, widget.myName, true),
                      for (final entry in _peers.entries)
                        _videoTile(entry.value.renderer, _nameFor(entry.key), false),
                    ],
                  )
                : Center(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 22,
                      runSpacing: 22,
                      children: [
                        _voiceTile(widget.myName, true),
                        for (final uid in widget.participantUids.where((v) => v != _uid))
                          _voiceTile(_nameFor(uid), _memberStates[uid] == 'joined'),
                      ],
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 22),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _control(_muted ? Icons.mic_off : Icons.mic, _muted ? 'Unmute' : 'Mute', _toggleMute, active: _muted),
                _control(_speaker ? Icons.volume_up : Icons.hearing, 'Speaker', _toggleSpeaker, active: _speaker),
                if (widget.isVideo) _control(_cameraOff ? Icons.videocam_off : Icons.videocam, 'Camera', _toggleCamera, active: _cameraOff),
                _control(Icons.call_end, widget.isHost ? 'End all' : 'Leave', _leave, danger: true),
              ],
            ),
          ),
        ]),
      ),
    );
  }

  String _nameFor(String uid) {
    final i = widget.participantUids.indexOf(uid);
    return i >= 0 && i < widget.participantNames.length ? widget.participantNames[i] : 'Participant';
  }

  Widget _videoTile(RTCVideoRenderer renderer, String name, bool local) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        color: const Color(0xFF191919),
        child: Stack(fit: StackFit.expand, children: [
          if (renderer.srcObject != null)
            RTCVideoView(renderer, mirror: local)
          else
            const Center(child: Icon(Icons.person, color: Colors.white54, size: 54)),
          Positioned(
            left: 8, bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(10)),
              child: Text(local ? '$name (You)' : name, style: const TextStyle(color: Colors.white, fontSize: 12)),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _voiceTile(String name, bool joined) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      CircleAvatar(
        radius: 34,
        backgroundColor: joined ? const Color(0xFF3A301A) : const Color(0xFF242424),
        child: Icon(joined ? Icons.person : Icons.person_outline, color: joined ? _gold : Colors.white38, size: 34),
      ),
      const SizedBox(height: 7),
      Text(name, style: const TextStyle(color: Colors.white)),
      Text(joined ? 'Joined' : 'Invited', style: const TextStyle(color: Colors.white54, fontSize: 11)),
    ]);
  }

  Widget _control(IconData icon, String label, Future<void> Function() action, {bool active = false, bool danger = false}) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      IconButton.filled(
        onPressed: () => unawaited(action()),
        style: IconButton.styleFrom(
          backgroundColor: danger ? Colors.red : active ? _gold : const Color(0xFF292929),
          foregroundColor: active && !danger ? Colors.black : Colors.white,
          fixedSize: const Size(54, 54),
        ),
        icon: Icon(icon),
      ),
      const SizedBox(height: 4),
      Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
    ]);
  }
}
