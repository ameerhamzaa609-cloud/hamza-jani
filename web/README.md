# Hamza Jani Web

This is a separate desktop-web workspace. It does not change the Flutter Android application.

## Current status

The first commit is a responsive desktop interface prototype. The chat list, search field, and QR panel are visual placeholders only. Authentication, QR generation, device pairing, live messages, and calls are **not connected yet**.

## Run locally

From this directory:

```sh
npm install
npm run dev
```

## Planned implementation order

1. Register a Firebase Web app in the existing `hamza-jani-aa4e9` Firebase project and configure the web client without exposing admin credentials.
2. Implement secure email-based sign-in using the project's existing authentication approach.
3. Implement one-time QR device pairing with server-validated, short-lived pairing tokens. Never put Firebase Admin credentials or private keys in browser code.
4. Add linked-device session management and revocation.
5. Connect chats and message history using the existing Firestore data model and rules, after verifying browser access rules.
6. Add calls only after desktop messaging and device linking are stable.

Do not change Android source files or Android Firebase rules as part of this web-only work unless a required change is explained and explicitly approved first.
