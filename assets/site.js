(() => {
  // The language chosen with the switch is kept, from any page (#430).
  document.querySelectorAll('a[data-lang]').forEach(a => a.addEventListener('click', () => {
    try { localStorage.setItem('lang', a.dataset.lang); } catch (e) {}
  }));
  const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const seen = 'IntersectionObserver' in window;
  const els = document.querySelectorAll('.reveal');
  if (reduce || !seen) els.forEach(e => e.classList.add('in'));
  else {
    const io = new IntersectionObserver(list => list.forEach(e => {
      if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); }
    }), { rootMargin: '0px 0px -8% 0px', threshold: .1 });
    els.forEach(e => io.observe(e));
  }
  // Videos play only while on screen, and wait with controls when motion is reduced.
  document.querySelectorAll('video[data-autoplay]').forEach(v => {
    if (reduce || !seen) { v.controls = true; return; }
    new IntersectionObserver(([e]) => { e.isIntersecting ? v.play().catch(err => { if (err.name === 'NotAllowedError') v.controls = true; }) : v.pause(); }, { threshold: .35 }).observe(v);
  });
  const film = document.getElementById('film');
  if (film) {
    const v = film.querySelector('video');
    document.querySelectorAll('[data-film]').forEach(b => b.addEventListener('click', () => { film.showModal(); v.play().catch(() => {}); }));
    film.querySelector('button').addEventListener('click', () => film.close());
    film.addEventListener('click', e => { if (e.target === film) film.close(); });
    film.addEventListener('close', () => v.pause());
  }
  const nav = document.querySelector('.nav'), toggle = nav.querySelector('.nav-toggle');
  const drop = nav.querySelector('.nav-drop'), btn = nav.querySelector('.nav-drop-btn');
  const wide = matchMedia('(min-width: 735px) and (hover: hover)');
  const features = on => btn.setAttribute('aria-expanded', String(on));
  const menu = on => { nav.classList.toggle('open', on); toggle.setAttribute('aria-expanded', String(on)); if (!on) features(false); };
  toggle.addEventListener('click', () => menu(!nav.classList.contains('open')));
  // A mouse opens it by pointing, so its click must not close it again.
  btn.addEventListener('click', e => features(wide.matches && e.detail ? true : btn.getAttribute('aria-expanded') !== 'true'));
  drop.addEventListener('mouseenter', () => { if (wide.matches) features(true); });
  drop.addEventListener('mouseleave', () => { if (wide.matches) features(false); });
  drop.addEventListener('focusout', e => { if (wide.matches && !drop.contains(e.relatedTarget)) features(false); });
  nav.querySelectorAll('.nav-links a').forEach(a => a.addEventListener('click', () => menu(false)));
  document.addEventListener('click', e => { if (!nav.contains(e.target)) menu(false); });
  document.addEventListener('keydown', e => {
    if (e.key !== 'Escape') return;
    if (btn.getAttribute('aria-expanded') === 'true') { features(false); btn.focus(); }
    else if (nav.classList.contains('open')) { menu(false); toggle.focus(); }
  });
})();

