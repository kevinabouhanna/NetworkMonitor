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
