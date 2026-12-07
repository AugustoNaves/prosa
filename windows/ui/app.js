// Settings window. Talks to Rust only through the app's own commands (app.rs).
const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;
const $ = (id) => document.getElementById(id);
const esc = (text) => String(text).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
let state = null;

const MODEL_FIELD = {
  'claude-code': 'claude_model', 'gemini-cli': 'gemini_cli_model', 'claude-api': 'claude_model', openai: 'openai_model', 'gemini-key': 'gemini_model',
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

const CLAUDE_MODELS = ['claude-opus-5-5', 'claude-sonnet-5-5', 'claude-haiku-5-5'];

const CLI_HELP = {
  'claude-code': 'Usa o Claude Code já instalado e conectado neste PC, com a sua assinatura do Claude. Nenhuma chave é usada: se houver uma chave de API no ambiente, o Prosa a ignora.',
  'gemini-cli': 'Usa o Antigravity CLI (agy) já instalado e conectado neste PC, com a sua conta Google. No Windows ele só aceita transcrições de até cerca de 25 minutos; para reuniões mais longas, use o Claude Code.',
};

function showProvider() {
  const p = provider();
  const s = state.settings;
  const cli = p.kind === 'cli';
  $('aiFields').hidden = p.id === 'none';
  $('cliFields').hidden = !cli;
  $('cliHelp').textContent = CLI_HELP[p.id] || '';
  $('dirRow').hidden = p.id !== 'claude-code';
  $('claudeDir').value = s.claude_config_dir || '';
  $('cliStatus').textContent = '';
  $('cliWarning').hidden = true;
  $('cliCommandRow').hidden = true;
  $('test').hidden = cli;
  $('keyNote').hidden = cli;
  $('urlRow').hidden = p.id !== 'custom';
  $('keyRow').hidden = cli || !(p.needsKey || p.id === 'custom');
  $('baseUrl').value = s.custom_base_url || '';
  $('model').value = MODEL_FIELD[p.id] ? (s[MODEL_FIELD[p.id]] || '') : '';
  $('key').value = '';
  $('keySaved').textContent = state.keys[p.id] ? '(já salva: deixe em branco para manter)' : '';
  $('testResult').textContent = '';
  $('models').innerHTML = p.id === 'claude-code' ? CLAUDE_MODELS.map((m) => `<option value="${esc(m)}">`).join('') : '';
  $('model').placeholder = p.id === 'gemini-cli' ? 'em branco: o modelo padrão do Antigravity' : 'ex.: claude-opus-5-5';
  if (cli) checkCli();
}

async function checkCli() {
  const p = provider();
  if (p.kind !== 'cli') return;
  $('cliStatus').textContent = 'Verificando…';
  $('cliWarning').hidden = true;
  $('cliCommandRow').hidden = true;
  let r;
  try {
    r = await invoke('cli_status', { provider: p.id, folder: $('claudeDir').value });
  } catch (e) {
    $('cliStatus').textContent = 'Falhou: ' + e;
    return;
  }
  if (provider().id !== p.id) return;
  const showCommand = (text, command) => {
    $('cliCommandText').textContent = text;
    $('cliCommand').value = command;
    $('cliCommandRow').hidden = false;
  };
  if (!r.installed) {
    $('cliStatus').textContent = 'Não instalado neste PC.';
    showCommand('Para instalar, rode no PowerShell (depois clique em Verificar a conta):', r.installCommand);
    return;
  }
  if (!r.loggedIn) {
    $('cliStatus').textContent = 'Instalado, mas sem conta conectada.' + (r.message ? ' ' + r.message : '');
    showCommand(p.id === 'claude-code'
      ? 'Para entrar na sua conta, rode no PowerShell e siga o navegador:'
      : 'Para entrar com a sua conta Google, rode no PowerShell e escolha "Google OAuth":', r.loginCommand);
    return;
  }
  if (p.id === 'claude-code') {
    const a = r.account;
    $('cliStatus').textContent = 'Conta em uso: ' + a.label + (a.configDirectory ? ` (pasta ${a.configDirectory})` : '');
    if (a.warning) { $('cliWarning').textContent = 'Atenção: ' + a.warning + '.'; $('cliWarning').hidden = false; }
  } else {
    $('cliStatus').textContent = `Conectado: ${r.models.length} modelo(s) disponível(is).`;
    $('models').innerHTML = r.models.map((m) => `<option value="${esc(m.id)}">${esc(m.label)}</option>`).join('');
  }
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
  $('separateVoices').checked = s.separate_voices !== false;
  $('dictationEnabled').checked = s.dictation_enabled !== false;
  $('dictationShortcut').value = s.dictation_shortcut || 'Ctrl+Alt+Space';
  $('dictationCleanUp').checked = !!s.dictation_clean_up;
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
  s.separate_voices = $('separateVoices').checked;
  s.dictation_enabled = $('dictationEnabled').checked;
  s.dictation_shortcut = $('dictationShortcut').value.trim() || 'Ctrl+Alt+Space';
  s.dictation_clean_up = $('dictationCleanUp').checked;
  s.provider = p.id;
  if (p.id === 'custom') s.custom_base_url = $('baseUrl').value.trim();
  if (p.id === 'claude-code') s.claude_config_dir = $('claudeDir').value.trim();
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

$('cliCheck').addEventListener('click', () => checkCli());
$('cliCopy').addEventListener('click', async () => {
  $('cliCommand').select();
  try { await navigator.clipboard.writeText($('cliCommand').value); } catch (e) { document.execCommand('copy'); }
  $('cliCopy').textContent = 'Copiado';
  setTimeout(() => { $('cliCopy').textContent = 'Copiar'; }, 2000);
});

$('openMinutes').addEventListener('click', (e) => { e.preventDefault(); invoke('open_path', { which: 'minutes' }); });
$('openLog').addEventListener('click', (e) => { e.preventDefault(); invoke('open_path', { which: 'log' }); });

load();
