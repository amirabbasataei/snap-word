// The promo's renderer. Needs puppeteer-core and ffmpeg-static in <tools>/node_modules.
//   node render.mjs --tools <tools>                                  the video -> rooms-promo.mp4
//        [--frames <dir>]  where the frames are kept (default: the temp folder, about 1.5 GB)
//        [--count 100]     only the first 100 frames     [--out <file>]
//   node render.mjs --tools <tools> --stills <dir> [--at 1.5,2.25]   one still per scene, or at given times
import { createRequire } from 'node:module';
import { mkdirSync, writeFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const arg = (name, fallback) => { const i = process.argv.indexOf(`--${name}`); return i < 0 ? fallback : process.argv[i + 1]; };
const tools = createRequire(join(resolve(arg('tools', here)), 'package.json'));
const puppeteer = (await import(pathToFileURL(tools.resolve('puppeteer-core')).href)).default;
const FFMPEG = tools('ffmpeg-static');
const CHROME = arg('chrome', 'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe');
const AUDIO = join(here, '../../client/assets/audio');
const FPS = 30;
// Captured at 2x and scaled down: text has no antialiasing of its own where Windows font smoothing is off.
const SS = 2;

let browser;
const closeBrowser = async () => { await browser?.close().catch(() => {}); browser = null; };
async function openPage() {
  await closeBrowser();
  browser = await puppeteer.launch({
    executablePath: CHROME, headless: true, protocolTimeout: 30000,
    args: ['--allow-file-access-from-files', '--hide-scrollbars', '--force-color-profile=srgb', '--font-render-hinting=none'],
  });
  const page = await browser.newPage();
  page.on('pageerror', e => { console.error('page error:', e.message); process.exitCode = 1; });
  page.on('requestfailed', r => { console.error('missing file:', r.url()); process.exitCode = 1; });
  await page.setViewport({ width: 1080, height: 1920, deviceScaleFactor: SS });
  await page.goto(pathToFileURL(join(here, 'index.html')).href + '#capture');
  await page.evaluate(() => window.ready);
  return page;
}
const shot = async (page, t, opts) => { await page.evaluate(x => window.seek(x), t); return page.screenshot({ optimizeForSpeed: true, ...opts }); };
const ffmpeg = (args, opts) => {
  const r = spawnSync(FFMPEG, ['-v', 'error', '-y', ...args], { stdio: ['pipe', 'inherit', 'inherit'], ...opts });
  if (r.status !== 0) throw new Error(`ffmpeg exited with ${r.status}`);
};

async function stills(page, promo) {
  const out = resolve(arg('stills'));
  mkdirSync(out, { recursive: true });
  const at = arg('at');
  const list = at
    ? at.split(',').map(Number).map(t => [`t${t.toFixed(2).padStart(5, '0')}`, t])
    : promo.scenes.map((s, i) => [`${String(i + 1).padStart(2, '0')}-${s.id}`, s.at + s.still]);
  for (const [name, t] of list) {
    ffmpeg(['-f', 'png_pipe', '-i', '-', '-vf', 'scale=1080:1920:flags=area', '-frames:v', '1', join(out, `${name}.png`)],
      { input: await shot(page, t, { type: 'png' }) });
    console.log(name, t.toFixed(2));
  }
}

// Music looped under everything with a fade at both ends, plus the scenes' effects.
function audio(promo, seconds) {
  const cues = promo.scenes.flatMap(s => s.sfx.map(([t, file, gain]) => ({ at: s.at + t, file, gain })));
  const inputs = ['-stream_loop', '-1', '-i', join(AUDIO, 'music/game.ogg'), ...cues.flatMap(c => ['-i', join(AUDIO, `sfx/${c.file}.wav`)])];
  const to = 'aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo';
  const graph = [
    `[1:a]${to},atrim=0:${seconds},volume=4dB,afade=t=in:d=0.1,afade=t=out:st=${seconds - 3}:d=3[m]`,
    ...cues.map((c, i) => `[${i + 2}:a]${to},volume=${c.gain}dB,adelay=${Math.round(c.at * 1000)}:all=1[s${i}]`),
    `[m]${cues.map((_, i) => `[s${i}]`).join('')}amix=inputs=${cues.length + 1}:normalize=0:duration=first,alimiter=limit=0.8:level=false[a]`,
  ].join(';');
  return { inputs, graph };
}

async function video(page, promo) {
  const frames = Number(arg('count', Math.round(promo.duration * FPS))), seconds = frames / FPS;
  const out = resolve(arg('out', join(here, 'rooms-promo.mp4')));
  const dir = resolve(arg('frames', join(tmpdir(), 'rooms-promo-frames')));
  mkdirSync(dir, { recursive: true });

  // Frames go to disk first, so Chrome and the encoder never compete for memory. Chrome gets a
  // fresh start every 300 frames, and after a crash the work goes on from the same frame.
  const t0 = Date.now();
  for (let f = 0, tries = 0; f < frames;) {
    try {
      if (!page || (f && f % 300 === 0)) page = await openPage();
      writeFileSync(join(dir, `${String(f).padStart(5, '0')}.jpg`), await shot(page, f / FPS, { type: 'jpeg', quality: 96 }));
      if (f % 150 === 0) console.log(`frame ${f}/${frames}, ${Math.round((Date.now() - t0) / 1000)} s`);
      f++; tries = 0;
    } catch (e) {
      if (++tries > 5) throw e;
      console.log(`frame ${f}: ${e.message}; restarting Chrome`);
      page = null;
    }
  }
  await closeBrowser();

  const { inputs, graph } = audio(promo, seconds);
  ffmpeg(['-framerate', String(FPS), '-i', join(dir, '%05d.jpg'), ...inputs,
    '-filter_complex', `[0:v]scale=1080:1920:flags=area:in_color_matrix=bt601:in_range=pc:out_color_matrix=bt709:out_range=tv,format=yuv420p,setsar=1[v];${graph}`,
    '-map', '[v]', '-map', '[a]', '-frames:v', String(frames), '-r', String(FPS),
    '-c:v', 'libx264', '-preset', 'medium', '-crf', '17', '-profile:v', 'high',
    '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709', '-color_range', 'tv',
    '-c:a', 'aac', '-b:a', '192k', '-ar', '48000', '-t', String(seconds), '-movflags', '+faststart', out]);
  console.log(out, `${seconds.toFixed(2)} s, ${frames} frames`);
}

try {
  const page = await openPage();
  const promo = await page.evaluate(() => window.PROMO);
  if (arg('stills')) await stills(page, promo); else await video(page, promo);
} finally {
  await closeBrowser();
}
