{
  // Shared links stay in the language they were sent in. Offer the other one a little louder instead.
  const other = document.querySelector('.lang');
  if (other && navigator.language.toLowerCase().startsWith(other.hreflang) && document.documentElement.lang !== other.hreflang) other.classList.add('hint');

  // Cut out part of the picture and it lifts off, with the timing the app uses.
  const stage = document.querySelector('.stage'), say = document.querySelector('.say');
  const scene = stage.querySelector('svg'), still = matchMedia('(prefers-reduced-motion:reduce)');
  const limit = (v, low, high) => Math.min(high, Math.max(low, v));
  const place = (el, r) => Object.assign(el.style, { left: r.x / 10 + '%', top: r.y / 5.2 + '%', width: r.w / 10 + '%', height: r.h / 5.2 + '%' });
  const size = () => stage.getBoundingClientRect();
  // Positions are in the picture's own units, 1000 by 520.
  const at = e => { const b = size(); return { x: limit((e.clientX - b.left) / b.width, 0, 1) * 1000, y: limit((e.clientY - b.top) / b.height, 0, 1) * 520 }; };
  const box = (a, b) => ({ x: Math.min(a.x, b.x), y: Math.min(a.y, b.y), w: Math.abs(a.x - b.x), h: Math.abs(a.y - b.y) });

  function hold(pin, r) {
    pin.addEventListener('pointerdown', e => {
      if (e.target.closest('button')) return;
      e.preventDefault(); e.stopPropagation();
      const from = at(e), start = { ...r };
      stage.append(pin); pin.setPointerCapture(e.pointerId);
      const move = e => { const p = at(e); r.x = limit(start.x + p.x - from.x, 40 - r.w, 960); r.y = limit(start.y + p.y - from.y, 30 - r.h, 490); place(pin, r); };
      const end = () => { pin.removeEventListener('pointermove', move); pin.removeEventListener('pointerup', end); pin.removeEventListener('pointercancel', end); };
      pin.addEventListener('pointermove', move); pin.addEventListener('pointerup', end); pin.addEventListener('pointercancel', end);
    });
    pin.querySelector('button').onclick = () => pin.remove();
  }

  function cut(r) {
    const b = size(), pins = stage.querySelectorAll('.pin');
    if (pins.length > 3) pins[0].remove();
    const pin = document.createElement('div'), shot = scene.cloneNode(true), close = document.createElement('button');
    pin.className = 'pin'; close.textContent = '×'; close.setAttribute('aria-label', stage.dataset.close);
    // Show exactly the pixels under the selection.
    const seen = scene.getScreenCTM().inverse(), corner = (x, y) => new DOMPoint(b.left + x / 1000 * b.width, b.top + y / 520 * b.height).matrixTransform(seen);
    const a = corner(r.x, r.y), z = corner(r.x + r.w, r.y + r.h);
    shot.setAttribute('viewBox', [a.x, a.y, z.x - a.x, z.y - a.y].join(' ')); shot.setAttribute('preserveAspectRatio', 'none');
    shot.removeAttribute('role'); shot.setAttribute('aria-hidden', 'true');
    pin.append(shot, close); place(pin, r); stage.append(pin); hold(pin, r);
    const grown = still.matches ? 1 : 1 + 6 / Math.max(r.w / 1000 * b.width, r.h / 520 * b.height), rest = getComputedStyle(pin).boxShadow;
    pin.animate([{ transform: 'none', boxShadow: '0 0 0 .5px rgb(0 0 0/0),0 0 0 rgb(0 0 0/0)' }, { transform: `scale(${grown})`, boxShadow: '0 0 0 .5px rgb(0 0 0/.4),0 12px 28px rgb(0 0 0/.5)', offset: .45 }, { transform: 'none', boxShadow: rest }], { duration: 220, easing: 'ease-out' });
    say.textContent = say.dataset.done;
  }

  const first = stage.querySelector('.pin');
  first.append(Object.assign(document.createElement('button'), { textContent: '×', ariaLabel: stage.dataset.close }));
  hold(first, { x: 548, y: 262, w: 400, h: 178 });

  if (matchMedia('(hover:none)').matches) say.textContent = say.dataset.touch;

  let sel;
  function select(r) { if (!sel) { sel = document.createElement('div'); sel.className = 'sel'; stage.append(sel); } place(sel, r); }
  function clear() { sel?.remove(); sel = null; }
  stage.addEventListener('pointerdown', e => {
    // Fingers scroll the page. The button does the same thing for touch and keyboard.
    if (e.pointerType === 'touch' || e.button !== 0 || e.target.closest('button')) return;
    e.preventDefault(); first.remove(); stage.setPointerCapture(e.pointerId);
    const from = at(e);
    const move = e => select(box(from, at(e)));
    const end = e => {
      stage.removeEventListener('pointermove', move); stage.removeEventListener('pointerup', end); stage.removeEventListener('pointercancel', end); clear();
      const r = box(from, at(e));
      if (e.type === 'pointerup' && r.w > 24 && r.h > 24) cut(r);
    };
    stage.addEventListener('pointermove', move); stage.addEventListener('pointerup', end); stage.addEventListener('pointercancel', end);
  });

  const auto = document.querySelector('.auto'); auto.hidden = false;
  auto.onclick = () => {
    if (auto.busy) return;
    auto.busy = true; stage.querySelectorAll('.pin').forEach(p => p.remove());
    const goal = { x: 48, y: 150, w: 400, h: 178 }, began = performance.now(), time = still.matches ? 1 : 520;
    const step = now => {
      const t = Math.min(1, (now - began) / time), k = t * t * (3 - 2 * t);
      select({ ...goal, w: goal.w * k, h: goal.h * k });
      if (t < 1) return requestAnimationFrame(step);
      setTimeout(() => { clear(); cut(goal); auto.busy = false; }, 140);
    };
    requestAnimationFrame(step);
  };
}
