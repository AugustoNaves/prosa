// The first-run steps and the settings page. Talks to Rust only through the app's own commands
// (app.rs). The blocks in #blocks are shared: each is moved into the step or section showing it.
const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;
const $ = (id) => document.getElementById(id);
const esc = (text) => String(text).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
let state = null;

const MODEL_FIELD = {
  'claude-code': 'claude_model', 'gemini-cli': 'gemini_cli_model', 'claude-api': 'claude_model', openai: 'openai_model', 'gemini-key': 'gemini_model',
  ollama: 'ollama_model', custom: 'custom_model',
};
const CLAUDE_MODELS = ['claude-opus-5-5', 'claude-sonnet-5-5', 'claude-haiku-5-5'];
const NOTES = {
  none: 'A ata traz só a transcrição. Você pode escolher uma IA depois.',
  'claude-code': 'Usa o Claude Code instalado e conectado neste PC, com a sua assinatura do Claude. Nenhuma chave é usada.',
  'gemini-cli': 'Usa o Antigravity CLI (agy) instalado e conectado neste PC, com a sua conta Google. No Windows ele só aceita transcrições de até cerca de 25 minutos; para reuniões mais longas, use o Claude Code.',
  'claude-api': 'Com a sua chave de API da Anthropic (cobrada por uso).',
  openai: 'Com a sua chave de API da OpenAI (cobrada por uso).',
  'gemini-key': 'Com a sua chave de API do Google AI Studio.',
  ollama: 'Um modelo rodando neste PC pelo Ollama: nada sai do computador.',
  custom: 'Qualquer serviço compatível com a API da OpenAI.',
};

function provider() {
  return state.providers.find((p) => p.id === $('provider').value) || state.providers[0];
}

// MARK: - Where the shared blocks go

function place(container) {
  container.querySelectorAll('.slot').forEach((slot) => {
    const block = document.querySelector(`[data-block="${slot.dataset.slot}"]`);
    if (block && block.parentElement !== slot) slot.appendChild(block);
  });
}

// MARK: - Speech model

function showModel() {
  const m = state.model;
  $('modelMb').textContent = m.mb;
  $('modelHost').textContent = new URL(m.url).host;
  $('modelStatus').textContent = m.ready ? 'Instalado' : (m.downloading ? 'Baixando…' : 'Não instalado');
  $('download').hidden = m.ready;
  $('download').disabled = m.downloading;
  $('modelProgress').hidden = !m.downloading;
  if (mode === 'wizard') showStep();
}

async function startDownload() {
  if (state.model.ready || state.model.downloading) return;
  $('modelError').hidden = true;
  state.model.downloading = true;
  showModel();
  try { await invoke('download_model'); } catch (e) {
    state.model.downloading = false;
    $('modelError').textContent = String(e);
    $('modelError').hidden = false;
    showModel();
  }
}

$('download').addEventListener('click', startDownload);

listen('model-progress', (event) => {
  const { done, total } = event.payload;
  $('modelProgress').hidden = false;
  if (total > 0) { $('modelProgress').max = total; $('modelProgress').value = done; }
  $('modelStatus').textContent = `Baixando… ${(done / 1e6).toFixed(0)}${total ? ' de ' + (total / 1e6).toFixed(0) : ''} MB`;
});

listen('model-done', (event) => {
  state.model.downloading = false;
  state.model.ready = event.payload.ok;
  if (!event.payload.ok) { $('modelError').textContent = 'Não deu certo: ' + event.payload.error + '. Tente de novo.'; $('modelError').hidden = false; }
  showModel();
});

// MARK: - AI

