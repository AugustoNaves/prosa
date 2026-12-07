// The dictation indicator: what dictation is doing, and for how long it has been listening.
let started = null;
const time = document.getElementById('time');
setInterval(() => {
  if (!started) { time.textContent = ''; return; }
  const s = Math.floor((Date.now() - started) / 1000);
  time.textContent = `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}, 250);
window.__TAURI__.event.listen('hud', ({ payload }) => {
  document.body.className = payload.mode;
  document.getElementById('text').textContent = payload.text;
  if (payload.mode === 'listening') started = Date.now();
  if (payload.mode === 'writing') started = null;
});
