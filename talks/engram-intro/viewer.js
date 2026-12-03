// Loads the slides listed in source/deck.json and pages through them.
// Keys: ← → (or space, PageUp/PageDown), Home, End, N for notes, F for full screen.

(async () => {
  const canvas = document.getElementById('canvas');
  const count = document.getElementById('count');
  const notes = document.getElementById('notes');

  const deck = await (await fetch('source/deck.json')).json();
  document.title = deck.title;

  // A 4:3 deck is 1440 wide; every other deck is 16:9 at 1920.
  const width = deck.size === '4:3' ? 1440 : 1920;
  const height = 1080;
  canvas.style.setProperty('--slide-w', `${width}px`);
  canvas.style.setProperty('--slide-h', `${height}px`);

  // One stylesheet link per distinct Google Fonts href; uploaded font files become @font-face rules.
  const hrefs = new Set();
  const faceRules = [];
  for (const face of Object.values(deck.faces ?? {})) {
    if (face.href) hrefs.add(face.href);
    else if (face.src) faceRules.push(`@font-face { font-family: "${face.family}"; src: url("${face.src}"); }`);
  }
  for (const href of hrefs) {
    const link = document.createElement('link');
    link.rel = 'stylesheet';
    link.href = href;
    document.head.prepend(link);
  }
  if (faceRules.length > 0) {
    const style = document.createElement('style');
    style.textContent = faceRules.join('\n');
    document.head.append(style);
  }

  const files = await Promise.all(
    deck.order.map(async (id) => (await fetch(`source/slides/${id}.html`)).text()),
  );
  canvas.innerHTML = files.join('\n');
  const slides = [...canvas.querySelectorAll(':scope > section')];

  // Slides features this viewer does not draw; the skill's checklist covers each.
  const unsupported = {
    'x-icon': 'icons',
    'x-embed': 'live embeds',
    'x-connector[x1]': 'connectors placed by coordinates',
    '.fragment': 'click-by-click reveals (shown all at once)',
    '[data-build-in]': 'click-by-click builds (shown all at once)',
  };
  for (const [selector, what] of Object.entries(unsupported)) {
    const found = canvas.querySelectorAll(selector).length;
    if (found > 0) console.warn(`viewer: ${found} × ${what} (${selector}) not drawn`);
  }

  let current = 0;

  const fit = () => {
    const scale = Math.min(innerWidth / width, innerHeight / height);
    canvas.style.transform = `translate(-50%, -50%) scale(${scale})`;
  };

  const show = (index) => {
    current = Math.max(0, Math.min(slides.length - 1, index));
    slides.forEach((slide, i) => slide.classList.toggle('active', i === current));
    count.textContent = `${current + 1} / ${slides.length}`;
    const aside = slides[current].querySelector('aside');
    notes.textContent = aside ? aside.textContent.trim() : '';
    history.replaceState(null, '', `#slide-${current + 1}`);
  };

  const fromHash = () => {
    const match = /^#slide-(\d+)$/.exec(location.hash);
    return match ? Number(match[1]) - 1 : 0;
  };

  const toggleNotes = () => { notes.hidden = !notes.hidden; };
  const toggleFullscreen = () => {
    if (document.fullscreenElement) document.exitFullscreen();
    else document.documentElement.requestFullscreen();
  };

  addEventListener('resize', fit);
  addEventListener('hashchange', () => show(fromHash()));
  addEventListener('keydown', (event) => {
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    const key = event.key;
    if (key === 'ArrowRight' || key === 'PageDown' || key === ' ') show(current + 1);
    else if (key === 'ArrowLeft' || key === 'PageUp') show(current - 1);
    else if (key === 'Home') show(0);
    else if (key === 'End') show(slides.length - 1);
    else if (key === 'n' || key === 'N') toggleNotes();
    else if (key === 'f' || key === 'F') toggleFullscreen();
    else return;
    event.preventDefault();
  });

  // Tap or click the right two-thirds to go forward, the left third to go back.
  document.getElementById('stage').addEventListener('click', (event) => {
    show(event.clientX > innerWidth / 3 ? current + 1 : current - 1);
  });

  // A horizontal swipe on a phone moves one slide.
  let touchStartX = null;
  addEventListener('touchstart', (event) => { touchStartX = event.touches[0].clientX; }, { passive: true });
  addEventListener('touchend', (event) => {
    if (touchStartX === null) return;
    const dx = event.changedTouches[0].clientX - touchStartX;
    touchStartX = null;
    if (Math.abs(dx) > 40) show(dx < 0 ? current + 1 : current - 1);
  });

  document.getElementById('prev').addEventListener('click', () => show(current - 1));
  document.getElementById('next').addEventListener('click', () => show(current + 1));
  document.getElementById('toggle-notes').addEventListener('click', toggleNotes);
  document.getElementById('fullscreen').addEventListener('click', toggleFullscreen);

  fit();
  show(fromHash());
  document.body.dataset.ready = 'true';
})();
