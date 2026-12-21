import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;
import 'package:wakelock_plus/wakelock_plus.dart';

const String _groupPushWorkerUrl = String.fromEnvironment('CALL_PUSH_WORKER_URL');
const Color _groupGold = Color(0xFFD4AF37);

/// A separate mesh-based call screen. The existing one-to-one CallScreen is
/// deliberately not reused or modified by this implementation.
class GroupCallScreen extends StatefulWidget {
  final String groupCallId;
  final String myName;

  const GroupCallScreen({
    super.key,
    required this.groupCallId,
    required this.myName,
  });

  /// Converts an active one-to-one call into a two-member group session.
  /// The other caller must accept the group invitation before media switches.
  static Future<String> createFromOneToOne({
    required String callId,
    required String myName,
    required String otherUid,
    required String otherName,
    required bool isVideo,
  }) async {
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw StateError('Please sign in again.');
    if (otherUid.isEmpty || otherUid == me.uid) {
      throw StateError('The other participant could not be verified.');
    }

    final db = FirebaseFirestore.instance;
    final groupRef = db.collection('groupCalls').doc();
    final uids = <String>[me.uid, otherUid];
    final names = <String>[myName, otherName];

    await groupRef.set({
      'hostUid': me.uid,
      'participantUids': uids,
      'participantNames': names,
      'isVideo': isVideo,
      'status': 'ringing',
      'createdAt': FieldValue.serverTimestamp(),
      'invitesReadyAt': FieldValue.serverTimestamp(),
    }).timeout(const Duration(seconds: 12));

    await db.runTransaction((tx) async {
      tx.set(groupRef.collection('members').doc(me.uid), {
        'uid': me.uid,
        'displayName': myName,
        'status': 'joined',
        'joinedAt': FieldValue.serverTimestamp(),
      });
      tx.set(groupRef.collection('members').doc(otherUid), {
        'uid': otherUid,
        'displayName': otherName,
        'status': 'joined',
        'joinedAt': FieldValue.serverTimestamp(),
      });
    }).timeout(const Duration(seconds: 12));

    try {
      // The other participant is already in the active one-to-one call.
      await db.collection('calls').doc(callId).set({
        'groupCallId': groupRef.id,
      }, SetOptions(merge: true)).timeout(const Duration(seconds: 8));
      await groupRef.update({
        'status': 'active',
        'startedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      await groupRef.update({
        'status': 'ended',
        'endedAt': FieldValue.serverTimestamp(),
      });
      throw StateError('Could not switch the active call to group mode: $e');
    }

    return groupRef.id;
  }

  @override
  State<GroupCallScreen> createState() => _GroupCallScreenState();
}

