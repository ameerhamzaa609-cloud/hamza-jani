const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");
const { getAuth } = require("firebase-admin/auth");
const { onCall, HttpsError } = require("firebase-functions/v2/https");

initializeApp();

/**
 * Send a high-priority DATA-ONLY push when a new call document is created.
 * Android's background handler must create the local full-screen call alert;
 * an FCM notification payload would be displayed by Android directly and
 * bypass that handler. FCM credentials are supplied by the Admin SDK runtime.
 */
exports.notifyIncomingCall = onDocumentCreated(
  { document: "calls/{callId}", region: "us-central1" },
  async (event) => {
    const call = event.data?.data();
    if (!call || call.status !== "calling") return;
    const calleeUid = call.calleeUid;
    const callerUid = call.callerUid;
    if (typeof calleeUid !== "string" || !calleeUid ||
        typeof callerUid !== "string" || !callerUid ||
        calleeUid === callerUid) {
      console.warn("Skipping call push: invalid caller/callee identifiers.");
      return;
    }

    const db = getFirestore();
    const privateUser = await db.collection("privateUsers").doc(calleeUid).get();
    const token = privateUser.get("fcmToken");
    if (typeof token !== "string" || !token.trim()) {
      console.info("No registered FCM token for callee; call push skipped.");
      return;
    }

    const callId = event.params.callId;
    const caller = typeof call.caller === "string" ? call.caller : "Hamza Jani user";
    const isVideo = call.isVideo === true;
    try {
      await getMessaging().send({
        token,
        data: {
          type: "call",
          callId,
          caller,
          isVideo: String(isVideo),
        },
        // Data-only + high priority is required so _firebaseBgHandler
        // runs and posts the local notification with fullScreenIntent:true.
        android: {
          priority: "high",
          ttl: 60 * 1000,
        },
        apns: {
          headers: { "apns-priority": "10", "apns-expiration": "0" },
          payload: { aps: { sound: "default", "content-available": 1 } },
        },
      });
    } catch (error) {
      if (error?.code === "messaging/registration-token-not-registered" ||
          error?.code === "messaging/invalid-registration-token") {
        await privateUser.ref.set({ fcmToken: null }, { merge: true });
        return;
      }
      console.error("Incoming call push failed:", error);
      throw error;
    }
  }
);


/**
 * Notify each invited group-call participant independently. The member document
 * is created by the host only after the parent call and immutable participant
 * list exist, so the trigger can validate the invite before sending a push.
 */
exports.notifyIncomingGroupCall = onDocumentCreated(
  { document: "groupCalls/{callId}/members/{memberUid}", region: "us-central1" },
  async (event) => {
    const member = event.data?.data();
    const memberUid = event.params.memberUid;
    if (!member || member.status !== "invited" || member.uid !== memberUid) return;

    const db = getFirestore();
    const callRef = db.collection("groupCalls").doc(event.params.callId);
    const callSnapshot = await callRef.get();
    if (!callSnapshot.exists) return;
    const call = callSnapshot.data() || {};
    if (call.hostUid === memberUid ||
        !Array.isArray(call.participantUids) ||
        !call.participantUids.includes(memberUid) ||
        !["ringing", "active"].includes(call.status)) {
      console.info("Skipping group-call push: invitation is no longer valid.");
      return;
    }

    const privateUser = await db.collection("privateUsers").doc(memberUid).get();
    const token = privateUser.get("fcmToken");
    if (typeof token !== "string" || !token.trim()) {
      console.info("No registered FCM token for group-call invitee.");
      return;
    }

    const hostIndex = call.participantUids.indexOf(call.hostUid);
    const hostName = Array.isArray(call.participantNames) &&
      typeof call.participantNames[hostIndex] === "string"
      ? call.participantNames[hostIndex] : "Hamza Jani user";
    try {
      await getMessaging().send({
        token,
        data: {
          type: "group_call",
          callId: event.params.callId,
          hostName,
          isVideo: String(call.isVideo === true),
        },
        android: { priority: "high", ttl: 60 * 1000 },
        apns: {
          headers: { "apns-priority": "10", "apns-expiration": "0" },
          payload: { aps: { sound: "default", "content-available": 1 } },
        },
      });
    } catch (error) {
      if (error?.code === "messaging/registration-token-not-registered" ||
          error?.code === "messaging/invalid-registration-token") {
        await privateUser.ref.set({ fcmToken: null }, { merge: true });
        return;
      }
      console.error("Incoming group-call push failed:", error);
      throw error;
    }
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
