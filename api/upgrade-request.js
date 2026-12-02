function cleanText(value, limit, multiline = false) {
  const text = String(value ?? '')
    .replace(/\u0000/g, '')
    .replace(/\r\n?/g, '\n')
    .replace(multiline ? /[^\S\n]+/g : /\s+/g, ' ')
    .trim();
  return text.slice(0, limit);
}

function safeCell(value) {
  const text = String(value ?? '').replace(/[\r\n]+/g, ' ').trim();
  return /^[=+\-@]/.test(text) ? `'${text}` : text;
}

function waCell(value, digits) {
  const original = String(value ?? '').trim();
  return original.startsWith('+') ? `+${digits}` : digits;
}

const requestTimes = new Map();

module.exports = async function upgradeRequest(req, res) {
  res.setHeader('Cache-Control', 'no-store');
  if (req.method !== 'POST') {
    res.setHeader('Allow', 'POST');
    return res.status(405).json({ ok: false, error: 'Method not allowed.' });
  }

  const body = req.body && typeof req.body === 'object' ? req.body : {};
  if (body.website) return res.status(200).json({ ok: true });

  const name = cleanText(body.name, 80);
  const rawPhone = String(body.whatsapp ?? '');
  const digits = rawPhone.replace(/\D/g, '');
  const description = cleanText(body.description, 600, true) || 'No description';
  if (!name) return res.status(400).json({ ok: false, error: 'Please enter your name.' });
  if (digits.length < 10 || digits.length > 15) {
    return res.status(400).json({ ok: false, error: 'Please enter a valid WhatsApp number (at least 10 digits).' });
  }
  const forwardedFor = String(req.headers?.['x-forwarded-for'] || '').split(',')[0].trim();
  const ip = forwardedFor || req.socket?.remoteAddress || 'unknown';
  const now = Date.now();
  const recent = (requestTimes.get(ip) || []).filter((time) => now - time < 600000);
  if (recent.length >= 10) {
    requestTimes.set(ip, recent);
    return res.status(429).json({ ok: false, error: 'Too many requests. Please try again a little later.' });
  }
  recent.push(now);
  requestTimes.set(ip, recent);
  if (requestTimes.size > 5000) {
    for (const [address, times] of requestTimes) {
      if (!times.some((time) => now - time < 600000)) requestTimes.delete(address);
    }
  }
  if (!process.env.UPGRADE_REQUEST_URL) {
    console.error('upgrade-request: UPGRADE_REQUEST_URL is not set');
    return res.status(503).json({ ok: false, error: 'Upgrade requests are not configured.' });
  }

  try {
    const url = process.env.UPGRADE_REQUEST_URL;
    const signal = AbortSignal.timeout(20000);
    const response = await fetch(url, {
      method: 'POST',
      redirect: 'manual',
      signal,
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        name: safeCell(name),
        whatsapp: waCell(rawPhone, digits),
        description: safeCell(description),
      }),
    });
    let status = response.status;
    let text = '';
    const location = response.headers.get('location');
    if (status >= 300 && status < 400 && location) {
      try {
        const result = await fetch(new URL(location, url), {
          signal,
        });
        status = result.status;
        text = await result.text();
      } catch {
        status = 200;
      }
    } else if (response.ok) {
      text = await response.text();
    }
    const plain = text
      .replace(/\\x([0-9a-f]{2})/gi, (_, hex) => String.fromCharCode(parseInt(hex, 16)))
      .replace(/\\u([0-9a-f]{4})/gi, (_, hex) => String.fromCharCode(parseInt(hex, 16)))
      .replace(/\s+/g, ' ');
    const failed = /submission failed|missing required|sheet not found|script function not found|accounts\.google\.com|sign in to continue|unable to open the file|page not found/i.exec(plain);
    if (failed || status >= 400) {
      throw new Error(`collector rejected request: ${failed ? failed[0] : `HTTP ${status}`}`);
    }
    return res.status(200).json({ ok: true });
  } catch (error) {
    console.error('upgrade-request failed:', error.message);
    return res.status(502).json({ ok: false, error: 'Could not send your request. Please try again.' });
  }
};
