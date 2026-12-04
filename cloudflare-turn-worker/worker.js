/**
 * Hamza Jani TURN credential endpoint.
 * Worker variables/secrets: TURN_KEY_ID, TURN_API_TOKEN, FIREBASE_WEB_API_KEY.
 * Keep TURN_API_TOKEN secret; it must never be shipped in the APK.
 */
export default {
  async fetch(request, env) {
    const cors = {
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Methods": "POST, OPTIONS",
      "Access-Control-Allow-Headers": "Authorization, Content-Type",
      "Cache-Control": "no-store",
    };
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/health") {
      return Response.json({
        ok: Boolean(env.TURN_KEY_ID && env.TURN_API_TOKEN && env.FIREBASE_WEB_API_KEY),
        turnKeyIdConfigured: Boolean(env.TURN_KEY_ID),
        turnApiTokenConfigured: Boolean(env.TURN_API_TOKEN),
        firebaseApiKeyConfigured: Boolean(env.FIREBASE_WEB_API_KEY),
      }, { status: 200, headers: cors });
    }
    if (request.method !== "POST") return Response.json({ error: "Method not allowed" }, { status: 405, headers: cors });
    if (!env.TURN_KEY_ID || !env.TURN_API_TOKEN || !env.FIREBASE_WEB_API_KEY) {
      return Response.json({ error: "TURN service is not configured" }, { status: 503, headers: cors });
    }
    const auth = request.headers.get("Authorization") || "";
    if (!auth.startsWith("Bearer ")) return Response.json({ error: "Authentication required" }, { status: 401, headers: cors });
    try {
      const idToken = auth.slice(7);
      const verifyResponse = await fetch(
        `https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=${encodeURIComponent(env.FIREBASE_WEB_API_KEY)}`,
        { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ idToken }) },
      );
      if (!verifyResponse.ok) return Response.json({ error: "Invalid or expired sign-in" }, { status: 401, headers: cors });
      const identity = await verifyResponse.json();
      if (!identity.users || identity.users.length !== 1 || identity.users[0].disabled) {
        return Response.json({ error: "Account is not allowed" }, { status: 403, headers: cors });
      }
      const turnResponse = await fetch(
        `https://rtc.live.cloudflare.com/v1/turn/keys/${encodeURIComponent(env.TURN_KEY_ID)}/credentials/generate-ice-servers`,
        {
          method: "POST",
          headers: { "Authorization": `Bearer ${env.TURN_API_TOKEN}`, "Content-Type": "application/json" },
          body: JSON.stringify({ ttl: 3600, customIdentifier: identity.users[0].localId }),
        },
      );
      const responseText = await turnResponse.text();
      let payload;
      try { payload = responseText ? JSON.parse(responseText) : {}; }
      catch (_) { payload = { rawResponse: responseText.slice(0, 500) }; }
      if (!turnResponse.ok || !Array.isArray(payload.iceServers) || payload.iceServers.length === 0) {
        // Log provider diagnostics without ever logging the TURN secret or issued credentials.
        console.error("Cloudflare TURN credential request failed", {
          status: turnResponse.status,
          response: payload,
        });
        return Response.json({
          error: "Could not issue TURN credentials",
          upstreamStatus: turnResponse.status,
          providerErrors: Array.isArray(payload.errors) ? payload.errors : undefined,
          providerMessage: typeof payload.message === "string" ? payload.message : undefined,
        }, { status: 502, headers: cors });
      }
      const hasTurnUrl = payload.iceServers.some((server) => {
        const urls = Array.isArray(server?.urls) ? server.urls : [server?.urls];
        return urls.some((value) => typeof value === "string" &&
          (value.toLowerCase().startsWith("turn:") || value.toLowerCase().startsWith("turns:")));
      });
      if (!hasTurnUrl) {
        console.error("Cloudflare returned ICE servers without a TURN URL");
        return Response.json({ error: "Cloudflare response contains no TURN relay URL" }, { status: 502, headers: cors });
      }
      return Response.json({ iceServers: payload.iceServers }, { status: 200, headers: cors });
    } catch (error) {
      console.error("TURN credential service exception", String(error));
      return Response.json({ error: "TURN credential service failed" }, { status: 500, headers: cors });
    }
  },
};
