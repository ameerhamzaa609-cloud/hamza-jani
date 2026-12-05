(() => {
  const root = document.documentElement;
  const toggle = document.getElementById("themeToggle");
  if (!toggle) return;
  toggle.addEventListener("click", () => {
    const light = root.classList.toggle("light");
    toggle.innerHTML = light ? "☾ <span>Dark mode</span>" : "☼ <span>Light mode</span>";
    toggle.setAttribute("aria-label", light ? "Switch to dark appearance" : "Switch to light appearance");
  });
})();