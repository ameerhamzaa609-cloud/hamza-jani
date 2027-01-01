import "./style.css";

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
          <button class="icon-button" aria-label="New chat" title="New chat">＋</button>
        </div>
        <label class="search">
          <span>⌕</span>
          <input type="search" placeholder="Search chats" aria-label="Search chats" />
        </label>
        <div class="empty-chats">
          <div class="chat-symbol">▤</div>
          <strong>Your chats will appear here</strong>
          <p>Link your phone to start using Hamza Jani on this computer.</p>
        </div>
        <div class="sidebar-foot">Your messages stay connected to your account.</div>
      </aside>

      <section class="welcome">
        <div class="welcome-content">
          <div class="hero-mark">HJ</div>
          <p class="eyebrow">HAMZA JANI FOR DESKTOP</p>
          <h2>Message from your computer.</h2>
          <p class="intro">Connect your phone to use Hamza Jani on this browser. Your phone remains your primary account.</p>
          <div class="link-card">
            <div class="qr-placeholder" aria-label="QR code will appear after secure device linking is connected">
              <div class="qr-inner"><span>HJ</span></div>
            </div>
            <div class="link-copy">
              <strong>Link a device</strong>
              <p>Secure QR linking will be enabled in the next setup step.</p>
              <span class="status"><i></i> Device linking not connected yet</span>
            </div>
          </div>
          <ol class="steps">
            <li><span>1</span> Open Hamza Jani on your phone.</li>
            <li><span>2</span> Go to Linked devices.</li>
            <li><span>3</span> Scan the QR code shown here.</li>
          </ol>
          <p class="privacy-note">Only link devices you trust. You can manage linked devices from your phone.</p>
        </div>
      </section>
    </section>
    <footer class="footer">Hamza Jani Web <span>•</span> Early development preview</footer>
  </main>
`;

const search = document.querySelector(".search input");
search.addEventListener("input", () => {
  search.setAttribute("aria-label", search.value ? `Search chats: ${search.value}` : "Search chats");
});
