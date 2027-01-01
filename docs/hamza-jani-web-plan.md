# Hamza Jani Web — implementation plan

## Approved scope
Build a desktop browser client for Hamza Jani, linked from the existing Android app by scanning a QR code. The browser client must support:
- Real-time one-to-one messaging using the existing chat data model.
- Message translation while retaining the original message.
- Profile photos and cover photos, plus dark and light appearance.
- Voice and video calls in supported desktop browsers, with microphone/camera permission handling and device selection.
- A Linked Devices screen where the Android account can view and revoke browser sessions.

## Pairing and security requirements
- A QR code is a short-lived, one-time pairing request, not a reusable login credential.
- The Android app must explicitly approve each pairing request after scanning.
- Never put Firebase passwords, refresh tokens, service-account keys, or long-lived bearer credentials in the QR code.
- The browser receives its own revocable session after approval.
- Expire unapproved requests quickly, reject replay, and bind approval to the exact browser session that created the request.
- Reuse existing participant-based Firestore authorization. Do not loosen chat or call rules to make the web client work.
- Provide remote logout/revocation from Android.

## Compatibility and delivery
- Keep the Android app and its working one-to-one WebRTC/TURN call flow unchanged while developing the web client.
- Implement browser calling as a browser-compatible WebRTC client; do not assume Android-only call UI or plugins work on web.
- Keep web-only code isolated from Android-only plugins (contacts, local notifications, native ringtone handling).
- Prefer a no-billing hosting/pairing design where feasible. Do not enable paid Firebase/Google services or deploy paid resources without explicit user approval.
- Use a temporary Firebase Hosting preview or another verified preview before selecting a public custom domain. A domain such as web.hamzajani.com is only illustrative until ownership and DNS are confirmed.

## Staged acceptance
1. Web app opens on desktop and displays a pairing QR.
2. Android scans and approves; browser session is linked and appears in Linked Devices.
3. Browser can send/receive messages and translate without modifying original messages.
4. Browser voice/video calls work in supported browsers, including permission-denied and device-change cases.
5. Android can revoke the browser session; the browser loses access immediately.
6. Android build and existing Android one-to-one calls remain unchanged and pass their existing checks.
