// Settings window. Talks to Rust only through the app's own commands (app.rs).
const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;
const $ = (id) => document.getElementById(id);
const esc = (text) => String(text).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
let state = null;

const MODEL_FIELD = {
  'claude-api': 'claude_model', openai: 'openai_model', 'gemini-key': 'gemini_model',
  ollama: 'ollama_model', custom: 'custom_model',
};

function provider() {
  return state.providers.find((p) => p.id === $('provider').value) || state.providers[0];
}

function showModel() {
  const m = state.model;
  $('modelMb').textContent = m.mb;
  $('modelHost').textContent = new URL(m.url).host;
  $('modelStatus').textContent = m.ready ? 'Instalado' : (m.downloading ? 'Baixando…' : 'Não instalado');
  $('download').hidden = m.ready;
  $('download').disabled = m.downloading;
  $('modelProgress').hidden = !m.downloading;
}

function showProvider() {
  const p = provider();
  const s = state.settings;
  $('aiFields').hidden = p.id === 'none';
  $('urlRow').hidden = p.id !== 'custom';
  $('keyRow').hidden = !(p.needsKey || p.id === 'custom');
  $('baseUrl').value = s.custom_base_url || '';
  $('model').value = MODEL_FIELD[p.id] ? (s[MODEL_FIELD[p.id]] || '') : '';
  $('key').value = '';
  $('keySaved').textContent = state.keys[p.id] ? '(já salva: deixe em branco para manter)' : '';
  $('testResult').textContent = '';
  $('models').innerHTML = '';
}

async function load() {
  state = await invoke('get_state');
  const s = state.settings;
  $('version').textContent = state.version;
  $('minutesDir').textContent = state.minutesDir;
  $('onedrive').hidden = !state.onedrive;
  $('onboarding').hidden = s.onboarding_done;
  $('language').value = s.language;
  $('keepAudio').checked = s.keep_audio;
  $('provider').innerHTML = state.providers.map((p) => `<option value="${esc(p.id)}">${esc(p.title)}</option>`).join('');
  $('provider').value = s.provider;
  showModel();
  showProvider();
}

$('provider').addEventListener('change', () => {
  state.settings.provider = $('provider').value;
  showProvider();
});

$('download').addEventListener('click', async () => {
  $('modelError').hidden = true;
  state.model.downloading = true;
  showModel();
  try { await invoke('download_model'); } catch (e) { $('modelError').textContent = String(e); $('modelError').hidden = false; }
});

listen('model-progress', (event) => {
  const { done, total } = event.payload;
  $('modelProgress').hidden = false;
  if (total > 0) { $('modelProgress').max = total; $('modelProgress').value = done; }
  $('modelStatus').textContent = `Baixando… ${(done / 1e6).toFixed(0)}${total ? ' de ' + (total / 1e6).toFixed(0) : ''} MB`;
});

listen('model-done', (event) => {
  state.model.downloading = false;
  state.model.ready = event.payload.ok;
  if (!event.payload.ok) { $('modelError').textContent = 'Não deu certo: ' + event.payload.error; $('modelError').hidden = false; }
  showModel();
});

$('test').addEventListener('click', async () => {
  const p = provider();
  $('testResult').textContent = 'Testando…';
  try {
    const r = await invoke('test_ai', { provider: p.id, url: $('baseUrl').value, key: $('key').value });
    $('models').innerHTML = r.models.map((m) => `<option value="${esc(m)}">`).join('');
    if (!$('model').value && r.suggested) $('model').value = r.suggested;
    $('testResult').textContent = `Conectou: ${r.models.length} modelo(s) disponível(is).`;
  } catch (e) {
    $('testResult').textContent = 'Falhou: ' + e;
  }
});

$('save').addEventListener('click', async () => {
  const p = provider();
  const s = { ...state.settings };
  s.language = $('language').value;
  s.keep_audio = $('keepAudio').checked;
  s.provider = p.id;
  if (p.id === 'custom') s.custom_base_url = $('baseUrl').value.trim();
  if (MODEL_FIELD[p.id]) s[MODEL_FIELD[p.id]] = $('model').value.trim();
  try {
    if ($('key').value.trim()) await invoke('set_key', { provider: p.id, key: $('key').value.trim() });
    await invoke('save_settings', { settings: s });
    if (!s.onboarding_done) await invoke('finish_onboarding');
    await load();
    $('saved').textContent = 'Salvo.';
    setTimeout(() => { $('saved').textContent = ''; }, 2500);
  } catch (e) {
    $('saved').textContent = 'Não salvou: ' + e;
  }
});

$('openMinutes').addEventListener('click', (e) => { e.preventDefault(); invoke('open_path', { which: 'minutes' }); });
$('openLog').addEventListener('click', (e) => { e.preventDefault(); invoke('open_path', { which: 'log' }); });

load();
