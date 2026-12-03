const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");
const { getAuth } = require("firebase-admin/auth");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { defineSecret } = require("firebase-functions/params");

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
 * Deliver a push notification for a newly created one-to-one chat message.
 * Message text is shortened for notifications; media messages use a generic label.
 */
exports.notifyNewMessage = onDocumentCreated(
  { document: "chats/{chatId}/messages/{messageId}", region: "us-central1" },
  async (event) => {
    const message = event.data?.data();
    if (!message) return;
    const recipientUid = message.recipientUid;
    const senderUid = message.senderUid;
    if (typeof recipientUid !== "string" || !recipientUid ||
        typeof senderUid !== "string" || !senderUid ||
        recipientUid === senderUid) return;

    const db = getFirestore();
    const recipient = await db.collection("privateUsers").doc(recipientUid).get();
    const token = recipient.get("fcmToken");
    if (typeof token !== "string" || !token.trim()) return;

    const senderDoc = await db.collection("publicProfiles").doc(senderUid).get();
    const sender = senderDoc.data() || {};
    const senderName = typeof sender.displayName === "string" && sender.displayName.trim()
      ? sender.displayName.trim()
      : (typeof sender.username === "string" ? sender.username : "Hamza Jani user");
    const type = typeof message.type === "string" ? message.type : "text";
    let body;
    if (type === "image") body = "📷 Photo";
    else if (type === "video") body = "🎥 Video";
    else if (type === "voice" || type === "audio") body = "🎤 Voice message";
    else body = typeof message.text === "string" ? message.text.trim().slice(0, 140) : "New message";
    if (!body) body = "New message";

    try {
      await getMessaging().send({
        token,
        notification: { title: senderName, body },
        data: {
          type: "message",
          chatId: event.params.chatId,
          messageId: event.params.messageId,
          senderUid,
          senderName,
        },
        android: {
          priority: "high",
          notification: {
            channelId: "hamza_messages",
            sound: "default",
            visibility: "private",
          },
        },
      });
    } catch (error) {
      if (error?.code === "messaging/registration-token-not-registered" ||
          error?.code === "messaging/invalid-registration-token") {
        await recipient.ref.set({ fcmToken: null }, { merge: true });
        return;
      }
      console.error("New message push failed:", error);
      throw error;
    }
  }
);



/**
 * Find exactly one verified Hamza Jani account by email.
 * Only authenticated, email-verified callers may use this lookup. The email
 * is never returned and no user directory is exposed to the client.
 */
exports.findUserByEmail = onCall(
  { region: "us-central1", maxInstances: 10 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Please sign in to search for users.");
    }
    if (request.auth.token.email_verified !== true) {
      throw new HttpsError("permission-denied", "Verify your email before searching for users.");
    }

    const email = typeof request.data?.email === "string"
      ? request.data.email.trim().toLowerCase()
      : "";
    if (!email || email.length > 254 ||
        !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      throw new HttpsError("invalid-argument", "Enter a valid email address.");
    }

    let target;
    try {
      target = await getAuth().getUserByEmail(email);
    } catch (error) {
      if (error?.code === "auth/user-not-found") return { profile: null };
      console.error("Email user lookup failed:", error);
      throw new HttpsError("unavailable", "User search is temporarily unavailable.");
    }
    if (!target.emailVerified || target.uid === request.auth.uid) {
      return { profile: null };
    }

    const db = getFirestore();
    const profileDoc = await db.collection("publicProfiles").doc(target.uid).get();
    const privateDoc = await db.collection("privateUsers").doc(target.uid).get();
    const profile = profileDoc.data() || {};
    const privateData = privateDoc.data() || {};

    // Recover verified accounts whose public profile was never published.
    let legacyUser = {};
    if (typeof profile.username !== "string" || !profile.username.trim()) {
      const legacySnapshot = await db.collection("users")
        .where("uid", "==", target.uid).limit(1).get();
      if (!legacySnapshot.empty) legacyUser = legacySnapshot.docs[0].data() || {};
    }

    const username = String(
      profile.username ||
      legacyUser.username ||
      privateData.pendingUsername ||
      target.displayName ||
      ""
    ).trim().toLowerCase();
    if (!username) return { profile: null };

    const storedDisplayName = String(profile.displayName || legacyUser.displayName || "").trim();
    const pendingDisplayName = String(privateData.pendingDisplayName || "").trim();
    // Older account records sometimes stored the Firebase UID in displayName.
    // Never show a raw UID as a person's name; recover the name captured at signup.
    const storedNameIsUid = storedDisplayName === target.uid ||
      storedDisplayName === "user_" + target.uid.substring(0, 8);
    const displayName = (storedNameIsUid || !storedDisplayName
      ? (pendingDisplayName || target.displayName || username)
      : storedDisplayName).trim() || username;

    // Backfill the public profile so chat/call flows can resolve this account.
    await db.collection("publicProfiles").doc(target.uid).set({
      uid: target.uid,
      username,
      displayName,
      displayNameLower: displayName.toLowerCase(),
      online: profile.online === true,
      discoverableByPhone: profile.discoverableByPhone === true,
      ...(typeof profile.photoUrl === "string" ? { photoUrl: profile.photoUrl } : {}),
      emailVerified: true,
      updatedAt: require("firebase-admin/firestore").FieldValue.serverTimestamp(),
    }, { merge: true });

    const lastSeen = profile.lastSeen?.toDate?.();
    const isRecentlyActive = lastSeen instanceof Date &&
      Date.now() - lastSeen.getTime() <= 2 * 60 * 1000;
    return {
      profile: {
        uid: target.uid,
        username,
        displayName,
        photoUrl: typeof profile.photoUrl === "string" ? profile.photoUrl : "",
        online: profile.online === true && isRecentlyActive,
      },
    };
  }
);

