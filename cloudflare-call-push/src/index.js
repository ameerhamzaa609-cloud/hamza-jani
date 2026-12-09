const GOOGLE_TOKEN_URL = "https://oauth2.googleapis.com/token";
const FIRESTORE_SCOPE = "https://www.googleapis.com/auth/datastore";
const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
const CALL_WINDOW_MS = 2 * 60 * 1000;
const FCM_TTL = "60s";

function base64Url(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function encodeJson(value) {
  return base64Url(new TextEncoder().encode(JSON.stringify(value)));
}

function pemToBytes(pem) {
  const body = pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  const binary = atob(body);
  return Uint8Array.from(binary, (char) => char.charCodeAt(0));
}

async function createGoogleAccessToken(serviceAccount) {
  const now = Math.floor(Date.now() / 1000);
  const header = encodeJson({ alg: "RS256", typ: "JWT" });
  const claims = encodeJson({
    iss: serviceAccount.client_email,
    scope: `${FIRESTORE_SCOPE} ${FCM_SCOPE}`,
    aud: GOOGLE_TOKEN_URL,
    iat: now,
    exp: now + 3600,
  });
  const unsigned = `${header}.${claims}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToBytes(serviceAccount.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned),
  );
  const assertion = `${unsigned}.${base64Url(new Uint8Array(signature))}`;
  const response = await fetch(GOOGLE_TOKEN_URL, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!response.ok) {
    throw new Error(`Google OAuth token request failed (${response.status}).`);
  }
  const result = await response.json();
  if (!result.access_token) throw new Error("Google OAuth response had no access token.");
  return result.access_token;
}

async function googleRequest(url, accessToken, options = {}) {
  const response = await fetch(url, {
    ...options,
    headers: {
      authorization: `Bearer ${accessToken}`,
      ...(options.body ? { "content-type": "application/json" } : {}),
      ...options.headers,
    },
  });
  if (!response.ok) {
    const detail = await response.text();
    throw new Error(`Google API request failed (${response.status}): ${detail.slice(0, 500)}`);
  }
  return response.status === 204 ? null : response.json();
}

async function sendCallPush(projectId, token, callId, caller, isVideo, accessToken) {
  const url = `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;
  return googleRequest(url, accessToken, {
    method: "POST",
    body: JSON.stringify({
      message: {
        token,
        data: {
          type: "call",
          callId,
          caller,
          isVideo: String(isVideo),
        },
        android: {
          priority: "HIGH",
          ttl: FCM_TTL,
        },
      },
    }),
  });
}

async function markCallNotified(projectId, callPath, accessToken) {
  const url = `https://firestore.googleapis.com/v1/${callPath}?updateMask.fieldPaths=pushSentAt`;
  await googleRequest(url, accessToken, {
    method: "PATCH",
    body: JSON.stringify({
      fields: {
        pushSentAt: { timestampValue: new Date().toISOString() },
      },
    }),
  });
}

async function processRecentCalls(env) {
  if (!env.FIREBASE_PROJECT_ID || !env.FIREBASE_SERVICE_ACCOUNT_JSON) {
    throw new Error("Missing FIREBASE_PROJECT_ID or FIREBASE_SERVICE_ACCOUNT_JSON Worker secret.");
  }

  let serviceAccount;
  try {
    serviceAccount = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT_JSON);
  } catch {
    throw new Error("FIREBASE_SERVICE_ACCOUNT_JSON is not valid JSON.");
  }
  if (!serviceAccount.client_email || !serviceAccount.private_key) {
    throw new Error("Service account JSON is missing client_email or private_key.");
  }

  const accessToken = await createGoogleAccessToken(serviceAccount);
  const projectId = env.FIREBASE_PROJECT_ID;
  const cutoff = new Date(Date.now() - CALL_WINDOW_MS).toISOString();
  const queryUrl = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents:runQuery`;
  const query = await googleRequest(queryUrl, accessToken, {
    method: "POST",
    body: JSON.stringify({
      structuredQuery: {
        from: [{ collectionId: "calls" }],
        where: {
          fieldFilter: {
            field: { fieldPath: "createdAt" },
            op: "GREATER_THAN_OR_EQUAL",
            value: { timestampValue: cutoff },
          },
        },
      },
    }),
  });

  let sent = 0;
  for (const row of query || []) {
    const document = row.document;
    if (!document) continue;
    const fields = document.fields || {};
    if (fields.status?.stringValue !== "calling") continue;
    if (fields.pushSentAt) continue;

    const calleeUid = fields.calleeUid?.stringValue;
    const callerUid = fields.callerUid?.stringValue;
    if (!calleeUid || !callerUid || calleeUid === callerUid) {
      console.warn("Skipping call with invalid participant identifiers.");
      continue;
    }

    const privateUserUrl =
      `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/privateUsers/${encodeURIComponent(calleeUid)}`;
    const privateUser = await googleRequest(privateUserUrl, accessToken);
    const fcmToken = privateUser?.fields?.fcmToken?.stringValue;
    if (!fcmToken) {
      console.warn(`No FCM token saved for callee ${calleeUid}; call push skipped.`);
      continue;
    }

    const callId = document.name.split("/").pop();
    const caller = fields.caller?.stringValue || "Hamza Jani user";
    const isVideo = fields.isVideo?.booleanValue === true;
    try {
      await sendCallPush(projectId, fcmToken, callId, caller, isVideo, accessToken);
      const callPath = document.name.replace(
        "https://firestore.googleapis.com/v1/",
        "",
      );
      await markCallNotified(projectId, callPath, accessToken);
      sent += 1;
      console.log(`Sent incoming-call push for call ${callId}.`);
    } catch (error) {
      console.error(`Could not send incoming-call push for call ${callId}:`, error.message);
    }
  }
  console.log(`Incoming-call poll complete. Pushes sent: ${sent}.`);
}

export default {
  async scheduled(_controller, env, ctx) {
    ctx.waitUntil(processRecentCalls(env));
  },

  async fetch() {
    return new Response("Hamza Jani call-push worker is running.", {
      status: 200,
      headers: { "content-type": "text/plain; charset=utf-8" },
    });
  },
};
