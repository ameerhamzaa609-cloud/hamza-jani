const { randomBytes, randomUUID, createHash, timingSafeEqual } = require("node:crypto");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { getFirestore, Timestamp, FieldValue } = require("firebase-admin/firestore");
const { getAuth } = require("firebase-admin/auth");

// Keep QR challenges brief; approval and exchange are each single-use.
const PAIRING_TTL_MS = 3 * 60 * 1000;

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
 * The browser keeps the pairing secret privately and only its SHA-256 digest
 * is stored in Firestore. The QR contains the random pairing ID, not this secret.
 */
exports.startWebPairing = onCall(async (request) => {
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
  if (!request.auth || ("webDeviceId" in request.auth.token)) {
    throw new HttpsError("unauthenticated", "Approve this computer from your signed-in phone.");
  }
  const pairingId = typeof request.data?.pairingId === "string" ? request.data.pairingId : "";
  if (!/^[0-9a-f-]{36}$/i.test(pairingId)) {
    throw new HttpsError("invalid-argument", "This pairing code is invalid.");
  }

  const db = getFirestore();
  const pairingRef = db.collection("webPairings").doc(pairingId);

  await db.runTransaction(async (transaction) => {
    const pairing = await transaction.get(pairingRef);
    if (!pairing.exists) throw new HttpsError("not-found", "Pairing request not found.");
    const data = pairing.data();
    if (data.status !== "pending" || !(data.expiresAt instanceof Timestamp) ||
        data.expiresAt.toMillis() <= Date.now()) {
      throw new HttpsError("failed-precondition", "This QR code has expired or was already used.");
    }

    transaction.update(pairingRef, {
      status: "approved",
      uid: request.auth.uid,
      label: cleanLabel(request.data?.deviceLabel),
      approvedAt: FieldValue.serverTimestamp(),
    });
  });

  return { approved: true };
});

/**
 * Exchange the browser-held one-time secret for a device-scoped Firebase token.
 * The linked-device record is created only when the browser completes the exchange.
 */
exports.completeWebPairing = onCall(async (request) => {
  const pairingId = typeof request.data?.pairingId === "string" ? request.data.pairingId : "";
  const pairingSecret = typeof request.data?.pairingSecret === "string" ? request.data.pairingSecret : "";
  if (!/^[0-9a-f-]{36}$/i.test(pairingId) || pairingSecret.length < 32 || pairingSecret.length > 128) {
    throw new HttpsError("invalid-argument", "This pairing code is invalid.");
  }

  const db = getFirestore();
  const pairingRef = db.collection("webPairings").doc(pairingId);
  const deviceId = randomUUID();
  const deviceRef = db.collection("linkedDevices").doc(deviceId);
  let uid;

  await db.runTransaction(async (transaction) => {
    const pairing = await transaction.get(pairingRef);
    if (!pairing.exists) throw new HttpsError("not-found", "Pairing request not found.");
    const data = pairing.data();
    if (data.status !== "approved" || !(data.expiresAt instanceof Timestamp) ||
        data.expiresAt.toMillis() <= Date.now() ||
        !matchesSecret(pairingSecret, data.secretHash) ||
        typeof data.uid !== "string") {
      throw new HttpsError("failed-precondition", "Approval is missing, expired, or already used.");
    }

    uid = data.uid;
    transaction.create(deviceRef, {
      uid,
      status: "active",
      label: cleanLabel(data.label),
      createdAt: FieldValue.serverTimestamp(),
      lastSeenAt: FieldValue.serverTimestamp(),
    });
    transaction.update(pairingRef, {
      status: "consumed",
      deviceId,
      consumedAt: FieldValue.serverTimestamp(),
      secretHash: FieldValue.delete(),
    });
  });

  const token = await getAuth().createCustomToken(uid, { webDeviceId: deviceId });
  const profileSnapshot = await db.collection("publicProfiles").doc(uid).get();
  const profile = profileSnapshot.data() || {};
  const accountLabel = typeof profile.username === "string" && profile.username.trim()
    ? `@${profile.username.trim().slice(0, 60)}`
    : typeof profile.displayName === "string" && profile.displayName.trim()
      ? profile.displayName.trim().slice(0, 60)
      : `Account ${uid.slice(-6)}`;
  return { customToken: token, deviceId, accountLabel };
});

/** Revoke only a linked browser owned by the caller. */
exports.revokeWebDevice = onCall(async (request) => {
  if (!request.auth || ("webDeviceId" in request.auth.token)) {
    throw new HttpsError("unauthenticated", "Manage linked devices from your signed-in phone.");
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
