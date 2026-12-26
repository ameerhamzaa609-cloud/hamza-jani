const GOOGLE_TOKEN_URL = "https://oauth2.googleapis.com/token";
const IDENTITY_LOOKUP_URL = "https://identitytoolkit.googleapis.com/v1/accounts:lookup";
const FIRESTORE_SCOPE = "https://www.googleapis.com/auth/datastore";
const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
const FCM_TTL = "60s";

let cachedGoogleToken = null;
let cachedGoogleTokenExpiresAt = 0;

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
  if (cachedGoogleToken && Date.now() < cachedGoogleTokenExpiresAt - 60_000) {
    return cachedGoogleToken;
  }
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
  if (!response.ok) throw new Error(`Google OAuth token request failed (${response.status}).`);
  const result = await response.json();
  if (!result.access_token) throw new Error("Google OAuth response had no access token.");
  cachedGoogleToken = result.access_token;
  cachedGoogleTokenExpiresAt = Date.now() + Number(result.expires_in || 3600) * 1000;
  return cachedGoogleToken;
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
    throw new Error(`Google API request failed (${response.status}): ${detail.slice(0, 300)}`);
  }
  return response.status === 204 ? null : response.json();
}

async function verifyFirebaseUser(idToken, apiKey) {
  const response = await fetch(`${IDENTITY_LOOKUP_URL}?key=${encodeURIComponent(apiKey)}`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ idToken }),
  });
  if (!response.ok) throw new Error("Firebase sign-in token could not be verified.");
  const result = await response.json();
  const uid = result.users?.[0]?.localId;
  if (!uid) throw new Error("Firebase token did not identify a user.");
  return uid;
}

async function sendCallPush(projectId, token, callId, caller, callerUid, isVideo, accessToken) {
  const url = `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;
  await googleRequest(url, accessToken, {
    method: "POST",
    body: JSON.stringify({
      message: {
        token,
        data: { type: "call", callId, caller, callerDisplayName: caller, callerUid, isVideo: String(isVideo) },
        android: { priority: "HIGH", ttl: FCM_TTL },
      },
    }),
  });
}


function jsonResponse(value, status = 200) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
}

function firestoreString(fields, key) {
  return typeof fields?.[key]?.stringValue === "string" ? fields[key].stringValue : "";
}

function firestoreBool(fields, key) {
  return fields?.[key]?.booleanValue === true;
}

/**
 * Match only the caller's submitted phone numbers. The service account is
 * used server-side so the app never receives a public directory listing.
 */
async function handleFindContacts(request, env) {
  if (!env.FIREBASE_PROJECT_ID || !env.FIREBASE_WEB_API_KEY || !env.FIREBASE_SERVICE_ACCOUNT_JSON) {
    return jsonResponse({ error: "Worker configuration is incomplete." }, 503);
  }
  const authorization = request.headers.get("authorization") || "";
  const idToken = authorization.startsWith("Bearer ") ? authorization.slice(7).trim() : "";
  if (!idToken) return jsonResponse({ error: "Sign-in required." }, 401);

  let body;
  try { body = await request.json(); } catch { return jsonResponse({ error: "Invalid JSON body." }, 400); }
  if (!Array.isArray(body.phoneNumbers) || body.phoneNumbers.length > 300) {
    return jsonResponse({ error: "Send up to 300 phone numbers per sync." }, 400);
  }
  const phoneNumbers = [...new Set(body.phoneNumbers
    .filter((value) => typeof value === "string")
    .map((value) => value.replace(/[^0-9]/g, ""))
    .filter((value) => value.length >= 7 && value.length <= 15))];
  if (phoneNumbers.length === 0) return jsonResponse({ matches: [] });

  try {
    const callerUid = await verifyFirebaseUser(idToken, env.FIREBASE_WEB_API_KEY);
    const serviceAccount = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT_JSON);
    if (!serviceAccount.client_email || !serviceAccount.private_key) {
      throw new Error("Service account credentials are incomplete.");
    }
    const accessToken = await createGoogleAccessToken(serviceAccount);
    const projectId = env.FIREBASE_PROJECT_ID;
    const databaseRoot = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents`;
    const matches = [];

    for (let offset = 0; offset < phoneNumbers.length; offset += 30) {
      const batchNumbers = phoneNumbers.slice(offset, offset + 30);
      const queryUrl = `${databaseRoot}:runQuery`;
      const queryResult = await googleRequest(queryUrl, accessToken, {
        method: "POST",
        body: JSON.stringify({
          structuredQuery: {
            from: [{ collectionId: "users" }],
            where: {
              fieldFilter: {
                field: { fieldPath: "phoneSearch" },
                op: "IN",
                value: { arrayValue: { values: batchNumbers.map((number) => ({ stringValue: number })) } },
              },
            },
          },
        }),
      });

      for (const row of queryResult || []) {
        const fields = row.document?.fields;
        if (!fields) continue;
        const uid = firestoreString(fields, "uid");
        const matchedPhone = firestoreString(fields, "phoneSearch");
        if (!uid || uid === callerUid || fields.discoverableByPhone?.booleanValue === false) continue;

        try {
          const profile = await googleRequest(
            `${databaseRoot}/publicProfiles/${encodeURIComponent(uid)}`,
            accessToken,
          );
          const profileFields = profile.fields || {};
          if (profileFields.discoverableByPhone?.booleanValue === false) continue;
          matches.push({
            uid,
            matchedPhone,
            username: firestoreString(profileFields, "username"),
            displayName: firestoreString(profileFields, "displayName"),
            photoUrl: firestoreString(profileFields, "photoUrl"),
            online: firestoreBool(profileFields, "online"),
          });
        } catch (profileError) {
          // Profiles that are absent or inaccessible are not exposed as matches.
          if (!String(profileError.message).includes("(404)")) {
            console.warn("Contact profile lookup skipped:", profileError.message);
          }
        }
      }
    }
    return jsonResponse({ matches });
  } catch (error) {
    console.error("Contact matching failed:", error.message);
    return jsonResponse({ error: "Secure contact matching is temporarily unavailable." }, 502);
  }
}

