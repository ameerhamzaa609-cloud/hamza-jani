# Group calling (six participants)

## Scope
Implement a separate six-person group voice/video call flow. A participant count of six includes the person who starts the call. Keep the existing `/calls/{callId}` one-to-one schema, signaling, incoming-call handling, ringtone behavior, and `CallScreen` unchanged.

## Architecture
- Add a separate `/groupCalls/{groupCallId}` collection. The host creates the call with a fixed, deduplicated `participantUids` list (2–6 total, including host), display-name metadata, media mode, timestamps, and lifecycle status.
- Use a six-person peer-to-peer mesh for the first release: each device creates one WebRTC peer connection to each other joined participant. Deterministic UID ordering chooses exactly one offerer for each pair, avoiding offer collisions. This uses the existing authenticated TURN configuration and STUN fallback; it does not replace or edit the TURN Worker.
- Store each pair's SDP under `groupCalls/{groupCallId}/sessions/{pairId}`; store that pair's ICE candidates in a nested `candidates` collection. Each pair record names exactly two UIDs. Candidate writes must be attributed to the authenticated sender.
- Store each participant's join/leave state in an owner-scoped `members/{uid}` document. A user may update only their own member record. The host controls call termination.
- Invite only accounts resolved from the current user's saved contacts. Do not expose phone numbers in group-call documents or notifications.
- Add a separate group-call UI with participant tiles, mute, speaker, camera toggle, and leave/end controls. Voice-only calls must not request camera permission.
- Add group-call incoming handling independently; do not change the existing one-to-one incoming-call listener or dialog.

## Security requirements
- Group call reads are limited to UIDs in the immutable participant list.
- Creation is limited to a signed-in host who is included in the participant list; list size is 2–6, with no duplicate UIDs.
- The participant list and host UID cannot be changed after creation.
- Only the host can end the call or alter call-wide metadata.
- Pair-session reads/writes are limited to the two UIDs named by that session, and both must belong to the parent group call.
- ICE candidate writes require `fromUid == request.auth.uid`; only the pair members may read them.
- No broad signed-in read/write rules. No changes to existing `/calls` rules.

## Acceptance tests
1. Reject group creation with fewer than 2 or more than 6 participants, duplicate UIDs, or a host not in the list.
2. Reject outsiders reading the group call, sessions, members, or candidates.
3. Reject participant-list mutation and non-host call termination.
4. Reject pair sessions containing non-members or more than two UIDs.
5. Reject spoofed ICE candidate sender IDs.
6. Verify each pair has one deterministic offerer and no duplicate peer connection.
7. Verify join/leave, mute, camera, speaker, and end-call cleanup for all participants.
8. Run Firestore emulator tests and Android release build before producing an APK.

## Remaining release requirements
- A high-priority data-only FCM Cloud Function now sends invitations to invited group-call members, and the Android client handles the push while foregrounded, backgrounded, or launched from a local notification.
- The Firebase Cloud Function must be deployed to the `hamza-jani` Firebase project before background/terminated-app invitations can work. A code commit does not deploy a Cloud Function.
- After explicit billing approval and Firebase CLI authentication, deploy only this trigger with: `firebase deploy --only functions:notifyIncomingGroupCall --project hamza-jani-aa4e9`. Cloud Functions deployment may require the Blaze billing plan; do not enable billing or deploy without approval.
- Peer connections are created only for members whose status is `joined`; invited users are not pre-connected.
- No real Android device test has been performed. Six-device voice/video, app-background notification delivery, and Android full-screen notification behavior remain release acceptance tests.

## Performance note
A six-person mesh sends one media stream to each of five peers. It avoids introducing a paid SFU service, but uses more device/network bandwidth than an SFU. Measure Android performance with six real devices before describing it as production-ready. If mesh quality is inadequate, an SFU would require a separate hosted media service and explicit cost approval.
