const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const base = process.env.BASE || 'http://localhost:8765/';
const outDir = process.env.OUT || 'out';
const only = process.argv.slice(2);
const list = [
  ['Splash','splash',{wait:3000}],
  ['Language','language'],['Interests','interests'],['Login','login'],
  ['Home','home'],['Home_scrolled','home',{scroll:900}],
  ['Series','series'],['Player','player',{wait:5000}],['NextUp','nextup'],['AdBreak','adbreak',{wait:2600}],
  ['Unlock','unlock'],['Premium','premium'],['Shorts','shorts',{wait:5000}],['Search','search'],
  ['MyList','mylist'],['MyList_downloads','mylist',{tab:1}],['MyList_history','mylist',{tab:2}],
  ['Profile','profile'],['FromInsta','frominsta'],['Share','share',{wait:5000}],
  ['Home_dark','home',{dark:1}],['Player_dark','player',{dark:1, wait:5000}],['Profile_dark','profile',{dark:1}],
];
(async () => {
  const b = await chromium.launch();
  for (const [name, screen, o={}] of list) {
    if (only.length && !only.includes(name)) continue;
    const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, colorScheme: o.dark?'dark':'light', hasTouch:false });
    const p = await ctx.newPage();
    p.on('console', m => { const t=m.text(); if (m.type()==='error' || /Exception|overflow|Error/i.test(t)) console.log(`[${name}]`, t.slice(0,300)); });
    p.on('pageerror', e => console.log(`[${name} pageerror]`, String(e).slice(0,300)));
    const t0 = Date.now();
    await p.goto(`${base}?screen=${screen}${o.dark?'&theme=dark':''}`);
    await p.waitForSelector('flutter-view, flt-glass-pane', {timeout: 20000}).catch(()=>{});
    await p.waitForTimeout(o.wait ?? 3500);
    if (o.tab) { // MyList tabs: segment control at top
      const xs = [70, 195, 320]; await p.mouse.click(xs[o.tab], +(process.env.TABY||126)); await p.waitForTimeout(1200);
    }
    if (o.scroll) { await p.mouse.move(195, 500); for (let i=0;i<o.scroll/100;i++){ await p.mouse.wheel(0,100); await p.waitForTimeout(40);} await p.waitForTimeout(1500); }
    await p.screenshot({ path: `${outDir}/${name}.png` });
    console.log('shot', name, Date.now()-t0, 'ms');
    await ctx.close();
  }
  await b.close();
})();