async function handleNewMessage(request, env) {
  if (!env.FIREBASE_PROJECT_ID || !env.FIREBASE_WEB_API_KEY || !env.FIREBASE_SERVICE_ACCOUNT_JSON) {
    return new Response("Worker configuration is incomplete.", { status: 503 });
  }
  const authorization = request.headers.get("authorization") || "";
  const idToken = authorization.startsWith("Bearer ") ? authorization.slice(7).trim() : "";
  if (!idToken) return new Response("Sign-in required.", { status: 401 });
  let body;
  try { body = await request.json(); } catch { return new Response("Invalid JSON body.", { status: 400 }); }
  const chatId = typeof body.chatId === "string" ? body.chatId.trim() : "";
  const messageId = typeof body.messageId === "string" ? body.messageId.trim() : "";
  if (!chatId || !messageId || chatId.includes("/") || messageId.includes("/") ||
      chatId.length > 180 || messageId.length > 180) {
    return new Response("Invalid chat or message ID.", { status: 400 });
  }
  try {
    const senderUid = await verifyFirebaseUser(idToken, env.FIREBASE_WEB_API_KEY);
    const serviceAccount = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT_JSON);
    if (!serviceAccount.client_email || !serviceAccount.private_key) throw new Error("Service account credentials are incomplete.");
    const accessToken = await createGoogleAccessToken(serviceAccount);
    const projectId = env.FIREBASE_PROJECT_ID;
    const messageUrl = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/chats/${encodeURIComponent(chatId)}/messages/${encodeURIComponent(messageId)}`;
    const message = await googleRequest(messageUrl, accessToken);
    const fields = message.fields || {};
    if (fields.senderUid?.stringValue !== senderUid) {
      return new Response("Sender does not match this message.", { status: 403 });
    }
    const recipientUid = fields.recipientUid?.stringValue;
    if (!recipientUid || recipientUid === senderUid) return new Response("Message recipient is invalid.", { status: 400 });
    const privateUrl = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/privateUsers/${encodeURIComponent(recipientUid)}`;
    const privateUser = await googleRequest(privateUrl, accessToken);
    const fcmToken = privateUser.fields?.fcmToken?.stringValue;
    if (!fcmToken) return new Response("Recipient has no registered push token.", { status: 404 });
    const senderName = fields.from?.stringValue || "New message";
    const type = fields.type?.stringValue || "text";
    const rawText = fields.text?.stringValue || "";
    const preview = rawText.trim() || (type === "voice" ? "Sent you a voice message" : "Sent you a message");
    const fcmUrl = `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;
    await googleRequest(fcmUrl, accessToken, {
      method: "POST",
      body: JSON.stringify({
        message: {
          token: fcmToken,
          // Native notification payload lets Android display chat alerts when
          // the app is backgrounded or its Flutter isolate is not running.
          notification: { title: senderName, body: preview },
          data: { type: "message", chatId, messageId, senderName, body: preview },
          android: {
            priority: "HIGH",
            ttl: FCM_TTL,
            notification: {
              channel_id: "hamza_messages_v2",
              sound: "default",
            },
          },
        },
      }),
    });
    return new Response("Chat message push accepted by Firebase.", { status: 200 });
  } catch (error) {
    console.error("Chat message push failed:", error.message);
    return new Response("Chat message push could not be sent.", { status: 502 });
  }
}

async function handleIncomingCall(request, env) {
  if (!env.FIREBASE_PROJECT_ID || !env.FIREBASE_WEB_API_KEY || !env.FIREBASE_SERVICE_ACCOUNT_JSON) {
    return new Response("Worker configuration is incomplete.", { status: 503 });
  }

  const authorization = request.headers.get("authorization") || "";
  const idToken = authorization.startsWith("Bearer ") ? authorization.slice(7).trim() : "";
  if (!idToken) return new Response("Sign-in required.", { status: 401 });

  let body;
  try { body = await request.json(); } catch { return new Response("Invalid JSON body.", { status: 400 }); }
  const callId = typeof body.callId === "string" ? body.callId.trim() : "";
  if (!callId || callId.length > 180 || callId.includes("/")) {
    return new Response("Invalid call ID.", { status: 400 });
  }

  try {
    const callerUid = await verifyFirebaseUser(idToken, env.FIREBASE_WEB_API_KEY);
    const serviceAccount = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT_JSON);
    if (!serviceAccount.client_email || !serviceAccount.private_key) {
      throw new Error("Service account credentials are incomplete.");
    }
    const accessToken = await createGoogleAccessToken(serviceAccount);
    const projectId = env.FIREBASE_PROJECT_ID;
    const callUrl = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/calls/${encodeURIComponent(callId)}`;
    const call = await googleRequest(callUrl, accessToken);
    const fields = call.fields || {};

    if (fields.callerUid?.stringValue !== callerUid) {
      return new Response("Caller does not match this call.", { status: 403 });
    }
    if (fields.status?.stringValue !== "calling") {
      return new Response("Call is no longer ringing.", { status: 409 });
    }
    if (fields.pushSentAt) {
      return new Response("Call alert already sent.", { status: 200 });
    }

    const calleeUid = fields.calleeUid?.stringValue;
    if (!calleeUid || calleeUid === callerUid) {
      return new Response("Call participants are invalid.", { status: 400 });
    }

    const privateUserUrl =
      `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/privateUsers/${encodeURIComponent(calleeUid)}`;
    const privateUser = await googleRequest(privateUserUrl, accessToken);
    const fcmToken = privateUser.fields?.fcmToken?.stringValue;
    if (!fcmToken) return new Response("Recipient has no registered push token.", { status: 404 });

    let callerName = fields.caller?.stringValue || "Hamza Jani user";
    try {
      const profileUrl = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/publicProfiles/${encodeURIComponent(callerUid)}`;
      const profile = await googleRequest(profileUrl, accessToken);
      const profileFields = profile.fields || {};
      callerName = profileFields.displayName?.stringValue ||
        profileFields.name?.stringValue ||
        profileFields.username?.stringValue ||
        callerName;
    } catch (profileError) {
      // A missing public profile must not block the incoming call alert.
      console.warn("Caller public profile lookup failed:", profileError.message);
    }
    if (callerName.startsWith("user_") || callerName.length > 28) callerName = "Hamza Jani user";

    await sendCallPush(
      projectId,
      fcmToken,
      callId,
      callerName,
      callerUid,
      fields.isVideo?.booleanValue === true,
      accessToken,
    );

    await googleRequest(`${callUrl}?updateMask.fieldPaths=pushSentAt`, accessToken, {
      method: "PATCH",
      body: JSON.stringify({
        fields: { pushSentAt: { timestampValue: new Date().toISOString() } },
      }),
    });
    return new Response("Incoming-call push accepted by Firebase.", { status: 200 });
  } catch (error) {
    console.error("Incoming-call push request failed:", error.message);
    return new Response("Incoming-call push could not be sent.", { status: 502 });
  }
}

async function handleCancelCall(request, env) {
  if (!env.FIREBASE_PROJECT_ID || !env.FIREBASE_WEB_API_KEY || !env.FIREBASE_SERVICE_ACCOUNT_JSON) {
    return jsonResponse({ error: "Worker configuration is incomplete." }, 503);
  }
  const authorization = request.headers.get("authorization") || "";
  const idToken = authorization.startsWith("Bearer ") ? authorization.slice(7).trim() : "";
  if (!idToken) return jsonResponse({ error: "Sign-in required." }, 401);
  let body;
  try { body = await request.json(); } catch {
    return jsonResponse({ error: "Invalid JSON body." }, 400);
  }
  const callId = typeof body.callId === "string" ? body.callId.trim() : "";
  if (!callId || callId.length > 180 || callId.includes("/")) {
    return jsonResponse({ error: "Invalid call ID." }, 400);
  }
  try {
    const uid = await verifyFirebaseUser(idToken, env.FIREBASE_WEB_API_KEY);
    const serviceAccount = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT_JSON);
    if (!serviceAccount.client_email || !serviceAccount.private_key) {
      throw new Error("Service account credentials are incomplete.");
    }
    const accessToken = await createGoogleAccessToken(serviceAccount);
    const projectId = env.FIREBASE_PROJECT_ID;
    const databaseRoot = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents`;
    const call = await googleRequest(`${databaseRoot}/calls/${encodeURIComponent(callId)}`, accessToken);
    const fields = call.fields || {};
    const callerUid = fields.callerUid?.stringValue;
    const calleeUid = fields.calleeUid?.stringValue;
    if (!callerUid || !calleeUid || (uid !== callerUid && uid !== calleeUid)) {
      return jsonResponse({ error: "You are not a participant in this call." }, 403);
    }
    if (!["ended", "missed", "rejected"].includes(fields.status?.stringValue)) {
      return jsonResponse({ error: "Call is not in a finished state." }, 409);
    }
    const recipientUid = uid === callerUid ? calleeUid : callerUid;
    const privateUser = await googleRequest(
      `${databaseRoot}/privateUsers/${encodeURIComponent(recipientUid)}`, accessToken,
    );
    const fcmToken = privateUser.fields?.fcmToken?.stringValue;
    if (!fcmToken) return jsonResponse({ delivered: false, reason: "No registered recipient token." });
    await googleRequest(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, accessToken, {
      method: "POST",
      body: JSON.stringify({
        message: {
          token: fcmToken,
          data: { type: "call_cancel", callId },
          android: { priority: "HIGH", ttl: FCM_TTL },
        },
      }),
    });
    return jsonResponse({ delivered: true });
  } catch (error) {
    console.error("Call cancellation push failed:", error.message);
    return jsonResponse({ error: "Call cancellation push could not be sent." }, 502);
  }
}


