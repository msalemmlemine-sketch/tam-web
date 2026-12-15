(() => {
  'use strict';
  const el = (id) => document.getElementById(id);
  const message = el('message');
  const token = window.location.hash.slice(1);
  const config = window.TAM_CARD_PUBLIC;
  const invalid = 'هذا الرمز غير صالح أو أن عرض البطاقة غير مفعّل.';
  const unavailable = 'تعذّر التحقق الآن. تحقّق من الاتصال ثم أعد فتح الرابط.';
  window.addEventListener('pagehide', () => {
    el('fields').hidden = true;
    for (const id of ['full-name','card-number','workplace']) el(id).textContent = '';
  });
  window.addEventListener('pageshow', (ev) => { if (ev.persisted) window.location.reload(); });
  if (!/^[0-9a-f]{32}$/.test(token)) { message.textContent = invalid; return; }
  if (!config || !config.publishableKey) { message.textContent = unavailable; return; }
  const fields = new Map([['name','full-name'],['card_number','card-number'],['workplace','workplace']]);
  fetch('https://bgimwyrnzujnnumdgpvf.supabase.co/rest/v1/rpc/tam_get_brakna_card_public', {
    method:'POST', credentials:'omit', cache:'no-store', redirect:'error', referrerPolicy:'no-referrer',
    headers:{'Content-Type':'application/json',apikey:config.publishableKey},
    body:JSON.stringify({p_token:token})
  }).then((res) => {
    if (!res.ok) throw new Error('unavailable');
    return res.json();
  }).then((obj) => {
    if (!obj || typeof obj !== 'object' || Object.keys(obj).length !== fields.size ||
        [...fields.keys()].some((key) => typeof obj[key] !== 'string' || obj[key].trim() === '')) {
      message.textContent = invalid; return;
    }
    for (const [key,id] of fields) el(id).textContent = obj[key];
    message.textContent = '';
    el('fields').hidden = false;
  }).catch(() => { message.textContent = unavailable; });
})();
