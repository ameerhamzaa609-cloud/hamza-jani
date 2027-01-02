const { randomBytes, randomUUID, createHash, timingSafeEqual } = require("node:crypto");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { getFirestore, Timestamp, FieldValue } = require("firebase-admin/firestore");
const { getAuth } = require("firebase-admin/auth");

// Keep QR challenges brief; approval and exchange are each single-use.
const PAIRING_TTL_MS = 3 * 60 * 1000;

const START_RATE_WINDOW_MS = 10 * 60 * 1000;
const START_RATE_LIMIT = 6;

// Persist a small per-IP counter so parallel function instances share the limit.
// Only a one-way hash of the client IP is stored; the raw address is not retained.
async function cleanupExpiredPairingData(db) {
  const cutoff = Timestamp.fromMillis(Date.now());
  const [expiredPairings, expiredLimits] = await Promise.all([
    db.collection("webPairings").where("expiresAt", "<=", cutoff).limit(10).get(),
    db.collection("webPairingRateLimits").where("expiresAt", "<=", cutoff).limit(10).get(),
  ]);
  if (expiredPairings.empty && expiredLimits.empty) return;
  const batch = db.batch();
  for (const snapshot of expiredPairings.docs) batch.delete(snapshot.ref);
  for (const snapshot of expiredLimits.docs) batch.delete(snapshot.ref);
  await batch.commit();
}

async function enforceStartRateLimit(request) {
  const ip = request.rawRequest?.ip;
  if (typeof ip !== "string" || !ip.trim()) {
    throw new HttpsError("failed-precondition", "Could not verify this connection. Please try again.");
  }
  const ipKey = createHash("sha256").update(ip.trim()).digest("hex");
  const db = getFirestore();
  const ref = db.collection("webPairingRateLimits").doc(ipKey);
  const now = Date.now();

  await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(ref);
    const data = snapshot.exists ? snapshot.data() : {};
    const startedAt = data.windowStartedAt instanceof Timestamp
      ? data.windowStartedAt.toMillis()
      : 0;
    const inWindow = startedAt > 0 && now - startedAt < START_RATE_WINDOW_MS;
    const count = inWindow && Number.isInteger(data.count) ? data.count : 0;
    if (count >= START_RATE_LIMIT) {
      throw new HttpsError("resource-exhausted", "Too many QR requests. Please wait a few minutes and try again.");
    }
    const windowStartedAt = inWindow ? data.windowStartedAt : Timestamp.fromMillis(now);
    transaction.set(ref, {
      count: count + 1,
      windowStartedAt,
      expiresAt: Timestamp.fromMillis(now + 24 * 60 * 60 * 1000),
    });
  });
}

function hashSecret(value) {
  return createHash("sha256").update(value, "utf8").digest();
}

function matchesSecret(value, storedHex) {
  if (typeof value !== "string" || typeof storedHex !== "string") return false;
  const supplied = hashSecret(value);
  let stored;
  try {
    stored = Buffer.from(storedHex, "hex");
  } catch (_) {
    return false;
  }
  return stored.length === supplied.length && timingSafeEqual(stored, supplied);
}

function cleanLabel(value) {
  if (typeof value !== "string") return "Web browser";
  const label = value.replace(/[\u0000-\u001f\u007f]/g, "").trim().slice(0, 80);
  return label || "Web browser";
}

/**
 * Create a short-lived, one-use QR pairing challenge.
 * The QR secret is returned only to the browser that created the challenge;
 * only its SHA-256 digest is stored in Firestore.
 */
exports.startWebPairing = onCall({ enforceAppCheck: true }, async (request) => {
  await enforceStartRateLimit(request);
  await cleanupExpiredPairingData(getFirestore());
  const pairingId = randomUUID();
  const pairingSecret = randomBytes(32).toString("base64url");
  const expiresAt = Timestamp.fromMillis(Date.now() + PAIRING_TTL_MS);

  await getFirestore().collection("webPairings").doc(pairingId).create({
    secretHash: hashSecret(pairingSecret).toString("hex"),
    status: "pending",
    createdAt: FieldValue.serverTimestamp(),
    expiresAt,
  });

  return { pairingId, pairingSecret, expiresAt: expiresAt.toDate().toISOString() };
});

