import "./style.css";
import QRCode from "qrcode";
import { initializeApp, getApps } from "firebase/app";
import { getAuth, signInWithCustomToken } from "firebase/auth";
import { getFunctions, httpsCallable } from "firebase/functions";

const app = document.querySelector("#app");

app.innerHTML = `
  <main class="page">
    <header class="topbar">
      <div class="brand">
        <div class="brand-mark">HJ</div>
        <div><strong>Hamza Jani</strong><span>Private messaging</span></div>
      </div>
      <span class="web-label">WEB</span>
    </header>
    <section class="workspace">
      <aside class="sidebar">
        <div class="side-heading">
          <div><p class="eyebrow">YOUR MESSAGES</p><h1>Chats</h1></div>
          <button class="icon-button" aria-label="New chat" title="New chat" disabled>＋</button>
        </div>
        <label class="search"><span>⌕</span><input type="search" placeholder="Search chats" aria-label="Search chats" disabled /></label>
        <div class="empty-chats">
          <div class="chat-symbol">▤</div>
          <strong>Your chats will appear here</strong>
          <p>After your phone is linked, your conversations will be available here.</p>
        </div>
        <div class="sidebar-foot">Your messages stay connected to your account.</div>
      </aside>
      <section class="welcome">
        <div class="welcome-content">
          <div class="hero-mark">HJ</div>
          <p class="eyebrow">HAMZA JANI FOR DESKTOP</p>
          <h2>Message from your computer.</h2>
          <p class="intro">Link this browser securely with your phone. Your phone remains your primary account.</p>
          <div class="link-card">
            <div class="qr-placeholder" id="qr-panel" aria-live="polite">
              <div class="qr-inner"><span>HJ</span></div>
            </div>
            <div class="link-copy">
              <strong id="pair-title">Link a device</strong>
              <p id="pair-message">Create a secure QR code, then approve it from Hamza Jani on your phone.</p>
              <span class="status" id="pair-status"><i></i> Ready to start</span>
              <button class="pair-button" id="pair-button" type="button">Generate QR code</button>
              <button class="pair-cancel" id="cancel-pair-button" type="button" hidden>Cancel</button>
            </div>
          </div>
          <ol class="steps">
            <li><span>1</span> Open Hamza Jani on your phone.</li>
            <li><span>2</span> Open Linked devices and choose Link a device.</li>
            <li><span>3</span> Scan the QR code and approve this computer.</li>
          </ol>
          <p class="privacy-note">QR codes expire after three minutes and can be used only once. Only link devices you trust.</p>
        </div>
      </section>
    </section>
    <footer class="footer">Hamza Jani Web <span>•</span> Early development preview</footer>
  </main>
`;

const button = document.querySelector("#pair-button");
const cancelButton = document.querySelector("#cancel-pair-button");
const qrPanel = document.querySelector("#qr-panel");
const title = document.querySelector("#pair-title");
const message = document.querySelector("#pair-message");
const status = document.querySelector("#pair-status");
let pollingTimer;
let expiryTimer;
let activePairing = false;
let pollInFlight = false;
let pendingCustomToken = null;
let pendingAuth = null;
let pendingAccountLabel = "";

function setStatus(text, state = "waiting") {
  status.className = `status ${state}`;
  status.innerHTML = `<i></i> ${text}`;
}

function stopTimers() {
  if (pollingTimer) window.clearInterval(pollingTimer);
  if (expiryTimer) window.clearTimeout(expiryTimer);
  pollingTimer = undefined;
  expiryTimer = undefined;
}

function getFirebaseServices() {
  const config = {
    apiKey: import.meta.env.VITE_FIREBASE_API_KEY,
    authDomain: import.meta.env.VITE_FIREBASE_AUTH_DOMAIN,
    projectId: import.meta.env.VITE_FIREBASE_PROJECT_ID,
    appId: import.meta.env.VITE_FIREBASE_APP_ID,
    storageBucket: import.meta.env.VITE_FIREBASE_STORAGE_BUCKET || undefined,
    messagingSenderId: import.meta.env.VITE_FIREBASE_MESSAGING_SENDER_ID || undefined
  };
  const required = ["apiKey", "authDomain", "projectId", "appId"];
  if (required.some((key) => !config[key])) {
    throw new Error("Web Firebase setup is not complete. Add the Firebase Web app settings to web/.env.local.");
  }
  const firebaseApp = getApps().length ? getApps()[0] : initializeApp(config);
  return {
    auth: getAuth(firebaseApp),
    functions: getFunctions(firebaseApp)
  };
}