async function handleIncomingGroupCall(request, env) {
  if (!env.FIREBASE_PROJECT_ID || !env.FIREBASE_WEB_API_KEY || !env.FIREBASE_SERVICE_ACCOUNT_JSON) {
    return jsonResponse({ error: "Worker configuration is incomplete." }, 503);
  }
  const authorization = request.headers.get("authorization") || "";
  const idToken = authorization.startsWith("Bearer ") ? authorization.slice(7).trim() : "";
  if (!idToken) return jsonResponse({ error: "Sign-in required." }, 401);

  let body;
  try { body = await request.json(); } catch {
    return jsonResponse({ error: "Invalid JSON body." }, 400);
  }
  const groupCallId = typeof body.groupCallId === "string" ? body.groupCallId.trim() : "";
  const inviteeUid = typeof body.inviteeUid === "string" ? body.inviteeUid.trim() : "";
  if (!groupCallId || !inviteeUid || groupCallId.includes("/") || inviteeUid.includes("/") ||
      groupCallId.length > 180 || inviteeUid.length > 180) {
    return jsonResponse({ error: "Invalid group call or invitee." }, 400);
  }

  try {
    const callerUid = await verifyFirebaseUser(idToken, env.FIREBASE_WEB_API_KEY);
    const serviceAccount = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT_JSON);
    if (!serviceAccount.client_email || !serviceAccount.private_key) {
      throw new Error("Service account credentials are incomplete.");
    }
    const accessToken = await createGoogleAccessToken(serviceAccount);
    const projectId = env.FIREBASE_PROJECT_ID;
    const root = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents`;
    const groupUrl = `${root}/groupCalls/${encodeURIComponent(groupCallId)}`;
    const group = await googleRequest(groupUrl, accessToken);
    const fields = group.fields || {};
    const participantValues = fields.participantUids?.arrayValue?.values || [];
    const participantUids = participantValues.map((value) => value.stringValue).filter(Boolean);

    if (fields.hostUid?.stringValue !== callerUid || !participantUids.includes(callerUid)) {
      return jsonResponse({ error: "Only the group-call host can invite participants." }, 403);
    }
    if (!participantUids.includes(inviteeUid) || inviteeUid === callerUid || participantUids.length > 6) {
      return jsonResponse({ error: "Invitee is not part of this group call." }, 403);
    }
    if (!["ringing", "active"].includes(fields.status?.stringValue)) {
      return jsonResponse({ error: "Group call is no longer active." }, 409);
    }

    const memberUrl = `${groupUrl}/members/${encodeURIComponent(inviteeUid)}`;
    const member = await googleRequest(memberUrl, accessToken);
    if (member.fields?.uid?.stringValue !== inviteeUid ||
        member.fields?.status?.stringValue !== "invited") {
      return jsonResponse({ error: "This participant is not awaiting an invitation." }, 409);
    }

    const privateUser = await googleRequest(
      `${root}/privateUsers/${encodeURIComponent(inviteeUid)}`, accessToken,
    );
    const fcmToken = privateUser.fields?.fcmToken?.stringValue;
    // A missing FCM token means the recipient has not registered this
    // installation for notifications yet. Keep the invite in Firestore and
    // return a clear non-delivery result instead of a misleading HTTP 404.
    if (!fcmToken) {
      return jsonResponse({
        delivered: false,
        reason: "recipient_no_push_token",
        message: "The invitation is saved, but this user must open Hamza Jani once to register call notifications.",
      });
    }

    const profile = await googleRequest(
      `${root}/publicProfiles/${encodeURIComponent(callerUid)}`, accessToken,
    ).catch(() => null);
    const profileFields = profile?.fields || {};
    let callerName = profileFields.displayName?.stringValue ||
      profileFields.username?.stringValue || "Hamza Jani user";
    if (callerName.startsWith("user_") || callerName.length > 28) callerName = "Hamza Jani user";

    await googleRequest(
      `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
      accessToken,
      {
        method: "POST",
        body: JSON.stringify({
          message: {
            token: fcmToken,
            data: {
              type: "group_call",
              groupCallId,
              caller: callerName,
              callerUid,
              isVideo: String(fields.isVideo?.booleanValue === true),
            },
            android: { priority: "HIGH", ttl: FCM_TTL },
          },
        }),
      },
    );
    return jsonResponse({ delivered: true });
  } catch (error) {
    console.error("Incoming group-call push failed:", error.message);
    return jsonResponse({ error: "Group-call invitation could not be sent." }, 502);
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method !== "POST") return new Response("Method not allowed.", { status: 405 });
    if (url.pathname === "/incoming-call") return handleIncomingCall(request, env);
    if (url.pathname === "/incoming-group-call") return handleIncomingGroupCall(request, env);
    if (url.pathname === "/cancel-call") return handleCancelCall(request, env);
    if (url.pathname === "/find-contacts") return handleFindContacts(request, env);
    if (url.pathname === "/new-message") return handleNewMessage(request, env);
    return new Response("Not found.", { status: 404 });
  },
};
