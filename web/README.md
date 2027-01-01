# Hamza Jani Web

This is a separate desktop-web workspace. The companion Android change is limited to connecting the existing Linked devices entry to the QR approval and device-management flow.

## Current status

The desktop interface now includes a QR pairing client for the callable functions in the separate backend change. The browser can request a short-lived QR challenge, display it, poll for phone approval, and exchange the approved challenge for a device-scoped Firebase custom token.

**End-to-end device linking is not ready yet:** the backend functions and Firestore rules must be deployed, a Firebase Web app must be registered and configured, and the phone-side QR scanner/approval screen is now implemented in the existing Linked devices entry in this branch. Chat and call sync are not connected.

## Configure Firebase Web

1. In Firebase Console, open project `hamza-jani-aa4e9`.
2. Open Project settings -> General -> Your apps and register a **Web app**.
3. Copy its web app settings into `.env.local` using `.env.example` as the template.
4. Never put Firebase Admin credentials or private keys in browser code.

## Run locally

From this directory:

```sh
npm install
npm run dev
```

## Pairing flow

1. Browser calls `startWebPairing` and keeps its one-time secret in browser memory.
2. The QR contains only the random pairing ID; the signed-in phone scans it and approves the request.
3. Browser proves possession of its private secret to `completeWebPairing` and displays the approved account for confirmation before signing in with the returned custom token.

Do not deploy functions or Firestore rules until the emulator security tests and abuse protections have been reviewed. Calls and chat sync remain later steps.
