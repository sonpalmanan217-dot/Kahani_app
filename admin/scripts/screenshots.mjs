// Screenshots of the admin panel in demo mode (VITE_DEMO=1, fake data).
// Usage: start `npm run demo -- --port 5199` in another terminal, then
//   PLAYWRIGHT_DIR=/path/to/node_modules/playwright node scripts/screenshots.mjs
// Output: admin/screenshots/*.png
import { createRequire } from 'node:module';
import { mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT_DIR || 'playwright');
const BASE = process.env.BASE_URL || 'http://localhost:5199';
const OUT = join(dirname(fileURLToPath(import.meta.url)), '..', 'screenshots');
mkdirSync(OUT, { recursive: true });

const browser = await chromium.launch();
const errors = [];

async function session(viewport, scheme = 'light') {
  const ctx = await browser.newContext({ viewport, deviceScaleFactor: 1, colorScheme: scheme, timezoneId: 'Europe/London' });
  const page = await ctx.newPage();
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => m.type() === 'error' && !/fonts\.g/.test(m.text()) && errors.push(m.text()));
  return { ctx, page };
}

async function login(page) {
  await page.goto(`${BASE}/login`);
  await page.click('button:has-text("Sign in")');
  await page.waitForURL(`${BASE}/`);
}

async function shot(page, name, fullPage = true) {
  await page.evaluate(() => window.scrollTo(0, 0));
  await page.waitForTimeout(450);
  await page.screenshot({ path: join(OUT, `${name}.png`), fullPage });
  console.log('saved', name);
}

const { ctx, page } = await session({ width: 1440, height: 900 });
await page.goto(`${BASE}/login`);
await page.waitForSelector('text=Sign in to Kahani Admin');
await shot(page, '01-login', false);
await page.click('button:has-text("Sign in")');
await page.waitForSelector('text=Top episodes');
await page.waitForSelector('text=Published episodes');
await shot(page, '02-dashboard');

await page.goto(`${BASE}/review`);
await page.waitForSelector('text=Decision');
await page.locator('tbody input[type=checkbox]').nth(0).check();
await page.locator('tbody input[type=checkbox]').nth(1).check();
await shot(page, '03-review-queue', false);

await page.goto(`${BASE}/series`);
await page.waitForSelector('text=Haveli No. 13');
await shot(page, '04-series');

await page.goto(`${BASE}/series/mahabharat-untold`);
await page.waitForSelector('text=Save numbering', { state: 'detached' });
await page.waitForSelector('text=Karna\'s Last Gift');
await shot(page, '05-series-edit');

await page.goto(`${BASE}/episodes`);
await page.waitForSelector('tbody tr');
await shot(page, '06-episodes', false);

await page.goto(`${BASE}/episodes/mahabharat-untold-08`);
await page.waitForSelector('text=Instagram & app code');
await page.waitForSelector('text=is free');
await shot(page, '07-episode-edit');

await page.goto(`${BASE}/episodes/new?series=haveli-no-13`);
await page.waitForSelector('text=New episode');
await page.waitForFunction(() => document.querySelector('input.mono')?.value === 'haveli-no-13-06');
await page.click('button:has-text("Suggest next")');
await page.waitForSelector('text=is free');
await shot(page, '08-episode-new');

await page.goto(`${BASE}/shorts`);
await page.waitForSelector('tbody tr');
await shot(page, '09-shorts', false);

await page.goto(`${BASE}/genres`);
await page.waitForSelector('text=Devotional');
await shot(page, '10-genres');

await page.goto(`${BASE}/users`);
await page.fill('input[inputmode=tel]', '98765 43210');
await page.click('button:has-text("Find")');
await page.waitForSelector('text=Premium until');
await page.waitForSelector('text=revenuecat');
await shot(page, '11-users');

await page.goto(`${BASE}/settings`);
await page.waitForSelector('text=Environment');
await page.waitForSelector('text=owner@demo.kahani');
await shot(page, '12-settings');

// Upload flow: simulated upload creates a media job that is polled to "done".
await page.goto(`${BASE}/episodes/ram-setu-04`);
await page.waitForSelector('text=Upload video');
await page.setInputFiles('input[type=file] >> nth=0', { name: 'ep.mp4', mimeType: 'video/mp4', buffer: Buffer.alloc(2048) });
await page.waitForSelector('text=Packaging jobs');
await shot(page, '13-episode-upload-job');
await ctx.close();

const m = await session({ width: 390, height: 844 });
await login(m.page);
await m.page.waitForSelector('text=Top episodes');
await m.page.waitForSelector('text=Published episodes');
await shot(m.page, '14-mobile-dashboard', false);
await m.page.click('button[aria-label="Open menu"]');
await shot(m.page, '15-mobile-menu', false);
await m.page.goto(`${BASE}/review`);
await m.page.waitForSelector('text=Approve');
await shot(m.page, '16-mobile-review', false);
await m.ctx.close();

const d = await session({ width: 1440, height: 900 }, 'dark');
await login(d.page);
await d.page.waitForSelector('text=Top episodes');
await d.page.waitForSelector('text=Published episodes');
await shot(d.page, '17-dashboard-dark', false);
await d.ctx.close();

await browser.close();
if (errors.length) {
  console.error('Page errors:\n' + errors.join('\n'));
  process.exit(1);
}
