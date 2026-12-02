const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const resolveTikTok = require('../api/resolve');
const upgradeRequest = require('../api/upgrade-request');

function response() {
  return {
    statusCode: 200,
    headers: {},
    body: undefined,
    setHeader(name, value) {
      this.headers[name] = value;
    },
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(value) {
      this.body = value;
      return this;
    },
  };
}

test('TikTok resolver rejects non-TikTok links before calling TikWM', async () => {
  const res = response();
  await resolveTikTok({ method: 'GET', url: '/api/resolve?q=https%3A%2F%2Fexample.com%2F' }, res);
  assert.equal(res.statusCode, 400);
  assert.equal(res.headers['Cache-Control'], 'no-store');
});

test('TikTok resolver reports missing server configuration', async () => {
  const previousKey = process.env.TIKWM_API_KEY;
  const previousLegacyKey = process.env.TIKWM_KEY;
  delete process.env.TIKWM_API_KEY;
  delete process.env.TIKWM_KEY;
  try {
    const res = response();
    await resolveTikTok(
      { method: 'GET', url: '/api/resolve?q=https%3A%2F%2Fwww.tiktok.com%2F%40creator%2Fvideo%2F123' },
      res,
    );
    assert.equal(res.statusCode, 503);
  } finally {
    if (previousKey === undefined) delete process.env.TIKWM_API_KEY;
    else process.env.TIKWM_API_KEY = previousKey;
    if (previousLegacyKey === undefined) delete process.env.TIKWM_KEY;
    else process.env.TIKWM_KEY = previousLegacyKey;
  }
});

test('TikTok resolver returns mobile-ready options without exposing its API key', async () => {
  const previousKey = process.env.TIKWM_API_KEY;
  const previousFetch = global.fetch;
  process.env.TIKWM_API_KEY = 'test-secret';
  let upstreamHeaders;
  global.fetch = async (url, options) => {
    assert.equal(new URL(url).searchParams.get('hd'), '1');
    upstreamHeaders = options.headers;
    return {
      ok: true,
      status: 200,
      async json() {
        return {
          code: 0,
          data: {
            id: '123',
            title: 'Clip',
            duration: 12,
            play: 'https://v16.tiktokcdn.com/normal.mp4',
            hdplay: 'https://v16.tiktokcdn.com/hd.mp4',
            cover: 'https://v16.tiktokcdn.com/cover.jpg',
            author: { unique_id: 'creator' },
          },
        };
      },
    };
  };

  try {
    const res = response();
    await resolveTikTok(
      { method: 'GET', url: '/api/resolve?q=https%3A%2F%2Fwww.tiktok.com%2F%40creator%2Fvideo%2F123' },
      res,
    );
    assert.equal(res.statusCode, 200);
    assert.equal(upstreamHeaders['x-tikwmapi-key'], 'test-secret');
    assert.equal(JSON.stringify(res.body).includes('test-secret'), false);
    assert.equal(res.body.video.thumb, 'https://v16.tiktokcdn.com/cover.jpg');
    assert.equal(res.body.options[0].ttMix, true);
    assert.equal(res.body.options[0].downloadUrl, 'https://v16.tiktokcdn.com/hd.mp4');
    assert.equal(res.body.options[1].label, 'Normal · Basic Audio');
  } finally {
    global.fetch = previousFetch;
    if (previousKey === undefined) delete process.env.TIKWM_API_KEY;
    else process.env.TIKWM_API_KEY = previousKey;
  }
});

test('upgrade request validates input before using the configured collector', async () => {
  const res = response();
  await upgradeRequest(
    { method: 'POST', body: { name: '', whatsapp: '123', description: '' } },
    res,
  );
  assert.equal(res.statusCode, 400);
  assert.equal(res.body.ok, false);
});

test('Vercel auth catch-all serves the account status route', async () => {
  const envNames = [
    'SUPABASE_URL',
    'SUPABASE_PUBLISHABLE_KEY',
    'SUPABASE_ANON_KEY',
    'SUPABASE_SECRET_KEY',
    'SUPABASE_SERVICE_ROLE_KEY',
    'RESEND_API_KEY',
    'RESEND_FROM',
  ];
  const previous = new Map(envNames.map((name) => [name, process.env[name]]));
  envNames.forEach((name) => delete process.env[name]);
  try {
    const app = require('../api/auth/[...path].js');
    const server = http.createServer(app);
    await new Promise((resolve, reject) => {
      server.once('error', reject);
      server.listen(0, '127.0.0.1', resolve);
    });
    try {
      const address = server.address();
      const response = await fetch(`http://127.0.0.1:${address.port}/api/auth/me`);
      assert.equal(response.status, 200);
      assert.equal((await response.json()).ready, false);
    } finally {
      await new Promise((resolve, reject) => {
        server.close((error) => (error ? reject(error) : resolve()));
      });
    }
  } finally {
    previous.forEach((value, name) => {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    });
  }
});
