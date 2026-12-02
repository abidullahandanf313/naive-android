const express = require('express'), { spawn, spawnSync } = require('child_process');
const path = require('path'), fs = require('fs'), os = require('os'), crypto = require('crypto');

// Optional .env file next to server.js (KEY=value per line). Real environment variables win. No extra package needed.
try {
  for (const line of fs.readFileSync(path.join(__dirname, '.env'), 'utf8').split(/\r?\n/)) {
    const m = /^\s*([A-Za-z_]\w*)\s*=\s*(.*?)\s*$/.exec(line);
    if (m && !(m[1] in process.env)) process.env[m[1]] = m[2].replace(/^(['"])(.*)\1$/, '$2');
  }
} catch { /* no .env: fine */ }

const YT = process.env.YTDLP || 'yt-dlp', PORT = +process.env.PORT || 3000, MAX = +process.env.CONCURRENCY || 3;
const HOST = process.env.HOST || '127.0.0.1'; // set HOST=0.0.0.0 to open the app from a phone on the same Wi-Fi

// The user's real Downloads folder: Windows / macOS / Linux (XDG) / Android (Termux)
function userDownloads() {
  const home = os.homedir(), c = [];
  if (process.platform === 'linux') {
    const r = spawnSync('xdg-user-dir', ['DOWNLOAD']), x = r.error ? '' : String(r.stdout || '').trim();
    if (x && path.resolve(x) !== path.resolve(home)) c.push(x);
    c.push('/storage/emulated/0/Download', path.join(home, 'storage', 'downloads')); // Android
  }
  c.push(path.join(home, 'Downloads'));
  return c.find(p => { try { return fs.statSync(p).isDirectory(); } catch { return false; } }) || path.join(home, 'Downloads');
}
let DIR = path.resolve(process.env.DOWNLOAD_DIR || path.join(userDownloads(), 'ClipGrab'));
try { fs.mkdirSync(DIR, { recursive: true }); }
catch (e) {
  const fb = path.join(os.homedir(), 'Downloads', 'ClipGrab');
  console.log(`!! Cannot use ${DIR} (${e.code}). Falling back to ${fb}`);
  DIR = fb; fs.mkdirSync(DIR, { recursive: true });
}
const HISTORY = path.resolve(process.env.HISTORY_FILE || path.join(__dirname, 'history.json'));
for (const [n, a] of [[YT, ['--version']], ['ffmpeg', ['-version']]])
  console.log(spawnSync(n, a).error ? `!! ${n} NOT FOUND in PATH (see README)` : `OK ${n} found`);

const app = express();
app.use(express.json());
// Fast static files: text files (html/js/css/svg/json) are sent gzipped (compressed once, then kept in memory), pictures and fonts are cached by the phone
const PUB = path.join(__dirname, 'public'), zCache = new Map(), zlib = require('zlib');
app.disable('x-powered-by');
app.use((req, res, next) => {
  if (req.method !== 'GET' || !/\.(html|js|css|svg|json|webmanifest)$/i.test(req.path === '/' ? '/index.html' : req.path) || !/\bgzip\b/.test(req.headers['accept-encoding'] || '')) return next();
  let file; try { file = path.join(PUB, decodeURIComponent(req.path === '/' ? '/index.html' : req.path)); } catch { return next(); }
  if (!file.startsWith(PUB + path.sep)) return next();
  fs.stat(file, (err, st) => {
    if (err || !st.isFile()) return next();
    const tag = '"' + st.size + '-' + Math.round(st.mtimeMs) + '"';
    const base = { 'Content-Encoding': 'gzip', Vary: 'Accept-Encoding', ETag: tag, 'Cache-Control': 'no-cache' };
    if (/\.html$/i.test(file)) base['Content-Type'] = 'text/html; charset=utf-8';
    else if (/\.js$/i.test(file)) base['Content-Type'] = 'text/javascript; charset=utf-8';
    else if (/\.css$/i.test(file)) base['Content-Type'] = 'text/css; charset=utf-8';
    else if (/\.svg$/i.test(file)) { base['Content-Type'] = 'image/svg+xml'; base['Cache-Control'] = 'public, max-age=86400'; }
    else if (/\.json$/i.test(file)) base['Content-Type'] = 'application/json; charset=utf-8';
    else base['Content-Type'] = 'application/manifest+json';
    if (req.headers['if-none-match'] === tag) return res.status(304).set(base).end();
    const hit = zCache.get(file);
    if (hit && hit.tag === tag) return res.set(base).send(hit.z);
    fs.readFile(file, (e, buf) => {
      if (e) return next();
      zlib.gzip(buf, { level: 9 }, (e2, z) => { if (e2) return next(); zCache.set(file, { tag, z }); res.set(base).send(z); });
    });
  });
});
app.use(express.static(PUB, { etag: true, setHeaders: (res, f) => {
  if (/\.(png|jpe?g|webp|ico|woff2?)$/i.test(f)) res.setHeader('Cache-Control', 'public, max-age=604800');
  else res.setHeader('Cache-Control', 'no-cache');
} }));

// ---------- helpers ----------
const run = (args, onLine, h = {}) => new Promise((res, rej) => {
  const p = spawn(YT, ['--no-quiet', ...args]); h.p = p; let e = '', json = '', bo = '', be = '';
  const feed = (buf, d) => { const l = (buf + d).split(/\r?\n/), rest = l.pop(); l.forEach(x => x[0] === '{' ? json = x : onLine && onLine(x)); return rest; };
  p.stdout.on('data', d => bo = feed(bo, d)); p.stderr.on('data', d => { e += d; be = feed(be, d); });
  p.on('error', () => rej(new Error('yt-dlp not found. Install it (see README).')));
  p.on('close', c => { if (bo[0] === '{') json = bo; c ? rej(new Error(e.trim().split('\n').pop() || 'yt-dlp failed')) : res(json); });
});
// Real progress: every yt-dlp step ("Extracting", "Downloading webpage", "Downloading API JSON"...) moves the ring; nothing moves without a real event.
function stager(send) {
  let p = 6; send({ label: 'Starting', pct: p });
  return line => {
    const m = /^\[([^\]]+)\]\s*(?:[\w-]+:\s*)?(.*)/.exec(line); if (!m || m[1] === 'debug') return;
    const t = m[2], label = /Extracting/.test(t) ? 'Connecting to source' : /webpage/i.test(t) ? 'Reading the page'
      : /player|api|json|m3u8|mpd|manifest|client/i.test(t) ? 'Fetching stream data' : /format|info/i.test(t) ? 'Reading formats' : 'Working';
    p += (92 - p) * .3; send({ label, detail: t.slice(0, 90), pct: Math.round(p) });
  };
}
const isUrl = s => /^https?:\/\//i.test(s);

// ---------- Facebook / Instagram (handled by yt-dlp + FFmpeg) ----------
const FB_RE = /^https?:\/\/([\w-]+\.)?(facebook\.com|fb\.watch|fb\.com)\//i, IG_RE = /^https?:\/\/([\w-]+\.)?(instagram\.com|instagr\.am)\//i;
const siteOf = u => FB_RE.test(u) ? 'facebook' : IG_RE.test(u) ? 'instagram' : null;
// Optional login cookies (many Instagram posts and private/age-gated Facebook videos need them).
//   COOKIES_FILE = path to a Netscape cookies.txt      COOKIES_BROWSER = chrome | edge | firefox | brave ...
// They are only sent for Facebook / Instagram links, so YouTube and TikTok behave exactly as before.
function cookieArgs(u) {
  if (!siteOf(u)) return [];
  if (process.env.COOKIES_FILE) return ['--cookies', process.env.COOKIES_FILE];
  if (process.env.COOKIES_BROWSER) return ['--cookies-from-browser', process.env.COOKIES_BROWSER];
  return [];
}
// Facebook/Instagram "titles" are really captions: "22K views · 1K reactions | text #tag #tag ...". Turn them into a short, safe name.
function cleanTitle(t, fallback = '') {
  let x = String(t || '');
  x = x.replace(/^\s*[\d.,]+\s*[KMB]?\s*(views?|plays?)[^|]*\|\s*/i, '')            // "22K views · 1K reactions |"
       .replace(/#[^\s#]+/g, ' ')                                                  // hashtags
       .replace(/[\u{1F000}-\u{1FFFF}\u{2190}-\u{2BFF}\u{FE00}-\u{FE0F}\u{200D}\u{20E3}]/gu, ' ') // emoji and symbols
       .replace(/[\\/:*?"<>|\u0000-\u001f]/g, ' ').replace(/\s+/g, ' ').trim();
  if (x.length > 70) { const c = x.slice(0, 70), i = c.lastIndexOf(' '); x = (i > 30 ? c.slice(0, i) : c).trim(); }
  x = x.replace(/[\s.,;:!\-–—]+$/, '');
  return x || fallback;
}
// Share links (facebook.com/share/r/..., fb.watch/..., instagram.com/share/...) are only redirects. Resolve them to the real reel/video URL first.
const SHORT_RE = /^https?:\/\/(fb\.watch\/|([\w-]+\.)?(facebook|fb)\.com\/share\/|([\w-]+\.)?instagram\.com\/share\/|([\w-]+\.)?facebook\.com\/l\.php)/i;
async function canon(u, f = fetch) {
  if (!SHORT_RE.test(u)) return u;
  try {
    const r = await f(u, { redirect: 'follow', signal: AbortSignal.timeout(9000), headers: { 'User-Agent': UA, 'Accept-Language': 'en-US,en;q=0.9' } });
    if (r.body && r.body.cancel) r.body.cancel().catch(() => {});
    const x = new URL(r.url);
    if (siteOf(r.url) && !/\/(login|checkpoint|recover|privacy\/consent)/i.test(x.pathname) && !x.searchParams.has('next')) { x.hash = ''; return x.toString(); }
  } catch {}
  return u; // could not resolve: let yt-dlp try the original link
}
function friendly(msg, u) {
  const site = siteOf(u || ''); if (!site) return msg;
  const name = site === 'facebook' ? 'Facebook' : 'Instagram', m = String(msg || '');
  if (/log ?in|sign in|cookies|rate-limit|rate limit|empty media response|restricted|not available|private|confirm your age/i.test(m))
    return `${name} needs you to be logged in for this one (private, age-restricted, or rate-limited). Set COOKIES_BROWSER (e.g. chrome) or COOKIES_FILE before npm start. See the README. Details: ${m.replace(/^ERROR:\s*/, '').slice(0, 140)}`;
  if (/unsupported url|no video|no video formats/i.test(m))
    return `No downloadable video found at that ${name} link. Make sure it points to a video or reel (photo-only posts are not supported).`;
  return m;
}
const entry = e => ({
  id: e.id, title: e.title, author: e.uploader || e.channel, duration: e.duration,
  url: /^https?:/.test(e.url || '') ? e.url : `https://www.youtube.com/watch?v=${e.id}`,
  thumb: `https://i.ytimg.com/vi/${e.id}/mqdefault.jpg`
});
const socialEntry = (e, url) => ({
  id: e.id, title: cleanTitle(e.title || e.description, 'Video ' + e.id), author: e.uploader || e.channel, duration: e.duration, url,
  thumb: e.thumbnail || (Array.isArray(e.thumbnails) && e.thumbnails.length ? e.thumbnails[e.thumbnails.length - 1].url : '')
});

// Audio rows made by yt-dlp + FFmpeg are named "HD audio (128 kbps)" (they are saved as MP3). Only bitrates the source really has. Ladder: 320, 256, 192, 128, 96, 64 kbps.
// Audio taken from TikWM's video is named just "Audio" (see tiktok() below).
// A source with about 128 kbps audio offers 128 / 96 / 64 (never 320: that would only make a bigger file, not better sound).
// If the source bitrate is unknown, 128 is the top. Set MP3_CAP_SOURCE=0 in .env to always list the full ladder.
const MP3_LADDER = [320, 256, 192, 128, 96, 64];
function mp3Rows(top, dur, extra) {
  const src = snapKbps(top) || 0, cap = process.env.MP3_CAP_SOURCE === '0' ? 320 : (src || 128);
  return MP3_LADDER.filter(k => k <= cap).map(kbps => ({ kind: 'audio', container: 'mp3', kbps, label: `HD audio (${kbps} kbps)`, size: dur ? kbps * 125 * dur : null, ...(extra || {}) }));
}

// Turn the raw format list into pickable options (every height available + audio-only)
function options(fm, dur, mp4Only) {
  // real size if YouTube reports it, otherwise estimate from bitrate x duration
  const sz = f => f ? (f.filesize || f.filesize_approx || (f.tbr && dur ? f.tbr * 125 * dur : 0)) : 0;
  const v = fm.filter(f => f.vcodec && f.vcodec !== 'none' && f.height);
  const a = fm.filter(f => f.acodec && f.acodec !== 'none' && (!f.vcodec || f.vcodec === 'none'));
  const pick = (l, ext) => { const p = l.filter(f => f.ext === ext); return (p.length ? p : l).sort((x, y) => (y.tbr || 0) - (x.tbr || 0))[0]; };
  const out = [];
  for (const h of [...new Set(v.map(f => f.height))].sort((x, y) => y - x)) {
    const at = v.filter(f => f.height === h);
    for (const c of (mp4Only ? ['mp4'] : ['mp4', 'webm'])) {
      const vf = pick(at, c), af = pick(a, c === 'mp4' ? 'm4a' : 'webm');
      out.push({ kind: 'video', height: h, container: c, label: h + 'p' + (vf.fps > 30 ? vf.fps : ''), size: (sz(vf) + sz(af)) || null });
    }
  }
  if (mp4Only && !out.length && fm.length) out.push({ kind: 'video', height: 4320, container: 'mp4', label: 'Best quality', size: null });
  const abrOf = f => f ? Math.round(f.abr || f.tbr || 0) : 0;
  const rows = mp3Rows(abrOf([...a].sort((x, y) => abrOf(y) - abrOf(x))[0]), dur);
  out.push(...rows);
  return out;
}

// Facebook video qualities, taken from the FB downloader project: one row per REAL video format yt-dlp reports (resolution, fps, codec, size),
// downloaded by its exact format id and merged with the best audio. Nothing is invented and nothing is collapsed into "Full HD / HD" names.
const VCODEC = c => { c = String(c || '').toLowerCase(); return /^(avc|h264)/.test(c) ? 'H.264' : /^(av01|av1)/.test(c) ? 'AV1' : /^vp0?9/.test(c) ? 'VP9' : /^(hev|hvc|h265)/.test(c) ? 'H.265' : c.split('.')[0].toUpperCase(); };
const mbOf = b => !b ? '' : b >= 1e9 ? (b / 1e9).toFixed(2) + ' GB' : (b / 1e6).toFixed(b < 1e7 ? 1 : 0) + ' MB';
function fbOptions(fm, dur) {
  const hasV = f => f.vcodec && f.vcodec !== 'none', hasA = f => f.acodec && f.acodec !== 'none';
  const sz = f => f ? (f.filesize || f.filesize_approx || (f.tbr && dur ? f.tbr * 125 * dur : 0)) : 0;
  const topA = fm.filter(f => hasA(f) && !hasV(f)).sort((x, y) => (y.abr || y.tbr || 0) - (x.abr || x.tbr || 0))[0];
  const seen = new Set(), vids = [];
  for (const f of fm) { // same de-duplication as the FB downloader
    if (!hasV(f) || !f.height || !/^[\w.-]{1,64}$/.test(String(f.format_id || ''))) continue;
    const key = [f.width, f.height, f.fps, f.ext, f.vcodec, f.acodec, f.tbr].join('|');
    if (seen.has(key)) continue; seen.add(key); vids.push(f);
  }
  const h264 = f => /^(avc|h264)/i.test(f.vcodec || '') ? 1 : 0; // plays everywhere, so it leads inside each resolution
  vids.sort((a, b) => (b.height - a.height) || (h264(b) - h264(a)) || ((b.tbr || 0) - (a.tbr || 0)));
  return vids.map(f => { // vertical reels are named by the short side, so 1080x1920 reads 1080p
    const size = sz(f) + (hasA(f) ? 0 : sz(topA));
    return { kind: 'video', container: 'mp4', height: f.height, fbFormat: String(f.format_id), size: size || null,
      label: (f.width && f.height ? Math.min(f.width, f.height) : f.height) + 'p' };
  });
}

// ---------- TikTok via TikWM API (no watermark, HD) ----------
const TT_RE = /^https?:\/\/([\w-]+\.)?tiktok\.com\//i;
const TT_BASE = process.env.TIKWM_BASE || 'https://api.tikwmapi.com', TT_KEY = (process.env.TIKWM_API_KEY || process.env.TIKWM_KEY || '').trim(); // Railway uses TIKWM_API_KEY; TIKWM_KEY remains supported for existing .env files
console.log(TT_KEY ? 'OK TikWM key found (TikTok downloads)' : '!! TikTok is NOT set up yet: add TIKWM_API_KEY to the server environment, then restart');
const UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';
const direct = new Map(); // server-side store of CDN links, so the browser never supplies raw URLs

async function tiktok(url) {
  ttFormatsCached(url); // start reading TikTok's formats now (in parallel), so the full-mix download starts at once
  if (!TT_KEY) throw new Error('TikTok needs your TikWM API key. Set TIKWM_API_KEY in the server environment (or TIKWM_KEY in .env), then restart Naive.');
  const u = new URL(TT_BASE); u.searchParams.set('url', url); u.searchParams.set('hd', '1');
  const r = await fetch(u, { headers: { 'x-tikwmapi-key': TT_KEY, 'User-Agent': UA } });
  if (r.status === 401 || r.status === 403) throw new Error(`TikWM rejected the API key (HTTP ${r.status}). Check the key and how it is sent.`);
  const j = await r.json().catch(() => ({})), d = j.data;
  if (!r.ok || (j.code !== undefined && j.code !== 0) || !d) throw new Error(j.msg || j.message || `TikWM error (HTTP ${r.status})`);
  const abs = x => x ? new URL(x, TT_BASE).toString() : '';
  const meta = { id: d.id, author: d.author && (d.author.unique_id || d.author.nickname),
    date: d.create_time ? new Date(d.create_time * 1000).toISOString().slice(0, 10).replace(/-/g, '') : '' };
  const add = (link, extra) => { const dl = crypto.randomUUID(); direct.set(dl, { url: abs(link), ...meta }); return { dl, ...extra }; };
  const options = [];
  if (d.hdplay) options.push(add(d.hdplay, { kind: 'video', container: 'mp4', label: 'HD · High Quality', size: d.hd_size, ttMix: true }));
  if (d.play) options.push(add(d.play, { kind: 'video', container: 'mp4', label: 'Normal · Basic Audio', size: d.size }));
  // Audio: NOT d.music (that is only the attached sound). Every MP3 row uses the video's own full mix (voice + music):
  // yt-dlp downloads TikTok's own clean H.264 copy and FFmpeg turns its audio track into an MP3 at the chosen bitrate (method of TikTokAudioDownloader).
  // TikWM is only used for the lookup and the video downloads. The real bitrate of the saved file is read after the download.
  let ainfo = null; // real bitrate of the video's audio, so only qualities it really has are listed
  for (const u of [d.play, d.hdplay, d.wmplay].filter(Boolean).map(abs)) { ainfo = await probeAudio(u, TT_HEADERS); if (ainfo) break; }
  const wmv = d.play || d.hdplay, wm = wmv ? add(wmv, {}) : null; // one stored TikWM video link (never sent to the browser as a URL)
  options.push(...mp3Rows(ainfo && ainfo.kbps ? ainfo.kbps : 0, d.duration, { ttFull: true, author: meta.author || '', vid: String(d.id || ''), ...(wm ? { fbDl: wm.dl } : {}) }));
  // "Audio": the audio of TikWM's own no-watermark video (downloaded from TikWM, audio taken out with FFmpeg, saved as MP3 at the video's real bitrate).
  // A second way to get the sound, and the one that still works if TikTok blocks yt-dlp.
  if (wm) { const k = snapKbps(ainfo && ainfo.kbps) || 128; options.push({ dl: wm.dl, kind: 'audio', container: 'mp3', kbps: k, label: ainfo && ainfo.kbps ? `Audio (${k} kbps)` : 'Audio', size: d.duration ? k * 125 * d.duration : null }); }
    if (!options.length) throw new Error(d.images && d.images.length ? 'This is a photo post. Only video posts are supported.' : 'No downloadable video found.');
  return { type: 'video', options, video: { id: d.id, url, title: d.title || 'TikTok ' + d.id, author: meta.author, duration: d.duration, thumb: abs(d.cover || d.origin_cover), w: 9, h: 16 } };
}

// ---------- resolve: single video -> playlist/channel -> search ----------
const resCache = new Map(); // answered lookups, kept 5 minutes: asking for the same link again is instant
async function resolveQ(q, on, h) {
  if (!q) throw new Error('Paste a link or type a search.');
  const hit = resCache.get(q);
  if (hit && Date.now() - hit.t < 5 * 60 * 1000) { on({ label: 'Ready', pct: 100 }); return hit.r; }
  const r = await resolveQ2(q, on, h);
  if (resCache.size > 60) resCache.delete(resCache.keys().next().value);
  resCache.set(q, { t: Date.now(), r });
  return r;
}
async function resolveQ2(q, on, h) {
  const go = a => run(a, stager(on), h);
  if (TT_RE.test(q)) { on({ label: 'Contacting TikTok', pct: 35 }); return tiktok(q); }
  if (!isUrl(q)) {
    const j = JSON.parse(await go(['-J', '--flat-playlist', '--no-warnings', `ytsearch12:${q}`]));
    return { type: 'search', items: (j.entries || []).map(entry) };
  }
  const site = siteOf(q);
  if (site) {
    q = await canon(q);
    const idxOf = u => { try { return parseInt(new URL(u).searchParams.get('img_index'), 10) || 0; } catch { return 0; } };
    const withIdx = (u, n) => { try { const x = new URL(u); x.searchParams.set('img_index', n); return x.toString(); } catch { return u; } };
    const want = idxOf(q); // Facebook / Instagram: always treat as a single post (reel, video, story, carousel)
    let j;
    try { j = JSON.parse(await go(['-J', '--no-warnings', ...cookieArgs(q), ...(want ? ['--playlist-items', String(want)] : []), q])); }
    catch (e) { throw new Error(friendly(e.message, q)); }
    if (j._type === 'playlist' || Array.isArray(j.entries)) { // e.g. Instagram post with several videos
      const hasVid = e => e && ((e.formats || []).some(f => f.vcodec && f.vcodec !== 'none') || (e.vcodec && e.vcodec !== 'none')); // videos only, no photos
      const es = (j.entries || []).filter(hasVid);
      if (es.length === 1) j = { ...es[0], webpage_url: want ? q : (es[0].webpage_url || q) };
      else if (es.length > 1 && want && es[want - 1]) j = { ...es[want - 1], webpage_url: q };
      else if (es.length > 1) return { type: 'playlist', title: j.title || (site === 'instagram' ? 'Instagram post' : 'Facebook videos'),
        items: es.map((e, n) => socialEntry(e, site === 'instagram' ? withIdx(q, n + 1) : (/^https?:/.test(e.webpage_url || '') ? e.webpage_url : q))) };
      else throw new Error(friendly('No video formats found', q));
    }
    let opts = options(j.formats || [], j.duration, true);
    if (site === 'facebook') { const fv = fbOptions(j.formats || [], j.duration); if (fv.length) opts = [...fv, ...opts.filter(o => o.kind === 'audio')]; }
    if (!opts.some(o => o.kind === 'video')) throw new Error(friendly('No video formats found', q));
    return { type: 'video', options: opts,
      video: { id: j.id, url: j.webpage_url || q, title: cleanTitle(j.title || j.description, `${site === 'facebook' ? 'Facebook' : 'Instagram'} video ${j.id || ''}`.trim()), author: j.uploader || j.channel, duration: j.duration, thumb: j.thumbnail, w: j.width, h: j.height, site } };
  }
  if (/youtube\.com\/(@|channel\/|c\/|user\/)[^/?]+\/?$/i.test(q)) q = q.replace(/\/$/, '') + '/videos';
  if (/youtube\.com\/playlist|\/videos\/?$/.test(q)) {
    const j = JSON.parse(await go(['-J', '--flat-playlist', '--playlist-end', '50', '--no-warnings', q]));
    return { type: 'playlist', title: j.title, items: (j.entries || []).filter(Boolean).map(entry) };
  }
  const j = JSON.parse(await go(['-J', '--no-playlist', '--no-warnings', q]));
  return { type: 'video', options: options(j.formats || [], j.duration),
    video: { id: j.id, url: j.webpage_url || q, title: j.title, author: j.uploader, duration: j.duration, thumb: j.thumbnail, w: j.width, h: j.height } };
}
app.get('/api/resolve', async (req, res) => {
  try { res.json(await resolveQ(String(req.query.q || '').trim(), () => {}, {})); } catch (e) { res.status(400).json({ error: e.message }); }
});
// Live version: streams real progress events, and cancelling in the browser kills the yt-dlp process
app.get('/api/resolve/stream', async (req, res) => {
  res.set({ 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache', Connection: 'keep-alive' }); res.flushHeaders();
  const h = {}; let fin = false; req.on('close', () => { if (!fin && h.p) h.p.kill(); });
  const send = (ev, d) => { if (!res.writableEnded) res.write(`event: ${ev}\ndata: ${JSON.stringify(d)}\n\n`); };
  try { send('result', await resolveQ(String(req.query.q || '').trim(), d => send('stage', d), h)); }
  catch (e) { send('fail', { error: e.message }); }
  fin = true; res.end();
});

// ---------- download queue ----------
const jobs = new Map(), clients = new Set(); let active = 0;

// Overall progress of the DOWNLOAD step of one job, counted in real bytes. yt-dlp reports every file on its own (video, then audio), so its own
// percent falls back to 0 when the next file starts. This keeps one bar that only moves forward. The size of each piece comes from yt-dlp itself
// (f0, f1); if it does not know them, the size shown in the quality list (estimate) is used, and only as a last resort a 92% / 8% split.
function makeTracker(estimate) {
  let file = null, idx = -1, finished = [], lastGot = 0, lastTot = 0, high = 0;
  const num = v => { const n = parseFloat(v); return Number.isFinite(n) && n > 0 ? n : 0; };
  return ({ pct, got, tot, f0, f1, name }) => {
    pct = Math.min(100, num(pct)); got = num(got); tot = num(tot); f0 = num(f0); f1 = num(f1);
    if (name && name !== file) { if (file !== null) finished[idx] = lastTot || lastGot; file = name; idx++; } // the next file began: the finished one now counts in full
    lastGot = got; lastTot = tot || got;
    const split = idx > 0 || /\.f[\w-]+\.[a-z0-9]+(\.part)?$/i.test(name || ''); // yt-dlp names the pieces of a merge like "title.f137.mp4"
    let v = pct; // one file: yt-dlp's own percent is exact (it also counts fragments for streamed videos)
    if (split) {
      const k0 = f0 || finished[0] || (idx === 0 ? lastTot : 0), k1 = f1 || (idx === 1 ? lastTot : 0);
      const W = k0 && k1 ? [k0, k1]
        : estimate > 0 ? (k0 ? [k0, Math.max(estimate - k0, k0 * 0.04)] : [estimate * 0.92, estimate * 0.08])
        : (k0 ? [k0, k0 * 0.08] : [92, 8]);
      const i = Math.min(idx, 1);
      v = ((i ? W[0] : 0) + W[i] * pct / 100) / (W[0] + W[1]) * 100;
    }
    high = Math.max(high, Math.min(v, 100));
    return Math.round(high * 10) / 10;
  };
}

const pub = ({ proc, ctl, direct, fbDirect, dir, file, _lp, _trk, outPath, stopping, resumeQueued, converting, ...j }) =>
  file ? { ...j, name: path.basename(file), folder: path.dirname(file), missing: j.status === 'done' && !fs.existsSync(file) } : j;
const push = j => { j._lp = Date.now(); const s = `data:${JSON.stringify(pub(j))}\n\n`; clients.forEach(c => c.write(s)); };
const pushP = j => { if (Date.now() - (j._lp || 0) >= 200) push(j); }; // progress ticks: at most 5 per second per download, so the page never lags

// ---------- download history: survives page reloads and server restarts until the user removes it ----------
const isFinished = j => j.status === 'done' || j.status === 'error';
function saveHistory() {
  try {
    const list = [...jobs.values()].filter(isFinished).map(j => ({
      id: j.id, url: j.url, title: j.title, thumb: j.thumb, status: j.status, error: j.error, pct: j.pct,
      file: j.file, real: j.real, finishedAt: j.finishedAt, opts: { ...j.opts, dl: undefined }
    }));
    fs.writeFileSync(HISTORY + '.tmp', JSON.stringify(list, null, 1));
    fs.renameSync(HISTORY + '.tmp', HISTORY);
  } catch (e) { console.log('!! Could not save history:', e.message); }
}
(function loadHistory() {
  try {
    for (const j of JSON.parse(fs.readFileSync(HISTORY, 'utf8'))) if (j && j.id && isFinished(j)) jobs.set(j.id, j);
    if (jobs.size) console.log(`Loaded ${jobs.size} item(s) of download history`);
  } catch (e) { if (e.code !== 'ENOENT') console.log('!! Could not read history:', e.message); }
})();

function buildArgs(j) {
  const { kind, container, subs } = j.opts, h = Math.min(+j.opts.height || 4320, 4320);
  const tt = TT_RE.test(j.url), social = !!siteOf(j.url), clean = social || tt, safe = clean ? cleanTitle(j.title, '') : '';
  let tpl = (j.opts.template || '$title').slice(0, 120);
  if (clean) tpl = tpl.replace(/\$title/g, '\u0001');                       // keep the cleaned title out of the %-escaping below
  tpl = tpl.replace(/\$title/g, '%(title)s').replace(/\$author/g, clean ? '%(uploader).40s' : '%(uploader)s')
    .replace(/\$id/g, '%(id)s').replace(/\$date/g, '%(upload_date)s')
    .replace(/[\\/:*?"<>|]/g, '-').replace(/\.\./g, '');
  if (clean) tpl = tpl.replace(/\u0001/g, safe ? safe.replace(/%/g, '%%') : '%(id)s');
  const imgIdx = social ? (() => { try { return parseInt(new URL(j.url).searchParams.get('img_index'), 10) || 0; } catch { return 0; } })() : 0;
  const a = [...cookieArgs(j.url), ...(imgIdx ? ['--playlist-items', String(imgIdx)] : []), '--no-playlist', '--no-warnings', '--newline', '-N', '8',
    '--windows-filenames', '--trim-filenames', clean ? '100' : '150', '--embed-metadata', '-P', j.dir, '-o', `${tpl || '%(title)s'}.%(ext)s`,
    '--progress-template', 'download:PROG::%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(info.requested_formats.0.filesize,info.requested_formats.0.filesize_approx)s|%(info.requested_formats.1.filesize,info.requested_formats.1.filesize_approx)s|%(progress.filename)s',
    '--progress-template', 'postprocess:POST::%(progress.postprocessor)s|%(progress.status)s'];
  if (['mp4', 'mp3', 'm4a'].includes(container)) a.push('--embed-thumbnail', '--convert-thumbnails', 'jpg');
  if (kind === 'audio') { // best real audio stream; m4a/opus are saved untouched, mp3 is encoded at the source's own bitrate
    const k = Math.min(+j.opts.kbps || 0, 320);
    if (container === 'mp3') a.push('-f', 'ba/b', '-S', 'abr', '-x', '--audio-format', 'mp3', '--audio-quality', k > 0 ? k + 'K' : '0');
    else a.push('-f', (container === 'opus' ? 'ba[ext=webm]' : 'ba[ext=m4a]') + '/ba/b', '-S', 'abr', '-x', '--audio-format', container);
  }
  else {
    if (social) a.push('-S', 'res,vcodec:h264,acodec:aac');
    if (j.opts.fbFormat) { const id = j.opts.fbFormat; a.push('-f', `${id}+bestaudio/${id}/bestvideo+bestaudio/best`, '--merge-output-format', 'mp4'); } // Facebook: the exact quality that was tapped
    else a.push('-f', container === 'webm'
      ? `bv*[height<=${h}][ext=webm]+ba[ext=webm]/bv*[height<=${h}]+ba/b[height<=${h}]`
      : `bv*[height<=${h}][ext=mp4]+ba[ext=m4a]/bv*[height<=${h}]+ba/b[height<=${h}]` + (siteOf(j.url) ? '/bv*+ba/b' : ''),
      '--merge-output-format', container === 'webm' ? 'webm/mkv' : 'mp4');
    if (subs) a.push('--write-subs', '--sub-langs', 'en.*,en', '--embed-subs');
  }
  return a;
}

// Stop a download completely. On Windows yt-dlp.exe starts a child process, so the whole tree has to be ended.
function killTree(p) {
  if (!p || !p.pid) return;
  if (process.platform === 'win32') { try { spawn('taskkill', ['/pid', String(p.pid), '/T', '/F'], { stdio: 'ignore', windowsHide: true }); } catch { try { p.kill(); } catch {} } }
  else { try { p.kill('SIGTERM'); } catch {} }
}
// Called once a paused download has really stopped. The partial files stay in j.dir so Resume continues where it left off.
function afterPause(j) {
  j.stopping = false; j.proc = null; j.ctl = null;
  if (j.resumeQueued) { j.resumeQueued = false; j.status = 'queued'; }
  push(j); next();
}

async function startDirect(j) { // plain HTTP download (TikTok CDN links); pausable (resumes with an HTTP Range request)
  active++; j.status = 'downloading'; Object.assign(j, { phase: 'prepare', stage: 'Connecting to the server', speed: '', eta: '' }); push(j);
  let ok = false, out = null;
  try {
    fs.mkdirSync(j.dir, { recursive: true });
    j.ctl = new AbortController();
    const have = j.outPath && fs.existsSync(j.outPath) ? fs.statSync(j.outPath).size : 0;
    const headers = { 'User-Agent': UA, Referer: 'https://www.tiktok.com/' }; if (have) headers.Range = `bytes=${have}-`;
    const urls = j.direct.urls || [j.direct.url]; let r = null;
    for (let i = have ? (j.urlIdx || 0) : 0; i < urls.length; i++) { // 403 / error on one copy: try the next copy (never mix copies when resuming)
      r = await fetch(urls[i], { signal: j.ctl.signal, headers });
      if (r.ok || r.status === 416 || have) { j.urlIdx = i; break; }
      if (r.body && r.body.cancel) r.body.cancel().catch(() => {});
    }
    if (r.status === 416 && have) ok = true; // already complete
    else {
      if (!r.ok) throw new Error('Download server returned HTTP ' + r.status);
      const resumed = have > 0 && r.status === 206, clen = +r.headers.get('content-length') || 0;
      const total = resumed ? have + clen : clen, ext = 'mp4';
      if (!j.outPath) {
        const m = { title: j.title, author: j.direct.author, id: j.direct.id, date: j.direct.date };
        const name = (j.opts.template || '$title').replace(/\$(title|author|id|date)/g, (_, k) => m[k] || '')
          .replace(/[\\/:*?"<>|\r\n]/g, '-').replace(/\.\./g, '').replace(/\s+/g, ' ').trim().slice(0, 120) || 'tiktok-' + m.id;
        j.baseName = name;
        j.outPath = path.join(j.dir, j.opts.kind === 'audio' ? 'source.tmp.mp4' : name + '.' + ext); // audio: the video is only a temporary source
      }
      out = fs.createWriteStream(j.outPath, { flags: resumed ? 'a' : 'w' });
      let got = resumed ? have : 0, last = 0; const t0 = Date.now(), got0 = got;
      for await (const c of r.body) {
        if (!out.write(c)) await new Promise(f => out.once('drain', f));
        got += c.length;
        const now = Date.now();
        if (now - last > 250) {
          last = now; const sp = (got - got0) / ((now - t0) / 1000 || 1);
          const scale = j.opts.ttMix ? 72 : 100;
          Object.assign(j, { phase: 'download', stage: '', total, bytes: got, pct: total ? got / total * scale : 0, speed: (sp / 1e6).toFixed(1) + 'MB/s', eta: total && sp ? Math.round((total - got) / sp) + 's' : '' });
          push(j);
        }
      }
      ok = true;
    }
  } catch (e) { if (j.status !== 'canceled' && j.status !== 'paused') { j.status = 'error'; j.error = e.message; } }
  if (out) await new Promise(f => out.end(f)); // flush what was written so far
  active--;
  if (j.status === 'paused' && !ok) { j.speed = ''; j.eta = ''; return afterPause(j); }
  if (j.status === 'paused') { j.status = 'downloading'; j.resumeQueued = false; j.stopping = false; } // finished just before the pause landed
  if (ok && j.opts.ttMix && j.status === 'downloading') {
    j.converting = true;
    if (!(await mergeTikTokAudio(j))) { j.status = 'error'; ok = false; }
    j.converting = false;
  }
  if (ok && j.opts.kind === 'audio' && j.status === 'downloading') { // take the real audio track out of the downloaded video
    j.converting = true; // extractAudio reports its own real progress
    if (!(await extractAudio(j))) { j.status = 'error'; ok = false; }
    j.converting = false;
  }
  if (ok && finalize(j)) { j.status = 'done'; j.pct = 100; }
  else { if (ok) j.status = 'error'; try { fs.rmSync(j.dir, { recursive: true, force: true }); } catch {} }
  j.finishedAt = Date.now(); if (isFinished(j)) saveHistory();
  push(j); next();
}

// ---------- TikTok "Full mix" audio: yt-dlp downloads TikTok's own H.264 copy, FFmpeg takes the audio track out ----------
// Ported from TikTokAudioDownloader. TikTok's own formats (h264_*) are tried one by one, because one of them can answer 403 while the next works.
const ttFmtCache = new Map();
function ttFormatsCached(url) {
  let e = ttFmtCache.get(url);
  if (!e || Date.now() - e.t > 10 * 60 * 1000) {
    e = { t: Date.now(), p: ttH264Formats(url) }; ttFmtCache.set(url, e);
    e.p.then(r => { if (!r.length) ttFmtCache.delete(url); }); // an empty answer is not remembered
  }
  return e.p;
}
async function ttH264Formats(url) {
  const lines = [];
  try { await run(['--no-check-certificates', '--no-playlist', '--no-warnings', '-F', url], l => lines.push(l)); } catch { return []; }
  const ids = [];
  for (const l of lines) { const m = /^(\S+)\s+mp4\s+/.exec(l.trim()); if (m && /^h264_/i.test(m[1])) ids.push(m[1]); }
  return [...new Set(ids)];
}
function ttFetchVideo(j, format, out, progressRange = { start: 0, scale: 100 }) { // one yt-dlp attempt -> { code, err }
  return new Promise(res => {
    const p = spawn(YT, ['--no-check-certificates', '--no-playlist', '--no-warnings', '--newline', '--retries', '2', '--fragment-retries', '2', '-f', format, '-o', out,
      '--progress-template', 'download:PROG::%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s', j.url]);
    j.proc = p; let err = '', buf = '';
    p.stdout.on('data', d => {
      const ls = (buf + d).split(/\r?\n/); buf = ls.pop();
      for (const l of ls) if (l.startsWith('PROG::')) { const [pc, sp, et] = l.slice(6).split('|').map(x => x.trim()); Object.assign(j, { phase: 'download', stage: '', pct: progressRange.start + (parseFloat(pc) || 0) * progressRange.scale / 100, speed: sp, eta: et }); pushP(j); }
    });
    p.stderr.on('data', d => err += d);
    p.on('error', () => res({ code: -1, err: 'yt-dlp not found. Install it (see README).' }));
    p.on('close', code => res({ code, err }));
  });
}
async function mergeTikTokAudio(j) {
  const source = j.outPath, audioTemplate = path.join(j.dir, 'audio.%(ext)s');
  Object.assign(j, { phase: 'download', stage: 'Downloading high-quality audio', pct: 72, speed: '', eta: '' }); push(j);
  const result = await ttFetchVideo(j, 'bestaudio[ext=m4a]/bestaudio', audioTemplate, { start: 72, scale: 15 });
  if (j.status === 'paused' || j.status === 'canceled') return false;
  const audio = fs.readdirSync(j.dir).map(name => path.join(j.dir, name))
    .find(file => /^audio\./i.test(path.basename(file)) && !/\.(part|ytdl)$/i.test(file));
  if (result.code !== 0 || !audio) {
    j.error = result.err.split(/\r?\n/).filter(Boolean).pop() || 'Could not download TikTok audio with yt-dlp.';
    return false;
  }
  const output = path.join(j.dir, 'high-quality.mp4');
  const duration = probe(source).dur;
  Object.assign(j, { phase: 'merge', stage: 'Merging HD video and high-quality audio', pct: 88, speed: '', eta: '', measured: duration > 0 }); push(j);
  const code = await ffmpegRun(
    ['-i', source, '-i', audio, '-map', '0:v:0', '-map', '1:a:0', '-c:v', 'copy', '-c:a', 'aac', '-b:a', '256k', '-movflags', '+faststart', output],
    duration,
    (pc, speed, time) => {
      Object.assign(j, {
        pct: 88 + pc * 0.09,
        speed: speed ? speed.toFixed(1) + 'x' : '',
        eta: speed && duration ? Math.max(0, Math.round((duration - time) / speed)) + 's' : ''
      });
      pushP(j);
    }
  );
  if (code !== 0 || !fs.existsSync(output)) {
    j.error = 'FFmpeg could not merge the HD video and high-quality audio.';
    return false;
  }
  try {
    fs.rmSync(source, { force: true });
    fs.rmSync(audio, { force: true });
    fs.renameSync(output, source);
  } catch {
    j.error = 'FFmpeg merged the streams, but the result could not be saved.';
    return false;
  }
  j.pct = 97;
  push(j);
  return true;
}
async function startTikTokFull(j) {
  active++; j.status = 'downloading'; push(j);
  let ok = false, fallback = false;
  const src = path.join(j.dir, 'source.tmp.mp4');
  const clearSrc = () => { try { for (const f of fs.readdirSync(j.dir)) if (f.startsWith('source.tmp')) fs.rmSync(path.join(j.dir, f), { force: true }); } catch {} };
  const stopped = () => j.status === 'paused' || j.status === 'canceled';
  try {
    fs.mkdirSync(j.dir, { recursive: true });
    if (!stopped()) {
      // 1st try: "the best H.264 copy TikTok offers right now" (it does not depend on format names that can change between the list and the download).
      // If that fails: the exact names from the list one by one (one copy can answer 403 while the next works), then TikTok's generic MP4, then anything.
      const candidates = ['b[format_id^=h264]']; let extended = false, last = '';
      for (let i = 0; i < candidates.length && !ok && !stopped(); i++) {
        Object.assign(j, { phase: 'prepare', stage: i ? `Connecting to TikTok (${i + 1}/${candidates.length})` : 'Connecting to TikTok', pct: 0, speed: '', eta: '' }); push(j);
        const r = await ttFetchVideo(j, candidates[i], src);
        if (stopped()) break; // paused or canceled: the partial file is kept for Resume, or removed on cancel below
        if (r.code === 0 && fs.existsSync(src)) ok = true;
        else {
          last = r.err || last; clearSrc(); // never let a half-finished file of one format leak into the next try
          if (!extended) { // only now read the format list (it takes a few seconds)
            extended = true; Object.assign(j, { phase: 'prepare', stage: 'Reading the TikTok formats', pct: 0 }); push(j);
            const formats = await ttFormatsCached(j.url);
            candidates.push(...formats.filter(f => !candidates.includes(f)), 'download', 'b');
          }
        }
      }
      if (!ok && !stopped() && j.fbDirect) fallback = true; // not an error: the TikWM copy has the same sound
      else if (!ok && !stopped()) {
        const tail = last.split(/\r?\n/).filter(Boolean).pop() || '';
        throw new Error(/not found/i.test(tail) ? tail : /403|forbidden/i.test(last) ? 'TikTok blocked every available video format. Try again in a moment, or update yt-dlp: winget upgrade yt-dlp.yt-dlp'
          : 'Could not download TikTok\'s own copy of this video.' + (tail ? ' ' + tail.replace(/^ERROR:\s*/, '').slice(0, 140) : '') + (/not available/i.test(tail) ? ' Updating yt-dlp usually fixes this: winget upgrade yt-dlp.yt-dlp' : ''));
      }
    }
  } catch (e) { if (!stopped()) { j.status = 'error'; j.error = e.message; } }
  active--; j.proc = null;
  if (fallback && j.status === 'downloading') { // yt-dlp could not get TikTok's own copy: take the TikWM copy of the same video instead and carry on
    Object.assign(j, { direct: j.fbDirect, fbDirect: null, outPath: null, urlIdx: 0, phase: 'prepare', stage: 'Connecting to TikWM', note: "TikTok blocked its own copy, so the TikWM copy is used", pct: 0, speed: '', eta: '' });
    j.opts = { ...j.opts, ttFull: false }; push(j);
    return startDirect(j);
  }
  if (j.status === 'paused' && !ok) { j.speed = ''; j.eta = ''; return afterPause(j); }
  if (j.status === 'paused') { j.status = 'downloading'; j.resumeQueued = false; j.stopping = false; } // finished just before the pause landed
  if (ok && j.status === 'downloading') {
    j.outPath = src; j.baseName = cleanTitle(j.title, 'tiktok-' + (j.opts.vid || '')) || 'tiktok-audio';
    j.converting = true; // extractAudio reports its own real progress
    if (!(await extractAudio(j))) j.status = 'error', ok = false;
    j.converting = false;
  }
  if (ok && j.status === 'downloading' && finalize(j)) { j.status = 'done'; j.pct = 100; }
  else { if (ok && j.status === 'downloading') j.status = 'error'; try { fs.rmSync(j.dir, { recursive: true, force: true }); } catch {} }
  j.speed = ''; j.eta = '';
  j.finishedAt = Date.now(); if (isFinished(j)) saveHistory();
  push(j); next();
}

function finalize(j) {
  try {
    const fl = fs.readdirSync(j.dir).filter(f => !/\.(jpe?g|png|webp|vtt|srt|part|ytdl)$/i.test(f))
      .map(f => ({ f, s: fs.statSync(path.join(j.dir, f)).size })).sort((a, b) => b.s - a.s);
    if (!fl.length) throw 0;
    const name = fl[0].f, ext = path.extname(name); let dest = path.join(DIR, name), n = 1;
    while (fs.existsSync(dest)) dest = path.join(DIR, `${path.basename(name, ext)} (${n++})${ext}`);
    fs.renameSync(path.join(j.dir, name), dest); j.file = dest;
    fs.rmSync(j.dir, { recursive: true, force: true }); return true;
  } catch { j.error = 'Downloaded, but the output file was not found.'; return false; }
}

// ---------- make sure Facebook/Instagram video really plays ----------
// Facebook/Instagram often serve AV1/VP9/HEVC video that Windows players cannot show (you hear sound and see only the cover picture).
const FFMPEG = process.env.FFMPEG || 'ffmpeg';
function probe(file) { // reads the streams with `ffmpeg -i` (no ffprobe needed)
  const r = spawnSync(FFMPEG, ['-hide_banner', '-i', file], { encoding: 'utf8', timeout: 30000 }), out = String(r.stderr || '');
  const v = [];
  for (const m of out.matchAll(/Stream #0:(\d+)[^\n]*?: Video: (\w+)[^\n]*/g)) if (!/attached pic/i.test(m[0])) v.push({ idx: +m[1], codec: m[2].toLowerCase() });
  const d = /Duration: (\d+):(\d+):(\d+(?:\.\d+)?)/.exec(out);
  return { ok: !r.error && /Input #0/.test(out), v, dur: d ? (+d[1]) * 3600 + (+d[2]) * 60 + parseFloat(d[3]) : 0 };
}
// Runs FFmpeg and reports its REAL progress (seconds processed out of the video's length) while it works. Resolves with FFmpeg's exit code.
function ffmpegRun(args, durSec, onProgress) {
  return new Promise(res => {
    const c = spawn(FFMPEG, ['-y', '-hide_banner', '-loglevel', 'error', '-nostats', '-progress', 'pipe:1', ...args]);
    let buf = '', last = 0;
    c.stdout.on('data', d => {
      const ls = (buf + d).split(/\r?\n/); buf = ls.pop();
      let t = null, sp = null;
      for (const l of ls) { const m = /^out_time_(?:us|ms)=(\d+)/.exec(l); if (m) t = +m[1] / 1e6; const q = /^speed=\s*([\d.]+)x/.exec(l); if (q) sp = +q[1]; }
      if (t !== null && durSec > 0 && onProgress) { const now = Date.now(); if (now - last >= 200) { last = now; onProgress(Math.min(99.9, t / durSec * 100), sp, t); } }
    });
    c.stderr.on('data', () => {});
    c.on('error', () => res(1)); c.on('close', res);
  });
}
// ---------- real audio info: always read from the actual stream with FFmpeg, never guessed ----------
const STD_KBPS = [64, 96, 112, 128, 160, 192, 224, 256, 320];
const snapKbps = k => k > 0 ? STD_KBPS.reduce((b, x) => Math.abs(x - k) < Math.abs(b - k) ? x : b) : 0;
const TT_HEADERS = 'Referer: https://www.tiktok.com/\r\n';
const audioLabel = (c, p, native) => String(c).toUpperCase() + (p && p.kbps ? ` \u00b7 ${p.exact === false ? '~' : ''}${p.kbps} kbps` : '') + (native ? ' (original)' : '');
function probeAudio(src, headers) { // -> { codec, kbps, exact } or null (no audio / cannot read)
  return new Promise(res => {
    const a = ['-hide_banner']; if (headers) a.push('-user_agent', UA, '-headers', headers);
    const p = spawn(FFMPEG, [...a, '-i', src]); let out = '', done = false;
    const fin = v => { if (!done) { done = true; clearTimeout(t); res(v); } };
    const t = setTimeout(() => { try { p.kill(); } catch {} fin(null); }, 20000);
    p.stderr.on('data', d => out += d); p.on('error', () => fin(null));
    p.on('close', () => {
      const m = /Stream #\d+:\d+[^\n]*?: Audio: (\w+)[^\n]*/.exec(out); if (!m) return fin(null);
      const k = /(\d+) kb\/s/.exec(m[0]); let kbps = k ? +k[1] : 0, exact = !!k;
      const hasVideo = /Stream #\d+:\d+[^\n]*: Video:/.test(out.split('\n').filter(l => !/attached pic/i.test(l)).join('\n'));
      if (!kbps && !hasVideo) { const g = /bitrate: (\d+) kb\/s/.exec(out); if (g) kbps = +g[1]; } // audio-only file: overall bitrate = audio bitrate (average)
      fin({ codec: m[1].toLowerCase(), kbps, exact });
    });
  });
}
// TikTok audio: the video file is downloaded, then its own audio track is taken out. m4a = untouched copy of the AAC track (no re-encode).
// mp3 = re-encoded at the same bitrate as the source (so a 128 kbps source gives a real 128 kbps MP3, not a fake 320).
async function extractAudio(j) {
  const src = j.outPath, info = await probeAudio(src);
  if (!info) { j.error = 'That video has no audio track.'; return false; }
  const want = j.opts.container === 'mp3' ? 'mp3' : 'm4a', out = path.join(j.dir, (j.baseName || 'audio') + '.' + want);
  const mp3k = +j.opts.kbps > 0 ? Math.min(320, +j.opts.kbps) : (snapKbps(info.kbps) || 128); // the bitrate that was picked in the list
  const enc = want === 'mp3' ? ['-c:a', 'libmp3lame', '-b:a', mp3k + 'k', '-id3v2_version', '3']
    : info.codec === 'aac' ? ['-c:a', 'copy', '-movflags', '+faststart'] : ['-c:a', 'aac', '-b:a', (info.kbps || 128) + 'k', '-movflags', '+faststart'];
  let cover = null;
  if (j.thumb && /^https?:/.test(j.thumb)) { // best effort cover picture
    try { const r = await fetch(j.thumb, { headers: { 'User-Agent': UA, Referer: 'https://www.tiktok.com/' }, signal: AbortSignal.timeout(10000) });
      if (r.ok) { cover = path.join(j.dir, 'cover.img'); fs.writeFileSync(cover, Buffer.from(await r.arrayBuffer())); } } catch { cover = null; }
  }
  const meta = ['-metadata', 'title=' + (j.title || ''), '-metadata', 'artist=' + ((j.direct && j.direct.author) || j.opts.author || '')];
  const dur = probe(src).dur;
  Object.assign(j, { phase: 'extract', stage: want === 'mp3' ? 'Converting to MP3' : 'Extracting audio', pct: 0, speed: '', eta: '', measured: dur > 0 }); push(j);
  const go = c => ffmpegRun(['-i', src, ...(c ? ['-i', c] : []), '-map', '0:a:0', ...(c ? ['-map', '1:0', '-c:v', 'mjpeg', '-disposition:v:0', 'attached_pic'] : []), ...enc, ...meta, out], dur,
    (pc, sp, t) => { Object.assign(j, { pct: pc, speed: sp ? sp.toFixed(1) + 'x' : '', eta: sp ? Math.max(0, Math.round((dur - t) / sp)) + 's' : '' }); pushP(j); });
  let code = await go(cover);
  if ((code !== 0 || !fs.existsSync(out)) && cover) { try { fs.rmSync(out, { force: true }); } catch {} code = await go(null); } // cover picture failed: save without it
  if (code !== 0 || !fs.existsSync(out)) { j.error = 'FFmpeg could not extract the audio.'; return false; }
  const real = await probeAudio(out); // what the saved file REALLY is
  j.real = audioLabel(want, real, false);
  try { fs.rmSync(src, { force: true }); if (cover) fs.rmSync(cover, { force: true }); } catch {}
  return true;
}

async function ensurePlayable(j) {
  const fl = fs.readdirSync(j.dir).filter(f => !/\.(jpe?g|png|webp|vtt|srt|part|ytdl)$/i.test(f))
    .map(f => ({ f, s: fs.statSync(path.join(j.dir, f)).size })).sort((a, b) => b.s - a.s);
  if (!fl.length) return true;
  const file = path.join(j.dir, fl[0].f), p = probe(file);
  if (!p.ok) return true; // cannot inspect: keep the file as it is
  if (!p.v.length) { j.error = 'That link only gave sound and a picture, no video stream. Try another link, or log in (see README).'; return false; }
  if (p.v[0].codec === 'h264') return true;
  j.converting = true; Object.assign(j, { phase: 'convert', stage: 'Converting to MP4 (H.264)', pct: 0, speed: '', eta: '', measured: p.dur > 0 }); push(j);
  const out = path.join(j.dir, 'converted.mp4');
  const code = await ffmpegRun(['-i', file, '-map', '0:' + p.v[0].idx, '-map', '0:a:0?',
    '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '20', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart', out], p.dur,
    (pc, sp, t) => { Object.assign(j, { pct: pc, speed: sp ? sp.toFixed(1) + 'x' : '', eta: sp ? Math.max(0, Math.round((p.dur - t) / sp)) + 's' : '' }); pushP(j); });
  if (code !== 0 || !fs.existsSync(out)) { j.error = 'The video is in a format Windows cannot play and FFmpeg could not convert it.'; return false; }
  const final = path.join(j.dir, path.basename(file, path.extname(file)) + '.mp4');
  fs.rmSync(file, { force: true }); fs.renameSync(out, final); return true;
}

function start(j) {
  if (j.opts.ttFull) return startTikTokFull(j);
  if (j.direct) return startDirect(j);
  active++; j.status = 'downloading'; Object.assign(j, { phase: 'prepare', stage: 'Preparing the download', speed: '', eta: '' }); push(j);
  let done = false, err = '', buf = '';
  const end = async code => {
    if (done) return; done = true;
    if (j.status === 'paused' && code !== 0) { active--; j.speed = ''; j.eta = ''; return afterPause(j); } // paused: keep the partial files
    if (j.status === 'paused') { j.status = 'downloading'; j.resumeQueued = false; j.stopping = false; } // finished just before the pause landed
    if (code === 0 && j.status !== 'canceled' && j.opts.kind !== 'audio' && siteOf(j.url)) {
      try { if (!(await ensurePlayable(j))) code = 'unplayable'; } catch (e) { console.log('!! playable check failed:', e.message); }
    }
    active--;
    if (j.status !== 'canceled') {
      if (code === 0 && finalize(j)) {
        j.status = 'done'; j.pct = 100;
        if (j.opts.kind === 'audio') { try { j.real = audioLabel(path.extname(j.file).slice(1), await probeAudio(j.file), false); } catch {} } // the real result, read from the saved file
      }
      else if (code === 0) { j.status = 'error'; }
      else if (code === 'unplayable') { j.status = 'error'; }
      else { j.status = 'error'; j.error = friendly(err.split('\n').filter(x => /ERROR/.test(x)).pop() || 'Download failed.', j.url); }
    }
    if (j.status !== 'done') { try { fs.rmSync(j.dir, { recursive: true, force: true }); } catch {} }
    j.finishedAt = Date.now(); if (isFinished(j)) saveHistory();
    push(j); next();
  };
  const launch = () => {
    j.proc = spawn(YT, [...buildArgs(j), j.url]);
    wire();
  };
  const wire = () => {
  j.proc.stdout.on('data', d => {
    const ls = (buf + d).split(/\r?\n/); buf = ls.pop();
    for (const l of ls) {
      if (l.startsWith('PROG::')) {
        const [p, s, e, got, tot, est, f0, f1, ...nm] = l.slice(6).split('|').map(x => x.trim());
        const t = j._trk || (j._trk = makeTracker(+(j.opts && j.opts.size) || 0));
        Object.assign(j, { phase: 'download', stage: '', pct: t({ pct: p, got, tot: tot !== 'NA' ? tot : est, f0, f1, name: nm.join('|') }), speed: s, eta: e }); pushP(j);
      } else if (l.startsWith('POST::')) { // yt-dlp tells which finishing step it starts (joining video + audio, converting audio, adding the picture ...)
        const [name, st] = l.slice(6).split('|').map(x => x.trim());
        if (/^(started|processing)$/i.test(st)) { const m = PP[name] || ['process', 'Finishing']; Object.assign(j, { phase: m[0], stage: m[1], pct: Math.max(j.pct || 0, 100), speed: '', eta: '', measured: false }); push(j); }
      }
    }
  });
  j.proc.stderr.on('data', d => err += d);
  j.proc.on('error', e => { err = 'ERROR ' + e.message; end(1); });
  j.proc.on('close', end);
  };
  launch();
}
const PP = { // yt-dlp's finishing steps -> [phase, what the person reads]
  Merger: ['merge', 'Joining video and audio'], ExtractAudio: ['extract', 'Converting the audio'], FFmpegExtractAudio: ['extract', 'Converting the audio'],
  EmbedThumbnail: ['process', 'Adding the cover picture'], FFmpegThumbnailsConvertor: ['process', 'Preparing the cover picture'],
  FFmpegMetadata: ['process', 'Adding the details'], FFmpegEmbedSubtitle: ['process', 'Adding the subtitles'], MoveFiles: ['process', 'Saving the file'],
  FFmpegVideoConvertor: ['convert', 'Converting the video'], FFmpegVideoRemuxer: ['process', 'Finishing the video']
};
function next() { for (const j of jobs.values()) if (j.status === 'queued' && active < MAX) start(j); }

app.post('/api/download', (req, res) => {
  const { url, title, thumb, opts = {} } = req.body || {};
  if (!isUrl(String(url))) return res.status(400).json({ error: 'Invalid URL' });
  if (!['mp4', 'webm', 'mp3', 'm4a', 'opus'].includes(opts.container)) return res.status(400).json({ error: 'Invalid format' });
  if (opts.ttFull && opts.container !== 'mp3') return res.status(400).json({ error: 'Invalid format' });
  const d = opts.dl && direct.get(opts.dl);
  if (opts.dl && !d) return res.status(400).json({ error: 'That link expired. Paste the TikTok URL again.' });
  const fb = opts.ttFull === true && opts.fbDl ? direct.get(String(opts.fbDl)) || null : null; // TikWM copy to fall back on if yt-dlp cannot get TikTok's own copy
  const j = { direct: d || null, fbDirect: fb, id: crypto.randomUUID(), createdAt: Date.now(), url, title, thumb, opts: { ...opts, fbFormat: siteOf(String(url)) === 'facebook' && /^[\w.-]{1,64}$/.test(String(opts.fbFormat || '')) ? String(opts.fbFormat) : '', ttFull: opts.ttFull === true && opts.kind === 'audio' && TT_RE.test(String(url)), ttMix: opts.ttMix === true && opts.kind !== 'audio' && TT_RE.test(String(url)), author: String(opts.author || '').slice(0, 80), vid: String(opts.vid || '').replace(/[^\w-]/g, '').slice(0, 40), kind: opts.kind === 'audio' ? 'audio' : 'video', kbps: Math.max(0, Math.min(320, Math.round(+opts.kbps) || 0)) }, status: 'queued', pct: 0 };
  j.dir = path.join(DIR, '.tmp-' + j.id.slice(0, 8));
  jobs.set(j.id, j); push(j); next(); res.json(pub(j));
});
// Remove finished items from the list (the downloaded file itself is NOT deleted)
const drop = j => { jobs.delete(j.id); push({ id: j.id, status: 'removed' }); };
app.get('/api/jobs/:id', (req, res) => {
  const j = jobs.get(req.params.id);
  if (!j) return res.status(404).json({ error: 'Download job not found.' });
  res.json(pub(j));
});
app.delete('/api/jobs', (req, res) => { // "Clear finished"
  for (const j of [...jobs.values()]) if (isFinished(j)) drop(j);
  saveHistory(); res.sendStatus(204);
});
app.delete('/api/jobs/:id', (req, res) => {
  const j = jobs.get(req.params.id); if (!j) return res.sendStatus(404);
  if (isFinished(j)) { drop(j); saveHistory(); }
  else if ((j.proc || j.ctl) && j.status === 'downloading') { j.status = 'canceled'; killTree(j.proc); if (j.ctl) j.ctl.abort(); }
  else if (j.status === 'paused') { j.status = 'canceled'; j.resumeQueued = false; if (!j.stopping) { try { fs.rmSync(j.dir, { recursive: true, force: true }); } catch {} } push(j); }
  else if (j.status === 'queued') { j.status = 'canceled'; push(j); }
  res.sendStatus(204);
});
app.post('/api/pause/:id', (req, res) => {
  const j = jobs.get(req.params.id); if (!j) return res.sendStatus(404);
  if (j.status === 'queued') { j.status = 'paused'; push(j); return res.sendStatus(204); }
  if (j.status !== 'downloading') return res.sendStatus(409);
  if (j.converting) return res.status(409).json({ error: 'Almost done, just converting. Cannot pause now.' });
  j.status = 'paused'; j.stopping = true; j.speed = ''; j.eta = ''; push(j);
  killTree(j.proc); if (j.ctl) j.ctl.abort();
  res.sendStatus(204);
});
app.post('/api/resume/:id', (req, res) => {
  const j = jobs.get(req.params.id); if (!j) return res.sendStatus(404);
  if (j.status !== 'paused') return res.sendStatus(409);
  if (j.stopping) j.resumeQueued = true; // still shutting down: resume the moment it has stopped
  else { j.status = 'queued'; push(j); next(); }
  res.sendStatus(204);
});
// The page starts this URL as a normal browser download the moment Download is tapped. The answer (and so the browser's own
// download entry) starts at once; the file bytes follow as soon as the server has finished preparing it.
const MIME = { mp4: 'video/mp4', webm: 'video/webm', mp3: 'audio/mpeg', m4a: 'audio/mp4', opus: 'audio/ogg' };
function cancelJob(j) { // same as the old Cancel button: stop a download that nobody is waiting for any more
  if (isFinished(j) || j.status === 'canceled') return;
  if ((j.proc || j.ctl) && j.status === 'downloading') { j.status = 'canceled'; killTree(j.proc); if (j.ctl) j.ctl.abort(); }
  else if (j.status === 'paused') { j.status = 'canceled'; j.resumeQueued = false; if (!j.stopping) { try { fs.rmSync(j.dir, { recursive: true, force: true }); } catch {} } push(j); }
  else if (j.status === 'queued') { j.status = 'canceled'; push(j); }
}
app.get('/api/file/:id', (req, res) => {
  const j = jobs.get(req.params.id);
  if (!j) return res.status(404).send('File not found');
  const fileOf = () => { const f = j.file && path.resolve(j.file), r = f && path.relative(DIR, f); return f && !r.startsWith('..') && !path.isAbsolute(r) && fs.existsSync(f) ? f : null; };
  if (j.status === 'done') { const f = fileOf(); return f ? res.download(f) : res.status(404).send('File not found'); }
  if (isFinished(j) || j.status === 'canceled') return res.status(404).send('File not found');
  const ext = String((j.opts && j.opts.container) || 'mp4').replace(/[^\w]/g, '');
  const base = String(j.title || 'download').replace(/[\\/:*?"<>|\u0000-\u001f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 120) || 'download', name = base + '.' + ext;
  res.status(200).set({
    'Content-Type': MIME[ext] || 'application/octet-stream',
    'Content-Disposition': `attachment; filename="${name.replace(/[^\x20-\x7e]/g, '_')}"; filename*=UTF-8''${encodeURIComponent(name)}`,
    'Cache-Control': 'no-store', 'X-Accel-Buffering': 'no'
  });
  res.flushHeaders();
  const t = setInterval(() => {
    if (j.status === 'done') {
      clearInterval(t); const f = fileOf(); if (!f) return res.destroy();
      const rs = fs.createReadStream(f); rs.on('error', () => res.destroy()); rs.pipe(res);
    } else if (!['queued', 'downloading', 'paused'].includes(j.status)) { clearInterval(t); res.destroy(); } // failed or canceled: the browser shows the download as failed
  }, 300);
  res.on('close', () => { clearInterval(t); if (!res.writableEnded) cancelJob(j); }); // the person cancelled in the browser: stop the work too
});
// The browser saves the file through its own download manager, so the copy on the server is only a short-lived hand-off.
// Files made by this version are removed FILE_TTL_MIN minutes after they finish (default 15). Older files in the download folder are never touched.
// Set KEEP_SERVER_COPY=1 to keep every file in the download folder.
const KEEP_COPY = /^(1|true|yes)$/i.test(process.env.KEEP_SERVER_COPY || '');
const FILE_TTL = Math.max(2, +process.env.FILE_TTL_MIN || 15) * 60000;
if (!KEEP_COPY) setInterval(() => {
  let n = 0;
  for (const j of [...jobs.values()]) {
    if (!j.createdAt || !isFinished(j) || Date.now() - (j.finishedAt || 0) < FILE_TTL) continue;
    try { const f = j.file && path.resolve(j.file), r = f && path.relative(DIR, f); if (f && !r.startsWith('..') && !path.isAbsolute(r)) fs.rmSync(f, { force: true }); } catch {}
    drop(j); n++;
  }
  if (n) saveHistory();
}, 60000).unref();
function osOpen(f, reveal) { // open the file, or show it selected in the file manager
  let c, a, o = { detached: true, stdio: 'ignore' };
  if (process.platform === 'win32') { c = 'explorer.exe'; a = reveal ? ['/select,"' + f + '"'] : [f]; if (reveal) o.windowsVerbatimArguments = true; }
  else if (process.platform === 'darwin') { c = 'open'; a = reveal ? ['-R', f] : [f]; }
  else { c = 'xdg-open'; a = [reveal ? path.dirname(f) : f]; }
  const p = spawn(c, a, o); p.on('error', () => {}); p.unref();
}
const finished = (req, res) => {
  const j = jobs.get(req.params.id), f = j && j.file && path.resolve(j.file), r = f && path.relative(DIR, f);
  if (!f || r.startsWith('..') || path.isAbsolute(r) || !fs.existsSync(f)) { res.status(404).json({ error: 'File not found' }); return null; }
  return f;
};
// open / reveal act on the machine running the server, so only allow them from that machine itself
const isLocal = req => /^(::1|127\.0\.0\.1|::ffff:127\.0\.0\.1)$/.test(req.socket.remoteAddress || '');
const local = (req, res, fn) => isLocal(req) ? fn() : res.status(403).json({ error: 'Use "Save to this device" from a phone or another computer.' });
// ---------- app updates ----------
// Set UPDATE_URL to a JSON file { "version": "1.1.0", "notes": "...", "url": "https://download-page" } or UPDATE_REPO=owner/repo (GitHub releases).
const VERSION = (() => { try { return require('./package.json').version; } catch { return '0.0.0'; } })();
const UPDATE_URL = process.env.UPDATE_URL || (process.env.UPDATE_REPO ? `https://api.github.com/repos/${process.env.UPDATE_REPO}/releases/latest` : '');
const vnum = v => String(v || '').replace(/^v/i, '').split(/[.-]/).map(n => parseInt(n, 10) || 0);
const isNewer = (a, b) => { const x = vnum(a), y = vnum(b); for (let i = 0; i < Math.max(x.length, y.length); i++) { const d = (x[i] || 0) - (y[i] || 0); if (d) return d > 0; } return false; };
let upCache = null;
app.get('/api/update', async (req, res) => {
  const base = { current: VERSION, latest: VERSION, available: false, configured: !!UPDATE_URL, error: false, notes: '', url: '' };
  if (!UPDATE_URL) return res.json(base);
  if (!req.query.force && upCache && Date.now() - upCache.t < 10 * 60 * 1000) return res.json(upCache.d);
  try {
    const r = await fetch(UPDATE_URL, { headers: { 'User-Agent': 'Naive', Accept: 'application/json' }, signal: AbortSignal.timeout(6000) });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const j = await r.json(), latest = String(j.version || j.tag_name || '').replace(/^v/i, '');
    if (!latest) throw new Error('bad update file');
    const url = String(j.url || j.html_url || '');
    const d = { ...base, latest, available: isNewer(latest, VERSION), notes: String(j.notes || j.body || '').slice(0, 400), url: /^https?:\/\//i.test(url) ? url : '' };
    upCache = { t: Date.now(), d }; res.json(d);
  } catch { res.json({ ...base, error: true }); }
});
// ---- Premium upgrade requests and feedback ----
// The pages post here; the details are checked, then handed to the owner's collector URL (UPGRADE_REQUEST_URL in .env; feedback may use its own
// FEEDBACK_REQUEST_URL). Those URLs never reach the browser, so a page cannot show or leak where messages are stored.
const REQUEST_URL = (process.env.UPGRADE_REQUEST_URL || '').trim();
const FEEDBACK_URL = (process.env.FEEDBACK_REQUEST_URL || '').trim() || REQUEST_URL;
const reqLog = new Map(); // key -> times of recent requests (simple spam brake)
setInterval(() => { const t = Date.now() - 600000; for (const [k, a] of reqLog) if (!a.some(x => x > t)) reqLog.delete(k); }, 600000).unref();
const tooMany = (key, max) => { const now = Date.now(), hits = (reqLog.get(key) || []).filter(t => now - t < 600000); if (hits.length >= max) { reqLog.set(key, hits); return true; } hits.push(now); reqLog.set(key, hits); return false; };
// text that starts with = + - @ would be read as a formula by a spreadsheet, so it gets a leading apostrophe
const safeCell = v => (/^[=+\-@\t\r]/.test(v) ? "'" + v : v);
const cleanText = (v, max, multi) => String(v ?? '').replace(multi ? /[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g : /[\u0000-\u001F]/g, '').replace(multi ? /[ \t]+/g : /\s+/g, ' ').trim().slice(0, max);
const waCell = (raw, digits) => "'" + (String(raw || '').trim().startsWith('+') ? '+' : '') + digits; // always text, so a leading 0 is kept
// Sends one row to a collector. Throws when it could not be stored.
async function deliver(url, f) {
  const body = new URLSearchParams({ name: safeCell(f.name), whatsapp: f.whatsapp, description: safeCell(f.description) });
  const sig = AbortSignal.timeout(20000);
  // The collector answers a POST with a redirect to its result page. The details are stored when the POST arrives, so a redirect already means "received";
  // the result page is then read only to catch an explicit failure message.
  let r = await fetch(url, { method: 'POST', redirect: 'manual', signal: sig, headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body });
  let text = '', status = r.status;
  const loc = r.headers.get('location');
  if (r.status >= 300 && r.status < 400 && loc) {
    try { const g = await fetch(new URL(loc, url), { signal: sig }); status = g.status; text = await g.text(); } catch { status = 200; } // stored already; the result page just could not be read
  } else if (r.ok) text = await r.text();
  // the result page carries its text escaped (\x20 for a space, etc.), so decode it before looking for words
  const plain = text.replace(/\\x([0-9a-f]{2})/gi, (m, h) => String.fromCharCode(parseInt(h, 16))).replace(/\\u([0-9a-f]{4})/gi, (m, h) => String.fromCharCode(parseInt(h, 16))).replace(/\s+/g, ' ');
  const failed = /submission failed|missing required|sheet not found|script function not found|accounts\.google\.com|sign in to continue|unable to open the file|page not found/i.exec(plain);
  if (failed || status >= 400) throw new Error('collector said: ' + (failed ? failed[0] : 'HTTP ' + status) + ' | ' + plain.replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').slice(0, 160));
}
app.post('/api/upgrade-request', async (req, res) => {
  const b = req.body && typeof req.body === 'object' ? req.body : {};
  if (b.website) return res.json({ ok: true }); // hidden field that only bots fill in: pretend it worked
  const name = cleanText(b.name, 80), digits = String(b.whatsapp ?? '').replace(/\D/g, ''), description = cleanText(b.description, 600, true) || 'No description';
  if (!name) return res.status(400).json({ ok: false, error: 'Please enter your name.' });
  if (digits.length < 10 || digits.length > 15) return res.status(400).json({ ok: false, error: 'Please enter a valid WhatsApp number (at least 10 digits).' });
  if (tooMany(req.ip, 10)) return res.status(429).json({ ok: false, error: 'Too many requests. Please try again a little later.' });
  if (!REQUEST_URL) { console.error('upgrade-request: UPGRADE_REQUEST_URL is not set'); return res.status(503).json({ ok: false }); }
  try { await deliver(REQUEST_URL, { name, whatsapp: waCell(b.whatsapp, digits), description }); res.json({ ok: true }); }
  catch (e) { console.error('upgrade-request failed:', e.message); res.status(502).json({ ok: false }); }
});
// Feedback: name and WhatsApp number are optional, the message is required. It is stored in the same list, marked "[Feedback]".
app.post('/api/feedback', async (req, res) => {
  const b = req.body && typeof req.body === 'object' ? req.body : {};
  if (b.website) return res.json({ ok: true });
  const name = cleanText(b.name, 80), digits = String(b.whatsapp ?? '').replace(/\D/g, ''), text = cleanText(b.feedback, 1000, true);
  if (!text) return res.status(400).json({ ok: false, error: 'Please write your feedback.' });
  if (digits && (digits.length < 10 || digits.length > 15)) return res.status(400).json({ ok: false, error: 'Please enter a valid WhatsApp number (at least 10 digits) or leave it empty.' });
  if (tooMany('fb:' + req.ip, 6)) return res.status(429).json({ ok: false, error: 'Too many messages. Please try again a little later.' });
  if (!FEEDBACK_URL) { console.error('feedback: neither FEEDBACK_REQUEST_URL nor UPGRADE_REQUEST_URL is set'); return res.status(503).json({ ok: false }); }
  try { await deliver(FEEDBACK_URL, { name: name || 'Not given', whatsapp: digits ? waCell(b.whatsapp, digits) : 'Not given', description: '[Feedback] ' + text }); res.json({ ok: true }); }
  catch (e) { console.error('feedback failed:', e.message); res.status(502).json({ ok: false }); }
});
require('./auth')(app); // sign in / sign up (see auth.js)
app.get('/api/info', (req, res) => res.json({ dir: DIR, local: isLocal(req) }));
app.post('/api/open/:id', (req, res) => local(req, res, () => { const f = finished(req, res); if (f) { osOpen(f, false); res.sendStatus(204); } }));
app.post('/api/reveal/:id', (req, res) => local(req, res, () => { const f = finished(req, res); if (f) { osOpen(f, true); res.sendStatus(204); } }));
app.get('/api/events', (req, res) => {
  res.set({ 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache', Connection: 'keep-alive' });
  res.flushHeaders(); jobs.forEach(j => res.write(`data:${JSON.stringify(pub(j))}\n\n`));
  clients.add(res); req.on('close', () => clients.delete(res));
});

// ---------- Speech to Text ----------
// English  -> ElevenLabs Scribe   (ELEVENLABS_API_KEY in .env)
// Urdu / Hindi / Arabic -> AssemblyAI (ASSEMBLYAI_API_KEY in .env)
// The keys stay here on the server; the browser never sees them.
// Flow: browser -> POST /api/transcribe?lang=ur (raw audio) -> { id }; then GET /api/transcribe/:id until it answers completed / error.
//
// How the chosen language is handled (the person picks English / Urdu / Hindi / Arabic in the app):
//  1. The audio is transcribed FORCED to the chosen language, so the text always comes out in the right language and script.
//  2. If the engine is confident in that transcript (>= STT_CONF_OK) it is returned right away. Accented speech, music in
//     the background etc. do not matter, and the language detector is never asked.
//  3. If confidence is low, AssemblyAI's language detector gives a second opinion (English, Urdu, Hindi, Arabic).
//     Only when it clearly names ANOTHER language do we answer "language does not match"; the person can then switch or
//     keep their choice (force=1 skips this check). Urdu <-> Hindi sound the same, so that pair is never flagged.
//  4. Every transcript must be mostly in the chosen language's script, so garbled text is never shown.
const AAI = 'https://api.assemblyai.com/v2', EL = 'https://api.elevenlabs.io/v1/speech-to-text', AAI_MAX = 200 * 1024 * 1024;
const EL_MODELS = [process.env.ELEVENLABS_STT_MODEL || 'scribe_v2', 'scribe_v1']; // the second is only tried if the first is rejected as unknown
const STT_LANGS = { en: 'English', ur: 'Urdu', hi: 'Hindi', ar: 'Arabic' };
const STT_CONF_OK = 0.75;   // transcript confidence at/above this is trusted without any language check
const STT_DET_MIN = 0.6;    // detector confidence needed to call a mismatch (0.85 for clips under 15 s: detection is weak there)
const STT_SCRIPT = { // [letters that must belong to the script, minimum share of all letters]
  en: [/[A-Za-z]/g, 0.7], ur: [/[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]/g, 0.6],
  ar: [/[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]/g, 0.6], hi: [/[\u0900-\u097F]/g, 0.4]
};
const stt = new Map();     // public id -> { lang, engine, audio, aaiId, el, stage, skip, forced, busy, final, at }
const audios = new Map();  // uploaded recordings kept in a temp file for ~2 h (re-use for another language / retry)
const dropAudio = (k, a) => { audios.delete(k); fs.promises.unlink(a.path).catch(() => {}); };
setInterval(() => {
  const old = Date.now() - 2 * 3600e3;
  for (const [k, v] of stt) if (v.at < old) stt.delete(k);
  for (const [k, a] of audios) if (a.at < old) dropAudio(k, a);
}, 600e3).unref();

const aaiKey = () => (process.env.ASSEMBLYAI_API_KEY || '').trim();
const elKey = () => (process.env.ELEVENLABS_API_KEY || '').trim();
const NOKEY = /^YOUR_/i;
const aaiJson = async r => { const j = await r.json().catch(() => ({})); if (!r.ok) throw new Error(j.error || 'AssemblyAI request failed (HTTP ' + r.status + ').'); return j; };
const aaiPost = (key, body) => fetch(AAI + '/transcript', { method: 'POST', headers: { authorization: key, 'content-type': 'application/json' }, body: JSON.stringify(body) }).then(aaiJson);
const baseLang = c => String(c || '').toLowerCase().split(/[-_]/)[0];
const scriptOk = (text, lang) => {
  const letters = (text.match(/\p{L}/gu) || []).length; if (!letters) return false;
  const [re, min] = STT_SCRIPT[lang]; return (text.match(re) || []).length / letters >= min;
};

// AssemblyAI needs the audio at its own URL: upload once, remember the link
async function aaiUrl(key, audio) {
  if (audio.aaiUrl) return audio.aaiUrl;
  audio.aaiP = audio.aaiP || (async () => {
    const buf = await fs.promises.readFile(audio.path);
    const up = await aaiJson(await fetch(AAI + '/upload', { method: 'POST', headers: { authorization: key, 'content-type': 'application/octet-stream' }, body: buf }));
    if (!up.upload_url) throw new Error('AssemblyAI audio upload failed.');
    return (audio.aaiUrl = up.upload_url);
  })();
  try { return await audio.aaiP; } finally { if (!audio.aaiUrl) audio.aaiP = null; }
}
// transcribe in exactly the chosen language (Universal-2 covers Urdu/Hindi/Arabic)
const startForced = (key, url, lang) => aaiPost(key, { audio_url: url, language_code: lang, speech_models: ['universal-2'] });
// second opinion: which of the four languages does AssemblyAI think is spoken?
const startDetect = (key, url) => aaiPost(key, { audio_url: url, language_detection: true, language_detection_options: { expected_languages: Object.keys(STT_LANGS) } });

// ElevenLabs Scribe (English): runs in the background, the status route reads its outcome
const elMessage = (j, status) => status === 401 ? 'ElevenLabs rejected the API key. Check ELEVENLABS_API_KEY in the .env file.'
  : status === 429 ? 'ElevenLabs is busy or the quota is used up. Please try again shortly.'
  : (j && j.detail && (j.detail.message || (typeof j.detail === 'string' && j.detail))) || (j && j.message) || 'ElevenLabs request failed (HTTP ' + status + ').';
const elConfidence = j => { // average word probability, from the per-word log probabilities
  const w = (j.words || []).filter(x => x && x.type === 'word' && typeof x.logprob === 'number');
  return w.length ? Math.exp(w.reduce((a, x) => a + x.logprob, 0) / w.length) : 1;
};
function startEleven(audio) {
  const st = { state: 'pending' };
  (async () => {
    try {
      const buf = await fs.promises.readFile(audio.path); let last;
      for (const model of EL_MODELS) {
        const fd = new FormData();
        fd.append('file', new Blob([buf], { type: audio.mime || 'application/octet-stream' }), audio.name || 'audio');
        fd.append('model_id', model); fd.append('language_code', 'eng'); fd.append('tag_audio_events', 'false');
        const r = await fetch(EL, { method: 'POST', headers: { 'xi-api-key': elKey() }, body: fd });
        const j = await r.json().catch(() => ({}));
        if (r.ok) { st.state = 'ok'; st.text = String(j.text || '').trim(); st.conf = elConfidence(j); return; }
        last = new Error(elMessage(j, r.status));
        if (!(r.status >= 400 && r.status < 500 && r.status !== 401 && r.status !== 429 && /model/i.test(last.message))) break;
      }
      throw last;
    } catch (e) { console.error('elevenlabs:', e.message); st.state = 'error'; st.error = e.message; }
  })();
  return st;
}

app.post('/api/transcribe', express.raw({ type: () => true, limit: AAI_MAX }), async (req, res) => {
  try {
    const lang = String(req.query.lang || 'en').toLowerCase();
    if (!STT_LANGS[lang]) return res.status(400).json({ error: 'Please choose English, Urdu, Hindi or Arabic.' });
    const english = lang === 'en';
    if (english ? (!elKey() || NOKEY.test(elKey())) : (!aaiKey() || NOKEY.test(aaiKey())))
      return res.status(500).json({ error: english ? 'English Speech to Text is not set up yet. Put ELEVENLABS_API_KEY=... in the .env file and restart Naive.'
        : 'Urdu / Hindi / Arabic Speech to Text is not set up yet. Put ASSEMBLYAI_API_KEY=... in the .env file and restart Naive.' });
    let audio;
    if (req.query.from) { // same audio again (another language, or a retry): no need to upload it twice
      const prev = stt.get(String(req.query.from));
      if (!prev || !fs.existsSync(prev.audio.path)) return res.status(410).json({ code: 'expired', error: 'That upload is no longer available. Please add the file again.' });
      audio = prev.audio;
    } else {
      if (!Buffer.isBuffer(req.body) || !req.body.length) return res.status(400).json({ error: 'No audio file was uploaded.' });
      const key = crypto.randomUUID();
      audio = { path: path.join(os.tmpdir(), 'naive-stt-' + key), mime: String(req.headers['content-type'] || ''), name: decodeURIComponent(String(req.query.name || 'audio')).slice(0, 120), aaiUrl: null, aaiP: null, at: Date.now() };
      await fs.promises.writeFile(audio.path, req.body);
      audios.set(key, audio);
    }
    audio.at = Date.now();
    const c = { lang, engine: english ? 'el' : 'aai', audio, aaiId: null, el: null, stage: 'forced', skip: req.query.force === '1', forced: null, busy: false, final: null, at: Date.now() };
    let id;
    if (english) { c.el = startEleven(audio); id = crypto.randomUUID(); }
    else {
      const key = aaiKey(), job = await startForced(key, await aaiUrl(key, audio), lang);
      if (!job.id) throw new Error('Could not create the transcription job.');
      c.aaiId = id = job.id;
    }
    stt.set(id, c);
    res.json({ id });
  } catch (e) { console.error('transcribe:', e.message); res.status(500).json({ error: e.message || 'Unexpected server error.' }); }
});

app.get('/api/transcribe/:id', async (req, res) => {
  try {
    if (!/^[\w-]{6,80}$/.test(req.params.id)) return res.status(400).json({ error: 'Bad transcript id.' });
    const c = stt.get(req.params.id);
    if (!c) return res.status(404).json({ code: 'expired', error: 'This transcription is no longer available. Please add the file again.' });
    if (c.final) return res.json(c.final);
    const fin = o => (c.final = o);
    const done = () => res.json(fin({ status: 'completed', text: c.forced.text, language: c.lang }));
    const key = aaiKey();
    c.at = Date.now(); c.audio.at = Date.now();

    if (c.stage === 'detect') { // second opinion only; if it fails we simply keep the transcript we already have
      const j = await aaiJson(await fetch(AAI + '/transcript/' + c.aaiId, { headers: { authorization: key } }));
      if (j.status === 'error') return done();
      if (j.status !== 'completed') return res.json({ status: 'processing', stage: 'detect' });
      const det = baseLang(j.language_code), conf = Number(j.language_confidence) || 0, short = Number(j.audio_duration) < 15;
      const hindustani = (det === 'ur' || det === 'hi') && (c.lang === 'ur' || c.lang === 'hi'); // sounds the same, written differently
      console.log('stt check:', JSON.stringify({ chosen: c.lang, forcedConfidence: c.forced.conf, heard: det, heardConfidence: conf, seconds: j.audio_duration }));
      if (det !== c.lang && !hindustani && STT_LANGS[det] && conf >= (short ? 0.85 : STT_DET_MIN))
        return res.json(fin({ status: 'error', code: 'language_mismatch', detected: det, chosen: c.lang,
          error: 'You selected ' + STT_LANGS[c.lang] + ', but this audio sounds like ' + STT_LANGS[det] + '.' }));
      return done();
    }

    // stage "forced": the transcript in the chosen language (from ElevenLabs for English, AssemblyAI otherwise)
    let text, conf;
    if (c.engine === 'el') {
      if (c.el.state === 'pending') return res.json({ status: 'processing', stage: 'forced' });
      if (c.el.state === 'error') return res.json(fin({ status: 'error', code: 'failed', error: c.el.error }));
      text = c.el.text; conf = c.el.conf;
    } else {
      const j = await aaiJson(await fetch(AAI + '/transcript/' + c.aaiId, { headers: { authorization: key } }));
      if (j.status === 'error') {
        const m = String(j.error || ''), silent = /no spoken audio|no speech/i.test(m);
        return res.json(fin({ status: 'error', code: silent ? 'no_speech' : 'failed', error: silent ? 'No speech was found in this audio.' : (m || 'AssemblyAI could not transcribe this audio.') }));
      }
      if (j.status !== 'completed') return res.json({ status: j.status || 'processing', stage: 'forced' });
      text = String(j.text || '').trim(); conf = Number(j.confidence) || 0;
    }
    if (!text) return res.json(fin({ status: 'error', code: 'no_speech', error: 'No speech was found in this audio.' }));
    if (!scriptOk(text, c.lang)) return res.json(fin({ status: 'error', code: 'wrong_language',
      error: 'This audio does not seem to be in ' + STT_LANGS[c.lang] + '. Please choose the language that is spoken in the recording.' }));
    c.forced = { text, conf };
    if (c.skip || conf >= STT_CONF_OK || !key || NOKEY.test(key)) { console.log('stt ok:', JSON.stringify({ chosen: c.lang, engine: c.engine, confidence: +conf.toFixed(3), skippedCheck: c.skip })); return done(); }
    // not confident: ask the detector (guarded so two quick polls cannot start two jobs)
    if (c.busy) return res.json({ status: 'processing', stage: 'detect' });
    c.busy = true;
    try { const n = await startDetect(key, await aaiUrl(key, c.audio)); c.aaiId = n.id; c.stage = 'detect'; }
    catch (e) { console.error('detect:', e.message); return done(); } // detector unavailable: keep the transcript
    return res.json({ status: 'processing', stage: 'detect' });
  } catch (e) { res.status(500).json({ error: e.message || 'Could not read transcription status.' }); }
});
// body too large / broken upload -> a readable JSON message instead of an HTML error page
app.use('/api/transcribe', (err, req, res, next) => {
  if (res.headersSent) return next(err);
  res.status(err.status || 500).json({ error: err.type === 'entity.too.large' ? 'That file is too large (200 MB maximum).' : (err.message || 'Upload failed.') });
});

app.listen(PORT, HOST, () => console.log(`\nNaive running -> http://localhost:${PORT}\nSaving to: ${DIR}\nHistory file: ${HISTORY}\n`));
