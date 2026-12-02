const TIKWM_BASE = 'https://api.tikwmapi.com';
const USER_AGENT =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';

function isTikTokUrl(value) {
  try {
    const url = new URL(value);
    return (
      url.protocol === 'https:' &&
      (url.hostname === 'tiktok.com' || url.hostname.endsWith('.tiktok.com'))
    );
  } catch {
    return false;
  }
}

function mediaUrl(value) {
  if (!value) return '';
  try {
    const url = new URL(value, TIKWM_BASE);
    const host = url.hostname.toLowerCase();
    const supportedCdn = [
      'tiktok.com',
      'tiktokcdn.com',
      'tiktokcdn-us.com',
      'tiktokv.com',
      'byteoversea.com',
      'ibytedtos.com',
      'muscdn.com',
    ];
    const allowedHost = supportedCdn.some(
      (suffix) => host === suffix || host.endsWith(`.${suffix}`),
    );
    return url.protocol === 'https:' && allowedHost ? url.toString() : '';
  } catch {
    return '';
  }
}

module.exports = async function resolveTikTok(req, res) {
  res.setHeader('Cache-Control', 'no-store');
  if (req.method !== 'GET') {
    res.setHeader('Allow', 'GET');
    return res.status(405).json({ error: 'Method not allowed.' });
  }

  const query = new URL(req.url, 'https://naive.invalid').searchParams.get('q');
  if (!query || query.length > 2048 || !isTikTokUrl(query)) {
    return res.status(400).json({ error: 'Please provide a valid TikTok URL.' });
  }

  const key = (process.env.TIKWM_API_KEY || process.env.TIKWM_KEY || '').trim();
  if (!key) {
    return res.status(503).json({ error: 'TikTok lookup is not configured.' });
  }

  try {
    const endpoint = new URL(process.env.TIKWM_BASE || TIKWM_BASE);
    if (endpoint.protocol !== 'https:') {
      throw new Error('TikWM endpoint must use HTTPS.');
    }
    endpoint.searchParams.set('url', query);
    endpoint.searchParams.set('hd', '1');
    const response = await fetch(endpoint, {
      headers: { 'x-tikwmapi-key': key, 'User-Agent': USER_AGENT },
      signal: AbortSignal.timeout(20000),
    });
    const payload = await response.json().catch(() => ({}));
    const data = payload.data;
    if (
      response.status === 401 ||
      response.status === 403
    ) {
      return res.status(502).json({ error: 'TikWM rejected the configured API key.' });
    }
    if (!response.ok || (payload.code !== undefined && payload.code !== 0) || !data) {
      return res.status(502).json({
        error: String(payload.msg || payload.message || `TikWM error (HTTP ${response.status}).`).slice(0, 240),
      });
    }

    const videoUrl = mediaUrl(data.play);
    const hdUrl = mediaUrl(data.hdplay);
    const options = [];
    if (hdUrl) {
      options.push({
        kind: 'video',
        container: 'mp4',
        label: 'HD · High Quality',
        size: data.hd_size || null,
        downloadUrl: hdUrl,
        ttMix: true,
      });
    }
    if (videoUrl) {
      options.push({
        kind: 'video',
        container: 'mp4',
        label: 'Normal · Basic Audio',
        size: data.size || null,
        downloadUrl: videoUrl,
      });
      options.push({
        kind: 'audio',
        container: 'mp3',
        label: 'Audio · MP3',
        kbps: 128,
        downloadUrl: videoUrl,
        ttFull: true,
      });
    }
    if (!options.length) {
      return res.status(404).json({ error: 'TikWM did not return a downloadable video.' });
    }

    const cover = mediaUrl(data.cover || data.origin_cover);
    const duration = Number(data.duration);
    return res.status(200).json({
      type: 'video',
      options,
      video: {
        id: data.id || '',
        url: query,
        title: data.title || `TikTok ${data.id || ''}`.trim(),
        author: data.author && (data.author.unique_id || data.author.nickname),
        duration: Number.isFinite(duration) && duration > 0 ? duration : null,
        thumb: cover,
        w: 9,
        h: 16,
      },
    });
  } catch (error) {
    console.error('TikWM lookup failed:', error.message);
    return res.status(502).json({ error: 'Could not retrieve TikTok video information.' });
  }
};
