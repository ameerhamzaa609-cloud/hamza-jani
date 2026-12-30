'use strict';

// One-time, idempotent migration for private chat messages.
// Default mode is read-only. Pass --apply to write readAt: null only
// on message documents where the field is still genuinely absent.
const admin = require('firebase-admin');

const EXPECTED_PROJECT_ID = 'hamza-jani-aa4e';
const PAGE_SIZE = 400;
const APPLY = process.argv.includes('--apply');

async function main() {
  const projectId = process.env.GCLOUD_PROJECT;
  if (projectId !== EXPECTED_PROJECT_ID) {
    throw new Error(
      'Safety check failed. Set GCLOUD_PROJECT=' + EXPECTED_PROJECT_ID +
      ' and use credentials for that Firebase project.'
    );
  }

  admin.initializeApp({ projectId: EXPECTED_PROJECT_ID });
  const db = admin.firestore();
  const fieldPath = admin.firestore.FieldPath.documentId();

  let chatsScanned = 0;
  let messagesScanned = 0;
  let messagesToBackfill = 0;
  let writesCompleted = 0;
  let chatCursor = null;

  while (true) {
    let chatsQuery = db.collection('chats')
      .orderBy(fieldPath)
      .limit(100);
    if (chatCursor) chatsQuery = chatsQuery.startAfter(chatCursor);
    const chatsPage = await chatsQuery.get();
    if (chatsPage.empty) break;

    for (const chat of chatsPage.docs) {
      chatsScanned++;
      let messageCursor = null;

      while (true) {
        let messagesQuery = chat.ref.collection('messages')
          .orderBy(fieldPath)
          .limit(PAGE_SIZE);
        if (messageCursor) messagesQuery = messagesQuery.startAfter(messageCursor);
        const page = await messagesQuery.get();
        if (page.empty) break;

        const missing = page.docs.filter((doc) => {
          const data = doc.data();
          return typeof data.recipientUid === 'string' &&
            !Object.prototype.hasOwnProperty.call(data, 'readAt');
        });

        messagesScanned += page.size;
        messagesToBackfill += missing.length;

        if (APPLY && missing.length > 0) {
          // Re-read each candidate inside a transaction. If the app marks
          // it read after the scan, the transaction sees readAt and leaves
          // that receipt untouched.
          for (const candidate of missing) {
            const wrote = await db.runTransaction(async (transaction) => {
              const current = await transaction.get(candidate.ref);
              if (!current.exists) return false;
              const data = current.data();
              if (
                typeof data.recipientUid !== 'string' ||
                Object.prototype.hasOwnProperty.call(data, 'readAt')
              ) {
                return false;
              }
              transaction.update(candidate.ref, { readAt: null });
              return true;
            });
            if (wrote) writesCompleted++;
          }
        }

        messageCursor = page.docs[page.docs.length - 1];
        if (page.size < PAGE_SIZE) break;
      }
    }

    chatCursor = chatsPage.docs[chatsPage.docs.length - 1];
    if (chatsPage.size < 100) break;
  }

  console.log(JSON.stringify({
    mode: APPLY ? 'APPLY' : 'DRY_RUN',
    projectId: EXPECTED_PROJECT_ID,
    chatsScanned,
    messagesScanned,
    messagesToBackfill,
    writesCompleted,
  }, null, 2));
  if (!APPLY) {
    console.log('No data changed. Re-run with --apply to write the missing readAt fields.');
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
