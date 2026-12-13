// Builds the legal pages (docs/legal/*.md) into static HTML served by this Worker:
//   /privacy  /terms  /delete-account  /support
// Run: npm run build:legal   (also runs before deploy)
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { marked } from "marked";

const here = dirname(fileURLToPath(import.meta.url));
const legal = join(here, "../../../docs/legal");
const out = join(here, "../public");
const BASE = (process.env.LEGAL_BASE_URL || "https://kahani.tracksync.tech").replace(/\/$/, "");

const pages = [
  { slug: "privacy", file: "privacy-policy.md", title: "Privacy Policy" },
  { slug: "terms", file: "terms-of-service.md", title: "Terms of Service" },
  { slug: "delete-account", file: "delete-account.md", title: "Delete your account" },
  { slug: "support", file: "support.md", title: "Support" },
];
const links = {
  "[PRIVACY_URL]": `${BASE}/privacy`,
  "[TERMS_URL]": `${BASE}/terms`,
  "[ACCOUNT_DELETION_URL]": `${BASE}/delete-account`,
  "[SUPPORT_URL]": `${BASE}/support`,
  "[SHARE_URL]": BASE,
};

const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);

function page(title, body) {
  const nav = pages.map((p) => `<a href="/${p.slug}">${esc(p.title)}</a>`).join("");
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(title)} · Kahani</title>
<meta name="robots" content="index, follow">
<style>
:root { --bg:#fffbf6; --ink:#17130f; --muted:#6b6259; --line:#eadfd3; --accent:#a84a0a; }
@media (prefers-color-scheme: dark) { :root { --bg:#0b0a09; --ink:#f4efe9; --muted:#a59c92; --line:#2a2520; --accent:#f08a3c; } }
* { box-sizing: border-box; }
body { margin:0; background:var(--bg); color:var(--ink); font:16px/1.65 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Noto Sans Devanagari", sans-serif; }
header { border-bottom:1px solid var(--line); }
.wrap { max-width:760px; margin:0 auto; padding:0 16px; }
header .wrap { display:flex; flex-wrap:wrap; gap:6px 18px; align-items:center; padding-top:14px; padding-bottom:14px; }
header strong { font-size:18px; margin-right:auto; }
header a { color:var(--muted); text-decoration:none; font-size:14px; }
header a:hover { color:var(--accent); }
main { padding:24px 0 56px; }
h1 { font-size:28px; line-height:1.25; margin:8px 0 12px; }
h2 { font-size:21px; margin:32px 0 8px; }
h3 { font-size:17px; margin:22px 0 6px; }
a { color:var(--accent); }
hr { border:0; border-top:1px solid var(--line); margin:28px 0; }
table { border-collapse:collapse; width:100%; display:block; overflow-x:auto; }
th, td { border:1px solid var(--line); padding:6px 10px; text-align:left; vertical-align:top; }
code { font-size:14px; }
footer { color:var(--muted); font-size:13px; border-top:1px solid var(--line); padding:18px 0 32px; }
</style>
</head>
<body>
<header><div class="wrap"><strong>Kahani</strong>${nav}</div></header>
<main><div class="wrap">${body}</div></main>
<footer><div class="wrap">Kahani · <a href="mailto:hello@tracksync.dev">hello@tracksync.dev</a></div></footer>
</body>
</html>
`;
}

rmSync(out, { recursive: true, force: true });
for (const p of pages) {
  let md = readFileSync(join(legal, p.file), "utf8");
  for (const [k, v] of Object.entries(links)) md = md.split(k).join(v);
  const left = md.match(/\[[A-Z_]{4,}\]/g);
  if (left) throw new Error(`${p.file}: unfilled placeholder(s) ${[...new Set(left)].join(", ")}`);
  const dir = join(out, p.slug);
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "index.html"), page(p.title, marked.parse(md)));
  console.log(`built /${p.slug}`);
}