async function startPairing() {
  if (activePairing) return;
  activePairing = true;
  pendingCustomToken = null;
  pendingAuth = null;
  pendingAccountLabel = "";
  cancelButton.hidden = true;
  stopTimers();
  button.disabled = true;
  button.textContent = "Preparing QR code…";
  title.textContent = "Preparing secure link";
  message.textContent = "Creating a short-lived pairing request.";
  setStatus("Connecting securely");

  try {
    const { auth, functions } = getFirebaseServices();
    const start = httpsCallable(functions, "startWebPairing");
    const complete = httpsCallable(functions, "completeWebPairing");
    const result = await start();
    const { pairingId, pairingSecret, expiresAt } = result.data || {};
    if (!pairingId || !pairingSecret || !expiresAt) {
      throw new Error("The pairing service returned an incomplete response.");
    }

    const expires = Date.parse(expiresAt);
    if (!Number.isFinite(expires) || expires <= Date.now()) {
      throw new Error("The pairing request has already expired. Please try again.");
    }

    const userAgent = navigator.userAgent || "";
    const deviceLabel = /Windows/i.test(userAgent) ? "Windows computer"
      : /Mac OS|Macintosh/i.test(userAgent) ? "Mac computer"
      : /Linux/i.test(userAgent) ? "Linux computer" : "Web browser";
    const qrPayload = JSON.stringify({ v: 1, pairingId, deviceLabel });
    const imageUrl = await QRCode.toDataURL(qrPayload, {
      errorCorrectionLevel: "H",
      margin: 2,
      width: 240,
      color: { dark: "#153b36", light: "#ffffff" }
    });
    qrPanel.innerHTML = "";
    const image = document.createElement("img");
    image.src = imageUrl;
    image.alt = "Secure Hamza Jani device-linking QR code";
    qrPanel.append(image);
    qrPanel.classList.add("qr-ready");
    title.textContent = "Scan to link this computer";
    message.textContent = "On your phone, open Linked devices and scan this QR code.";
    setStatus("Waiting for phone approval");
    button.textContent = "Waiting for approval…";

    const checkApproval = async () => {
      if (pollInFlight) return;
      pollInFlight = true;
      try {
        const response = await complete({ pairingId, pairingSecret });
        const customToken = response.data?.customToken;
        if (!customToken) throw new Error("The pairing service did not return a login token.");
        stopTimers();
        pendingCustomToken = customToken;
        pendingAuth = auth;
        pendingAccountLabel = response.data?.accountLabel || "your Hamza Jani account";
        title.textContent = "Confirm the approved account";
        message.textContent = `Your phone approved ${pendingAccountLabel}. Continue only if this is your account.`;
        setStatus("Phone approved — confirmation needed");
        qrPanel.innerHTML = '<div class="qr-success">✓</div>';
        button.textContent = "Confirm and link";
        button.disabled = false;
        cancelButton.hidden = false;
        activePairing = false;
      } catch (error) {
        if (error?.code === "functions/failed-precondition") return;
        throw error;
      } finally {
        pollInFlight = false;
      }
    };

    pollingTimer = window.setInterval(() => {
      checkApproval().catch(showError);
    }, 2500);
    expiryTimer = window.setTimeout(() => {
      stopTimers();
      activePairing = false;
      title.textContent = "QR code expired";
      message.textContent = "For your security, this QR code can no longer be used. Generate a new one.";
      setStatus("Expired", "error");
      button.textContent = "Generate new QR code";
      button.disabled = false;
      qrPanel.innerHTML = '<div class="qr-inner"><span>HJ</span></div>';
      qrPanel.classList.remove("qr-ready");
    }, Math.max(0, expires - Date.now()));
  } catch (error) {
    showError(error);
  }
}

function showError(error) {
  stopTimers();
  activePairing = false;
  pendingCustomToken = null;
  pendingAuth = null;
  pendingAccountLabel = "";
  cancelButton.hidden = true;
  title.textContent = "Could not start device linking";
  message.textContent = error?.message || "Please try again.";
  setStatus("Not connected", "error");
  button.textContent = "Try again";
  button.disabled = false;
  qrPanel.innerHTML = '<div class="qr-inner"><span>HJ</span></div>';
  qrPanel.classList.remove("qr-ready");
}

async function finishPairing() {
  if (!pendingCustomToken || !pendingAuth) return;
  button.disabled = true;
  button.textContent = "Linking…";
  try {
    await signInWithCustomToken(pendingAuth, pendingCustomToken);
    pendingCustomToken = null;
    pendingAuth = null;
    title.textContent = "Computer linked";
    message.textContent = `This browser is linked to ${pendingAccountLabel}. Chat syncing is the next development step.`;
    setStatus("Device linked", "success");
    button.textContent = "Create a new link";
    button.disabled = false;
    cancelButton.hidden = true;
  } catch (error) {
    showError(error);
  }
}

function cancelPendingLink() {
  pendingCustomToken = null;
  pendingAuth = null;
  pendingAccountLabel = "";
  stopTimers();
  activePairing = false;
  title.textContent = "Link a device";
  message.textContent = "The account confirmation was cancelled. Generate a new QR code when ready.";
  setStatus("Not linked");
  qrPanel.innerHTML = '<div class="qr-inner"><span>HJ</span></div>';
  qrPanel.classList.remove("qr-ready");
  button.textContent = "Generate QR code";
  button.disabled = false;
  cancelButton.hidden = true;
}

button.addEventListener("click", () => {
  if (pendingCustomToken) finishPairing();
  else startPairing();
});
cancelButton.addEventListener("click", cancelPendingLink);