Future<bool> _sendGroupInvite(String groupCallId, String inviteeUid, User caller) async {
  final configured = _groupPushWorkerUrl.trim();
  if (configured.isEmpty) throw StateError('Group-call notification service is not configured.');
  final token = await caller.getIdToken();
  if (token == null || token.isEmpty) throw StateError('Could not verify your sign-in.');
  final base = configured.replaceFirst(RegExp(r'/+

class _GroupPeer {
  final String name;
  final RTCVideoRenderer renderer = RTCVideoRenderer();
  RTCPeerConnection? connection;
  StreamSubscription? sessionSub;
  StreamSubscription? candidateSub;
  bool remoteDescriptionReady = false;
  final List<RTCIceCandidate> pendingCandidates = [];

  _GroupPeer(this.name);
}

class _GroupCallScreenState extends State<GroupCallScreen> {
  final _db = FirebaseFirestore.instance;
  final Map<String, _GroupPeer> _peers = {};
  StreamSubscription? _groupSub;
  StreamSubscription? _membersSub;
  MediaStream? _localStream;
  RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  bool _muted = false;
  bool _cameraOff = false;
  bool _speaker = true;
  bool _starting = true;
  bool _ending = false;
  bool _isVideo = false;
  String _status = 'Preparing group call...';
  List<String> _participantUids = [];

  String get _uid => FirebaseAuth.instance.currentUser!.uid;
  DocumentReference<Map<String, dynamic>> get _group =>
      _db.collection('groupCalls').doc(widget.groupCallId);

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<List<Map<String, dynamic>>> _iceServers() async {
    const endpoint = String.fromEnvironment('TURN_CONFIG_URL');
    final direct = <Map<String, dynamic>>[
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
      {'urls': 'stun:stun2.l.google.com:19302'},
    ];
    if (endpoint.isEmpty) return direct;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Please sign in again.');
    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return direct;
      final response = await http.post(
        Uri.parse(endpoint),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
      ).timeout(const Duration(seconds: 7));
      if (response.statusCode != 200) return direct;
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final servers = decoded['iceServers'];
      if (servers is! List || servers.isEmpty) return direct;
      return servers.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (e) {
      debugPrint('Group call TURN lookup failed; using STUN fallback: $e');
      return direct;
    }
  }

  Future<void> _start() async {
    try {
      await WakelockPlus.enable();
      await _localRenderer.initialize();
      final groupDoc = await _group.get().timeout(const Duration(seconds: 10));
      final data = groupDoc.data();
      if (!groupDoc.exists || data == null) throw StateError('This group call no longer exists.');
      _isVideo = data['isVideo'] == true;
      _participantUids = List<String>.from(data['participantUids'] ?? const []);
      if (!_participantUids.contains(_uid)) throw StateError('You are not invited to this call.');
      final memberRef = _group.collection('members').doc(_uid);
      final member = await memberRef.get();
      if (!member.exists || !['invited', 'joined'].contains(member.data()?['status'])) {
        throw StateError('This invitation is no longer active.');
      }
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': _isVideo ? {'facingMode': 'user'} : false,
      });
      if (member.data()?['status'] == 'invited') {
        await memberRef.update({
          'status': 'joined',
          'joinedAt': FieldValue.serverTimestamp(),
        });
      }
      _localRenderer.srcObject = _localStream;
      await Helper.setSpeakerphoneOn(true);
      _groupSub = _group.snapshots().listen((snapshot) {
        final value = snapshot.data();
        if (value == null) return;
        if (value['status'] == 'ended') {
          if (mounted && !_ending) {
            _ending = true;
            Navigator.of(context).maybePop();
          }
          return;
        }
        final latest = List<String>.from(value['participantUids'] ?? const []);
        if (mounted) setState(() => _participantUids = latest);
      });
      _membersSub = _group.collection('members').snapshots().listen((snapshot) {
        final joined = <String, String>{};
        for (final doc in snapshot.docs) {
          if (doc.data()['status'] == 'joined') {
            joined[doc.id] = (doc.data()['displayName'] ?? 'Participant').toString();
          }
        }
        for (final uid in joined.keys) {
          if (uid != _uid && !_peers.containsKey(uid)) {
            unawaited(_connectPeer(uid, joined[uid] ?? 'Participant'));
          }
        }
        final departed = _peers.keys.where((uid) => !joined.containsKey(uid)).toList();
        for (final uid in departed) {
          unawaited(_removePeer(uid));
        }
        if (mounted) setState(() {});
      });
      if (mounted) setState(() {
        _starting = false;
        _status = 'Waiting for participants...';
      });
    } catch (e, stack) {
      debugPrint('Group call startup failed: $e\n$stack');
      if (mounted) setState(() {
        _starting = false;
        _status = 'Could not start group call: $e';
      });
    }
  }

  Future<void> _connectPeer(String peerUid, String peerName) async {
    if (_peers.containsKey(peerUid) || _localStream == null || _ending) return;
    final peer = _GroupPeer(peerName);
    _peers[peerUid] = peer;
    try {
      await peer.renderer.initialize();
      final ice = await _iceServers();
      final pc = await createPeerConnection({
        'iceServers': ice,
        'iceTransportPolicy': 'all',
        'iceCandidatePoolSize': 6,
      });
      peer.connection = pc;
      for (final track in _localStream!.getTracks()) {
        await pc.addTrack(track, _localStream!);
      }
      pc.onTrack = (event) async {
        MediaStream? stream;
        if (event.streams.isNotEmpty) {
          stream = event.streams.first;
        } else {
          stream = await createLocalMediaStream('group-${widget.groupCallId}-$peerUid');
          await stream.addTrack(event.track);
        }
        peer.renderer.srcObject = stream;
        if (mounted) setState(() => _status = 'Group call connected');
      };
      pc.onIceCandidate = (candidate) async {
        if (candidate.candidate == null) return;
        try {
          await _session(peerUid).collection('candidates').add({
            'fromUid': _uid,
            'candidate': candidate.candidate,
            'sdpMid': candidate.sdpMid,
            'sdpMLineIndex': candidate.sdpMLineIndex,
            'createdAt': FieldValue.serverTimestamp(),
          });
        } catch (e) {
          debugPrint('Group ICE candidate write failed: $e');
        }
      };
      final ordered = <String>[_uid, peerUid]..sort();
      // Both sides create the pair document so the answerer can safely
      // subscribe before the offer arrives. The deterministic lower UID
      // remains the only side that creates an offer.
      await _session(peerUid).set({'participantUids': ordered}, SetOptions(merge: true));
      peer.candidateSub = _session(peerUid).collection('candidates').snapshots().listen((snapshot) async {
        for (final change in snapshot.docChanges) {
          if (change.type != DocumentChangeType.added) continue;
          final data = change.doc.data();
          if (data == null || data['fromUid'] == _uid || data['candidate'] is! String) continue;
          final candidate = RTCIceCandidate(
            data['candidate'] as String,
            data['sdpMid'] as String?,
            (data['sdpMLineIndex'] as num?)?.toInt(),
          );
          if (peer.remoteDescriptionReady) {
            try { await pc.addCandidate(candidate); } catch (e) {
              debugPrint('Group ICE candidate apply failed: $e');
            }
          } else {
            peer.pendingCandidates.add(candidate);
          }
        }
      });

      peer.sessionSub = _session(peerUid).snapshots().listen((snapshot) async {
        final data = snapshot.data();
        if (data == null) return;
        final ordered = <String>[_uid, peerUid]..sort();
        final amOfferer = ordered.first == _uid;
        try {
          if (amOfferer) {
            final answer = data['answer'];
            if (answer is Map && !peer.remoteDescriptionReady) {
              await pc.setRemoteDescription(RTCSessionDescription(
                answer['sdp'] as String, answer['type'] as String,
              ));
              peer.remoteDescriptionReady = true;
              await _flushPeerCandidates(peer);
            }
          } else {
            final offer = data['offer'];
            if (offer is Map && !peer.remoteDescriptionReady) {
              await pc.setRemoteDescription(RTCSessionDescription(
                offer['sdp'] as String, offer['type'] as String,
              ));
              peer.remoteDescriptionReady = true;
              await _flushPeerCandidates(peer);
              final answer = await pc.createAnswer();
              await pc.setLocalDescription(answer);
              await _session(peerUid).set({
                'participantUids': ordered,
                'answer': {'sdp': answer.sdp, 'type': answer.type},
              }, SetOptions(merge: true));
            }
          }
        } catch (e) {
          debugPrint('Group session negotiation failed with $peerUid: $e');
        }
      });

      if (ordered.first == _uid) {
        final sessionRef = _session(peerUid);
        final offer = await pc.createOffer();
        await pc.setLocalDescription(offer);
        await sessionRef.set({
          'participantUids': ordered,
          'offer': {'sdp': offer.sdp, 'type': offer.type},
        }, SetOptions(merge: true));
      }
    } catch (e, stack) {
      debugPrint('Could not connect group participant $peerUid: $e\n$stack');
      await _removePeer(peerUid);
      if (mounted) setState(() => _status = 'Could not connect $peerName');
    }
  }

  DocumentReference<Map<String, dynamic>> _session(String peerUid) {
    final pair = <String>[_uid, peerUid]..sort();
    return _group.collection('sessions').doc('${pair[0]}__${pair[1]}');
  }

  Future<void> _flushPeerCandidates(_GroupPeer peer) async {
    final pc = peer.connection;
    if (pc == null) return;
    final pending = List<RTCIceCandidate>.from(peer.pendingCandidates);
    peer.pendingCandidates.clear();
    for (final candidate in pending) {
      try { await pc.addCandidate(candidate); } catch (e) {
        debugPrint('Queued group ICE candidate failed: $e');
      }
    }
  }

  Future<void> _removePeer(String uid) async {
    final peer = _peers.remove(uid);
    if (peer == null) return;
    await peer.sessionSub?.cancel();
    await peer.candidateSub?.cancel();
    try { await peer.connection?.close(); } catch (_) {}
    try { await peer.renderer.dispose(); } catch (_) {}
  }

  Future<List<Map<String, String>>> _searchGroupUsers(String rawQuery) async {
    final query = rawQuery.trim().toLowerCase();
    if (query.isEmpty) return [];
    final profiles = _db.collection('publicProfiles');
    final results = <String, Map<String, String>>{};

    Future<void> addSnapshot(QuerySnapshot<Map<String, dynamic>> snapshot) async {
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final uid = (data['uid'] ?? doc.id).toString();
        if (uid.isEmpty || uid == _uid) continue;
        final displayName = (data['displayName'] ?? data['username'] ?? 'Hamza Jani user').toString();
        results[uid] = {
          'uid': uid,
          'name': displayName,
          'username': (data['username'] ?? '').toString(),
          'photoUrl': (data['photoUrl'] ?? '').toString(),
        };
      }
    }

    try {
      final byUsername = await profiles
          .orderBy('username')
          .startAt([query])
          .endAt(['$query\uf8ff'])
          .limit(15)
          .get();
      await addSnapshot(byUsername);
    } catch (e) {
      debugPrint('Group-call username search failed: $e');
    }
    try {
      final byName = await profiles
          .orderBy('displayNameLower')
          .startAt([query])
          .endAt(['$query\uf8ff'])
          .limit(15)
          .get();
      await addSnapshot(byName);
    } catch (e) {
      debugPrint('Group-call display-name search failed: $e');
    }
    return results.values.toList();
  }

  Future<void> _inviteParticipant() async {
    if (_uid != (await _group.get()).data()?['hostUid']) {
      _toast('Only the group-call host can add people.');
      return;
    }
    final current = await _group.get();
    final data = current.data();
    if (data == null) return;
    final uids = List<String>.from(data['participantUids'] ?? const []);
    if (uids.length >= 6) {
      _toast('A group call can have up to 6 participants.');
      return;
    }

    final contacts = await _db.collection('savedContacts').doc(_uid)
        .collection('contacts').get();
    final available = <String, Map<String, String>>{};
    for (final contact in contacts.docs) {
      final contactData = contact.data();
      final contactUid = (contactData['uid'] ?? contact.id).toString();
      if (contactUid.isEmpty || contactUid == _uid) continue;
      available[contactUid] = {
        'uid': contactUid,
        'name': (contactData['name'] ?? contactData['username'] ?? 'Hamza Jani user').toString(),
        'username': (contactData['username'] ?? '').toString(),
        'photoUrl': (contactData['photoUrl'] ?? '').toString(),
      };
    }

    if (!mounted) return;
    Timer? searchDebounce;
    final searchController = TextEditingController();
    var searchResults = available.values.toList();
    var isSearching = false;
    final selected = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF171717),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * .78,
            child: Padding(
              padding: EdgeInsets.only(
                left: 16, right: 16, top: 12,
                bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 12,
              ),
              child: Column(
                children: [
                  const Text('Add participant', style: TextStyle(
                    color: _groupGold, fontSize: 18, fontWeight: FontWeight.bold,
                  )),
                  const SizedBox(height: 12),
                  TextField(
                    controller: searchController,
                    autofocus: false,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Search name or username',
                      hintStyle: const TextStyle(color: Colors.white54),
                      prefixIcon: const Icon(Icons.search, color: _groupGold),
                      filled: true,
                      fillColor: const Color(0xFF292929),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (value) {
                      searchDebounce?.cancel();
                      if (value.trim().isEmpty) {
                        setSheetState(() {
                          isSearching = false;
                          searchResults = available.values.toList();
                        });
                        return;
                      }
                      setSheetState(() => isSearching = true);
                      searchDebounce = Timer(const Duration(milliseconds: 350), () async {
                        final found = await _searchGroupUsers(value);
                        if (!sheetContext.mounted) return;
                        setSheetState(() {
                          isSearching = false;
                          searchResults = found;
                        });
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: isSearching
                      ? const Center(child: CircularProgressIndicator(color: _groupGold))
                      : searchResults.isEmpty
                        ? const Center(child: Text(
                            'No users found. Search by name or username.',
                            style: TextStyle(color: Colors.white70),
                            textAlign: TextAlign.center,
                          ))
                        : ListView.builder(
                            itemCount: searchResults.length,
                            itemBuilder: (context, index) {
                              final item = searchResults[index];
                              final photo = item['photoUrl'] ?? '';
                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundImage: photo.startsWith('http')
                                      ? NetworkImage(photo) : null,
                                  child: photo.startsWith('http')
                                      ? null : const Icon(Icons.person),
                                ),
                                title: Text(item['name'] ?? 'Hamza Jani user',
                                  style: const TextStyle(color: Colors.white)),
                                subtitle: (item['username'] ?? '').isEmpty
                                    ? null
                                    : Text('@${item['username']}',
                                        style: const TextStyle(color: Colors.white54)),
                                onTap: () => Navigator.pop(sheetContext, item),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    searchDebounce?.cancel();
    searchController.dispose();
    if (selected == null || !mounted) return;

    try {
      final latest = await _group.get();
      final latestData = latest.data();
      if (latestData == null) throw StateError('Group call has ended.');
      final latestUids = List<String>.from(latestData['participantUids'] ?? const []);
      final selectedUid = selected['uid']!;
      if (latestUids.contains(selectedUid)) {
        final existingMember = await _group.collection('members').doc(selectedUid).get();
        if (existingMember.data()?['status'] != 'invited') {
          throw StateError('This person has already joined or left the call.');
        }
      } else {
        if (latestUids.length >= 6) throw StateError('Maximum 6 participants reached.');
        final latestNames = List<String>.from(latestData['participantNames'] ?? const []);
        await _group.update({
          'participantUids': [...latestUids, selectedUid],
          'participantNames': [...latestNames, selected['name'] ?? 'Hamza Jani user'],
        });
        await _group.collection('members').doc(selectedUid).set({
          'uid': selectedUid,
          'displayName': selected['name'] ?? 'Hamza Jani user',
          'status': 'invited',
        });
      }
      final delivered = await _sendGroupInvite(
        widget.groupCallId, selectedUid, FirebaseAuth.instance.currentUser!,
      );
      if (delivered) {
        _toast('Invitation sent to ${selected['name']}.');
      } else {
        _toast('Invite saved. This user must open Hamza Jani once to register call notifications.');
      }
    } catch (e) {
      _toast('Could not add participant: $e');
    }
  }

  Future<void> _toggleMic() async {
    _muted = !_muted;
    for (final track in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !_muted;
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleCamera() async {
    _cameraOff = !_cameraOff;
    for (final track in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !_cameraOff;
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleSpeaker() async {
    _speaker = !_speaker;
    await Helper.setSpeakerphoneOn(_speaker);
    if (mounted) setState(() {});
  }

  Future<void> _leaveCall() async {
    if (_ending) return;
    _ending = true;
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await _group.collection('members').doc(user.uid).set({
          'uid': user.uid,
          'displayName': widget.myName,
          'status': 'left',
          'leftAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        final doc = await _group.get();
        if (doc.data()?['hostUid'] == user.uid) {
          await _group.update({'status': 'ended', 'endedAt': FieldValue.serverTimestamp()});
        }
      }
    } catch (e) {
      debugPrint('Group call leave update failed: $e');
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _toast(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  void dispose() {
    _ending = true;
    unawaited(_groupSub?.cancel());
    unawaited(_membersSub?.cancel());
    for (final uid in _peers.keys.toList()) {
      unawaited(_removePeer(uid));
    }
    for (final track in _localStream?.getTracks() ?? <MediaStreamTrack>[]) {
      track.stop();
    }
    unawaited(_localStream?.dispose());
    _localRenderer.srcObject = null;
    unawaited(_localRenderer.dispose());
    unawaited(WakelockPlus.disable());
    super.dispose();
  }

  Widget _videoTile(RTCVideoRenderer renderer, String name, {bool mirror = false}) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF333333)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RTCVideoView(renderer, mirror: mirror, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
          Positioned(
            left: 8, bottom: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(color: Colors.black.withOpacity(.65), borderRadius: BorderRadius.circular(8)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(name, style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final remotePeers = _peers.values.toList();
    final tiles = <Widget>[
      _videoTile(_localRenderer, 'You', mirror: true),
      ...remotePeers.map((peer) => _videoTile(peer.renderer, peer.name)),
    ];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text('Group call (${_participantUids.length}/6)'),
        actions: [
          IconButton(
            tooltip: 'Add participant',
            onPressed: _starting || _ending ? null : _inviteParticipant,
            icon: const Icon(Icons.person_add_alt_1, color: _groupGold),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(10),
                child: Text(_starting ? 'Preparing group call...' : _status,
                  style: const TextStyle(color: Colors.white70)),
              ),
            Expanded(
              child: _starting
                ? const Center(child: CircularProgressIndicator(color: _groupGold))
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = tiles.length <= 1 ? 1 : 2;
                      final rows = (tiles.length / columns).ceil().clamp(1, 6).toInt();
                      final tileWidth = (constraints.maxWidth - 20 - (columns - 1) * 8) / columns;
                      final tileHeight = (constraints.maxHeight - 20 - (rows - 1) * 8) / rows;
                      final ratio = (tileWidth / tileHeight.clamp(1, double.infinity)).toDouble();
                      return GridView.count(
                        physics: const NeverScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(10),
                        crossAxisCount: columns,
                        childAspectRatio: ratio,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        children: tiles,
                      );
                    },
                  ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 22),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _control(_muted ? Icons.mic_off : Icons.mic, _toggleMic, active: _muted),
                  if (_isVideo) _control(_cameraOff ? Icons.videocam_off : Icons.videocam, _toggleCamera, active: _cameraOff),
                  _control(_speaker ? Icons.volume_up : Icons.hearing, _toggleSpeaker, active: _speaker),
                  FloatingActionButton(
                    heroTag: 'group-end-call',
                    backgroundColor: Colors.red,
                    onPressed: _leaveCall,
                    child: const Icon(Icons.call_end, color: Colors.white),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _control(IconData icon, VoidCallback action, {bool active = false}) {
    return CircleAvatar(
      radius: 26,
      backgroundColor: active ? _groupGold : const Color(0xFF292929),
      child: IconButton(
        onPressed: action,
        icon: Icon(icon, color: active ? Colors.black : Colors.white),
      ),
    );
  }
}
), '');
  final response = await http.post(
    Uri.parse('$base/incoming-group-call'),
    headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
    body: jsonEncode({'groupCallId': groupCallId, 'inviteeUid': inviteeUid}),
  ).timeout(const Duration(seconds: 9));
  Map<String, dynamic> payload = {};
  try { payload = Map<String, dynamic>.from(jsonDecode(response.body) as Map); } catch (_) {}
  if (response.statusCode != 200) {
    throw StateError((payload['error'] ?? 'Notification service returned ${response.statusCode}.').toString());
  }
  return payload['delivered'] == true;
}

class _GroupPeer {
  final String name;
  final RTCVideoRenderer renderer = RTCVideoRenderer();
  RTCPeerConnection? connection;
  StreamSubscription? sessionSub;
  StreamSubscription? candidateSub;
  bool remoteDescriptionReady = false;
  final List<RTCIceCandidate> pendingCandidates = [];

  _GroupPeer(this.name);
}

class _GroupCallScreenState extends State<GroupCallScreen> {
  final _db = FirebaseFirestore.instance;
  final Map<String, _GroupPeer> _peers = {};
  StreamSubscription? _groupSub;
  StreamSubscription? _membersSub;
  MediaStream? _localStream;
  RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  bool _muted = false;
  bool _cameraOff = false;
  bool _speaker = true;
  bool _starting = true;
  bool _ending = false;
  bool _isVideo = false;
  String _status = 'Preparing group call...';
  List<String> _participantUids = [];

  String get _uid => FirebaseAuth.instance.currentUser!.uid;
  DocumentReference<Map<String, dynamic>> get _group =>
      _db.collection('groupCalls').doc(widget.groupCallId);

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<List<Map<String, dynamic>>> _iceServers() async {
    const endpoint = String.fromEnvironment('TURN_CONFIG_URL');
    final direct = <Map<String, dynamic>>[
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
      {'urls': 'stun:stun2.l.google.com:19302'},
    ];
    if (endpoint.isEmpty) return direct;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Please sign in again.');
    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return direct;
      final response = await http.post(
        Uri.parse(endpoint),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
      ).timeout(const Duration(seconds: 7));
      if (response.statusCode != 200) return direct;
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final servers = decoded['iceServers'];
      if (servers is! List || servers.isEmpty) return direct;
      return servers.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (e) {
      debugPrint('Group call TURN lookup failed; using STUN fallback: $e');
      return direct;
    }
  }

  Future<void> _start() async {
    try {
      await WakelockPlus.enable();
      await _localRenderer.initialize();
      final groupDoc = await _group.get().timeout(const Duration(seconds: 10));
      final data = groupDoc.data();
      if (!groupDoc.exists || data == null) throw StateError('This group call no longer exists.');
      _isVideo = data['isVideo'] == true;
      _participantUids = List<String>.from(data['participantUids'] ?? const []);
      if (!_participantUids.contains(_uid)) throw StateError('You are not invited to this call.');
      final memberRef = _group.collection('members').doc(_uid);
      final member = await memberRef.get();
      if (!member.exists || !['invited', 'joined'].contains(member.data()?['status'])) {
        throw StateError('This invitation is no longer active.');
      }
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': _isVideo ? {'facingMode': 'user'} : false,
      });
      if (member.data()?['status'] == 'invited') {
        await memberRef.update({
          'status': 'joined',
          'joinedAt': FieldValue.serverTimestamp(),
        });
      }
      _localRenderer.srcObject = _localStream;
      await Helper.setSpeakerphoneOn(true);
      _groupSub = _group.snapshots().listen((snapshot) {
        final value = snapshot.data();
        if (value == null) return;
        if (value['status'] == 'ended') {
          if (mounted && !_ending) {
            _ending = true;
            Navigator.of(context).maybePop();
          }
          return;
        }
        final latest = List<String>.from(value['participantUids'] ?? const []);
        if (mounted) setState(() => _participantUids = latest);
      });
      _membersSub = _group.collection('members').snapshots().listen((snapshot) {
        final joined = <String, String>{};
        for (final doc in snapshot.docs) {
          if (doc.data()['status'] == 'joined') {
            joined[doc.id] = (doc.data()['displayName'] ?? 'Participant').toString();
          }
        }
        for (final uid in joined.keys) {
          if (uid != _uid && !_peers.containsKey(uid)) {
            unawaited(_connectPeer(uid, joined[uid] ?? 'Participant'));
          }
        }
        final departed = _peers.keys.where((uid) => !joined.containsKey(uid)).toList();
        for (final uid in departed) {
          unawaited(_removePeer(uid));
        }
        if (mounted) setState(() {});
      });
      if (mounted) setState(() {
        _starting = false;
        _status = 'Waiting for participants...';
      });
    } catch (e, stack) {
      debugPrint('Group call startup failed: $e\n$stack');
      if (mounted) setState(() {
        _starting = false;
        _status = 'Could not start group call: $e';
      });
    }
  }

  Future<void> _connectPeer(String peerUid, String peerName) async {
    if (_peers.containsKey(peerUid) || _localStream == null || _ending) return;
    final peer = _GroupPeer(peerName);
    _peers[peerUid] = peer;
    try {
      await peer.renderer.initialize();
      final ice = await _iceServers();
      final pc = await createPeerConnection({
        'iceServers': ice,
        'iceTransportPolicy': 'all',
        'iceCandidatePoolSize': 6,
      });
      peer.connection = pc;
      for (final track in _localStream!.getTracks()) {
        await pc.addTrack(track, _localStream!);
      }
      pc.onTrack = (event) async {
        MediaStream? stream;
        if (event.streams.isNotEmpty) {
          stream = event.streams.first;
        } else {
          stream = await createLocalMediaStream('group-${widget.groupCallId}-$peerUid');
          await stream.addTrack(event.track);
        }
        peer.renderer.srcObject = stream;
        if (mounted) setState(() => _status = 'Group call connected');
      };
      pc.onIceCandidate = (candidate) async {
        if (candidate.candidate == null) return;
        try {
          await _session(peerUid).collection('candidates').add({
            'fromUid': _uid,
            'candidate': candidate.candidate,
            'sdpMid': candidate.sdpMid,
            'sdpMLineIndex': candidate.sdpMLineIndex,
            'createdAt': FieldValue.serverTimestamp(),
          });
        } catch (e) {
          debugPrint('Group ICE candidate write failed: $e');
        }
      };
      final ordered = <String>[_uid, peerUid]..sort();
      // Both sides create the pair document so the answerer can safely
      // subscribe before the offer arrives. The deterministic lower UID
      // remains the only side that creates an offer.
      await _session(peerUid).set({'participantUids': ordered}, SetOptions(merge: true));
      peer.candidateSub = _session(peerUid).collection('candidates').snapshots().listen((snapshot) async {
        for (final change in snapshot.docChanges) {
          if (change.type != DocumentChangeType.added) continue;
          final data = change.doc.data();
          if (data == null || data['fromUid'] == _uid || data['candidate'] is! String) continue;
          final candidate = RTCIceCandidate(
            data['candidate'] as String,
            data['sdpMid'] as String?,
            (data['sdpMLineIndex'] as num?)?.toInt(),
          );
          if (peer.remoteDescriptionReady) {
            try { await pc.addCandidate(candidate); } catch (e) {
              debugPrint('Group ICE candidate apply failed: $e');
            }
          } else {
            peer.pendingCandidates.add(candidate);
          }
        }
      });

      peer.sessionSub = _session(peerUid).snapshots().listen((snapshot) async {
        final data = snapshot.data();
        if (data == null) return;
        final ordered = <String>[_uid, peerUid]..sort();
        final amOfferer = ordered.first == _uid;
        try {
          if (amOfferer) {
            final answer = data['answer'];
            if (answer is Map && !peer.remoteDescriptionReady) {
              await pc.setRemoteDescription(RTCSessionDescription(
                answer['sdp'] as String, answer['type'] as String,
              ));
              peer.remoteDescriptionReady = true;
              await _flushPeerCandidates(peer);
            }
          } else {
            final offer = data['offer'];
            if (offer is Map && !peer.remoteDescriptionReady) {
              await pc.setRemoteDescription(RTCSessionDescription(
                offer['sdp'] as String, offer['type'] as String,
              ));
              peer.remoteDescriptionReady = true;
              await _flushPeerCandidates(peer);
              final answer = await pc.createAnswer();
              await pc.setLocalDescription(answer);
              await _session(peerUid).set({
                'participantUids': ordered,
                'answer': {'sdp': answer.sdp, 'type': answer.type},
              }, SetOptions(merge: true));
            }
          }
        } catch (e) {
          debugPrint('Group session negotiation failed with $peerUid: $e');
        }
      });

      if (ordered.first == _uid) {
        final sessionRef = _session(peerUid);
        final offer = await pc.createOffer();
        await pc.setLocalDescription(offer);
        await sessionRef.set({
          'participantUids': ordered,
          'offer': {'sdp': offer.sdp, 'type': offer.type},
        }, SetOptions(merge: true));
      }
    } catch (e, stack) {
      debugPrint('Could not connect group participant $peerUid: $e\n$stack');
      await _removePeer(peerUid);
      if (mounted) setState(() => _status = 'Could not connect $peerName');
    }
  }

  DocumentReference<Map<String, dynamic>> _session(String peerUid) {
    final pair = <String>[_uid, peerUid]..sort();
    return _group.collection('sessions').doc('${pair[0]}__${pair[1]}');
  }

  Future<void> _flushPeerCandidates(_GroupPeer peer) async {
    final pc = peer.connection;
    if (pc == null) return;
    final pending = List<RTCIceCandidate>.from(peer.pendingCandidates);
    peer.pendingCandidates.clear();
    for (final candidate in pending) {
      try { await pc.addCandidate(candidate); } catch (e) {
        debugPrint('Queued group ICE candidate failed: $e');
      }
    }
  }

  Future<void> _removePeer(String uid) async {
    final peer = _peers.remove(uid);
    if (peer == null) return;
    await peer.sessionSub?.cancel();
    await peer.candidateSub?.cancel();
    try { await peer.connection?.close(); } catch (_) {}
    try { await peer.renderer.dispose(); } catch (_) {}
  }

  Future<List<Map<String, String>>> _searchGroupUsers(String rawQuery) async {
    final query = rawQuery.trim().toLowerCase();
    if (query.isEmpty) return [];
    final profiles = _db.collection('publicProfiles');
    final results = <String, Map<String, String>>{};

    Future<void> addSnapshot(QuerySnapshot<Map<String, dynamic>> snapshot) async {
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final uid = (data['uid'] ?? doc.id).toString();
        if (uid.isEmpty || uid == _uid) continue;
        final displayName = (data['displayName'] ?? data['username'] ?? 'Hamza Jani user').toString();
        results[uid] = {
          'uid': uid,
          'name': displayName,
          'username': (data['username'] ?? '').toString(),
          'photoUrl': (data['photoUrl'] ?? '').toString(),
        };
      }
    }

    try {
      final byUsername = await profiles
          .orderBy('username')
          .startAt([query])
          .endAt(['$query\uf8ff'])
          .limit(15)
          .get();
      await addSnapshot(byUsername);
    } catch (e) {
      debugPrint('Group-call username search failed: $e');
    }
    try {
      final byName = await profiles
          .orderBy('displayNameLower')
          .startAt([query])
          .endAt(['$query\uf8ff'])
          .limit(15)
          .get();
      await addSnapshot(byName);
    } catch (e) {
      debugPrint('Group-call display-name search failed: $e');
    }
    return results.values.toList();
  }

  Future<void> _inviteParticipant() async {
    if (_uid != (await _group.get()).data()?['hostUid']) {
      _toast('Only the group-call host can add people.');
      return;
    }
    final current = await _group.get();
    final data = current.data();
    if (data == null) return;
    final uids = List<String>.from(data['participantUids'] ?? const []);
    if (uids.length >= 6) {
      _toast('A group call can have up to 6 participants.');
      return;
    }

    final contacts = await _db.collection('savedContacts').doc(_uid)
        .collection('contacts').get();
    final available = <String, Map<String, String>>{};
    for (final contact in contacts.docs) {
      final contactData = contact.data();
      final contactUid = (contactData['uid'] ?? contact.id).toString();
      if (contactUid.isEmpty || contactUid == _uid) continue;
      available[contactUid] = {
        'uid': contactUid,
        'name': (contactData['name'] ?? contactData['username'] ?? 'Hamza Jani user').toString(),
        'username': (contactData['username'] ?? '').toString(),
        'photoUrl': (contactData['photoUrl'] ?? '').toString(),
      };
    }

    if (!mounted) return;
    Timer? searchDebounce;
    final searchController = TextEditingController();
    var searchResults = available.values.toList();
    var isSearching = false;
    final selected = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF171717),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * .78,
            child: Padding(
              padding: EdgeInsets.only(
                left: 16, right: 16, top: 12,
                bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 12,
              ),
              child: Column(
                children: [
                  const Text('Add participant', style: TextStyle(
                    color: _groupGold, fontSize: 18, fontWeight: FontWeight.bold,
                  )),
                  const SizedBox(height: 12),
                  TextField(
                    controller: searchController,
                    autofocus: false,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Search name or username',
                      hintStyle: const TextStyle(color: Colors.white54),
                      prefixIcon: const Icon(Icons.search, color: _groupGold),
                      filled: true,
                      fillColor: const Color(0xFF292929),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (value) {
                      searchDebounce?.cancel();
                      if (value.trim().isEmpty) {
                        setSheetState(() {
                          isSearching = false;
                          searchResults = available.values.toList();
                        });
                        return;
                      }
                      setSheetState(() => isSearching = true);
                      searchDebounce = Timer(const Duration(milliseconds: 350), () async {
                        final found = await _searchGroupUsers(value);
                        if (!sheetContext.mounted) return;
                        setSheetState(() {
                          isSearching = false;
                          searchResults = found;
                        });
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: isSearching
                      ? const Center(child: CircularProgressIndicator(color: _groupGold))
                      : searchResults.isEmpty
                        ? const Center(child: Text(
                            'No users found. Search by name or username.',
                            style: TextStyle(color: Colors.white70),
                            textAlign: TextAlign.center,
                          ))
                        : ListView.builder(
                            itemCount: searchResults.length,
                            itemBuilder: (context, index) {
                              final item = searchResults[index];
                              final photo = item['photoUrl'] ?? '';
                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundImage: photo.startsWith('http')
                                      ? NetworkImage(photo) : null,
                                  child: photo.startsWith('http')
                                      ? null : const Icon(Icons.person),
                                ),
                                title: Text(item['name'] ?? 'Hamza Jani user',
                                  style: const TextStyle(color: Colors.white)),
                                subtitle: (item['username'] ?? '').isEmpty
                                    ? null
                                    : Text('@${item['username']}',
                                        style: const TextStyle(color: Colors.white54)),
                                onTap: () => Navigator.pop(sheetContext, item),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    searchDebounce?.cancel();
    searchController.dispose();
    if (selected == null || !mounted) return;

    try {
      final latest = await _group.get();
      final latestData = latest.data();
      if (latestData == null) throw StateError('Group call has ended.');
      final latestUids = List<String>.from(latestData['participantUids'] ?? const []);
      final selectedUid = selected['uid']!;
      if (latestUids.contains(selectedUid)) {
        final existingMember = await _group.collection('members').doc(selectedUid).get();
        if (existingMember.data()?['status'] != 'invited') {
          throw StateError('This person has already joined or left the call.');
        }
      } else {
        if (latestUids.length >= 6) throw StateError('Maximum 6 participants reached.');
        final latestNames = List<String>.from(latestData['participantNames'] ?? const []);
        await _group.update({
          'participantUids': [...latestUids, selectedUid],
          'participantNames': [...latestNames, selected['name'] ?? 'Hamza Jani user'],
        });
        await _group.collection('members').doc(selectedUid).set({
          'uid': selectedUid,
          'displayName': selected['name'] ?? 'Hamza Jani user',
          'status': 'invited',
        });
      }
      final delivered = await _sendGroupInvite(
        widget.groupCallId, selectedUid, FirebaseAuth.instance.currentUser!,
      );
      if (delivered) {
        _toast('Invitation sent to ${selected['name']}.');
      } else {
        _toast('Invite saved. This user must open Hamza Jani once to register call notifications.');
      }
    } catch (e) {
      _toast('Could not add participant: $e');
    }
  }

  Future<void> _toggleMic() async {
    _muted = !_muted;
    for (final track in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !_muted;
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleCamera() async {
    _cameraOff = !_cameraOff;
    for (final track in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !_cameraOff;
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleSpeaker() async {
    _speaker = !_speaker;
    await Helper.setSpeakerphoneOn(_speaker);
    if (mounted) setState(() {});
  }

  Future<void> _leaveCall() async {
    if (_ending) return;
    _ending = true;
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await _group.collection('members').doc(user.uid).set({
          'uid': user.uid,
          'displayName': widget.myName,
          'status': 'left',
          'leftAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        final doc = await _group.get();
        if (doc.data()?['hostUid'] == user.uid) {
          await _group.update({'status': 'ended', 'endedAt': FieldValue.serverTimestamp()});
        }
      }
    } catch (e) {
      debugPrint('Group call leave update failed: $e');
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _toast(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  void dispose() {
    _ending = true;
    unawaited(_groupSub?.cancel());
    unawaited(_membersSub?.cancel());
    for (final uid in _peers.keys.toList()) {
      unawaited(_removePeer(uid));
    }
    for (final track in _localStream?.getTracks() ?? <MediaStreamTrack>[]) {
      track.stop();
    }
    unawaited(_localStream?.dispose());
    _localRenderer.srcObject = null;
    unawaited(_localRenderer.dispose());
    unawaited(WakelockPlus.disable());
    super.dispose();
  }

  Widget _videoTile(RTCVideoRenderer renderer, String name, {bool mirror = false}) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF181818),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF333333)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RTCVideoView(renderer, mirror: mirror, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
          Positioned(
            left: 8, bottom: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(color: Colors.black.withOpacity(.65), borderRadius: BorderRadius.circular(8)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(name, style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final remotePeers = _peers.values.toList();
    final tiles = <Widget>[
      _videoTile(_localRenderer, 'You', mirror: true),
      ...remotePeers.map((peer) => _videoTile(peer.renderer, peer.name)),
    ];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text('Group call (${_participantUids.length}/6)'),
        actions: [
          IconButton(
            tooltip: 'Add participant',
            onPressed: _starting || _ending ? null : _inviteParticipant,
            icon: const Icon(Icons.person_add_alt_1, color: _groupGold),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(10),
                child: Text(_starting ? 'Preparing group call...' : _status,
                  style: const TextStyle(color: Colors.white70)),
              ),
            Expanded(
              child: _starting
                ? const Center(child: CircularProgressIndicator(color: _groupGold))
                : GridView.count(
                    padding: const EdgeInsets.all(10),
                    crossAxisCount: tiles.length <= 2 ? 1 : 2,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    children: tiles,
                  ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 22),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _control(_muted ? Icons.mic_off : Icons.mic, _toggleMic, active: _muted),
                  if (_isVideo) _control(_cameraOff ? Icons.videocam_off : Icons.videocam, _toggleCamera, active: _cameraOff),
                  _control(_speaker ? Icons.volume_up : Icons.hearing, _toggleSpeaker, active: _speaker),
                  FloatingActionButton(
                    heroTag: 'group-end-call',
                    backgroundColor: Colors.red,
                    onPressed: _leaveCall,
                    child: const Icon(Icons.call_end, color: Colors.white),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _control(IconData icon, VoidCallback action, {bool active = false}) {
    return CircleAvatar(
      radius: 26,
      backgroundColor: active ? _groupGold : const Color(0xFF292929),
      child: IconButton(
        onPressed: action,
        icon: Icon(icon, color: active ? Colors.black : Colors.white),
      ),
    );
  }
}
