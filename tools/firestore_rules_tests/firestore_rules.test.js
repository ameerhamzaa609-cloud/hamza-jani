const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const { Timestamp, collection, deleteDoc, doc, getDoc, getDocs, or, query, setDoc, updateDoc, where } = require('firebase/firestore');

const projectId = 'demo-hamza-jani';
const rules = fs.readFileSync(path.resolve(__dirname, '../../firestore.rules'), 'utf8');

async function main() {
  const env = await initializeTestEnvironment({
    projectId,
    firestore: { rules },
  });

  try {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users/alice'), { uid: 'alice', username: 'alice' });
      await setDoc(doc(db, 'users/bob'), { uid: 'bob', username: 'bob' });
      await setDoc(doc(db, 'emailDirectory/bob@example.com'), {
        uid: 'bob',
        email: 'bob@example.com',
        username: 'bob',
        displayName: 'Bob',
      });
      await setDoc(doc(db, 'users/legacy-phone'), {
        username: '+971501234567',
        phoneNumber: '+971501234567',
      });
      await setDoc(doc(db, 'chats/alice-bob'), {
        participants: ['alice', 'bob'],
        participantUids: ['alice', 'bob'],
        participantUid1: 'alice', participantUid2: 'bob',
      });
      await setDoc(doc(db, 'calls/call-1'), {
        caller: 'alice',
        callee: 'bob',
        callerUid: 'alice',
        calleeUid: 'bob',
        participants: ['alice', 'bob'],
        participantUids: ['alice', 'bob'],
        participantUid1: 'alice', participantUid2: 'bob',
        status: 'calling',
      });
      // Existing records predate the scalar query fields and need a safe
      // participant-authenticated one-time backfill.
      await setDoc(doc(db, 'chats/legacy-alice-bob'), {
        participants: ['alice', 'bob'],
        participantUids: ['alice', 'bob'],
      });
      // Oldest chats have only the two legacy identity keys and no UID array.
      await setDoc(doc(db, 'chats/legacy-chat-no-uids'), {
        participants: ['alice', 'bob'],
        lastMessage: 'older message',
      });
      await setDoc(doc(db, 'calls/legacy-call'), {
        callerUid: 'alice',
        calleeUid: 'bob',
        participants: ['alice', 'bob'],
        participantUids: ['alice', 'bob'],
        status: 'ended',
      });
      // Older call documents used from/to UIDs instead of callerUid/calleeUid.
      await setDoc(doc(db, 'calls/legacy-from-to-call'), {
        from: 'alice',
        to: 'bob',
        participantUids: ['alice', 'bob'],
        participantUid1: 'alice',
        participantUid2: 'bob',
        status: 'calling',
      });
      await setDoc(doc(db, 'statuses/status-1'), {
        ownerUid: 'alice',
        owner: 'alice',
        expiresAt: new Date(Date.now() + 3600000),
      });
      await setDoc(doc(db, 'communities/community-1'), {
        createdByUid: 'alice',
        memberUids: ['alice'],
      });
      await setDoc(doc(db, 'publicProfiles/bob'), { uid: 'bob', username: 'bob' });
      await setDoc(doc(db, 'publicProfiles/carol'), { uid: 'carol', username: 'carol' });
      await setDoc(doc(db, 'communities/community-2'), {
        createdByUid: 'alice',
        memberUids: ['alice', 'bob'],
      });
    });

    const alice = env.authenticatedContext('alice').firestore();
    const bob = env.authenticatedContext('bob').firestore();
    const outsider = env.authenticatedContext('outsider').firestore();
    const verifiedAlice = env.authenticatedContext('alice', {
      email: 'alice@example.com',
      email_verified: true,
    }).firestore();
    const unverified = env.authenticatedContext('unverified', {
      email: 'unverified@example.com',
      email_verified: false,
    }).firestore();
    const phoneUser = env.authenticatedContext('phone-user', {
      phone_number: '+971501234567',
    }).firestore();

    // Email directory supports exact GET only for verified signed-in users.
    await assertSucceeds(getDoc(doc(verifiedAlice, 'emailDirectory/bob@example.com')));
    await assertFails(getDoc(doc(unverified, 'emailDirectory/bob@example.com')));
    await assertFails(getDocs(collection(verifiedAlice, 'emailDirectory')));
    await assertSucceeds(setDoc(doc(verifiedAlice, 'emailDirectory/alice@example.com'), {
      uid: 'alice', email: 'alice@example.com', username: 'alice',
    }));
    await assertFails(setDoc(doc(verifiedAlice, 'emailDirectory/bob@example.com'), {
      uid: 'bob', email: 'bob@example.com', username: 'bob',
    }));

    // Publish Alice's verified profile first so directory/claim ownership
    // can be checked against an authenticated UID, not just a client-supplied UID.
    await assertSucceeds(setDoc(doc(alice, 'publicProfiles/alice'), {
      uid: 'alice', username: 'alice', displayName: 'Alice',
      discoverableByPhone: false,
    }));
    // Username directory/claim paths used by registration and profile repair.
    await assertSucceeds(setDoc(doc(alice, 'usernameDirectory/alice'), {
      uid: 'alice', username: 'alice', displayName: 'Alice', online: true,
    }));
    await assertSucceeds(getDoc(doc(bob, 'usernameDirectory/alice')));
    await assertFails(getDocs(collection(alice, 'usernameDirectory')));
    await assertFails(setDoc(doc(bob, 'usernameDirectory/alice'), {
      uid: 'bob', username: 'alice',
    }));
    await assertSucceeds(getDoc(doc(alice, 'usernameClaims/alice')));
    await assertSucceeds(setDoc(doc(alice, 'usernameClaims/alice'), {
      uid: 'alice', createdAt: new Date(),
    }));
    await assertFails(setDoc(doc(bob, 'usernameClaims/alice'), {
      uid: 'bob',
    }));
    await assertFails(getDocs(collection(alice, 'usernameClaims')));

    // Private account records: owner-only; verified legacy claim is one-time.
    await assertSucceeds(getDoc(doc(alice, 'users/alice')));
    await assertFails(getDoc(doc(bob, 'users/alice')));
    await assertSucceeds(getDoc(doc(alice, 'privateUsers/alice')));
    await assertFails(getDoc(doc(bob, 'privateUsers/alice')));
    const aliceOwnUserQuery = await assertSucceeds(getDocs(query(
      collection(alice, 'users'), where('uid', '==', 'alice')
    )));
    if (aliceOwnUserQuery.size !== 1) {
      throw new Error('UID-scoped user settings query did not return the signed-in user record.');
    }
    await assertFails(getDocs(query(
      collection(bob, 'users'), where('uid', '==', 'alice')
    )));
    await assertSucceeds(getDoc(doc(phoneUser, 'users/legacy-phone')));
    await assertSucceeds(updateDoc(doc(phoneUser, 'users/legacy-phone'), { uid: 'phone-user' }));
    await assertFails(getDoc(doc(outsider, 'users/legacy-phone')));
    await assertFails(updateDoc(doc(outsider, 'users/legacy-phone'), { uid: 'outsider' }));

    // Once the phone owner claims their legacy profile, another participant
    // can safely resolve that phone label and backfill an old chat to UIDs.
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'chats/legacy-phone-chat'), {
        participants: ['alice', '+971501234567'],
        lastMessage: 'existing history',
      });
    });
    await assertSucceeds(getDoc(doc(alice, 'chats/legacy-phone-chat')));
    await assertSucceeds(updateDoc(doc(alice, 'chats/legacy-phone-chat'), {
      participants: ['alice', '+971501234567'],
      participantUids: ['alice', 'phone-user'],
      participantUid1: 'alice',
      participantUid2: 'phone-user',
      updatedAt: new Date(),
    }));

    // Public profile cannot leak an E.164 phone in a hidden username or fields.
    await assertSucceeds(setDoc(doc(alice, 'publicProfiles/alice'), {
      uid: 'alice',
      username: 'user_alice12',
      displayName: 'Alice',
      coverPhotoUrl: 'https://example.com/alice-cover.jpg',
      discoverableByPhone: false,
    }));
    await assertSucceeds(getDoc(doc(bob, 'publicProfiles/alice')));
    const alicePublicProfile = await getDoc(doc(bob, 'publicProfiles/alice'));
    if (alicePublicProfile.data().coverPhotoUrl !== 'https://example.com/alice-cover.jpg') {
      throw new Error('Public profile cover photo was not readable.');
    }
    // Presence heartbeats may update online and lastSeen, but only by the owner.
    await assertSucceeds(updateDoc(doc(alice, 'publicProfiles/alice'), {
      online: true,
      lastSeen: Timestamp.fromDate(new Date()),
    }));
    await assertFails(updateDoc(doc(bob, 'publicProfiles/alice'), {
      online: false,
    }));
    await assertFails(updateDoc(doc(alice, 'publicProfiles/alice'), {
      online: 'yes',
    }));
    // Normalized display-name field supports case-insensitive public discovery.
    await assertSucceeds(updateDoc(doc(alice, 'publicProfiles/alice'), {
      displayNameLower: 'alice',
    }));
    await assertFails(setDoc(doc(alice, 'publicProfiles/alice'), {
      uid: 'alice',
      username: '+971501234567',
      discoverableByPhone: false,
    }));
    await assertFails(setDoc(doc(alice, 'publicProfiles/alice'), {
      uid: 'alice',
      username: 'user_alice12',
      discoverableByPhone: false,
      phoneNumber: '+971501234567',
    }));

    // Saved contacts: support the exact private records written by the app.
    // Raw phonebook entries, verified-email contacts, and matched phone users
    // are all readable/writable only by the signed-in owner's address book.
    await assertSucceeds(setDoc(doc(alice, 'savedContacts/alice/contacts/971501234567'), {
      name: 'Bob',
      phoneNumber: '+971 50 123 4567',
      phoneSearch: '971501234567',
    }));
    await assertSucceeds(setDoc(doc(alice, 'savedContacts/alice/contacts/bob-email'), {
      contactType: 'email',
      email: 'bob@example.com',
      uid: 'bob',
      username: 'bob',
      name: 'Bob',
      photoUrl: 'https://example.com/bob.jpg',
    }));
    await assertSucceeds(setDoc(doc(alice, 'savedContacts/alice/contacts/bob-phone'), {
      contactType: 'phone_match',
      uid: 'bob',
      username: 'bob',
      name: 'Bob',
    }));
    await assertFails(getDoc(doc(bob, 'savedContacts/alice/contacts/bob-email')));
    await assertFails(setDoc(doc(bob, 'savedContacts/alice/contacts/steal'), {
      contactType: 'email',
      email: 'alice@example.com',
      uid: 'alice',
      username: 'alice',
    }));
    await assertFails(setDoc(doc(alice, 'savedContacts/alice/contacts/invalid'), {
      contactType: 'public_directory',
      uid: 'bob',
      username: 'bob',
    }));

    // Legacy records may be backfilled by a current participant, but the
    // pair must be the two distinct UIDs already recorded on the document.
    await assertSucceeds(updateDoc(doc(alice, 'chats/legacy-alice-bob'), {
      participantUid1: 'alice',
      participantUid2: 'bob',
    }));
    // The oldest legacy chat format has no UID array at all. A participant
    // can read it and backfill only when both usernames resolve to those exact UIDs.
    await assertSucceeds(getDoc(doc(alice, 'chats/legacy-chat-no-uids')));
    await assertSucceeds(updateDoc(doc(alice, 'chats/legacy-chat-no-uids'), {
      participants: ['alice', 'bob'],
      participantUids: ['alice', 'bob'],
      participantUid1: 'alice',
      participantUid2: 'bob',
      updatedAt: new Date(),
    }));
    await assertFails(getDoc(doc(outsider, 'chats/legacy-chat-no-uids')));
    await assertFails(updateDoc(doc(outsider, 'chats/legacy-chat-no-uids'), {
      participantUids: ['outsider', 'bob'],
      participantUid1: 'outsider',
      participantUid2: 'bob',
    }));

    // Normal chat metadata updates must remain allowed for participants.
    await assertSucceeds(updateDoc(doc(alice, 'chats/alice-bob'), {
      lastMessage: 'Hello Bob',
      lastSenderUid: 'alice',
      updatedAt: new Date(),
    }));
    await assertSucceeds(updateDoc(doc(alice, 'calls/legacy-call'), {
      participantUid1: 'alice',
      participantUid2: 'bob',
      status: 'ended',
    }));
    await assertFails(updateDoc(doc(bob, 'chats/legacy-alice-bob'), {
      participantUid1: 'bob',
      participantUid2: 'bob',
    }));
    await assertFails(setDoc(doc(alice, 'chats/invalid-duplicate-pair'), {
      participants: ['alice', 'bob'],
      participantUids: ['alice', 'bob'],
      participantUid1: 'alice',
      participantUid2: 'alice',
    }));
    await assertFails(updateDoc(doc(alice, 'calls/legacy-call'), {
      participantUid1: 'alice',
      participantUid2: 'alice',
      status: 'ended',
    }));

    // Legacy one-to-one calls using from/to UIDs remain updatable by either
    // participant without weakening the immutable participant identity.
    await assertSucceeds(updateDoc(doc(bob, 'calls/legacy-from-to-call'), {
      status: 'accepted',
      answer: { sdp: 'legacy-answer', type: 'answer' },
    }));
    await assertFails(updateDoc(doc(outsider, 'calls/legacy-from-to-call'), {
      status: 'ended',
    }));

    // Call participants may update signaling and lifecycle state, but cannot
    // rewrite the caller/callee identity, participant names, or media mode.
    await assertSucceeds(updateDoc(doc(bob, 'calls/call-1'), {
      status: 'accepted',
      answer: { sdp: 'test-answer', type: 'answer' },
    }));
    await assertSucceeds(updateDoc(doc(alice, 'calls/call-1'), {
      offer: { sdp: 'test-restart-offer', type: 'offer' },
      iceGeneration: 1,
      status: 'accepted',
    }));
    await assertFails(updateDoc(doc(bob, 'calls/call-1'), {
      isVideo: true,
    }));
    await assertFails(updateDoc(doc(bob, 'calls/call-1'), {
      callerUid: 'outsider',
    }));
    await assertFails(updateDoc(doc(alice, 'calls/call-1'), {
      participants: ['alice', 'outsider'],
    }));

    // Exercise the exact scalar-field OR queries used by Flutter. Each query
    // branch is constrained to one immutable participant UID field.
    const aliceChats = await assertSucceeds(getDocs(query(
      collection(alice, 'chats'), or(where('participantUid1', '==', 'alice'), where('participantUid2', '==', 'alice'))
    )));
    if (aliceChats.size !== 3) throw new Error('Chats query did not return all three of Alice\'s participant chats.');
    await assertSucceeds(getDocs(query(
      collection(bob, 'chats'), or(where('participantUid1', '==', 'bob'), where('participantUid2', '==', 'bob'))
    )));
    const outsiderChats = await assertSucceeds(getDocs(query(
      collection(outsider, 'chats'), or(where('participantUid1', '==', 'outsider'), where('participantUid2', '==', 'outsider'))
    )));
    if (!outsiderChats.empty) throw new Error('Outsider received a chat they do not participate in.');

    const aliceCallHistory = await assertSucceeds(getDocs(query(
      collection(alice, 'calls'), or(where('participantUid1', '==', 'alice'), where('participantUid2', '==', 'alice'))
    )));
    if (aliceCallHistory.size !== 3) throw new Error('Call History query did not return all three of Alice\'s participant calls.');
    await assertSucceeds(getDocs(query(
      collection(bob, 'calls'), or(where('participantUid1', '==', 'bob'), where('participantUid2', '==', 'bob'))
    )));
    const outsiderCallHistory = await assertSucceeds(getDocs(query(
      collection(outsider, 'calls'), or(where('participantUid1', '==', 'outsider'), where('participantUid2', '==', 'outsider'))
    )));
    if (!outsiderCallHistory.empty) throw new Error('Outsider received a call they do not participate in.');

    // Exercise the exact app payloads for creating a new 1:1 chat and call
    // from either participant's device (including reversed UID ordering).
    await assertSucceeds(setDoc(doc(alice, 'chats/alice-bob-new'), {
      participants: ['alice', 'bob'],
      participantUids: ['alice', 'bob'],
      participantUid1: 'alice',
      participantUid2: 'bob',
      updatedAt: new Date(),
    }));
    await assertSucceeds(setDoc(doc(bob, 'chats/bob-alice-new'), {
      participants: ['alice', 'bob'],
      participantUids: ['bob', 'alice'],
      participantUid1: 'bob',
      participantUid2: 'alice',
      updatedAt: new Date(),
    }));
    await assertSucceeds(setDoc(doc(alice, 'calls/alice-to-bob-new'), {
      caller: 'alice', callee: 'bob',
      callerUid: 'alice', calleeUid: 'bob',
      participants: ['alice', 'bob'],
      participantUids: ['alice', 'bob'],
      participantUid1: 'alice', participantUid2: 'bob',
      isVideo: false, status: 'calling', createdAt: new Date(),
    }));
    await assertSucceeds(setDoc(doc(bob, 'calls/bob-to-alice-new'), {
      caller: 'bob', callee: 'alice',
      callerUid: 'bob', calleeUid: 'alice',
      participants: ['bob', 'alice'],
      participantUids: ['bob', 'alice'],
      participantUid1: 'bob', participantUid2: 'alice',
      isVideo: false, status: 'calling', createdAt: new Date(),
    }));

    // Chats and messages: only the two recorded UIDs can access them.
    await assertSucceeds(getDoc(doc(alice, 'chats/alice-bob')));
    await assertFails(getDoc(doc(outsider, 'chats/alice-bob')));
    await assertFails(updateDoc(doc(alice, 'chats/alice-bob'), {
      participantUids: ['alice', 'outsider'],
    }));
    await assertSucceeds(setDoc(doc(alice, 'chats/alice-bob/messages/message-1'), {
      senderUid: 'alice',
      recipientUid: 'bob',
      from: 'alice',
      to: 'bob',
      text: 'hello',
      type: 'text',
    }));
    await assertFails(setDoc(doc(alice, 'chats/alice-bob/messages/message-2'), {
      senderUid: 'bob',
      recipientUid: 'alice',
      text: 'spoofed sender',
    }));
    await assertSucceeds(setDoc(doc(alice, 'chats/alice-bob/messages/voice-message'), {
      senderUid: 'alice', recipientUid: 'bob', from: 'alice', to: 'bob',
      type: 'voice', text: '', url: 'https://media.example/voice.mp4',
      fileName: 'voice.mp4', createdAt: new Date(),
    }));
    await assertSucceeds(updateDoc(doc(bob, 'chats/alice-bob/messages/message-1'), {
      readAt: new Date(),
    }));
    await assertFails(updateDoc(doc(outsider, 'chats/alice-bob/messages/message-1'), {
      readAt: new Date(),
    }));

    // Calls and ICE candidates are limited to call participants and true sender.
    await assertSucceeds(getDoc(doc(bob, 'calls/call-1')));
    await assertFails(getDoc(doc(outsider, 'calls/call-1')));
    await assertSucceeds(setDoc(doc(alice, 'calls/call-1/candidates/ice-1'), {
      fromUid: 'alice',
      candidate: 'candidate',
    }));
    await assertFails(setDoc(doc(alice, 'calls/call-1/candidates/ice-2'), {
      fromUid: 'bob',
      candidate: 'spoofed',
    }));

    // Group calls: host and invited participants can signal; outsiders cannot.
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'groupCalls/group-1'), {
        hostUid: 'alice',
        participantUids: ['alice', 'bob', 'carol'],
        participantNames: ['Alice', 'Bob', 'Carol'],
        isVideo: true,
        status: 'ringing',
      });
      await setDoc(doc(db, 'groupCalls/group-1/members/alice'), {
        uid: 'alice', displayName: 'Alice', status: 'joined',
      });
      await setDoc(doc(db, 'groupCalls/group-1/members/bob'), {
        uid: 'bob', displayName: 'Bob', status: 'invited',
      });
    });
    await assertSucceeds(getDoc(doc(alice, 'groupCalls/group-1')));
    await assertSucceeds(getDoc(doc(bob, 'groupCalls/group-1')));
    await assertFails(getDoc(doc(outsider, 'groupCalls/group-1')));
    await assertSucceeds(setDoc(doc(alice, 'groupCalls/group-2'), {
      hostUid: 'alice',
      participantUids: ['alice', 'bob'],
      participantNames: ['Alice', 'Bob'],
      isVideo: false,
      status: 'ringing',
    }));
    await assertFails(setDoc(doc(outsider, 'groupCalls/group-3'), {
      hostUid: 'alice',
      participantUids: ['alice', 'bob'],
      participantNames: ['Alice', 'Bob'],
      isVideo: false,
      status: 'ringing',
    }));
    await assertSucceeds(updateDoc(doc(alice, 'groupCalls/group-1'), {
      status: 'active',
    }));
    await assertFails(updateDoc(doc(bob, 'groupCalls/group-1'), {
      status: 'ended',
    }));
    // Only the host may append one new member to a live call; existing
    // participants and their names remain present, and the six-person cap holds.
    await assertSucceeds(updateDoc(doc(alice, 'groupCalls/group-1'), {
      participantUids: ['alice', 'bob', 'carol', 'dave'],
      participantNames: ['Alice', 'Bob', 'Carol', 'Dave'],
    }));
    await assertFails(updateDoc(doc(bob, 'groupCalls/group-1'), {
      participantUids: ['alice', 'bob', 'carol', 'dave', 'erin'],
      participantNames: ['Alice', 'Bob', 'Carol', 'Dave', 'Erin'],
    }));
    await assertSucceeds(setDoc(doc(alice, 'groupCalls/group-1/members/dave'), {
      uid: 'dave', displayName: 'Dave', status: 'invited',
    }));
    await assertSucceeds(updateDoc(doc(alice, 'groupCalls/group-1'), {
      participantUids: ['alice', 'bob', 'carol', 'dave', 'erin'],
      participantNames: ['Alice', 'Bob', 'Carol', 'Dave', 'Erin'],
    }));
    await assertSucceeds(setDoc(doc(alice, 'groupCalls/group-1/members/erin'), {
      uid: 'erin', displayName: 'Erin', status: 'invited',
    }));
    await assertSucceeds(updateDoc(doc(alice, 'groupCalls/group-1'), {
      participantUids: ['alice', 'bob', 'carol', 'dave', 'erin', 'frank'],
      participantNames: ['Alice', 'Bob', 'Carol', 'Dave', 'Erin', 'Frank'],
    }));
    await assertFails(updateDoc(doc(alice, 'groupCalls/group-1'), {
      participantUids: ['alice', 'bob', 'carol', 'dave', 'erin', 'frank', 'grace'],
      participantNames: ['Alice', 'Bob', 'Carol', 'Dave', 'Erin', 'Frank', 'Grace'],
    }));
    await assertSucceeds(setDoc(doc(alice, 'groupCalls/group-1/members/carol'), {
      uid: 'carol', displayName: 'Carol', status: 'invited',
    }));
    await assertSucceeds(updateDoc(doc(bob, 'groupCalls/group-1/members/bob'), {
      status: 'joined',
    }));
    await assertFails(getDoc(doc(outsider, 'groupCalls/group-1/members/bob')));
    await assertSucceeds(setDoc(doc(alice, 'groupCalls/group-1/sessions/alice-bob'), {
      participantUids: ['alice', 'bob'],
    }));
    await assertSucceeds(getDoc(doc(bob, 'groupCalls/group-1/sessions/alice-bob')));
    await assertFails(getDoc(doc(outsider, 'groupCalls/group-1/sessions/alice-bob')));
    await assertSucceeds(setDoc(doc(alice, 'groupCalls/group-1/sessions/alice-bob/candidates/ice-1'), {
      fromUid: 'alice',
      candidate: 'candidate',
    }));
    await assertFails(setDoc(doc(alice, 'groupCalls/group-1/sessions/alice-bob/candidates/ice-2'), {
      fromUid: 'bob',
      candidate: 'spoofed sender',
    }));

    // Blocking is private to the blocker and must stop direct messages,
    // one-to-one calls, and new group invitations in either app path.
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'privateUsers/alice'), {
        blockedUids: ['bob', 'dave'],
      });
    });
    await assertFails(setDoc(doc(alice, 'chats/alice-bob/messages/message-blocked'), {
      senderUid: 'alice', recipientUid: 'bob', text: 'blocked message',
    }));
    await assertFails(setDoc(doc(alice, 'calls/alice-to-bob-blocked'), {
      caller: 'alice', callee: 'bob',
      callerUid: 'alice', calleeUid: 'bob',
      participants: ['alice', 'bob'],
      participantUids: ['alice', 'bob'],
      participantUid1: 'alice', participantUid2: 'bob',
      isVideo: false, status: 'calling', createdAt: new Date(),
    }));
    await assertFails(updateDoc(doc(alice, 'chats/alice-bob'), {
      lastMessage: 'should not update while blocked',
    }));
    // Non-message personal chat controls remain available after blocking.
    await assertSucceeds(updateDoc(doc(alice, 'chats/alice-bob'), {
      archivedBy: ['alice'],
    }));
    await assertFails(setDoc(doc(alice, 'groupCalls/blocked-group'), {
      hostUid: 'alice',
      participantUids: ['alice', 'bob'],
      participantNames: ['Alice', 'Bob'],
      isVideo: false,
      status: 'ringing',
    }));
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'groupCalls/group-block-invite'), {
        hostUid: 'alice',
        participantUids: ['alice', 'carol'],
        participantNames: ['Alice', 'Carol'],
        isVideo: false,
        status: 'active',
      });
    });
    await assertFails(updateDoc(doc(alice, 'groupCalls/group-block-invite'), {
      participantUids: ['alice', 'carol', 'dave'],
      participantNames: ['Alice', 'Carol', 'Dave'],
    }));

    // Either chat participant may remove messages and the parent chat for
    // Delete for everyone; unrelated users remain denied by participant rules.
    await assertSucceeds(deleteDoc(doc(bob, 'chats/alice-bob/messages/message-1')));
    await assertSucceeds(deleteDoc(doc(bob, 'chats/alice-bob')));

    // Status ownership and community membership are enforced.
    await assertSucceeds(setDoc(doc(alice, 'statuses/status-2'), { ownerUid: 'alice', text: 'hello' }));
    await assertFails(setDoc(doc(bob, 'statuses/status-3'), { ownerUid: 'alice', text: 'spoofed' }));
    await assertSucceeds(getDoc(doc(bob, 'statuses/status-1')));
    await assertSucceeds(getDoc(doc(alice, 'communities/community-1')));
    await assertFails(getDoc(doc(bob, 'communities/community-1')));

    // Community members can read/send group messages and update only the
    // message preview; outsiders and non-members cannot read or post.
    await assertSucceeds(getDocs(collection(bob, 'communities/community-2/messages')));
    await assertSucceeds(setDoc(doc(bob, 'communities/community-2/messages/bob-message'), {
      senderUid: 'bob', senderName: 'Bob', text: 'Hello community', createdAt: new Date(),
    }));
    await assertSucceeds(updateDoc(doc(bob, 'communities/community-2'), {
      lastMessage: 'Hello community', lastMessageSenderUid: 'bob', updatedAt: new Date(),
    }));
    await assertFails(getDoc(doc(outsider, 'communities/community-2')));
    await assertFails(setDoc(doc(outsider, 'communities/community-2/messages/outsider-message'), {
      senderUid: 'outsider', senderName: 'Outsider', text: 'intrusion',
    }));
    await assertSucceeds(updateDoc(doc(alice, 'communities/community-2'), {
      memberUids: ['alice', 'bob', 'carol'],
    }));
    await assertFails(updateDoc(doc(bob, 'communities/community-2'), {
      memberUids: ['alice', 'bob', 'carol', 'outsider'],
    }));
    await assertFails(updateDoc(doc(bob, 'communities/community-2'), {
      createdByUid: 'bob',
    }));
    console.log('PASS: Firestore security rules tests completed.');
  } finally {
    await env.cleanup();
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
