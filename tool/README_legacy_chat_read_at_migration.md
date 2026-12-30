# Legacy chat readAt migration

This one-time migration prepares existing private chat messages for the optimized unread query in `lib/main.dart`.

## Safety

- The script is **dry-run by default** and does not write anything.
- It only visits `chats/{chatId}/messages`.
- It only adds `readAt: null` when the field is absent and `recipientUid` is a string.
- It never overwrites an existing `readAt` timestamp or explicit value.
- It does not touch community messages, chat documents, Firestore rules, or any other collection.
- Run only against Firebase project `hamza-jani-aa4e`.

## Run

Use a trusted machine with Node.js and an authorized Firebase Admin service-account credential. Do not commit or share the credential file.

```bash
npm install --no-save firebase-admin
export GCLOUD_PROJECT=hamza-jani-aa4e
export GOOGLE_APPLICATION_CREDENTIALS=/secure/path/to/service-account.json
node tool/migrate_legacy_chat_read_at.js
```

Review the dry-run counts. The dry run reads all private chat message documents, so it can itself consume Firestore reads.

If the counts are expected, run:

```bash
node tool/migrate_legacy_chat_read_at.js --apply
```

The apply run reads the same data and writes only documents missing `readAt`. It is idempotent. Do not deploy the app build containing the filtered unread query until the apply run completes successfully; otherwise legacy messages without `readAt` would temporarily be absent from the red-dot query.

The apply run incurs one-time reads and writes. No migration is run automatically by the app.
