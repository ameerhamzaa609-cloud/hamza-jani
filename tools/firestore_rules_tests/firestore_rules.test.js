const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, updateDoc } = require('firebase/firestore');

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
      await setDoc(doc(db, 'users/legacy-phone'), {
        username: '+971501234567',
        phoneNumber: '+971501234567',
      });
      await setDoc(doc(db, 'chats/alice-bob'), {
        participants: ['alice', 'bob'],
        participantUids: ['alice', 'bob'],
      });
      await setDoc(doc(db, 'calls/call-1'), {
        caller: 'alice',
        callee: 'bob',
        callerUid: 'alice',
        calleeUid: 'bob',
        participants: ['alice', 'bob'],
        participantUids: ['alice', 'bob'],
        status: 'calling',
      });
      await setDoc(doc(db, 'groupCalls/group-1'), {
        hostUid: 'alice',
        participantUids: ['alice', 'bob', 'charlie'],
        participantNames: ['Alice', 'Bob', 'Charlie'],
        isVideo: true,
        status: 'ringing',
      });
      await setDoc(doc(db, 'groupCalls/group-1/members/alice'), {
        uid: 'alice', displayName: 'Alice', status: 'joined',
      });
      await setDoc(doc(db, 'groupCalls/group-1/members/bob'), {
        uid: 'bob', displayName: 'Bob', status: 'invited',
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
    });

    const alice = env.authenticatedContext('alice').firestore();
    const bob = env.authenticatedContext('bob').firestore();
    const outsider = env.authenticatedContext('outsider').firestore();
    const verifiedAlice = env.authenticatedContext('alice', {
      email: 'alice@example.com', email_verified: true,
    }).firestore();
    const verifiedBob = env.authenticatedContext('bob', {
      email: 'bob@example.com', email_verified: true,
    }).firestore();
    const phoneUser = env.authenticatedContext('phone-user', {
      phone_number: '+971501234567',
    }).firestore();

    // Private account records: owner-only; verified legacy claim is one-time.
    await assertSucceeds(getDoc(doc(alice, 'users/alice')));
    await assertFails(getDoc(doc(bob, 'users/alice')));
    await assertSucceeds(updateDoc(doc(phoneUser, 'users/legacy-phone'), { uid: 'phone-user' }));
    await assertFails(getDoc(doc(outsider, 'users/legacy-phone')));

    // Public profile cannot leak an E.164 phone in a hidden username or fields.
    await assertSucceeds(setDoc(doc(alice, 'publicProfiles/alice'), {
      uid: 'alice',
      username: 'user_alice12',
      displayName: 'Alice',
      discoverableByPhone: false,
      displayNameLower: 'alice',
      coverPhotoUrl: 'https://example.com/cover.jpg',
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

    // Profile lookup documents: exact username reads are signed-in only;
    // writes are owner-scoped, and email lookup is verified-owner only.
    await assertSucceeds(setDoc(doc(alice, 'usernameDirectory/user_alice12'), {
      uid: 'alice', username: 'user_alice12', displayName: 'Alice',
      photoUrl: '', coverPhotoUrl: 'https://example.com/cover.jpg',
      online: true,
    }));
    await assertFails(setDoc(doc(bob, 'usernameDirectory/user_alice12'), {
      uid: 'bob', username: 'user_alice12', displayName: 'Spoofed',
    }));
    await assertSucceeds(setDoc(doc(verifiedAlice, 'emailDirectory/alice@example.com'), {
      uid: 'alice', email: 'alice@example.com', username: 'user_alice12',
      displayName: 'Alice', photoUrl: '',
      coverPhotoUrl: 'https://example.com/cover.jpg', online: true,
    }));
    await assertFails(getDoc(doc(verifiedBob, 'emailDirectory/alice@example.com')));
    await assertFails(setDoc(doc(verifiedBob, 'emailDirectory/alice@example.com'), {
      uid: 'bob', email: 'alice@example.com', username: 'alice',
      displayName: 'Spoofed',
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
    }));
    await assertSucceeds(setDoc(doc(alice, 'savedContacts/alice/contacts/bob-phone'), {
      contactType: 'phone_match',
      uid: 'bob',
      username: 'bob',
      name: 'Bob',
    }));
    await assertSucceeds(setDoc(doc(alice, 'savedContacts/alice/contacts/bob-username'), {
      contactType: 'username',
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

    // Group calls: maximum six, immutable membership, and pair-scoped SDP/ICE.
    const charlie = env.authenticatedContext('charlie').firestore();
    await assertSucceeds(getDoc(doc(alice, 'groupCalls/group-1')));
    await assertSucceeds(getDoc(doc(bob, 'groupCalls/group-1')));
    await assertFails(getDoc(doc(outsider, 'groupCalls/group-1')));
    await assertSucceeds(setDoc(doc(alice, 'groupCalls/group-valid-create'), {
      hostUid: 'alice',
      participantUids: ['alice', 'bob', 'charlie', 'dave', 'eve', 'frank'],
      participantNames: ['Alice', 'Bob', 'Charlie', 'Dave', 'Eve', 'Frank'],
      isVideo: false,
      status: 'ringing',
    }));
    await assertFails(setDoc(doc(alice, 'groupCalls/group-too-many'), {
      hostUid: 'alice',
      participantUids: ['alice', 'bob', 'charlie', 'dave', 'eve', 'frank', 'grace'],
      participantNames: ['Alice', 'Bob', 'Charlie', 'Dave', 'Eve', 'Frank', 'Grace'],
      isVideo: false,
      status: 'ringing',
    }));
    await assertFails(setDoc(doc(bob, 'groupCalls/group-not-host'), {
      hostUid: 'alice',
      participantUids: ['alice', 'bob'],
      participantNames: ['Alice', 'Bob'],
      isVideo: false,
      status: 'ringing',
    }));
    await assertFails(updateDoc(doc(bob, 'groupCalls/group-1'), { status: 'ended' }));
    await assertSucceeds(updateDoc(doc(alice, 'groupCalls/group-1'), { status: 'active' }));
    await assertFails(updateDoc(doc(alice, 'groupCalls/group-1'), {
      participantUids: ['alice', 'outsider', 'charlie'],
    }));
    await assertSucceeds(getDoc(doc(bob, 'groupCalls/group-1/members/bob')));
    await assertFails(getDoc(doc(outsider, 'groupCalls/group-1/members/bob')));
    await assertSucceeds(updateDoc(doc(bob, 'groupCalls/group-1/members/bob'), {
      status: 'joined',
    }));
    await assertFails(updateDoc(doc(alice, 'groupCalls/group-1/members/bob'), {
      status: 'left',
    }));
    await assertSucceeds(setDoc(doc(alice, 'groupCalls/group-1/sessions/alice__bob'), {
      participantUids: ['alice', 'bob'],
    }));
    await assertSucceeds(updateDoc(doc(alice, 'groupCalls/group-1/sessions/alice__bob'), {
      offer: { type: 'offer', sdp: 'test-sdp' },
    }));
    await assertSucceeds(getDoc(doc(bob, 'groupCalls/group-1/sessions/alice__bob')));
    await assertFails(getDoc(doc(outsider, 'groupCalls/group-1/sessions/alice__bob')));
    await assertFails(setDoc(doc(alice, 'groupCalls/group-1/sessions/alice__outsider'), {
      participantUids: ['alice', 'outsider'],
      offer: { type: 'offer', sdp: 'spoofed' },
    }));
    await assertFails(updateDoc(doc(alice, 'groupCalls/group-1/sessions/alice__bob'), {
      participantUids: ['alice', 'charlie'],
    }));
    await assertSucceeds(setDoc(doc(alice, 'groupCalls/group-1/sessions/alice__bob/candidates/ice-1'), {
      fromUid: 'alice', candidate: 'candidate',
    }));
    await assertFails(setDoc(doc(alice, 'groupCalls/group-1/sessions/alice__bob/candidates/ice-2'), {
      fromUid: 'bob', candidate: 'spoofed',
    }));
    await assertFails(getDoc(doc(outsider, 'groupCalls/group-1/sessions/alice__bob/candidates/ice-1')));

    // Status ownership and community membership are enforced.
    await assertSucceeds(setDoc(doc(alice, 'statuses/status-2'), { ownerUid: 'alice', text: 'hello' }));
    await assertFails(setDoc(doc(bob, 'statuses/status-3'), { ownerUid: 'alice', text: 'spoofed' }));
    await assertSucceeds(getDoc(doc(bob, 'statuses/status-1')));
    await assertSucceeds(getDoc(doc(alice, 'communities/community-1')));
    await assertFails(getDoc(doc(bob, 'communities/community-1')));

    console.log('PASS: Firestore security rules tests completed.');
  } finally {
    await env.cleanup();
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
