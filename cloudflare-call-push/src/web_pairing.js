const IDENTITY_LOOKUP_URL = "https://identitytoolkit.googleapis.com/v1/accounts:lookup";
const GOOGLE_TOKEN_URL = "https://oauth2.googleapis.com/token";
const APP_CHECK_SCOPE = "https://www.googleapis.com/auth/firebase";
const DB_SCOPE = "https://www.googleapis.com/auth/datastore";

function json(value, status = 200, headers = {}) {
  return new Response(JSON.stringify(value), { status, headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", ...headers } });
}
function b64url(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}
function enc(value) { return b64url(new TextEncoder().encode(JSON.stringify(value))); }
function pemBytes(pem) {
  const body = pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  return Uint8Array.from(atob(body), c => c.charCodeAt(0));
}
async function signJwt(sa, claims) {
  const now = Math.floor(Date.now() / 1000);
  const unsigned = enc({ alg: "RS256", typ: "JWT" }) + "." + enc({ iss: sa.client_email, sub: sa.client_email, ...claims, iat: now, exp: now + 3600 });
  const key = await crypto.subtle.importKey("pkcs8", pemBytes(sa.private_key), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  return unsigned + "." + b64url(new Uint8Array(sig));
}
let tokenCache = null, tokenExpires = 0;
async function accessToken(env) {
  if (tokenCache && Date.now() < tokenExpires - 60000) return tokenCache;
  const sa = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT_JSON || "{}");
  if (!sa.client_email || !sa.private_key) throw new Error("Firebase service-account secret is not configured.");
  const assertion = await signJwt(sa, { scope: DB_SCOPE + " " + APP_CHECK_SCOPE, aud: GOOGLE_TOKEN_URL });
  const response = await fetch(GOOGLE_TOKEN_URL, { method: "POST", headers: { "content-type": "application/x-www-form-urlencoded" }, body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }) });
  if (!response.ok) throw new Error("Google service authorization failed.");
  const result = await response.json();
  tokenCache = result.access_token; tokenExpires = Date.now() + Number(result.expires_in || 3600) * 1000;
  return tokenCache;
}
async function google(url, token, options = {}) {
  const response = await fetch(url, { ...options, headers: { authorization: "Bearer " + token, ...(options.body ? { "content-type": "application/json" } : {}), ...options.headers } });
  if (!response.ok) throw new Error("Google API request failed (" + response.status + ").");
  return response.status === 204 ? null : response.json();
}
function root(env) { return "https://firestore.googleapis.com/v1/projects/" + env.FIREBASE_PROJECT_ID + "/databases/(default)/documents"; }
function authHeader(request) {
  const value = request.headers.get("authorization") || "";
  return value.startsWith("Bearer ") ? value.slice(7).trim() : "";
}
async function verifyUser(request, env) {
  const idToken = authHeader(request);
  if (!idToken) throw new Error("Sign in on your phone to continue.");
  const response = await fetch(IDENTITY_LOOKUP_URL + "?key=" + encodeURIComponent(env.FIREBASE_WEB_API_KEY), { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ idToken }) });
  if (!response.ok) throw new Error("Your sign-in has expired. Sign in again.");
  const result = await response.json();
  const user = result.users?.[0];
  if (!user?.localId) throw new Error("Could not verify your Hamza Jani account.");
  return user.localId;
}
function decodeJwtPayload(value) {
  const part = value.split(".")[1];
  if (!part) throw new Error("App Check token is malformed.");
  const normalized = part.replace(/-/g, "+").replace(/_/g, "/");
  const binary = atob(normalized.padEnd(Math.ceil(normalized.length / 4) * 4, "="));
  return JSON.parse(new TextDecoder().decode(Uint8Array.from(binary, c => c.charCodeAt(0))));
}
async function verifyAppCheck(request, env, appId) {
  const appCheckToken = request.headers.get("X-Firebase-AppCheck");
  if (!appCheckToken) throw new Error("App Check verification is required.");
  const token = await accessToken(env);
  const response = await fetch("https://firebaseappcheck.googleapis.com/v1beta/projects/" + env.FIREBASE_PROJECT_ID + ":verifyAppCheckToken", {
    method: "POST", headers: { authorization: "Bearer " + token, "content-type": "application/json" }, body: JSON.stringify({ appCheckToken })
  });
  if (!response.ok) throw new Error("App Check verification failed. Check the registered app and provider.");
  const claims = decodeJwtPayload(appCheckToken);
  const audience = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
  const expectedIssuer = "https://firebaseappcheck.googleapis.com/" + env.FIREBASE_PROJECT_NUMBER;
  if (claims.sub !== appId || !audience.includes("projects/" + env.FIREBASE_PROJECT_NUMBER) ||
      claims.iss !== expectedIssuer || !Number.isFinite(claims.exp) || claims.exp * 1000 <= Date.now()) {
    throw new Error("App Check token belongs to a different app or project, or has expired.");
  }
}
function secretHash(value) { return crypto.subtle.digest("SHA-256", new TextEncoder().encode(value)).then(bytes => [...new Uint8Array(bytes)].map(x => x.toString(16).padStart(2, "0")).join("")); }
function randomSecret() { const bytes = crypto.getRandomValues(new Uint8Array(32)); return b64url(bytes); }
function uuid() { return crypto.randomUUID(); }
function stringField(fields, key) { return fields?.[key]?.stringValue || ""; }
function timestampField(value) { return { timestampValue: new Date(value).toISOString() }; }
async function begin(env, token) { return google(root(env) + ":beginTransaction", token, { method: "POST", body: JSON.stringify({ options: { readWrite: {} } }) }); }
async function getDocument(env, token, name, transaction) {
  const response = await fetch(name + "?transaction=" + encodeURIComponent(transaction), { headers: { authorization: "Bearer " + token } });
  if (response.status === 404) return null;
  if (!response.ok) throw new Error("Firestore document read failed (" + response.status + ").");
  return response.json();
}
async function commit(env, token, transaction, writes) {
  return google(root(env) + ":commit", token, { method: "POST", body: JSON.stringify({ transaction, writes }) });
}
function doc(name) { return root({ FIREBASE_PROJECT_ID: name.split("/")[1] }) + "/" + name.split("/documents/")[1]; }
function corsHeaders(request, env) {
  const origin = request.headers.get("Origin") || "";
  const allowed = origin === env.WEB_ORIGIN || origin === "https://" + env.FIREBASE_PROJECT_ID + ".web.app" || origin === "https://" + env.FIREBASE_PROJECT_ID + ".firebaseapp.com";
  return allowed ? { "access-control-allow-origin": origin, "access-control-allow-headers": "authorization,content-type,x-firebase-appcheck", "access-control-allow-methods": "POST,OPTIONS", "vary": "Origin" } : {};
}
function errorResponse(error) {
  const message = error?.message || "Device linking request failed.";
  const status = /Approval is missing/.test(message) ? 409 : /sign in|expired/.test(message) ? 401 : /App Check/.test(message) ? 403 : /too many/i.test(message) ? 429 : 400;
  return json({ error: message }, status);
}
async function start(request, env) {
  await verifyAppCheck(request, env, env.FIREBASE_WEB_APP_ID);
  const ip = request.headers.get("CF-Connecting-IP") || "unknown";
  const ipHash = await secretHash(ip);
  const rateName = root(env) + "/webPairingRateLimits/" + ipHash;
  const transaction = await begin(env, await accessToken(env));
  const token = await accessToken(env);
  const rateDoc = await getDocument(env, token, rateName, transaction.transaction);
  const now = Date.now();
  const fields = rateDoc?.fields || {};
  const started = Date.parse(fields.windowStartedAt?.timestampValue || "") || 0;
  const active = started > 0 && now - started < 10 * 60 * 1000;
  const count = active ? Number(fields.count?.integerValue || 0) : 0;
  if (count >= 6) throw new Error("Too many QR requests. Please wait a few minutes and try again.");
  const pairingId = uuid(), pairingSecret = randomSecret(), expiresAt = now + 180000;
  const rateFields = { count: { integerValue: String(count + 1) }, windowStartedAt: timestampField(active ? started : now), expiresAt: timestampField(now + 86400000) };
  const writes = [{ update: { name: rateName, fields: rateFields }, updateMask: { fieldPaths: Object.keys(rateFields) }, ...(rateDoc ? {} : { currentDocument: { exists: false } }) }];
  const pairingName = root(env) + "/webPairings/" + pairingId;
  const pairFields = { secretHash: { stringValue: await secretHash(pairingSecret) }, status: { stringValue: "pending" }, createdAt: timestampField(now), expiresAt: timestampField(expiresAt) };
  writes.push({ update: { name: pairingName, fields: pairFields }, currentDocument: { exists: false } });
  await commit(env, token, transaction.transaction, writes);
  return json({ pairingId, pairingSecret, expiresAt: new Date(expiresAt).toISOString() });
}
async function approve(request, env) {
  const uid = await verifyUser(request, env);
  const body = await request.json();
  const id = String(body.pairingId || ""), secret = String(body.pairingSecret || "");
  if (!/^[0-9a-f-]{36}$/i.test(id) || secret.length < 32 || secret.length > 128) throw new Error("This pairing code is invalid.");
  const token = await accessToken(env), pairingName = root(env) + "/webPairings/" + id;
  const transaction = await begin(env, token);
  const pairing = await getDocument(env, token, pairingName, transaction.transaction);
  const f = pairing?.fields || {};
  if (!pairing || stringField(f, "status") !== "pending" || Date.parse(f.expiresAt?.timestampValue || "") <= Date.now() || stringField(f, "secretHash") !== await secretHash(secret)) throw new Error("This QR code has expired or was already used.");
  const deviceId = uuid(), deviceName = root(env) + "/linkedDevices/" + deviceId, now = new Date().toISOString();
  const deviceFields = { uid: { stringValue: uid }, status: { stringValue: "active" }, label: { stringValue: String(body.deviceLabel || "Desktop browser").slice(0, 80) }, createdAt: timestampField(now), lastSeenAt: timestampField(now) };
  const pairUpdate = { name: pairingName, fields: { status: { stringValue: "approved" }, uid: { stringValue: uid }, deviceId: { stringValue: deviceId }, approvedAt: timestampField(now) } };
  await commit(env, token, transaction.transaction, [
    { update: { name: deviceName, fields: deviceFields }, currentDocument: { exists: false } },
    { update: pairUpdate, updateMask: { fieldPaths: ["status", "uid", "deviceId", "approvedAt"] } }
  ]);
  return json({ approved: true, deviceId });
}
async function complete(request, env) {
  await verifyAppCheck(request, env, env.FIREBASE_WEB_APP_ID);
  const body = await request.json();
  const id = String(body.pairingId || ""), secret = String(body.pairingSecret || "");
  if (!/^[0-9a-f-]{36}$/i.test(id) || secret.length < 32 || secret.length > 128) throw new Error("This pairing code is invalid.");
  const token = await accessToken(env), pairingName = root(env) + "/webPairings/" + id;
  const transaction = await begin(env, token);
  const pairing = await getDocument(env, token, pairingName, transaction.transaction);
  const f = pairing?.fields || {}, uid = stringField(f, "uid"), deviceId = stringField(f, "deviceId");
  if (!pairing || stringField(f, "status") !== "approved" || Date.parse(f.expiresAt?.timestampValue || "") <= Date.now() || stringField(f, "secretHash") !== await secretHash(secret) || !uid || !deviceId) throw new Error("Approval is missing, expired, or already used.");
  const deviceName = root(env) + "/linkedDevices/" + deviceId;
  const device = await getDocument(env, token, deviceName, transaction.transaction);
  if (!device || stringField(device.fields, "uid") !== uid || stringField(device.fields, "status") !== "active") throw new Error("This linked device is no longer active.");
  await commit(env, token, transaction.transaction, [{ update: { name: pairingName, fields: { status: { stringValue: "consumed" }, consumedAt: timestampField(Date.now()) } }, updateMask: { fieldPaths: ["status", "consumedAt", "secretHash"] } }]);
  const customToken = await signJwt(JSON.parse(env.FIREBASE_SERVICE_ACCOUNT_JSON), { aud: "https://identitytoolkit.googleapis.com/google.identity.identitytoolkit.v1.IdentityToolkit", uid, claims: { webDeviceId: deviceId } });
  return json({ customToken, deviceId });
}
async function revoke(request, env) {
  const uid = await verifyUser(request, env), body = await request.json();
  const deviceId = String(body.deviceId || "");
  if (!/^[0-9a-f-]{36}$/i.test(deviceId)) throw new Error("Device ID is invalid.");
  const token = await accessToken(env), name = root(env) + "/linkedDevices/" + deviceId;
  const transaction = await begin(env, token);
  const device = await getDocument(env, token, name, transaction.transaction);
  if (!device || stringField(device.fields, "uid") !== uid) throw new Error("Linked device not found.");
  await commit(env, token, transaction.transaction, [{ update: { name, fields: { status: { stringValue: "revoked" }, revokedAt: timestampField(Date.now()) } }, updateMask: { fieldPaths: ["status", "revokedAt"] } }]);
  return json({ revoked: true });
}
export async function handleWebPairing(request, env) {
  const headers = corsHeaders(request, env);
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
  if (request.method !== "POST") return json({ error: "Method not allowed." }, 405, headers);
  const path = new URL(request.url).pathname;
  try {
    let response;
    if (path === "/web-pairing/start") response = await start(request, env);
    else if (path === "/web-pairing/approve") response = await approve(request, env);
    else if (path === "/web-pairing/complete") response = await complete(request, env);
    else if (path === "/web-pairing/revoke") response = await revoke(request, env);
    else return json({ error: "Not found." }, 404, headers);
    const body = await response.text();
    return new Response(body, { status: response.status, headers: { ...Object.fromEntries(response.headers), ...headers } });
  } catch (error) {
    console.error("Web pairing request failed:", error.message);
    const response = errorResponse(error);
    return new Response(await response.text(), { status: response.status, headers: { ...Object.fromEntries(response.headers), ...headers } });
  }
}
