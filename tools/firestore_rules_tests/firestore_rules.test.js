const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const { collection, doc, getDoc, getDocs, query, where, setDoc, updateDoc } = require('firebase/firestore');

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
      await setDoc(doc(db, 'users/bob'), { uid: 'bob', username: 'bob', phoneSearch: '971501234567' });
      await setDoc(doc(db, 'users/legacy-phone'), {
        username: '+971501234567',
        phoneNumber: '+971501234567',
      });
      await setDoc(doc(db, 'chats/alice-bob'), {
        participants: ['alice', 'bob'],
        participantUids: ['alice', 'bob'],
      });
      await setDoc(doc(db, 'chats/alice-legacy'), {
        // Alice's public profile is changed to user_alice12 below before
        // the legacy migration is exercised.
        participants: ['user_alice12', 'bob'],
        lastMessage: 'old message',
      });
      await setDoc(doc(db, 'publicProfiles/alice'), {
        uid: 'alice', username: 'alice', discoverableByPhone: false,
      });
      await setDoc(doc(db, 'emailDirectory/alice@example.com'), {
        uid: 'alice', email: 'alice@example.com', username: 'alice',
        displayName: 'Alice', photoUrl: '', updatedAt: new Date(),
      });
      await setDoc(doc(db, 'publicProfiles/bob'), {
        uid: 'bob', username: 'bob', discoverableByPhone: true,
        phoneSearch: '971501234567',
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
      await setDoc(doc(db, 'statuses/status-1'), {
        ownerUid: 'alice',
        owner: 'alice',
        audienceUids: ['alice', 'bob'],
        expiresAt: new Date(Date.now() + 3600000),
      });
      await setDoc(doc(db, 'communities/community-1'), {
        createdByUid: 'alice',
        memberUids: ['alice'],
      });
      await setDoc(doc(db, 'communities/community-group'), {
        createdByUid: 'alice',
        memberUids: ['alice', 'bob'],
      });
    });

    const alice = env.authenticatedContext('alice', { email: 'alice@example.com', email_verified: true }).firestore();
    const bob = env.authenticatedContext('bob', { email_verified: true }).firestore();
    const outsider = env.authenticatedContext('outsider').firestore();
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

    // Email directory: verified users may look up one exact email, but
    // cannot enumerate addresses and unverified users cannot read it.
    await assertSucceeds(getDoc(doc(alice, 'emailDirectory/alice@example.com')));
    await assertFails(getDoc(doc(outsider, 'emailDirectory/alice@example.com')));
    await assertFails(getDocs(collection(alice, 'emailDirectory')));
    await assertSucceeds(getDoc(doc(alice, 'emailDirectory/bob@example.com')));
    await assertFails(getDoc(doc(alice, 'publicProfiles/bob')));
    await assertSucceeds(setDoc(doc(alice, 'savedContacts/alice/contacts/bob'), {
      contactType: 'email', email: 'bob@example.com', uid: 'bob',
      username: 'bob', name: 'Bob', createdAt: new Date(),
    }));
    await assertSucceeds(getDoc(doc(alice, 'publicProfiles/bob')));
    await assertSucceeds(setDoc(doc(alice, 'savedContacts/alice/contacts/carol'), {
      contactType: 'phone_match', uid: 'carol', username: 'carol',
      name: 'Carol', createdAt: new Date(),
    }));
    await assertSucceeds(setDoc(doc(alice, 'savedContacts/alice/contacts/dave'), {
      contactType: 'username', uid: 'dave', username: 'dave',
      name: 'Dave', createdAt: new Date(),
    }));
    await assertSucceeds(setDoc(doc(alice, 'emailDirectory/alice@example.com'), {
      uid: 'alice', email: 'alice@example.com', username: 'alice',
      displayName: 'Alice', photoUrl: '', updatedAt: new Date(),
    }));
    await assertFails(setDoc(doc(alice, 'emailDirectory/bob@example.com'), {
      uid: 'bob', email: 'bob@example.com', username: 'bob',
      displayName: 'Bob', photoUrl: '', updatedAt: new Date(),
    }));

    // Unverified email accounts cannot read or publish public profiles.
    await assertSucceeds(getDoc(doc(alice, 'publicProfiles/alice')));
    await assertSucceeds(getDoc(doc(alice, 'publicProfiles/bob')));
    await assertFails(getDoc(doc(outsider, 'publicProfiles/bob')));
    await assertSucceeds(setDoc(doc(alice, 'savedContacts/alice/contacts/971501234567'), {
      name: 'Bob', phoneNumber: '+971501234567',
      phoneSearch: '971501234567', createdAt: new Date(),
    }));
    await assertSucceeds(getDoc(doc(alice, 'publicProfiles/bob')));
    await assertFails(getDoc(doc(outsider, 'publicProfiles/bob')));
    await assertFails(setDoc(doc(outsider, 'publicProfiles/outsider'), {
      uid: 'outsider',
      username: 'outsider',
      displayName: 'Unverified',
      discoverableByPhone: false,
    }));

    // Chats and messages: only the two recorded UIDs can access them.
    // The participant UID query used by the app must be authorized as a list.
    await assertSucceeds(getDocs(query(
      collection(alice, 'chats'),
      where('participantUids', 'array-contains', 'alice'),
    )));
    await assertFails(getDocs(query(
      collection(outsider, 'chats'),
      where('participantUids', 'array-contains', 'alice'),
    )));
    await assertSucceeds(getDoc(doc(alice, 'chats/alice-bob')));
    await assertFails(getDoc(doc(outsider, 'chats/alice-bob')));
    await assertFails(updateDoc(doc(alice, 'chats/alice-bob'), {
      participantUids: ['alice', 'outsider'],
    }));
    await assertSucceeds(updateDoc(doc(alice, 'chats/alice-legacy'), {
      participantUids: ['alice', 'bob'],
    }));
    await assertFails(updateDoc(doc(outsider, 'chats/alice-legacy'), {
      participantUids: ['outsider', 'bob'],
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

    // Status posts are visible only to their recorded audience and owner.
    await assertSucceeds(setDoc(doc(alice, 'statuses/status-2'), {
      ownerUid: 'alice', audienceUids: ['alice'], text: 'hello',
    }));
    await assertFails(setDoc(doc(alice, 'statuses/status-invalid'), {
      ownerUid: 'alice', audienceUids: ['bob'], text: 'missing owner audience',
    }));
    await assertFails(setDoc(doc(bob, 'statuses/status-3'), {
      ownerUid: 'alice', audienceUids: ['alice', 'bob'], text: 'spoofed',
    }));
    await assertSucceeds(getDoc(doc(bob, 'statuses/status-1')));
    await assertFails(getDoc(doc(outsider, 'statuses/status-1')));
    await assertSucceeds(getDoc(doc(alice, 'statuses/status-2')));
    await assertFails(getDoc(doc(bob, 'statuses/status-2')));
    await assertSucceeds(getDocs(query(
      collection(bob, 'statuses'), where('audienceUids', 'array-contains', 'bob'),
    )));
    await assertFails(getDocs(collection(bob, 'statuses')));
    await assertFails(getDocs(collection(outsider, 'statuses')));
    await assertSucceeds(getDoc(doc(alice, 'communities/community-1')));
    await assertFails(getDoc(doc(bob, 'communities/community-1')));
    await assertSucceeds(setDoc(doc(alice, 'communities/community-group/messages/group-message-1'), {
      senderUid: 'alice',
      senderName: 'Alice',
      text: 'Hello community',
      createdAt: new Date(),
    }));
    await assertSucceeds(getDoc(doc(bob, 'communities/community-group/messages/group-message-1')));
    await assertFails(getDoc(doc(outsider, 'communities/community-group/messages/group-message-1')));
    await assertSucceeds(updateDoc(doc(bob, 'communities/community-group'), {
      lastMessage: 'Hello community',
      lastMessageSenderUid: 'bob',
    }));
    await assertFails(updateDoc(doc(outsider, 'communities/community-group'), {
      lastMessage: 'Intrusion',
    }));
    await assertFails(setDoc(doc(alice, 'communities/community-group/messages/group-message-2'), {
      senderUid: 'bob',
      senderName: 'Bob',
      text: 'Spoofed group message',
      createdAt: new Date(),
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
