# Hamza Jani event-driven incoming-call push worker

This Worker sends event-driven incoming-call and chat-message pushes. The app triggers it immediately after creating a call or saving a message. It verifies the caller's Firebase ID token, confirms that the caller owns the new Firestore call document, reads the recipient's private FCM token, and sends a high-priority Android data-only FCM push. There is no scheduled polling or one-minute wait.

## Cloudflare settings (when you choose to deploy)

Set these Worker variables/secrets:

- Variable `FIREBASE_PROJECT_ID`: `hamza-jani-aa4e9`
- Variable `FIREBASE_WEB_API_KEY`: the Firebase Web API key from the app's Firebase configuration (this is an app identifier, not a service-account private key).
- Secret `FIREBASE_SERVICE_ACCOUNT_JSON`: the complete Firebase service-account JSON key. Add it using Cloudflare's Secret control. Never commit it to GitHub or share it in chat.

The service account needs permission to read Firestore call documents, read `privateUsers/{uid}`, update `calls/{callId}.pushSentAt`, and send Firebase Cloud Messaging messages.

## App configuration

The Android app calls this endpoint immediately after a call document is created. Configure the Worker URL as the Flutter compile-time value `CALL_PUSH_WORKER_URL` when building the APK, for example:

```sh
flutter build apk --release --dart-define=CALL_PUSH_WORKER_URL=https://YOUR-WORKER.workers.dev
```

If this value is empty, the app continues its existing call flow and simply skips the push request. The caller does not wait for the push request to complete.

## Security and behavior

- The Worker accepts only POST requests with a Firebase ID token.
- It verifies the token with Firebase Authentication, then checks the Firestore call document's `callerUid` against the verified UID.
- It sends only for a call whose status is still `calling`, and skips calls already marked `pushSentAt`.
- The service-account private key stays in a Cloudflare secret; it is not put in the app or GitHub.
- The FCM message is high priority and has a 60-second TTL.
- The target is a few seconds under normal network conditions, not a guaranteed delivery SLA. Device connectivity, Android restrictions, FCM and Worker cold starts can add delay.
- Cloudflare Free request/CPU quotas and Firebase free quotas apply. This code does not deploy Firebase Functions or enable Firebase billing.

## Validation boundary

GitHub checks can validate JavaScript syntax and compile the APK. Actual Cloudflare execution, credential permissions, FCM acceptance, and locked-screen behavior can only be confirmed after the Worker is configured and deployed and a real device test is performed. No deployment is performed by this repository change.



## Free-plan phone contact matching

The same Worker also exposes `POST /find-contacts`. The Android app sends at most
300 normalized phone numbers with its Firebase ID token. The Worker verifies the
token, queries only those exact `users.phoneSearch` values, and returns minimal
public-profile fields for discoverable matches. It never lists or returns the
full user directory. This replaces the Firebase callable function for contact
matching, so contact sync does not require deploying Firebase Functions or
enabling Blaze billing.

The Worker service account needs Firestore read access to `users` and
`publicProfiles`, in addition to its existing call/message push permissions.
Email search uses the existing exact-document `emailDirectory/{email}` lookup,
which is protected by Firestore rules requiring a verified signed-in email.

## Chat message notifications

The app posts `/new-message` with the chat and message IDs. The Worker verifies the signed-in sender against the saved message, reads its recipient UID and the recipient's FCM token, then sends a high-priority data-only FCM message. It does not change call notification delivery or require Firebase Functions/billing.

## Deploying from GitHub Actions without Firebase billing

The repository includes a manual workflow named **Deploy Hamza Jani Cloudflare Worker**.
Before running it, add these two repository Actions secrets in GitHub:

- `CLOUDFLARE_API_TOKEN`: a Cloudflare API token with Workers Scripts: Edit permission for the account.
- `CLOUDFLARE_ACCOUNT_ID`: the Cloudflare account ID that owns `hamza-jani-call-push`.

Then open **Actions → Deploy Hamza Jani Cloudflare Worker → Run workflow**.
The workflow deploys the Worker from this directory using Wrangler and `--keep-vars`, which preserves the existing dashboard-configured Worker variables and secrets. It does not deploy Firebase Functions, change Firebase billing, or create paid services. The workflow is manual only; it will not deploy automatically on every push.

Never put the service-account JSON or its private key in GitHub. Keep `FIREBASE_SERVICE_ACCOUNT_JSON` configured as a Cloudflare Worker secret.


## Free-plan desktop QR device pairing

The Worker now includes isolated `POST /web-pairing/start`, `/approve`,
`/complete`, and `/revoke` routes. These routes are separate from the existing
call, group-call, chat-notification, and contact-matching routes.

Configure these additional Worker variables:

- `FIREBASE_PROJECT_NUMBER`: `252284362751`
- `FIREBASE_WEB_APP_ID`: `1:252284362751:web:8f2bd460d4ab51ca`
- `WEB_ORIGIN`: `https://hamza-jani-aa4e9.web.app` (optional; the Firebase
  Hosting origin is also allowed directly by the Worker).

The existing `FIREBASE_PROJECT_ID`, `FIREBASE_WEB_API_KEY`, and
`FIREBASE_SERVICE_ACCOUNT_JSON` settings are reused. The service account needs
Firestore access to `webPairings`, `webPairingRateLimits`, and
`linkedDevices`, the **Firebase App Check Token Verifier** IAM role (which includes `firebaseappcheck.appCheckTokens.verify`), and permission to sign Firebase custom tokens. Do not put the service-account key in source
control or in the Android/web client.

The browser sends its Firebase App Check token when creating and completing a
pairing. The Worker verifies it against the registered Firebase Web App ID.
The phone sends its Firebase ID token when approving or revoking a device.
Pairing secrets are SHA-256 hashed in Firestore, expire after three minutes,
and can be consumed only once. The rate limit is six pairing starts per IP per
ten minutes; only a one-way IP hash is stored.

The web build reads `VITE_CALL_PUSH_WORKER_URL`; the Android build already
passes `CALL_PUSH_WORKER_URL` for this same Worker. No Firebase Functions or
Blaze billing is required for these routes.

**Deployment is separate:** this repository change does not deploy the Worker.
Before enabling this code, configure the additional Worker variable and confirm
the existing service-account secret has the App Check verification permission.
Then deploy the Worker manually through the existing Cloudflare workflow. Do not
deploy Firebase Functions or change Firestore rules for this feature.