/** Approve a pending browser from the signed-in phone account. */
exports.approveWebPairing = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Sign in on your phone to approve this computer.");
  }
  const pairingId = typeof request.data?.pairingId === "string" ? request.data.pairingId : "";
  const pairingSecret = typeof request.data?.pairingSecret === "string" ? request.data.pairingSecret : "";
  if (!/^[0-9a-f-]{36}$/i.test(pairingId) || pairingSecret.length < 32 || pairingSecret.length > 128) {
    throw new HttpsError("invalid-argument", "This pairing code is invalid.");
  }

  const db = getFirestore();
  const pairingRef = db.collection("webPairings").doc(pairingId);
  const deviceId = randomUUID();
  const deviceRef = db.collection("linkedDevices").doc(deviceId);

  await db.runTransaction(async (transaction) => {
    const pairing = await transaction.get(pairingRef);
    if (!pairing.exists) throw new HttpsError("not-found", "Pairing request not found.");
    const data = pairing.data();
    if (data.status !== "pending" || !(data.expiresAt instanceof Timestamp) ||
        data.expiresAt.toMillis() <= Date.now() ||
        !matchesSecret(pairingSecret, data.secretHash)) {
      throw new HttpsError("failed-precondition", "This QR code has expired or was already used.");
    }

    transaction.create(deviceRef, {
      uid: request.auth.uid,
      status: "active",
      label: cleanLabel(request.data?.deviceLabel),
      createdAt: FieldValue.serverTimestamp(),
      lastSeenAt: FieldValue.serverTimestamp(),
    });
    transaction.update(pairingRef, {
      status: "approved",
      uid: request.auth.uid,
      deviceId,
      approvedAt: FieldValue.serverTimestamp(),
    });
  });

  return { approved: true, deviceId };
});

/**
 * Exchange an approved one-time challenge for a Firebase custom token.
 * The token carries a device ID; Firestore rules check that linked-device
 * record on every signed-in request so revocation takes effect immediately.
 */
exports.completeWebPairing = onCall({ enforceAppCheck: true }, async (request) => {
  const pairingId = typeof request.data?.pairingId === "string" ? request.data.pairingId : "";
  const pairingSecret = typeof request.data?.pairingSecret === "string" ? request.data.pairingSecret : "";
  if (!/^[0-9a-f-]{36}$/i.test(pairingId) || pairingSecret.length < 32 || pairingSecret.length > 128) {
    throw new HttpsError("invalid-argument", "This pairing code is invalid.");
  }

  const db = getFirestore();
  const pairingRef = db.collection("webPairings").doc(pairingId);
  let uid;
  let deviceId;

  await db.runTransaction(async (transaction) => {
    const pairing = await transaction.get(pairingRef);
    if (!pairing.exists) throw new HttpsError("not-found", "Pairing request not found.");
    const data = pairing.data();
    if (data.status !== "approved" || !(data.expiresAt instanceof Timestamp) ||
        data.expiresAt.toMillis() <= Date.now() ||
        !matchesSecret(pairingSecret, data.secretHash) ||
        typeof data.uid !== "string" || typeof data.deviceId !== "string") {
      throw new HttpsError("failed-precondition", "Approval is missing, expired, or already used.");
    }
    const deviceRef = db.collection("linkedDevices").doc(data.deviceId);
    const device = await transaction.get(deviceRef);
    if (!device.exists || device.data().uid !== data.uid || device.data().status !== "active") {
      throw new HttpsError("permission-denied", "This linked device is no longer active.");
    }
    uid = data.uid;
    deviceId = data.deviceId;
    transaction.update(pairingRef, {
      status: "consumed",
      consumedAt: FieldValue.serverTimestamp(),
      secretHash: FieldValue.delete(),
    });
  });

  const token = await getAuth().createCustomToken(uid, { webDeviceId: deviceId });
  return { customToken: token, deviceId };
});

/** Revoke only a linked browser owned by the caller. */
exports.revokeWebDevice = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Sign in to manage linked devices.");
  }
  const deviceId = typeof request.data?.deviceId === "string" ? request.data.deviceId : "";
  if (!/^[0-9a-f-]{36}$/i.test(deviceId)) {
    throw new HttpsError("invalid-argument", "Device ID is invalid.");
  }

  const ref = getFirestore().collection("linkedDevices").doc(deviceId);
  await getFirestore().runTransaction(async (transaction) => {
    const device = await transaction.get(ref);
    if (!device.exists || device.data().uid !== request.auth.uid) {
      throw new HttpsError("not-found", "Linked device not found.");
    }
    transaction.update(ref, {
      status: "revoked",
      revokedAt: FieldValue.serverTimestamp(),
    });
  });
  return { revoked: true };
});