/**
 * Search by public display name without allowing clients to enumerate profiles.
 * Results are bounded, minimal, and available only to verified email accounts.
 */
exports.searchUsersByDisplayName = onCall(
  { region: "us-central1", maxInstances: 10 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Please sign in to search for users.");
    }
    if (request.auth.token.email_verified !== true) {
      throw new HttpsError("permission-denied", "Verify your email before searching for users.");
    }

    const query = typeof request.data?.query === "string"
      ? request.data.query.trim().toLowerCase()
      : "";
    if (query.length < 3 || query.length > 40 ||
        !/^[\\p{L}\\p{N} _.'-]+$/u.test(query)) {
      throw new HttpsError("invalid-argument", "Enter at least 3 letters of a display name.");
    }

    const snapshot = await getFirestore().collection("publicProfiles")
      .orderBy("displayNameLower")
      .startAt(query)
      .endAt(query + "\\uf8ff")
      .limit(10)
      .get();

    const profiles = snapshot.docs
      .filter((doc) => doc.id !== request.auth.uid)
      .map((doc) => {
        const data = doc.data() || {};
        return {
          uid: doc.id,
          username: typeof data.username === "string" ? data.username : "",
          displayName: typeof data.displayName === "string" ? data.displayName : "",
          photoUrl: typeof data.photoUrl === "string" ? data.photoUrl : "",
          online: data.online === true,
        };
      })
      .filter((profile) => profile.username.length > 0);

    return { profiles };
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


// Gemini is used only from trusted server-side functions. The API key is stored
// in Firebase Secret Manager and is never shipped inside the Android app.
const GEMINI_API_KEY = defineSecret("GEMINI_API_KEY");

async function generateHamzaText(contents, maxOutputTokens = 1200) {
  const apiKey = GEMINI_API_KEY.value();
  if (!apiKey) {
    throw new HttpsError("failed-precondition", "Hamza AI is not configured by the app administrator yet.");
  }

  const response = await fetch(
    "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-goog-api-key": apiKey,
      },
      body: JSON.stringify({
        contents,
        generationConfig: {
          temperature: 0.35,
          maxOutputTokens,
        },
      }),
    }
  );

  if (!response.ok) {
    console.error("Gemini request failed with HTTP status:", response.status);
    if (response.status === 429) {
      throw new HttpsError("resource-exhausted", "The AI service is busy. Please try again shortly.");
    }
    throw new HttpsError("unavailable", "The AI service is temporarily unavailable.");
  }

  const result = await response.json();
  const answer = (result.candidates?.[0]?.content?.parts || [])
    .map((part) => typeof part.text === "string" ? part.text : "")
    .join("")
    .trim();

  if (!answer) {
    throw new HttpsError("unavailable", "The AI service returned an empty answer.");
  }
  return answer;
}

exports.translateMessage = onCall(
  { region: "us-central1", secrets: [GEMINI_API_KEY], maxInstances: 10 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Please sign in to translate messages.");
    }
    const text = typeof request.data?.text === "string" ? request.data.text.trim() : "";
    const targetLanguage = typeof request.data?.targetLanguage === "string"
      ? request.data.targetLanguage.trim()
      : "";
    if (!text || text.length > 5000 || !targetLanguage || targetLanguage.length > 80) {
      throw new HttpsError("invalid-argument", "Provide a message (up to 5,000 characters) and a target language.");
    }

    const translation = await generateHamzaText([{
      role: "user",
      parts: [{
        text: "Translate the following message into " + targetLanguage +
          ". Preserve the original meaning, names, numbers, emojis, and tone. " +
          "Return only the translation, without explanations or quotation marks.\\n\\n" + text,
      }],
    }], 1400);

    return { translation, targetLanguage };
  }
);

exports.askHamzaAI = onCall(
  { region: "us-central1", secrets: [GEMINI_API_KEY], maxInstances: 10 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Please sign in to use Hamza AI.");
    }
    const message = typeof request.data?.message === "string" ? request.data.message.trim() : "";
    if (!message || message.length > 4000) {
      throw new HttpsError("invalid-argument", "Enter a message of up to 4,000 characters.");
    }

    const suppliedHistory = Array.isArray(request.data?.history) ? request.data.history.slice(-10) : [];
    const contents = [];
    for (const item of suppliedHistory) {
      if (!item || !["user", "model"].includes(item.role) ||
          typeof item.text !== "string" || !item.text.trim() || item.text.length > 4000) {
        continue;
      }
      contents.push({ role: item.role, parts: [{ text: item.text.trim() }] });
    }
    contents.push({
      role: "user",
      parts: [{
        text: "You are Hamza AI, the helpful assistant inside the Hamza Jani messaging app. " +
          "Be clear, respectful, and concise. Do not claim to access a user's private chats, contacts, " +
          "files, or account unless that information is explicitly included in this request. " +
          "If asked to perform an app action, explain what the user can do in the app; do not claim " +
          "an action was completed. User message: " + message,
      }],
    });

    const reply = await generateHamzaText(contents, 1400);
    return { reply };
  }
);
