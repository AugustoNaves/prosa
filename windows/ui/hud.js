// The dictation indicator: what dictation is doing, for how long, and a way to cancel it.
let started = null;
let mode = '';
const time = document.getElementById('time');
setInterval(() => {
  if (!started) { time.textContent = ''; return; }
  const s = Math.floor((Date.now() - started) / 1000);
  time.textContent = `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}, 250);
window.__TAURI__.event.listen('hud', ({ payload }) => {
  // The clock restarts when listening starts and when writing starts.
  if (payload.mode !== mode && (payload.mode === 'listening' || payload.mode === 'writing')) started = Date.now();
  if (payload.mode === 'done') started = null;
  mode = payload.mode;
  document.body.className = payload.mode;
  document.getElementById('text').textContent = payload.text;
});
document.getElementById('cancel').addEventListener('click', () => {
  window.__TAURI__.core.invoke('cancel_dictation');
});