// The chat (#964): a first name, a message, then an email if they want an answer. Cloudflare's
// bot check loads only once someone starts, so reading the page asks nothing of anyone.
(() => {
  const chat = document.querySelector('.chat');
  if (!chat || !chat.dataset.url.startsWith('http')) return;
  const say = chat.dataset, $ = s => chat.querySelector(s);
  const form = $('form'), box = $('.chat-box'), field = $('textarea'), foot = $('#chat-foot');
  const skip = $('.chat-skip'), again = $('.chat-again'), thread = $('.chat-thread');
  const MAX = { name: 80, text: 1000, email: 254 };
  let step, name = '', id = '', busy = false;

  const add = (cls, text) => { const p = document.createElement('p'); p.className = cls; p.textContent = text; thread.append(p); return p; };
  // Only while it's on the page: hidden, it measures 0. It scrolls only past its tallest.
  const fit = () => { field.style.height = '44px'; const tall = field.scrollHeight; field.style.height = Math.max(44, Math.min(tall, 180)) + 'px'; field.style.overflowY = tall > 180 ? 'auto' : 'hidden'; box.classList.toggle('ready', !!field.value.trim()); };
  const go = (next, focus = true) => {
    step = next; field.value = ''; field.maxLength = MAX[step] || 0;
    form.hidden = step === 'done'; again.hidden = step !== 'done'; skip.hidden = step !== 'email';
    if (step === 'done') { if (focus) again.focus({ preventScroll: true }); return; }
    field.placeholder = say[step]; field.setAttribute('aria-label', say[step]);
    field.inputMode = step === 'email' ? 'email' : 'text'; field.autocapitalize = step === 'email' ? 'off' : 'sentences';
    field.autocomplete = { name: 'given-name', email: 'email' }[step] || 'off';
    foot.textContent = say[step + 'Foot']; fit();
    if (focus) field.focus({ preventScroll: true });
  };

  let ready, widget, settle;
  const check = () => ready ||= new Promise((ok, no) => {
    const s = document.createElement('script');
    s.src = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
    // Whatever goes wrong, the next try starts afresh.
    const fail = () => { clearTimeout(late); s.remove(); ready = null; no(new Error('down')); };
    const late = setTimeout(fail, 20e3);
    s.onload = () => { try {
      widget = turnstile.render($('.chat-check'), {
        sitekey: say.sitekey, action: 'message', execution: 'execute', appearance: 'interaction-only', theme: 'dark',
        language: document.documentElement.lang.startsWith('zh') ? 'zh-cn' : 'en',
        callback: t => settle?.(t), 'error-callback': () => { settle?.(''); return true; }, 'timeout-callback': () => settle?.(''),
        'before-interactive-callback': () => { foot.textContent = say.tick; }, 'after-interactive-callback': () => { foot.textContent = say.sending; },
      });
      if (!widget) return fail();
      clearTimeout(late); ok();
    } catch { fail(); } };
    s.onerror = fail;
    document.head.append(s);
  });
  const token = async () => {
    await check();
    const t = await new Promise(done => { settle = done; turnstile.reset(widget); turnstile.execute(widget); setTimeout(() => done(''), 120e3); });
    settle = null;
    if (!t) throw new Error('check');
    return t;
  };
  const post = async (path, body) => {
    const r = await fetch(say.url + path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body), signal: AbortSignal.timeout(20e3) });
    const out = await r.json();
    if (!r.ok) throw new Error(out.error);
    return out;
  };

  form.addEventListener('submit', async e => {
    e.preventDefault();
    const text = field.value.trim();
    if (!text || busy) return;
    if (step === 'name') { name = text.replace(/\s+/g, ' '); add('chat-note', say.hi.replace('{}', () => name)); check().catch(() => {}); return go('text'); }
    if (step === 'email' && !/^[^\s@<>`]+@[^\s@<>`]+\.[^\s@<>`]+$/.test(text)) { foot.textContent = say.badEmail; return; }
    busy = true; field.readOnly = true; foot.textContent = say.sending;
    try {
      if (step === 'text') {
        ({ id } = await post('/message', { name, text, token: await token(), website: $('.chat-trap').value, lang: document.documentElement.lang.slice(0, 2) }));
        add('chat-me', text); add('chat-note', say.sent); go('email');
      } else { await post('/email', { id, email: text }); add('chat-note', say.got.replace('{}', () => text)); go('done'); }
    } catch (err) { foot.textContent = say[{ many: 'many', check: 'check', late: 'late' }[err.message] || 'down']; }
    busy = false; field.readOnly = false;
  });
  // Enter sends, Shift-Enter is a new line; not while a Chinese word is being chosen.
  field.addEventListener('keydown', e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing && e.keyCode !== 229) { e.preventDefault(); form.requestSubmit(); } });
  field.addEventListener('input', fit);
  skip.addEventListener('click', () => { if (!busy) go('done'); });
  again.addEventListener('click', () => go('text'));
  $('.chat-how').hidden = false; $('.chat-nojs').hidden = true;
  go('name', false);
})();
