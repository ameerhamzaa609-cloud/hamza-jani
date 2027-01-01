const fs = require("node:fs");
const path = require("node:path");
const assert = require("node:assert/strict");

const root = path.join(__dirname, "..");
const html = fs.readFileSync(path.join(root, "index.html"), "utf8");
const js = fs.readFileSync(path.join(root, "app.js"), "utf8");
const css = fs.readFileSync(path.join(root, "styles.css"), "utf8");

assert.match(html, /<title>Hamza Jani Web<\/title>/);
assert.match(html, /id="themeToggle"/);
assert.match(html, /id="pairStatus"/);
assert.match(html, /Pairing is being prepared/);
assert.match(html, /disabled>QR pairing coming next/);
assert.match(html, /Approve the request on your phone/);
assert.match(js, /classList\.toggle\("light"\)/);
assert.match(css, /:root\.light/);
assert.doesNotMatch(html, /firebaseConfig|serviceAccount|refreshToken/i);

console.log("Hamza Jani Web shell smoke checks passed.");
