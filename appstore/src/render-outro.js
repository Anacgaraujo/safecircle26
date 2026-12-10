// Captures outro.html frame by frame and encodes the video end card in each format.
// usage: NODE_PATH=<dir with puppeteer-core> node render-outro.js <frames dir> [stills]
const path = require('path');
const fs = require('fs');
const { execFileSync } = require('child_process');
const puppeteer = require('puppeteer-core');

const FPS = 30, DUR = 4;
const framesDir = process.argv[2];
const stills = process.argv[3] === 'stills';
const outDir = path.join(__dirname, '..', 'outro');
const FORMATS = [
  { name: 'safecircle-outro-16x9', w: 1920, h: 1080 },   // YouTube, web
  { name: 'safecircle-outro-9x16', w: 1080, h: 1920 },   // Reels, TikTok, Shorts
  { name: 'safecircle-outro-1x1', w: 1080, h: 1080 },    // feed posts
];

(async () => {
  fs.mkdirSync(outDir, { recursive: true });
  const browser = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: 'new', args: ['--allow-file-access-from-files'] });
  const page = await browser.newPage();
  for (const f of FORMATS) {
    const dir = path.join(framesDir, f.name);
    fs.mkdirSync(dir, { recursive: true });
    await page.setViewport({ width: f.w, height: f.h, deviceScaleFactor: 1 });
    await page.goto(`file://${path.join(__dirname, 'outro.html')}?w=${f.w}&h=${f.h}`, { waitUntil: 'networkidle0' });
    await page.waitForSelector('body[data-ready="1"]');
    const times = stills ? [0.4, 1.2, 2.0, 3.9] : Array.from({ length: FPS * DUR }, (_, i) => i / FPS);
    for (let i = 0; i < times.length; i++) {
      await page.evaluate((t) => window.render(t), times[i]);
      await page.screenshot({ path: path.join(dir, `f${String(i).padStart(4, '0')}.png`), clip: { x: 0, y: 0, width: f.w, height: f.h } });
    }
    if (stills) continue;
    const out = path.join(outDir, f.name + '.mp4');
    execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-framerate', String(FPS), '-i', path.join(dir, 'f%04d.png'),
      '-f', 'lavfi', '-i', 'anullsrc=channel_layout=stereo:sample_rate=48000',
      '-vf', 'format=yuv420p', '-c:v', 'libx264', '-profile:v', 'high', '-crf', '16', '-preset', 'slow', '-r', String(FPS),
      '-c:a', 'aac', '-b:a', '192k', '-shortest', '-movflags', '+faststart', out]);
    console.log('wrote', out);
  }
  await browser.close();
})();
