// The landing page: one small HTML document, no framework, no tracking,
// English + Hindi. Every catalog value is escaped.

import type { StoryInfo } from "./catalog";
import { appLink, clipboardMarker, intentUrl, type Platform, playStoreUrl, type Target } from "./links";

export interface PageInput {
  target: Target | null;
  story: StoryInfo | null;
  platform: Platform;
  androidPackage: string;
  appStoreUrl: string;
  nonce: string;
  /** Canonical URL of this page (for link previews). */
  url: string;
}

export function esc(s: string): string {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

/** One line in English with its Hindi under it. */
const both = (en: string, hi: string, cls = "") =>
  `<p class="${cls}">${esc(en)}<span class="hi" lang="hi">${esc(hi)}</span></p>`;

const CSS = `
:root{--bg:#fff;--surface:#f4f4f5;--ink:#111113;--muted:#6b6b70;--primary:#b4520c;--on:#fff;--border:#e6e6e8}
@media (prefers-color-scheme:dark){:root{--bg:#000;--surface:#18181b;--ink:#f4f4f5;--muted:#a1a1aa;--primary:#f08a3c;--on:#1b1712;--border:#2a2a2e}}
*{box-sizing:border-box}
html,body{margin:0;background:var(--bg);color:var(--ink)}
body{font:16px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,"Noto Sans Devanagari",sans-serif;-webkit-text-size-adjust:100%}
main{max-width:440px;margin:0 auto;padding:20px 16px 32px}
.brand{font-weight:700;font-size:20px;margin:0 0 16px}
.brand span{color:var(--muted);font-weight:500;margin-left:6px}
.poster{display:block;width:100%;aspect-ratio:9/16;max-height:52vh;object-fit:cover;border-radius:16px;background:var(--surface)}
.kicker{color:var(--primary);font-weight:600;font-size:14px;margin:16px 0 4px}
h1{font-size:24px;line-height:1.25;margin:0 0 4px}
h1 .hi{font-size:18px}
.hi{display:block;color:var(--muted);font-size:.92em}
.btn{display:block;text-align:center;text-decoration:none;background:var(--primary);color:var(--on);font-weight:600;border-radius:14px;padding:14px 16px;margin:20px 0 8px;min-height:52px}
.btn .hi{color:inherit;opacity:.85;font-weight:500}
.btn2{display:block;text-align:center;color:var(--primary);font-weight:600;text-decoration:none;padding:12px}
.note{color:var(--muted);font-size:14px;text-align:center;margin:4px 0}
.code{margin:24px 0 0;padding:14px 16px;border:1px solid var(--border);border-radius:14px;font-size:14px}
.code b{font-size:18px;letter-spacing:.04em;color:var(--ink)}
.p-android,.p-ios,.p-other{display:none}
body[data-p=android] .p-android,body[data-p=ios] .p-ios,body[data-p=other] .p-other{display:block}
`;

// iPhone: copy the marker inside the tap (a user gesture), then go to the
// App Store. iPadOS Safari reports "Macintosh": switch it to the iOS block.
const SCRIPT = `
(function(){
  var b=document.body;
  if(b.dataset.p==="other"&&/Macintosh/.test(navigator.userAgent)&&navigator.maxTouchPoints>1)b.dataset.p="ios";
  var btn=document.getElementById("ios-install");
  if(!btn)return;
  btn.addEventListener("click",function(e){
    var marker=btn.getAttribute("data-copy"),href=btn.getAttribute("href"),done=false;
    function go(){if(!done){done=true;location.href=href;}}
    e.preventDefault();
    try{
      var t=document.createElement("textarea");
      t.value=marker;t.setAttribute("readonly","");t.style.position="fixed";t.style.opacity="0";
      document.body.appendChild(t);t.select();t.setSelectionRange(0,marker.length);
      document.execCommand("copy");document.body.removeChild(t);
    }catch(_){}
    if(navigator.clipboard&&navigator.clipboard.writeText){
      navigator.clipboard.writeText(marker).then(go,go);
      setTimeout(go,700);
    }else{go();}
  });
})();
`;

export function renderPage(p: PageInput): string {
  const { target, story } = p;
  const part = story?.part || "the next part";
  const partHi = story?.partHi || "अगला भाग";
  const title = story?.title || "Kahani";
  const code = story?.code ?? (target?.kind === "code" ? target.code : null);
  const play = playStoreUrl(p.androidPackage, target);
  const pageTitle = story ? `${title}${story.part ? ` · ${story.part}` : ""} | Kahani` : "Kahani: short video stories";

  const head = `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="referrer" content="no-referrer">
<meta name="robots" content="noindex">
<title>${esc(pageTitle)}</title>
<meta property="og:title" content="${esc(pageTitle)}">
<meta property="og:description" content="${esc(`Watch ${part} now in the Kahani app.`)}">
<meta property="og:url" content="${esc(p.url)}">
${story?.poster ? `<meta property="og:image" content="${esc(story.poster)}">` : ""}
<style nonce="${p.nonce}">${CSS}</style></head>`;

  const poster = story?.poster
    ? `<img class="poster" src="${esc(story.poster)}" alt="${esc(title)}" width="360" height="640" decoding="async" fetchpriority="high">`
    : "";
  const heading = story
    ? `<h1>${esc(title)}${story.part ? ` · ${esc(story.part)}` : ""}${
        story.titleHi || story.partHi
          ? `<span class="hi" lang="hi">${esc(story.titleHi || title)}${story.partHi ? ` · ${esc(story.partHi)}` : ""}</span>`
          : ""
      }</h1>`
    : target
      ? `<h1>Your story continues in the app<span class="hi" lang="hi">आपकी कहानी ऐप में आगे है</span></h1>`
      : `<h1>Short video stories<span class="hi" lang="hi">छोटी वीडियो कहानियाँ</span></h1>`;
  const kicker = target ? both("You watched Part 1 on Instagram", "आपने भाग 1 Instagram पर देखा", "kicker") : "";

  const watchLabel = target
    ? `Watch ${esc(part)} in the app<span class="hi" lang="hi">ऐप में ${esc(partHi)} देखें</span>`
    : `Get the Kahani app<span class="hi" lang="hi">कहानी ऐप पाएँ</span>`;

  const android = `<div class="p-android">
<a class="btn" href="${esc(target ? intentUrl(p.androidPackage, target) : play)}">${watchLabel}</a>
${target ? both("Opens the app, or Google Play if you don't have it yet.", "ऐप खुलेगा, या ऐप न हो तो Google Play।", "note") : ""}
</div>`;

  const ios = p.appStoreUrl
    ? `<div class="p-ios">
<a class="btn" id="ios-install" href="${esc(p.appStoreUrl)}"${target ? ` data-copy="${esc(clipboardMarker(target))}"` : ""}>${watchLabel}</a>
${
  target
    ? `${both("We'll open your story right after install.", "इंस्टॉल के बाद आपकी कहानी सीधे खुलेगी।", "note")}
<a class="btn2" href="${esc(appLink(target))}">Already have the app? Open it<span class="hi" lang="hi">ऐप पहले से है? खोलें</span></a>`
    : ""
}
</div>`
    : `<div class="p-ios">${both("Coming soon on iPhone.", "iPhone पर जल्द आ रहा है।", "note")}</div>`;

  const other = `<div class="p-other">
<a class="btn" href="${esc(play)}">Get it on Google Play<span class="hi" lang="hi">Google Play से पाएँ</span></a>
${p.appStoreUrl ? `<a class="btn2" href="${esc(p.appStoreUrl)}">Download on the App Store<span class="hi" lang="hi">App Store से पाएँ</span></a>` : ""}
</div>`;

  const codeBox = code
    ? `<div class="code">Or search code <b>${esc(code)}</b> in the app.<span class="hi" lang="hi">या ऐप में कोड <b>${esc(code)}</b> खोजें।</span></div>`
    : "";

  return `${head}<body data-p="${p.platform}"><main>
<p class="brand">Kahani<span lang="hi">कहानी</span></p>
${poster}${kicker}${heading}
${android}${ios}${other}${codeBox}
</main><script nonce="${p.nonce}">${SCRIPT}</script></body></html>`;
}
