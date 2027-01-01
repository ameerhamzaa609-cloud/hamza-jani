# Hamza Jani Web — first UI increment

This directory is an isolated desktop-browser UI shell. It is deliberately separate from the Flutter Android app and does not modify Android source, Firebase rules, Cloudflare TURN, or the existing call flow.

## Current status

- Responsive desktop/mobile layout: added.
- Dark appearance and manual light-mode toggle: added.
- QR pairing: **not implemented**. The page clearly labels pairing as not active and does not generate a fake login QR.
- Firebase sign-in, chat sync, translation, linked-device management, and browser voice/video calls: **not implemented yet**.

## Next safe increments

1. Design and test a one-time pairing request and approval flow without weakening existing Firestore rules.
2. Add a backend/session exchange only after its security and no-billing feasibility are verified.
3. Connect browser messaging and translation using the existing authorized data model.
4. Implement browser WebRTC independently from the Android call code.
5. Add isolated web checks and verify the Android branch remains unchanged.

Do not publish this shell as a working WhatsApp-Web replacement.