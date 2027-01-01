# Hamza Jani Web

This is a separate desktop-web workspace. It does not change the Flutter Android application.

## Current status

The desktop interface is a responsive prototype. The chat list and search are still visual placeholders. A separate Cloud Functions backend now contains short-lived one-use pairing challenges, phone approval, custom-token exchange, and device revocation. The web UI and Android phone scanner are **not connected to these endpoints yet**, so QR linking is not usable yet.

## Run locally

From this directory:

```sh
npm install
npm run dev
```

## Planned implementation order

1. Register a Firebase Web app in the existing `hamza-jani-aa4e9` Firebase project and configure the web client without exposing admin credentials.
2. Implement secure email-based sign-in using the project's existing authentication approach.
3. Connect the web QR screen and Android phone scanner to the pairing callables in `functions/web_pairing.js`.
4. Add linked-device listing and revocation UI in the phone app. Firestore rules now check active linked-device claims for web sessions.
5. Connect chats and message history using the existing Firestore data model and rules, after verifying browser access rules.
6. Add calls only after desktop messaging and device linking are stable.

Do not change Android source files or Android Firebase rules as part of this web-only work unless a required change is explained and explicitly approved first.
