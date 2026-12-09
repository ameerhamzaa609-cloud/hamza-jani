# Hamza Jani free-tier incoming-call push worker

This Cloudflare Worker polls recent Firestore call documents once per minute and sends Android data-only FCM pushes for calls that are still in the `calling` state. It does not modify app code, call signaling, contacts, group calls, or TURN configuration.

## Required Cloudflare Worker settings

Set these in the Cloudflare dashboard as Worker variables/secrets:

- Variable `FIREBASE_PROJECT_ID`: `hamza-jani-aa4e9`
- Secret `FIREBASE_SERVICE_ACCOUNT_JSON`: the complete Firebase service-account JSON key. Add it using Cloudflare's Secret control. Never commit it to GitHub or share it in chat.

The service account needs:
- Firestore read/write access to read `calls`, read `privateUsers`, and set `calls/{callId}.pushSentAt`.
- Permission to send Firebase Cloud Messaging messages (Firebase Cloud Messaging API Admin role).

## Deploy

1. Create a Cloudflare Worker named `hamza-jani-call-push`.
2. Upload/deploy this repository's `cloudflare-call-push/src/index.js` as its entry point, or connect the repository and use `cloudflare-call-push/wrangler.toml`.
3. Add the variable and secret above.
4. Add the cron trigger `* * * * *` (once per minute).
5. Check Worker logs after the next test call.

The Worker sends a data-only FCM message with high Android priority and a 60-second delivery TTL. The app must already have a current FCM token stored at `privateUsers/{calleeUid}.fcmToken`. Calls older than two minutes are not considered. A push can arrive up to about one minute later; delivery is not guaranteed by a free-tier polling design.

## Cost and safety

Cloudflare Workers has a free tier, subject to its current limits. Firestore API reads/writes and FCM use Firebase project quotas. This design does not enable Firebase billing or deploy Firebase Cloud Functions. If Firebase's free quota is exhausted, requests can fail rather than silently activating paid billing.

Do not expose the service-account private key. Rotate it immediately if it is ever disclosed.