function showProvider() {
  const p = provider();
  const s = state.settings;
  const cli = p.kind === 'cli';
  $('providerNote').textContent = NOTES[p.id] || '';
  $('aiFields').hidden = p.id === 'none';
  $('cliFields').hidden = !cli;
  $('dirRow').hidden = p.id !== 'claude-code';
  $('claudeDir').value = s.claude_config_dir || '';
  $('cliStatus').textContent = '';
  $('cliWarning').hidden = true;
  $('cliCommandRow').hidden = true;
  $('cliLoginRow').hidden = true;
  $('testRow').hidden = cli;
  $('keyNote').hidden = cli;
  $('urlRow').hidden = p.id !== 'custom';
  $('keyRow').hidden = cli || !(p.needsKey || p.id === 'custom');
  $('baseUrl').value = s.custom_base_url || '';
  $('model').value = MODEL_FIELD[p.id] ? (s[MODEL_FIELD[p.id]] || '') : '';
  $('key').value = '';
  $('keySaved').textContent = state.keys[p.id] ? '(já salva: deixe em branco para manter)' : '';
  $('testResult').textContent = '';
  $('models').innerHTML = p.id === 'claude-code' ? CLAUDE_MODELS.map((m) => `<option value="${esc(m)}">`).join('') : '';
  $('model').placeholder = p.id === 'gemini-cli' ? 'em branco: o modelo padrão do Antigravity' : (p.id === 'claude-code' ? 'em branco: o modelo padrão da sua conta' : 'ex.: claude-opus-5-5');
  $('summaryTestRow').hidden = p.id === 'none';
  $('summaryResult').hidden = true;
  if (cli) checkCli();
}

async function checkCli() {
  const p = provider();
  if (p.kind !== 'cli') return;
  $('cliStatus').textContent = 'Verificando…';
  $('cliWarning').hidden = true;
  $('cliCommandRow').hidden = true;
  $('cliLoginRow').hidden = true;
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
    showCommand('Para instalar, abra o PowerShell, cole este comando e tecle Enter. Depois, clique em Verificar a conta:', r.installCommand);
    return;
  }
  if (!r.loggedIn) {
    $('cliStatus').textContent = 'Instalado, mas sem conta conectada.';
    if (p.id === 'claude-code') {
      $('cliLoginRow').hidden = false;
      showCommand('Ou, se preferir, rode no PowerShell:', r.loginCommand);
    } else {
      showCommand('Para entrar com a sua conta Google, rode no PowerShell e escolha "Google OAuth":', r.loginCommand);
    }
    return;
  }
  if (p.id === 'claude-code') {
    const a = r.account;
    $('cliStatus').textContent = 'Conectado: ' + a.label + (a.configDirectory ? ` (pasta ${a.configDirectory})` : '') + '. Use Testar o resumo para conferir de verdade.';
    if (a.warning) { $('cliWarning').textContent = 'Atenção: ' + a.warning + '.'; $('cliWarning').hidden = false; }
  } else {
    $('cliStatus').textContent = `Conectado: ${r.models.length} modelo(s) disponível(is).`;
    $('models').innerHTML = r.models.map((m) => `<option value="${esc(m.id)}">${esc(m.label)}</option>`).join('');
  }
}

