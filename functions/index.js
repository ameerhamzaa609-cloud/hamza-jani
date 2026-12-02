const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");
const { getAuth } = require("firebase-admin/auth");
const { onCall, HttpsError } = require("firebase-functions/v2/https");

initializeApp();

/**
 * Send a high-priority data + notification push when a new call document is
 * created. FCM credentials are supplied by the Admin SDK runtime; no service
 * account key is stored in this repository.
 */
exports.notifyIncomingCall = onDocumentCreated(
  { document: "calls/{callId}", region: "us-central1" },
  async (event) => {
    const call = event.data?.data();
    if (!call || call.status !== "calling") return;

    const callerUid = call.callerUid;
    const participantUids = Array.isArray(call.participantUids)
      ? [...new Set(call.participantUids.filter((uid) =>
          typeof uid === "string" && uid.trim()))]
      : [];
    if (typeof callerUid !== "string" || !callerUid ||
        participantUids.length < 2 || participantUids.length > 6 ||
        !participantUids.includes(callerUid)) {
      console.warn("Skipping call push: invalid call participants.");
      return;
    }

    // Notify every invited participant except the caller. This preserves
    // one-to-one calls while also covering group-call invitations.
    const recipientUids = participantUids.filter((uid) => uid !== callerUid);
    const db = getFirestore();
    const privateUsers = await Promise.all(recipientUids.map(async (uid) => ({
      uid,
      ref: db.collection("privateUsers").doc(uid),
      snapshot: await db.collection("privateUsers").doc(uid).get(),
    })));
    const recipients = privateUsers
      .map(({ uid, ref, snapshot }) => ({
        uid,
        ref,
        token: snapshot.get("fcmToken"),
      }))
      .filter((user) => typeof user.token === "string" && user.token.trim());

    if (recipients.length === 0) {
      console.info("No registered FCM tokens for call participants; push skipped.");
      return;
    }

    const callId = event.params.callId;
    const caller = typeof call.caller === "string" ? call.caller : "Hamza Jani user";
    const isVideo = call.isVideo === true;
    const message = {
      notification: {
        title: "Hamza Jani - Incoming Call",
        body: caller + (isVideo ? " is video calling you" : " is calling you"),
      },
      data: {
        type: "call",
        callId,
        caller,
        isVideo: String(isVideo),
      },
      android: {
        priority: "high",
        ttl: 60 * 1000,
        notification: {
          channelId: "hamza_calls",
          sound: "default",
          visibility: "public",
        },
      },
      apns: {
        headers: { "apns-priority": "10", "apns-expiration": "0" },
        payload: { aps: { sound: "default", "content-available": 1 } },
      },
    };

    const messaging = getMessaging();
    const results = await Promise.all(recipients.map(async (recipient) => {
      try {
        await messaging.send({ ...message, token: recipient.token });
        return { uid: recipient.uid, sent: true };
      } catch (error) {
        if (error?.code === "messaging/registration-token-not-registered" ||
            error?.code === "messaging/invalid-registration-token") {
          await recipient.ref.set({ fcmToken: null }, { merge: true });
          return { uid: recipient.uid, sent: false, invalidToken: true };
        }
        console.error("Incoming call push failed for participant:", recipient.uid, error);
        throw error;
      }
    }));

    console.info("Incoming call notifications processed.", {
      callId,
      invitedParticipants: recipientUids.length,
      tokensFound: recipients.length,
      sent: results.filter((result) => result.sent).length,
    });
  }
);


/**
 * Match a caller's own address-book numbers without exposing the public
 * profile directory or phone numbers belonging to other users.
 *
 * The callable requires Firebase Authentication and returns only the
 * minimal public profile fields for exact phone-number matches.
 */
exports.findContactsOnHamzaJani = onCall(
  { region: "us-central1", maxInstances: 10 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Please sign in to find contacts.");
    }

    const input = request.data?.phoneNumbers;
    if (!Array.isArray(input) || input.length > 300) {
      throw new HttpsError("invalid-argument", "Send up to 300 phone numbers per sync.");
    }

    const phoneNumbers = [...new Set(input
      .filter((value) => typeof value === "string")
      .map((value) => value.replace(/[^0-9]/g, ""))
      .filter((value) => value.length >= 7 && value.length <= 15))];

    if (phoneNumbers.length === 0) return { matches: [] };

    const db = getFirestore();
    const matches = [];
    // Firestore 'in' queries accept at most 30 values.
    for (let offset = 0; offset < phoneNumbers.length; offset += 30) {
      const batchNumbers = phoneNumbers.slice(offset, offset + 30);
      const users = await db.collection("users")
        .where("phoneSearch", "in", batchNumbers)
        .get();

      for (const userDoc of users.docs) {
        const user = userDoc.data();
        const uid = user.uid;
        const matchedPhone = String(user.phoneSearch || "");
        if (!uid || uid === request.auth.uid ||
            user.discoverableByPhone === false) continue;

        const profileDoc = await db.collection("publicProfiles").doc(uid).get();
        if (!profileDoc.exists) continue;
        const profile = profileDoc.data() || {};
        if (profile.discoverableByPhone === false) continue;

        matches.push({
          uid,
          matchedPhone,
          username: typeof profile.username === "string" ? profile.username : "",
          displayName: typeof profile.displayName === "string" ? profile.displayName : "",
          photoUrl: typeof profile.photoUrl === "string" ? profile.photoUrl : "",
          online: profile.online === true,
        });
      }
    }

    return { matches };
  }
);


/** Resolve a verified Firebase email to a minimal public profile. */
exports.findUserByEmail = onCall(
  { region: "us-central1", maxInstances: 10 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Please sign in to search for users.");
    }
    const email = typeof request.data?.email === "string"
      ? request.data.email.trim().toLowerCase()
      : "";
    if (!email || email.length > 254 ||
        !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      throw new HttpsError("invalid-argument", "Enter a valid email address.");
    }

    let account;
    try {
      account = await getAuth().getUserByEmail(email);
    } catch (error) {
      if (error?.code === "auth/user-not-found") return { found: false };
      console.error("Email user lookup failed:", error);
      throw new HttpsError("internal", "User search is temporarily unavailable.");
    }
    if (!account.emailVerified || account.uid === request.auth.uid) {
      return { found: false };
    }

    const db = getFirestore();
    const profileDoc = await db.collection("publicProfiles").doc(account.uid).get();
    if (!profileDoc.exists) return { found: false };
    const profile = profileDoc.data() || {};
    const username = typeof profile.username === "string" ? profile.username.trim() : "";
    if (!username) return { found: false };

    return {
      found: true,
      profile: {
        uid: account.uid,
        username,
        displayName: typeof profile.displayName === "string" && profile.displayName.trim()
          ? profile.displayName.trim() : username,
        photoUrl: typeof profile.photoUrl === "string" ? profile.photoUrl : "",
        online: profile.online === true,
      },
    };
  }
);
