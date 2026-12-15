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
  /** false while the Play listing is not public (closed test): no Play buttons, "coming soon". Default true. */
  playLive?: boolean;
  /** The visitor came from Instagram (in-app browser, or `?src=ig`): the kicker names it. */
  fromInstagram?: boolean;
  nonce: string;
  /** Canonical URL of this page (for link previews). */
  url: string;
  /** This page's origin, e.g. https://kahani.tracksync.tech (iPhone clipboard link). Empty = old marker. */
  origin?: string;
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
.foot{margin:32px 0 0;font-size:13px;text-align:center;color:var(--muted)}
.foot a{color:var(--muted);margin:0 6px}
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
  if(!btn||!btn.hasAttribute("data-copy"))return;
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
  const playLive = p.playLive !== false;
  const part = story?.part || "the next part";
  const partHi = story?.partHi || "अगला भाग";
  const title = story?.title || "Kahani";
  const code = story?.code ?? (target?.kind === "code" ? target.code : null);
  const play = playStoreUrl(p.androidPackage, target);
  const pageTitle = story ? `${title}${story.part ? ` · ${story.part}` : ""} | Kahani` : "Kahani: short video stories";

  // Share pages (and 404s) stay out of search results; the home page may be indexed.
  // robots.txt allows everything, so crawlers can read app-ads.txt and the legal pages.
  const head = `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="referrer" content="no-referrer">
${target ? `<meta name="robots" content="noindex">\n` : ""}<title>${esc(pageTitle)}</title>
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
  // Links shared from the app (WhatsApp, Status...) never came from Instagram.
  const kicker = !target
    ? ""
    : p.fromInstagram
      ? both("Continue the story you saw on Instagram", "Instagram पर देखी कहानी आगे देखें", "kicker")
      : both("Someone shared a Kahani story with you", "किसी ने आपके साथ एक कहानी शेयर की", "kicker");

  const watchLabel = target
    ? `Watch ${esc(part)} in the app<span class="hi" lang="hi">ऐप में ${esc(partHi)} देखें</span>`
    : `Get the Kahani app<span class="hi" lang="hi">कहानी ऐप पाएँ</span>`;
  const openLabel = `Open in the Kahani app<span class="hi" lang="hi">कहानी ऐप में खोलें</span>`;
  const alreadyLabel = `Already have the app? Open it<span class="hi" lang="hi">ऐप पहले से है? खोलें</span>`;

  // PLAY_LIVE=false (closed test): the Play listing is "item not found" for the
  // public, so the button only opens an installed app and otherwise stays here.
  const android = playLive
    ? `<div class="p-android">
<a class="btn" href="${esc(target ? intentUrl(p.androidPackage, target) : play)}">${watchLabel}</a>
${target ? both("Opens the app, or Google Play if you don't have it yet.", "ऐप खुलेगा, या ऐप न हो तो Google Play।", "note") : ""}
</div>`
    : `<div class="p-android">
${
  target
    ? `<a class="btn" href="${esc(intentUrl(p.androidPackage, target, `${p.url}#soon`))}">${watchLabel}</a>\n`
    : ""
}${both("Coming soon on Google Play.", "जल्द ही Google Play पर।", "note")}
</div>`;

  // iPhone never dead-ends on a share link: with no App Store page yet (or for
  // viewers who already have the app) the kahani:// button opens the part, and
  // the code box below works in the app's search. With Universal Links
  // (IOS_APP_ID + the app's associated-domains entitlement) iOS opens the app
  // before this page loads at all.
  let ios: string;
  if (p.appStoreUrl) {
    const copy = target ? ` data-copy="${esc(clipboardMarker(target, p.origin ?? ""))}"` : "";
    ios = `<div class="p-ios">
<a class="btn" id="ios-install" href="${esc(p.appStoreUrl)}"${copy}>${target ? 'Copy link and get the app<span class="hi" lang="hi">लिंक कॉपी करें और ऐप पाएँ</span>' : watchLabel}</a>
${
  target
    ? `${both("After installing, paste the link in the app’s reel code field or reopen this page.", "इंस्टॉल करने के बाद रील कोड की जगह लिंक पेस्ट करें या यह पेज फिर खोलें।", "note")}
<a class="btn2" href="${esc(appLink(target))}">${alreadyLabel}</a>`
    : ""
}
</div>`;
  } else if (target) {
    ios = `<div class="p-ios">
<a class="btn" id="ios-open" href="${esc(appLink(target))}">${openLabel}</a>
${both("Opens this story in the Kahani app. You can also search the code below in the app.", "कहानी ऐप में यह कहानी खुलेगी। आप नीचे दिया कोड भी ऐप में खोज सकते हैं।", "note")}
</div>`;
  } else {
    ios = `<div class="p-ios">
<a class="btn" href="kahani://">${openLabel}</a>
${both("Coming soon on the App Store.", "जल्द ही App Store पर।", "note")}
</div>`;
  }

  const storeButtons = [
    p.appStoreUrl
      ? `<a class="btn" href="${esc(p.appStoreUrl)}">Download on the App Store<span class="hi" lang="hi">App Store से पाएँ</span></a>`
      : "",
    playLive ? `<a class="btn" href="${esc(play)}">Get it on Google Play<span class="hi" lang="hi">Google Play से पाएँ</span></a>` : "",
  ].filter(Boolean);
  const other = `<div class="p-other">
${storeButtons.length ? storeButtons.join("\n") : both("Coming soon on Google Play and the App Store.", "जल्द ही Google Play और App Store पर।", "note")}
</div>`;

  const codeBox = code
    ? `<div class="code">Or search code <b>${esc(code)}</b> in the app.<span class="hi" lang="hi">या ऐप में कोड <b>${esc(code)}</b> खोजें।</span></div>`
    : "";
  const foot = `<p class="foot"><a href="/privacy">Privacy</a><a href="/terms">Terms</a><a href="/support">Support</a><a href="/delete-account">Delete account</a></p>`;

  return `${head}<body data-p="${p.platform}"><main>
<p class="brand">Kahani<span lang="hi">कहानी</span></p>
${poster}${kicker}${heading}
${android}${ios}${other}${codeBox}${foot}
</main><script nonce="${p.nonce}">${SCRIPT}</script></body></html>`;
}
