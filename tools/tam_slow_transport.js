// Only public, immutable application code is stored. No session, account, or financial data.
const manifest = /*__MANIFEST__*/;
const root = new URL('.', document.baseURI);
const fullURL = path => new URL(path, root).href;
const rev = manifest.revision;
const pieceCacheName = 'tam-startup-pieces-' + rev;
const assetCacheName = 'tam-startup-assets-' + rev;
const pause = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds));

async function digest(bytes) {
  const result = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(result), byte => byte.toString(16).padStart(2, '0')).join('');
}

async function download(chunk, cache, progress, previous) {
  const url = fullURL(chunk.path);
  const old = await cache.match(url);
  if (old) {
    const bytes = await old.arrayBuffer();
    if (await digest(bytes) === chunk.sha) return bytes;
    await cache.delete(url);
  }
  // Reuse only identical immutable chunks from earlier revisions.
  for (const {rev: oldRev, cache: oldCache} of previous) {
    const oldURL = fullURL(chunk.path.replace('tam-parts/' + rev + '/', 'tam-parts/' + oldRev + '/'));
    const candidate = await oldCache.match(oldURL);
    if (!candidate) continue;
    const bytes = await candidate.arrayBuffer();
    if (await digest(bytes) !== chunk.sha) continue;
    await cache.put(url, new Response(bytes, {headers: {'Content-Type': 'application/octet-stream'}}));
    return bytes;
  }
  for (let attempt = 1; attempt <= 4; attempt++) {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 45000);
    try {
      const response = await fetch(url, {signal: controller.signal, credentials: 'omit', cache: 'no-cache'});
      if (!response.ok) throw new Error('HTTP ' + response.status);
      const bytes = await response.arrayBuffer();
      if (await digest(bytes) !== chunk.sha) throw new Error('Integrity check');
      await cache.put(url, new Response(bytes, {headers: {'Content-Type': 'application/octet-stream'}}));
      return bytes;
    } catch (error) {
      if (attempt === 4) throw error;
      progress('انقطع الاتصال، جارٍ إعادة محاولة الجزء نفسه (' + attempt + '/4)');
      await pause(1000 * attempt);
    } finally {
      clearTimeout(timeout);
    }
  }
}

async function inflate(bytes, chunk) {
  const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
  const raw = new Uint8Array(await new Response(stream).arrayBuffer());
  if (raw.byteLength !== chunk.size) throw new Error('Incorrect part length');
  return raw;
}

async function ensureController() {
  const workerURL = fullURL('tam-static-sw.js?v=' + rev);
  const isCurrent = () => navigator.serviceWorker.controller?.scriptURL === workerURL;
  const registration = await navigator.serviceWorker.register(workerURL, {
    scope: root.pathname, updateViaCache: 'none'
  });
  if (isCurrent()) return;
  await new Promise((resolve, reject) => {
    const timeout = setTimeout(() => finish(new Error('Service worker activation timed out')), 45000);
    function finish(error) {
      clearTimeout(timeout);
      navigator.serviceWorker.removeEventListener('controllerchange', changed);
      error ? reject(error) : resolve();
    }
    function changed() { if (isCurrent()) finish(); }
    navigator.serviceWorker.addEventListener('controllerchange', changed);
    changed();
  });
  if (!registration.active && !isCurrent()) throw new Error('Service worker not active');
}

async function previousCaches(prefix) {
  const entries = [];
  for (const name of await caches.keys()) {
    if (!name.startsWith(prefix)) continue;
    const oldRev = name.slice(prefix.length);
    if (oldRev === rev || !/^[a-f0-9]{7,40}$/.test(oldRev)) continue;
    entries.push({rev: oldRev, cache: await caches.open(name)});
  }
  return entries;
}

export async function prepareSlow(progress) {
  if (!('serviceWorker' in navigator) || !window.caches || !window.crypto?.subtle || !window.DecompressionStream) {
    throw new Error('هذا المتصفح لا يدعم وضع الاتصال الضعيف؛ جرّب Chrome حديثًا.');
  }
  const pieces = await caches.open(pieceCacheName);
  const assets = await caches.open(assetCacheName);
  const oldPieces = await previousCaches('tam-startup-pieces-');
  const oldAssets = await previousCaches('tam-startup-assets-');
  const total = manifest.files.reduce((count, file) => count + file.chunks.length, 0);
  let done = 0;
  for (const file of manifest.files) {
    const target = fullURL(file.target);
    const stored = await assets.match(target);
    if (stored) {
      const bytes = await stored.arrayBuffer();
      if (bytes.byteLength === file.size && await digest(bytes) === file.sha) {
        done += file.chunks.length;
        progress(file.label + ' محفوظ (' + done + '/' + total + ')');
        continue;
      }
      await assets.delete(target);
    }
    // In a newer release, unchanged assets (for example CanvasKit) need no download.
    let reused = false;
    for (const {rev: oldRev, cache: oldCache} of oldAssets) {
      const previousTarget = fullURL(file.target.replace(rev, oldRev));
      const candidate = await oldCache.match(previousTarget);
      if (!candidate) continue;
      const bytes = await candidate.arrayBuffer();
      if (bytes.byteLength !== file.size || await digest(bytes) !== file.sha) continue;
      await assets.put(target, new Response(bytes, {
        headers: {'Content-Type': file.mime, 'Content-Length': String(file.size), 'Cache-Control': 'no-store'}
      }));
      done += file.chunks.length;
      progress(file.label + ' محفوظ من الإصدار السابق (' + done + '/' + total + ')');
      reused = true;
      break;
    }
    if (reused) continue;
    // Reconstitute one asset at a time. Keep every verified compressed part for later retries.
    const merged = new Uint8Array(file.size);
    let offset = 0;
    for (const chunk of file.chunks) {
      progress(file.label + ' — تنزيل مجزّأ (' + done + '/' + total + ')');
      const packed = await download(chunk, pieces, message => progress(file.label + ' (' + done + '/' + total + ') — ' + message), oldPieces);
      const raw = await inflate(packed, chunk);
      merged.set(raw, offset);
      offset += raw.byteLength;
      done++;
      progress(file.label + ' — تم حفظ ' + done + ' من ' + total + ' جزءًا');
    }
    if (offset !== file.size || await digest(merged) !== file.sha) throw new Error('Incorrect assembled file');
    await assets.put(target, new Response(merged, {
      headers: {'Content-Type': file.mime, 'Content-Length': String(file.size), 'Cache-Control': 'no-store'}
    }));
  }
  progress('اكتمل تنزيل الأجزاء (' + total + '/' + total + ') — جارٍ بدء التشغيل');
  await ensureController();
  return {
    mainJsPath: manifest.files[0].target,
    canvasKitBaseUrl: fullURL('tam-runtime/' + rev + '/canvaskit/'),
  };
}
