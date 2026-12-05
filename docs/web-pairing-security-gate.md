# Hamza Jani Web — secure pairing implementation gate

Status: design gate only. This document does not enable pairing, grant access, or change Android/Firebase behavior.

## What the repository currently proves

- The Android client initializes Firebase Auth and Firestore.
- Existing Firestore chat and call rules authorize signed-in UIDs that are listed as chat/call participants.
- User-private documents are owner-only.
- There is no linked-device collection or browser-session exchange in the current rules.
- The web shell is static and intentionally does not generate a pretend QR code.

## Why a QR image alone is not enough

A QR code can carry a short-lived pairing request identifier and proof-of-possession challenge. It cannot safely carry an Android Firebase ID token, refresh token, password, service-account credential, or a reusable bearer secret.

The browser currently has no trusted way to exchange an Android-approved request for its own revocable session. A browser-created Firebase anonymous account cannot simply read or send the owner's existing chats: the current rules authorize the authenticated UID against participantUids. Making the browser claim the owner's UID in client data would be an authorization flaw.

Do not solve this by opening Firestore rules, adding browser UIDs to every chat, or copying Android credentials into localStorage or the QR code.

## Required architecture before implementation

1. **Browser request:** Generate a cryptographically random, one-time challenge in the browser. Create a pending request through a trusted pairing service. The request is bound to this browser instance and expires quickly (target 90 seconds).
2. **QR payload:** Encode only the service origin, opaque request ID, and a non-reusable proof challenge. Never encode account credentials or long-lived tokens.
3. **Android approval:** The signed-in Android user scans the QR, sees a clear device/browser label and approximate request time, and explicitly approves or rejects. No approval happens merely by scanning.
4. **Trusted exchange:** A separate, authenticated backend validates the Android Firebase ID token, checks request expiry and unused state, atomically consumes the request, and issues a browser-specific session. The session must be revocable and scoped to this device.
5. **Revocation:** Maintain a server-checked active-device record. Revocation must invalidate the browser session promptly, including reconnects and new requests.
6. **Data access:** Do not let the browser impersonate the owner's UID with an ordinary client token unless a reviewed revocation-aware authorization design is implemented. Prefer a backend-mediated device session or a formally reviewed Firebase custom-auth design with device status enforced by rules.
7. **Audit and abuse controls:** Rate-limit request creation and approval, reject replay, bind approval to the exact browser challenge, avoid logging secrets, and show linked-device activity to the account owner.

## Backend decision / cost gate

Firebase Functions deployment previously encountered billing/API enablement requirements. Do not enable billing or deploy a paid Google resource without the user's explicit approval.

A possible next investigation is a **new, separate Cloudflare Worker** dedicated to pairing. It must not replace, edit, or share TURN credentials/configuration with the existing TURN Worker. Before implementation, verify the account's actual free-tier limits and prove the Worker can securely validate Firebase ID tokens, perform an atomic one-time exchange, and enforce revocation without broad Firestore permissions. If that cannot be done safely on the available no-cost setup, stop and explain the exact blocker rather than weakening security.

## Acceptance checks

- Expired requests cannot be approved.
- A request can be consumed only once; replay fails.
- Approval requires the Android account's explicit action.
- A different browser cannot redeem the request.
- No Firebase credential appears in QR content, URL history, browser localStorage, or logs.
- A revoked browser loses access and cannot reconnect using its old session.
- Existing Firestore rules, Android source, TURN Worker, and Android one-to-one calls remain unchanged unless separately reviewed and explicitly approved.
- Automated tests cover expiry, replay, wrong-browser proof, wrong-account approval, revocation, and rate limits.

## Current user-facing state

The desktop page must continue to say pairing is not active until the full exchange and revocation path passes tests. Do not show a generated QR as if it were usable.
