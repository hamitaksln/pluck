// Renders film.js with headless Chrome and ffmpeg.
//   node render.mjs            full film -> build/video.mp4
//   node render.mjs 3.2 14.6   stills    -> build/still-<t>.png
import { spawn, execFileSync } from 'node:child_process';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url)), build = join(here, 'build'); mkdirSync(build, { recursive: true });
const CHROME = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const FPS = 60, DURATION = 27, WORKERS = 5, stills = process.argv.slice(2).map(Number);
const sinks = new Map();
const server = createServer(async (req, res) => {
  if (req.method === 'POST') { const parts = []; for await (const p of req) parts.push(p); const s = sinks.get(req.url); if (!s.write(Buffer.concat(parts))) await once(s, 'drain'); return res.end(); }
  const f = { '/': [here, 'index.html', 'text/html'], '/film.js': [here, 'film.js', 'text/javascript'], '/font/SFNS.ttf': ['/System/Library/Fonts', 'SFNS.ttf', 'font/ttf'], '/font/SFNSRounded.ttf': ['/System/Library/Fonts', 'SFNSRounded.ttf', 'font/ttf'] }[req.url];
  if (!f) { res.statusCode = 404; return res.end(); }
  res.setHeader('content-type', f[2]); res.end(readFileSync(join(f[0], f[1])));
}).listen(0, '127.0.0.1'); await once(server, 'listening');
const base = `http://127.0.0.1:${server.address().port}`;

async function openPage() {
  const dir = mkdtempSync(join(tmpdir(), 'pluck-film-'));
  const p = spawn(CHROME, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${dir}`, '--no-first-run', '--force-color-profile=srgb', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
  const port = await new Promise(ok => { let s = ''; p.stderr.on('data', d => { s += d; const m = s.match(/127\.0\.0\.1:(\d+)\//); if (m) ok(m[1]); }); });
  const tab = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(x => x.type === 'page');
  const ws = new WebSocket(tab.webSocketDebuggerUrl); await new Promise(ok => (ws.onopen = ok));
  let id = 0; const wait = new Map(); ws.onmessage = e => { const m = JSON.parse(e.data); wait.get(m.id)?.(m); wait.delete(m.id); };
  const send = (method, params) => new Promise(ok => { wait.set(++id, ok); ws.send(JSON.stringify({ id, method, params })); });
  const run = async expression => { const r = await send('Runtime.evaluate', { expression, awaitPromise: true }); if (r.result?.exceptionDetails) throw new Error(JSON.stringify(r.result.exceptionDetails)); };
  await send('Page.navigate', { url: base }); await new Promise(ok => setTimeout(ok, 1200)); await run('window.ready');
  return { run, close: async () => { p.kill(); await once(p, 'exit'); rmSync(dir, { recursive: true, force: true, maxRetries: 5 }); } };
}
const raw = ['-y', '-loglevel', 'error', '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', '1920x1080', '-r', String(FPS), '-i', '-'];
function encoder(url, args) { const f = spawn('ffmpeg', [...raw, ...args], { stdio: ['pipe', 'inherit', 'inherit'] }); sinks.set(url, f.stdin); return async () => { f.stdin.end(); const [code] = await once(f, 'exit'); if (code) throw new Error('ffmpeg ' + code); }; }

if (stills.length) {
  const page = await openPage();
  for (const t of stills) { const end = encoder('/s' + t, ['-frames:v', '1', join(build, `still-${t}.png`)]); await page.run(`exportFrame(${Math.round(t * FPS)},${FPS},8,'/s${t}')`); await end(); }
  await page.close();
} else {
  const total = DURATION * FPS, size = Math.ceil(total / WORKERS), parts = [];
  await Promise.all(Array.from({ length: WORKERS }, async (_, w) => {
    const file = join(build, `part${w}.mkv`); parts[w] = `file '${file}'`; const page = await openPage();
    const end = encoder('/w' + w, ['-c:v', 'libx264rgb', '-qp', '0', '-preset', 'ultrafast', file]);
    for (let n = w * size; n < Math.min(total, (w + 1) * size); n++) await page.run(`exportFrame(${n},${FPS},8,'/w${w}')`);
    await end(); await page.close(); console.log('part', w, 'done');
  }));
  writeFileSync(join(build, 'parts.txt'), parts.join('\n'));
  execFileSync('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'concat', '-safe', '0', '-i', join(build, 'parts.txt'), '-vf', 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p', '-c:v', 'libx264', '-preset', 'slow', '-crf', '16', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', join(build, 'video.mp4')]);
  for (let w = 0; w < WORKERS; w++) rmSync(join(build, `part${w}.mkv`));
}
server.close();
process.exit(0); // idle keep-alive sockets would otherwise hold Node open