$('provider').addEventListener('change', () => {
  state.settings.provider = $('provider').value;
  showProvider();
});
$('cliCheck').addEventListener('click', () => checkCli());
$('cliLogin').addEventListener('click', async () => {
  try { await invoke('claude_login', { folder: $('claudeDir').value }); } catch (e) { $('cliStatus').textContent = 'Falhou: ' + e; }
});
$('cliCopy').addEventListener('click', async () => {
  $('cliCommand').select();
  try { await navigator.clipboard.writeText($('cliCommand').value); } catch (e) { document.execCommand('copy'); }
  $('cliCopy').textContent = 'Copiado';
  setTimeout(() => { $('cliCopy').textContent = 'Copiar'; }, 2000);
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

function advice(p) {
  if (p.id === 'claude-code') return 'Clique em Verificar a conta: ela mostra se o Claude Code está instalado e conectado, e o que fazer.';
  if (p.id === 'gemini-cli') return 'Clique em Verificar a conta: ela mostra se o Antigravity está instalado e conectado.';
  if (p.id === 'ollama') return 'Confira se o Ollama está aberto e se o modelo foi baixado nele.';
  return 'Confira a chave e o modelo, e use Testar a conexão.';
}

$('summaryTest').addEventListener('click', async () => {
  const p = provider();
  const out = $('summaryResult');
  out.hidden = false;
  out.className = 'result muted';
  out.textContent = 'Testando… pode levar até um minuto.';
  $('summaryTest').disabled = true;
  const started = Date.now();
  try {
    if ($('key').value.trim()) {
      await invoke('set_key', { provider: p.id, key: $('key').value.trim() });
      state.keys[p.id] = true;
    }
    const r = await invoke('test_summary', { settings: collect() });
    out.className = 'result ok';
    out.textContent = `Funcionou em ${Math.round(r.seconds)} s. Resumo do teste: “${r.summary}”`;
  } catch (e) {
    out.className = 'result error';
    out.textContent = `Não funcionou (depois de ${Math.round((Date.now() - started) / 1000)} s): ${e}. ${advice(p)} Os detalhes ficam no Registro de eventos.`;
  } finally {
    $('summaryTest').disabled = false;
  }
});

// MARK: - Microphone and computer sound tests

let meter = null;
listen('level', (event) => {
  if (meter) meter.style.width = `${Math.min(100, Math.sqrt(event.payload.level) * 140)}%`;
});

// A short melody through the default output, for the loopback test to hear.
function playTone(seconds) {
  const ctx = new AudioContext();
  const gain = ctx.createGain();
  gain.gain.value = 0.15;
  gain.connect(ctx.destination);
  [523.25, 659.25, 783.99, 659.25].forEach((freq, i) => {
    const osc = ctx.createOscillator();
    osc.frequency.value = freq;
    osc.connect(gain);
    const t = ctx.currentTime + 0.2 + i * (seconds / 4);
    osc.start(t);
    osc.stop(t + seconds / 4 - 0.05);
  });
  setTimeout(() => ctx.close(), (seconds + 1) * 1000);
}

document.querySelectorAll('[data-test]').forEach((button) => {
  button.addEventListener('click', async () => {
    const kind = button.dataset.test;
    const box = button.closest('.step') || button.closest('[data-block]');
    const result = box.querySelector('.result');
    const help = box.querySelector('.help');
    box.querySelectorAll('[data-test]').forEach((b) => { b.disabled = true; });
    meter = box.querySelector('[data-meter]');
    result.hidden = false;
    result.className = 'result muted';
    result.textContent = kind === 'mic' ? 'Ouvindo… fale agora.' : 'Tocando um som…';
    help.hidden = true;
    const seconds = kind === 'mic' ? 4 : 3.5;
    if (kind === 'system') playTone(2.8);
    try {
      const r = await invoke('level_test', { kind, seconds });
      const good = kind === 'mic' ? r.loudest >= 0.03 : r.loudest >= 0.01;
      const faint = kind === 'mic' && r.loudest >= 0.006;
      result.className = 'result ' + (good ? 'ok' : 'warn');
      if (kind === 'mic') {
        result.textContent = good ? `Ouvimos você pelo “${r.device}”.` : (faint
          ? `O “${r.device}” está captando, mas muito baixo. Fale mais perto ou aumente o volume de entrada.`
          : `Não ouvimos nada pelo “${r.device}”. Talvez seja outro microfone, ou ele esteja mudo.`);
      } else {
        result.textContent = good ? `O Prosa ouviu o som do computador (saída “${r.device}”).`
          : `O Prosa não ouviu o som pela saída “${r.device}”. O volume está ligado? O som saiu por outro aparelho?`;
      }
      help.hidden = good;
    } catch (e) {
      result.className = 'result error';
      result.textContent = 'Não deu certo: ' + e + '.';
      help.hidden = false;
    } finally {
      if (meter) meter.style.width = '0';
      meter = null;
      box.querySelectorAll('[data-test]').forEach((b) => { b.disabled = false; });
    }
  });
});

// MARK: - Dictation shortcut recorder

const KEY_NAMES = { Space: 'Space', Insert: 'Insert', Pause: 'Pause', ScrollLock: 'ScrollLock', Home: 'Home', End: 'End', PageUp: 'PageUp', PageDown: 'PageDown' };
const SHOWN = { Ctrl: 'Ctrl', Alt: 'Alt', Shift: 'Shift', Win: 'Win', Space: 'Espaço' };
const kbd = (shortcut) => shortcut.split('+').map((k) => `<kbd>${esc(SHOWN[k] || k)}</kbd>`).join('');

function keyName(code) {
  if (KEY_NAMES[code]) return KEY_NAMES[code];
  let m = /^Key([A-Z])$/.exec(code);
  if (m) return m[1];
  m = /^Digit([0-9])$/.exec(code);
  if (m) return m[1];
  m = /^F([0-9]{1,2})$/.exec(code);
  if (m && +m[1] >= 1 && +m[1] <= 24) return 'F' + m[1];
  return null;
}

let recording = false;
const recorder = $('shortcut');

function showShortcut() {
  recorder.classList.remove('recording');
  recorder.innerHTML = kbd(state.settings.dictation_shortcut || 'Ctrl+Alt+Space');
  $('shortcutHint').textContent = 'Clique e pressione as teclas do novo atalho';
  const s = state.settings.dictation_shortcut || '';
  // On ABNT2 keyboards AltGr is Ctrl+Alt: Ctrl+Alt+Q would type "/" instead.
  const altGr = /^Ctrl\+Alt\+[A-Z0-9]$/.test(s);
  $('shortcutWarn').textContent = altGr ? 'Atenção: em teclados ABNT2, Ctrl+Alt+letra ou número é o mesmo que AltGr e pode digitar símbolos (por exemplo, AltGr+Q digita “/”). Se notar isso, escolha outro.' : '';
  $('shortcutWarn').hidden = !altGr;
}

async function stopRecording() {
  if (!recording) return;
  recording = false;
  showShortcut();
  try { await invoke('dictation_pause', { paused: false }); } catch (e) { $('shortcutError').textContent = String(e); $('shortcutError').hidden = false; }
}

recorder.addEventListener('click', async () => {
  if (recording) return;
  recording = true;
  $('shortcutError').hidden = true;
  recorder.classList.add('recording');
  recorder.textContent = 'Pressione as teclas…';
  $('shortcutHint').textContent = 'Esc cancela';
  recorder.focus();
  try { await invoke('dictation_pause', { paused: true }); } catch (e) { /* the old one keeps working */ }
});

recorder.addEventListener('blur', () => stopRecording());

recorder.addEventListener('keydown', async (e) => {
  if (!recording) return;
  e.preventDefault();
  e.stopPropagation();
  const mods = [];
  if (e.ctrlKey) mods.push('Ctrl');
  if (e.altKey) mods.push('Alt');
  if (e.shiftKey) mods.push('Shift');
  if (e.metaKey) mods.push('Win');
  if (e.key === 'Escape' && mods.length === 0) { stopRecording(); return; }
  const key = keyName(e.code);
  if (!key) {
    // Only modifiers so far: show them and wait for the key.
    recorder.innerHTML = mods.length ? kbd(mods.join('+')) + ' …' : 'Pressione as teclas…';
    if (!/^(Control|Alt|Shift|Meta|OS)/.test(e.code)) {
      $('shortcutError').textContent = 'Essa tecla não pode ser usada. Use uma letra, um número, F1–F24, Espaço, Insert, Pause, Home, End, PageUp ou PageDown, com Ctrl, Alt ou Win.';
      $('shortcutError').hidden = false;
    }
    return;
  }
  const text = [...mods, key].join('+');
  recording = false;
  try {
    const saved = await invoke('set_dictation_shortcut', { shortcut: text });
    state.settings.dictation_shortcut = saved;
    state.settings.dictation_enabled = true;
    $('dictationEnabled').checked = true;
    $('shortcutError').hidden = true;
    showShortcut();
    $('shortcutHint').textContent = 'Salvo.';
  } catch (err) {
    $('shortcutError').textContent = `${text.replace('Space', 'Espaço')}: ${err}.`;
    $('shortcutError').hidden = false;
    showShortcut();
    try { await invoke('dictation_pause', { paused: false }); } catch (e2) { /* shown at the next start */ }
  }
});
recorder.addEventListener('keyup', (e) => { e.preventDefault(); });

// MARK: - Settings

function collect() {
  const p = provider();
  const s = { ...state.settings };
  s.language = $('language').value;
  s.keep_audio = $('keepAudio').checked;
  s.separate_voices = $('separateVoices').checked;
  s.dictation_enabled = $('dictationEnabled').checked;
  s.dictation_clean_up = $('dictationCleanUp').checked;
  s.provider = p.id;
  if (p.id === 'custom') s.custom_base_url = $('baseUrl').value.trim();
  if (p.id === 'claude-code') s.claude_config_dir = $('claudeDir').value.trim();
  if (MODEL_FIELD[p.id]) s[MODEL_FIELD[p.id]] = $('model').value.trim();
  return s;
}

async function saveAll(autostart) {
  const p = provider();
  if ($('key').value.trim()) await invoke('set_key', { provider: p.id, key: $('key').value.trim() });
  await invoke('save_settings', { settings: collect() });
  if (autostart !== state.autostart) {
    try { await invoke('set_autostart', { on: autostart }); } catch (e) { /* not on Windows */ }
  }
}

$('save').addEventListener('click', async () => {
  try {
    await saveAll($('autostart').checked);
    await load();
    $('saved').textContent = 'Salvo.';
    setTimeout(() => { $('saved').textContent = ''; }, 2500);
  } catch (e) {
    $('saved').textContent = 'Não salvou: ' + e;
  }
});

document.querySelectorAll('[data-open]').forEach((a) => a.addEventListener('click', (e) => {
  e.preventDefault();
  invoke('open_path', { which: a.dataset.open });
}));

$('redo').addEventListener('click', (e) => { e.preventDefault(); show('wizard'); });

// MARK: - The wizard

const STEPS = ['welcome', 'mic', 'system', 'model', 'dictation', 'ai', 'start', 'done'];
let mode = null;
let step = 0;

function showStep() {
  const name = STEPS[step];
  document.querySelectorAll('#wizard .step').forEach((s) => { s.hidden = s.dataset.step !== name; });
  $('dots').innerHTML = STEPS.map((_, i) => `<span class="${i <= step ? 'on' : ''}"></span>`).join('');
  $('back').hidden = step === 0;
  $('wizardError').textContent = '';
  let next = 'Continuar';
  if (name === 'welcome') next = 'Começar';
  if (name === 'model' && !state.model.ready && !state.model.downloading) next = 'Baixar e continuar';
  if (name === 'done') next = 'Concluir';
  $('next').textContent = next;
  if (name === 'done') {
    $('doneDictation').hidden = !$('dictationEnabled').checked;
    $('doneShortcut').innerHTML = kbd(state.settings.dictation_shortcut || 'Ctrl+Alt+Space');
    $('doneModel').hidden = state.model.ready;
  }
}

$('back').addEventListener('click', () => { if (step > 0) { step -= 1; showStep(); } });

$('next').addEventListener('click', async () => {
  const name = STEPS[step];
  if (name === 'model') startDownload();
  if (name === 'done') {
    $('next').disabled = true;
    try {
      await saveAll($('wizardAutostart').checked);
      await invoke('finish_onboarding');
      await load();
      $('justDone').hidden = false;
      show('settings');
    } catch (e) {
      $('wizardError').textContent = 'Não salvou: ' + e;
    } finally {
      $('next').disabled = false;
    }
    return;
  }
  step += 1;
  showStep();
});

function show(which) {
  mode = which;
  $('wizard').hidden = which !== 'wizard';
  $('settings').hidden = which !== 'settings';
  place($(which));
  if (which === 'wizard') { step = 0; showStep(); }
  window.scrollTo(0, 0);
}

// MARK: - Loading

async function load() {
  state = await invoke('get_state');
  const s = state.settings;
  document.querySelectorAll('.version').forEach((e) => { e.textContent = state.version; });
  document.querySelectorAll('.minutesDir').forEach((e) => { e.textContent = state.minutesDir; });
  document.querySelectorAll('.onedrive').forEach((e) => { e.hidden = !state.onedrive; });
  $('language').value = s.language;
  $('keepAudio').checked = s.keep_audio;
  $('separateVoices').checked = s.separate_voices !== false;
  $('dictationEnabled').checked = s.dictation_enabled !== false;
  $('dictationCleanUp').checked = !!s.dictation_clean_up;
  $('autostart').checked = !!state.autostart;
  $('provider').innerHTML = state.providers.map((p) => `<option value="${esc(p.id)}">${esc(p.title)}</option>`).join('');
  $('provider').value = s.provider;
  showShortcut();
  showModel();
  showProvider();
}

load().then(() => show(state.settings.onboarding_done ? 'settings' : 'wizard'));
