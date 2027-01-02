import "./style.css";
import QRCode from "qrcode";
import { initializeApp, getApps } from "firebase/app";
import { getAuth, signInWithCustomToken } from "firebase/auth";
import { initializeAppCheck, ReCaptchaEnterpriseProvider, getToken } from "firebase/app-check";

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
const qrPanel = document.querySelector("#qr-panel");
const title = document.querySelector("#pair-title");
const message = document.querySelector("#pair-message");
const status = document.querySelector("#pair-status");
let pollingTimer;
let expiryTimer;
let activePairing = false;
let appCheckInitialized = false;
let appCheckInstance;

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
  if (!appCheckInitialized) {
    const recaptchaKey = import.meta.env.VITE_RECAPTCHA_ENTERPRISE_SITE_KEY;
    if (!recaptchaKey) {
      throw new Error("Web App Check is not configured. Add the reCAPTCHA Enterprise site key to web/.env.local.");
    }
    appCheckInstance = initializeAppCheck(firebaseApp, {
      provider: new ReCaptchaEnterpriseProvider(recaptchaKey),
      isTokenAutoRefreshEnabled: true
    });
    appCheckInitialized = true;
  }
  return {
    auth: getAuth(firebaseApp),
    appCheck: appCheckInstance
  };
}

async function startPairing() {
  if (activePairing) return;
  activePairing = true;
  stopTimers();
  button.disabled = true;
  button.textContent = "Preparing QR code…";
  title.textContent = "Preparing secure link";
  message.textContent = "Creating a short-lived pairing request.";
  setStatus("Connecting securely");

  try {
    const { auth, appCheck } = getFirebaseServices();
    const configuredWorkerUrl = import.meta.env.VITE_CALL_PUSH_WORKER_URL || "https://hamza-jani-call-push.ameerhamzaa609.workers.dev";
    const workerUrl = configuredWorkerUrl.endsWith("/") ? configuredWorkerUrl.slice(0, -1) : configuredWorkerUrl;
    const callWorker = async (path, payload, withAppCheck = false) => {
      const headers = { "content-type": "application/json" };
      if (withAppCheck) headers["X-Firebase-AppCheck"] = (await getToken(appCheck)).token;
      const response = await fetch(workerUrl + path, { method: "POST", headers, body: JSON.stringify(payload || {}) });
      const data = await response.json().catch(() => ({}));
      if (!response.ok) {
        const error = new Error(data.error || "Device linking request failed.");
        error.status = response.status;
        throw error;
      }
      return data;
    };
    const result = await callWorker("/web-pairing/start", {}, true);
    const { pairingId, pairingSecret, expiresAt } = result || {};
    if (!pairingId || !pairingSecret || !expiresAt) {
      throw new Error("The pairing service returned an incomplete response.");
    }

    const expires = Date.parse(expiresAt);
    if (!Number.isFinite(expires) || expires <= Date.now()) {
      throw new Error("The pairing request has already expired. Please try again.");
    }

    const qrPayload = JSON.stringify({ v: 1, pairingId, pairingSecret });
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
      try {
        const response = await callWorker("/web-pairing/complete", { pairingId, pairingSecret }, true);
        const customToken = response?.customToken;
        if (!customToken) throw new Error("The pairing service did not return a login token.");
        stopTimers();
        await signInWithCustomToken(auth, customToken);
        title.textContent = "Computer linked";
        message.textContent = "This browser is securely signed in. Chat syncing is the next development step.";
        setStatus("Device linked", "success");
        qrPanel.innerHTML = '<div class="qr-success">✓</div>';
        button.textContent = "Create a new link";
        button.disabled = false;
        activePairing = false;
      } catch (error) {
        if (error?.status === 409) return;
        throw error;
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
  title.textContent = "Could not start device linking";
  message.textContent = error?.message || "Please try again.";
  setStatus("Not connected", "error");
  button.textContent = "Try again";
  button.disabled = false;
  qrPanel.innerHTML = '<div class="qr-inner"><span>HJ</span></div>';
  qrPanel.classList.remove("qr-ready");
}

button.addEventListener("click", startPairing);
