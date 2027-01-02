# Hamza Jani Web

This is a separate desktop-web workspace. It does not change the Flutter Android application.

## Current status

The desktop interface includes a QR pairing client. The phone app's existing Linked devices entry now opens the scanner and approval flow, and the screen can list and revoke linked browsers.

**End-to-end device linking is not ready yet:** backend functions and Firestore rules have not been deployed, a Firebase Web app must be registered and configured, and both sides still need end-to-end testing. Chat and call sync are not connected.

## Configure Firebase Web

1. In Firebase Console, open project `hamza-jani-aa4e9`.
2. Open Project settings -> General -> Your apps and register a **Web app**.
3. Copy its web app settings into `.env.local` using `.env.example` as the template.
4. Create a score-based reCAPTCHA Enterprise website key for your Hosting domain, register the Web app under Firebase Console -> Security -> App Check, and put the site key in `VITE_RECAPTCHA_ENTERPRISE_SITE_KEY` in `.env.local`.
5. Never put Firebase Admin credentials or private keys in browser code.

## Hosting

Firebase Hosting is configured to publish the built `web/dist` folder. After the Firebase Web app settings are added and the backend security review is complete, build with `npm run build` in `web/`, then deploy only Hosting with `firebase deploy --only hosting`. Nothing has been deployed by this change.

## Run locally

From this directory:

```sh
npm install
npm run dev
```

## Pairing flow

1. Browser calls `startWebPairing` and renders the returned one-time QR payload.
2. Phone scans the QR and calls `approveWebPairing` while signed in.
3. Browser polls `completeWebPairing`, then signs in with the returned custom token.

Pairing creation is currently rate-limited per client IP, and expired challenge/rate-limit records are cleaned opportunistically when a new QR request starts. App Check client initialization is included. Android uses Play Integrity; Web requires the reCAPTCHA Enterprise site key described above. Keep enforcement disabled while monitoring. Do not deploy functions or Firestore rules until the emulator security tests and remaining abuse protections have been reviewed. Calls and chat sync remain later steps.
