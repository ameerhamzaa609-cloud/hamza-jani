const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");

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
