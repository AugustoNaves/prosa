(() => {
  'use strict';
  const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const calmo = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

  // ── Ondas ──────────────────────────────────────────────
  // Uma onda de largura w. `reta` (0 a 1) diz onde ela começa a virar linha; 1 = onda inteira.
  function onda(x0, y, w, amp, per, fase = 0, reta = 1, passo = 4) {
    const p = [];
    for (let x = 0; ; x += passo) {
      const px = Math.min(x, w), t = px / w;
      const k = t < reta ? 1 : (1 + Math.cos(Math.PI * Math.min(1, (t - reta) / 0.5))) / 2;
      p.push(`${(x0 + px).toFixed(1)} ${(y + Math.sin((px / per) * 2 * Math.PI + fase) * amp * k).toFixed(1)}`);
      if (px === w) break;
    }
    return 'M' + p.join('L');
  }

  // Abertura: a fala chega inteira ondulada e, uma vez só, vira linha.
  const lins = $$('.lin');
  function mar(k) {
    const reta = 1 - 0.82 * k, fase = (1 - k) * 5;
    $('#mar1').setAttribute('d', onda(22, 70, 1036, 30, 300, fase, reta));
    $('#mar2').setAttribute('d', onda(22, 128, 1036, 30, 300, fase, reta));
    lins.forEach((l, i) => { const v = Math.min(1, Math.max(0, (k - 0.55 - i * 0.12) / 0.2)); l.style.strokeDashoffset = 500 * (1 - v); l.style.opacity = v ? 1 : 0; });
  }
  if (calmo) mar(1);
  else {
    let t0;
    mar(0);
    requestAnimationFrame(function f(t) { t0 ??= t; const k = Math.min(1, (t - t0) / 3200); mar(k < 1 ? 1 - (1 - k) ** 2 : 1); if (k < 1) requestAnimationFrame(f); });
  }

  // ── Dados de exemplo ───────────────────────────────────
  const FALAS = [
    { t: 5, q: 'v', s: 'Bom dia! A feira fica mesmo no sábado?' },
    { t: 11, q: 'o', s: 'Fica. Só faltam as barracas.' },
    { t: 17, q: 'v', s: 'Lia, você reserva?' },
    { t: 21, q: 'l', s: 'Reservo até quinta.' },
    { t: 25, q: 'v', s: 'Combinado: feira no sábado, barracas até quinta.' },
  ];
  const FIM = 28, VEL = 2.6;
  const SEM_SOM = 'System audio could not be recorded (example).';
  const IAS = {
    net: ['Claude Code', 'Sai do Mac só texto: transcrições, ditados e, para o glossário, atas recentes. O áudio, nunca.'],
    mac: ['Ollama', 'Nada sai do Mac: a IA roda nele.'],
    nao: ['No AI (transcript only)', 'Nada sai do Mac: o arquivo traz só a transcrição.'],
  };
  const ANTIGAS = [
    { id: 'b', dia: '9 de jul. de 2026', hora: '14:00', tit: 'Ata da Reunião - 9 de julho de 2026 às 14:00', res: 'O grupo dividiu os turnos da cozinha da feira.', top: ['Turnos da cozinha.'], dec: ['Dois turnos por dia.'], tar: [['Montar a escala da cozinha.', 'Lia']], tr: [['00:00:04', 'Você', 'Vamos dividir a cozinha em dois turnos?'], ['00:00:09', 'Lia', 'Pode ser. Eu monto a escala.']] },
    { id: 'c', dia: '2 de jul. de 2026', hora: '10:00', tit: 'Ata da Reunião - 2 de julho de 2026 às 10:00', res: 'A conversa tratou do cartaz da feira.', top: ['Cartaz.'], dec: ['O cartaz terá o horário de abertura.'], tar: [], tr: [['00:00:03', 'Você', 'O cartaz precisa do horário de abertura.'], ['00:00:08', 'Reunião', 'Certo, entra o horário.']] },
  ];
  const hms = (n) => `00:00:${String(n).padStart(2, '0')}`, ms = (n) => `00:${String(n).padStart(2, '0')}`;

  // ── Estado ─────────────────────────────────────────────
  let S, quadro = 0;
  const tempos = new Set();
  const depois = (f, n) => { const id = setTimeout(() => { tempos.delete(id); f(); }, n); tempos.add(id); return id; };
  const novo = () => ({ fase: 'parado', seg: 0, ouvidas: 0, jan: 'chamada', doc: null, sel: null, busca: '', feitas: new Set(), amp: 0, reta: 1, passo: '', copiou: false, dit: null, fimDit: 0 });
  const ia = () => $('input[name=ia]:checked').value;
  const dizer = (s) => { $('#dica').textContent = s; };

  function marcar(n) {
    if (S.feitas.has(n)) return;
    S.feitas.add(n); tarefas();
  }
  function tarefas() {
    const vez = [1, 2, 3, 4].find((n) => !S.feitas.has(n));
    $$('#tarefas li').forEach((li) => {
      const n = +li.dataset.t, ok = S.feitas.has(n);
      li.classList.toggle('ok', ok); li.classList.toggle('vez', n === vez);
      $('i', li).textContent = ok ? '✓' : n;
      let o = $('.oc', li); if (ok && !o) { o = document.createElement('span'); o.className = 'oc'; o.textContent = ' (feito)'; $('h3', li).append(o); } else if (!ok && o) o.remove();
    });
    $('#fim').hidden = !!vez;
    $('#passo').textContent = vez ? `Tarefa ${vez} de 4: ${$(`#tarefas [data-t="${vez}"] h3`).firstChild.textContent}` : 'As quatro tarefas estão feitas';
  }

  // ── Ata ────────────────────────────────────────────────
  function gerar() {
    const n = S.ouvidas, modo = ia(), mudo = S.mudo, ditas = FALAS.slice(0, n).filter((f) => !mudo || f.q === 'v'), semFala = !ditas.length;
    const acordo = mudo ? n === 5 : n >= 2, reserva = mudo ? n === 5 : n >= 4;
    const motivo = semFala ? 'no speech was recognized in the recording' : modo === 'nao' ? 'no AI is set up to write the minutes: choose one in the menu, under “Minutes Written By”' : $('#falha').checked ? `${IAS[modo][0]}: the AI did not answer (example)` : '';
    const outra = n >= 4 ? 'Pessoa 1' : 'Reunião', lia = n >= 4 ? (motivo ? 'Pessoa 2' : 'Lia') : 'Reunião';
    return {
      id: 'a', dia: '14 de jul. de 2026', hora: '09:30', tit: 'Ata da Reunião - 14 de julho de 2026 às 09:30', motivo, n, aviso: mudo ? SEM_SOM : '',
      res: mudo ? (n === 5 ? 'Foi registrado o combinado: feira no sábado e barracas até quinta. Só as falas de quem gravou foram captadas.' : 'A conversa tratou da feira. Só as falas de quem gravou foram captadas.') : n >= 4 ? 'A feira foi confirmada para sábado, e Lia ficou de reservar as barracas até quinta.' : n >= 2 ? 'A feira foi confirmada para sábado. Faltou definir quem reserva as barracas.' : 'A conversa começou pela data da feira e parou antes da resposta.',
      top: n >= 2 ? ['Data da feira.', 'Reserva das barracas.'] : ['Data da feira.'], dec: acordo ? ['A feira fica no sábado.'] : [], tar: reserva ? [['Reservar as barracas até quinta.', mudo ? 'A definir' : 'Lia']] : [],
      tr: ditas.map((f) => [hms(f.t), f.q === 'v' ? 'Você' : f.q === 'l' ? lia : outra, f.s]),
    };
  }
  const docs = () => [S.doc, ...ANTIGAS].filter(Boolean);
  function md(d) {
    const L = (a, vazio) => d.motivo ? '- _(não gerado)_' : a.length ? a.map((x) => `- ${x}`).join('\n') : `- ${vazio}`;
    return `# ${d.tit}\n\n${d.aviso ? `> **Aviso:** ${d.aviso}\n\n` : ''}## Resumo Executivo\n${d.motivo ? `_A ata não foi gerada (${d.motivo}). A transcrição completa está abaixo._` : d.res}\n\n## Principais Tópicos Discutidos\n${L(d.top, 'Nenhum tópico identificado.')}\n\n## Decisões Tomadas\n${L(d.dec, 'Nenhuma decisão registrada.')}\n\n## Próximos Passos / Tarefas\n${d.motivo ? '- _(não gerado)_' : d.tar.length ? d.tar.map(([t, q]) => `- [ ] ${t} — **Responsável:** ${q}`).join('\n') : '- Nenhuma tarefa combinada.'}`;
  }
  const simples = (s) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();
  const texto = (d) => simples(md(d) + d.tr.map((x) => x.join(' ')).join(' '));
  function realce(s) {
    const q = simples(S.busca.trim()); if (!q) return esc(s);
    const i = simples(s).indexOf(q); if (i < 0) return esc(s);
    return esc(s.slice(0, i)) + '<mark>' + esc(s.slice(i, i + q.length)) + '</mark>' + esc(s.slice(i + q.length));
  }
  let olho;
  function atas() {
    const j = $('#j-atas');
    if (!S.sel || !docs().some((d) => d.id === S.sel)) S.sel = docs()[0].id;
    j.innerHTML = `<div class="lista"><input type="search" id="busca" aria-label="Search all minutes" placeholder="Search all minutes"><div id="itens"></div></div><div class="det"><div class="fer"><button type="button" class="todas">← Todas as atas</button><button type="button" id="copiar">Copy Minutes</button></div><div class="doc" tabindex="0" role="region" aria-label="Ata aberta"></div></div>`;
    $('#busca').value = S.busca;
    $('#busca').oninput = (e) => { S.busca = e.target.value; itens(); detalhe(false); };
    $('.todas', j).onclick = () => { j.classList.add('lst'); $('#busca').focus(); };
    $('#copiar').onclick = copiar;
    itens(); detalhe(true);
  }
  function itens() {
    const q = simples(S.busca.trim()), l = docs().filter((d) => !q || texto(d).includes(q));
    $('#itens').innerHTML = l.length ? l.map((d) => `<button type="button" data-d="${d.id}" aria-current="${d.id === S.sel}"><b>${d.dia} <small>${d.hora}</small></b><span>${d.motivo ? 'A ata não foi gerada.' : esc(d.res)}</span></button>`).join('') : '<p class="vazio">No Results</p>';
    $$('#itens button').forEach((b) => { b.onclick = () => { S.sel = b.dataset.d; S.copiou = false; $('#j-atas').classList.remove('lst'); itens(); detalhe(true); $('.doc').focus({ preventScroll: true }); }; });
  }
  function detalhe(topo) {
    const d = docs().find((x) => x.id === S.sel), el = $('.doc');
    const lista = (a, vazio) => d.motivo ? '<li class="it">(não gerado)</li>' : (a.length ? a : [vazio]).map((x) => `<li>${realce(x)}</li>`).join('');
    el.innerHTML = `<h3>${d.tit}</h3>${d.aviso ? `<p class="avs"><b>Aviso:</b> ${esc(d.aviso)}</p>` : ''}<h4>Resumo Executivo</h4>${d.motivo ? `<p class="it">A ata não foi gerada (${esc(d.motivo)}). A transcrição completa está abaixo.</p>` : `<p>${realce(d.res)}</p>`}<h4>Principais Tópicos Discutidos</h4><ul>${lista(d.top, 'Nenhum tópico identificado.')}</ul><h4>Decisões Tomadas</h4><ul>${lista(d.dec, 'Nenhuma decisão registrada.')}</ul><h4>Próximos Passos / Tarefas</h4><ul>${d.motivo || !d.tar.length ? lista([], 'Nenhuma tarefa combinada.') : d.tar.map(([t, q]) => `<li class="tk">${realce(t)} <span>${q}</span></li>`).join('')}</ul><hr><h4 id="trans">Transcrição Completa</h4>${d.tr.length ? d.tr.map(([t, q, s]) => `<div class="ft"><time>${t}</time><b class="${q === 'Você' ? 'eu' : ''}">${q}</b><span>${realce(s)}</span></div>`).join('') : '<p class="it">Nenhuma fala foi reconhecida na gravação.</p>'}`;
    if (topo) el.scrollTop = 0;
    $('#copiar').textContent = S.copiou ? 'Copied ✓' : 'Copy Minutes';
    olho?.disconnect();
    const alvos = $$('.ft', el);
    if (d.id === 'a' && alvos.length) {
      olho = new IntersectionObserver((e) => { if (e.some((x) => x.isIntersecting)) { const antes = S.feitas.has(3); marcar(3); if (!antes) dizer(d.aviso ? 'O som da reunião falhou: só as suas falas aparecem, e o aviso fica no alto da ata.' : d.motivo && d.n >= 4 ? 'Sem a ata, as vozes ficam como Pessoa 1 e Pessoa 2. Os nomes vêm da IA, pela conversa.' : d.n >= 4 ? 'Lia foi chamada pelo nome. A outra voz ficou como Pessoa 1. A separação é automática e pode errar.' : 'Com uma voz só do outro lado, ela aparece como Reunião.'); olho.disconnect(); } }, { root: el, threshold: 1 });
      alvos.forEach((x) => olho.observe(x));
    }
  }
  async function copiar() {
    const d = docs().find((x) => x.id === S.sel), ok = await paraArea(md(d));
    if (!ok) { dizer('Não deu para copiar neste navegador. Selecione o texto da ata e copie.'); return; }
    S.copiou = true; $('#copiar').textContent = 'Copied ✓'; depois(() => { S.copiou = false; const b = $('#copiar'); if (b) b.textContent = 'Copy Minutes'; }, 1500);
    if (d.id !== 'a') dizer('Copiada. Grave a reunião de exemplo para fazer a sua ata.');
    else if (d.motivo) dizer('Você copiou o arquivo sem a ata. Abra o menu do Prosa e use Regenerate Minutes.');
    else { marcar(4); dizer('A ata está copiada. Cole onde quiser: é texto em Markdown.'); }
  }
  async function paraArea(s) {
    try { await navigator.clipboard.writeText(s); return true; } catch { /* tenta o modo antigo */ }
    const a = document.createElement('textarea'); a.value = s; a.style.cssText = 'position:fixed;opacity:0'; ($('#cheia').open ? $('#cheia') : document.body).append(a);
    const foco = document.activeElement; a.select(); let ok = false; try { ok = document.execCommand('copy'); } catch { ok = false; } a.remove(); foco?.focus?.(); return ok;
  }

  // ── Gravação ───────────────────────────────────────────
  function gravar() {
    if (S.dit) return dizer('Termine o ditado antes de gravar.');
    if (S.fase === 'processa') return dizer('Espere um instante: o Mac está preparando a ata.');
    if (S.fase === 'grava') return parar();
    S.fase = 'grava'; S.seg = 0; S.ouvidas = 0; S.reta = 1; S.ini = performance.now(); S.mudo = $('#mudo').checked; S.doc = null; S.sel = null; S.busca = '';
    $('#noti').hidden = true; janela('chamada'); marcar(1); desenhaFalas();
    dizer(S.mudo ? 'O ícone ficou laranja: o som da reunião não está sendo gravado. O menu diz o motivo.' : 'Gravando você e a reunião. Na vida real, avise as pessoas antes.'); ligar();
  }
  function parar() {
    S.fase = 'processa'; S.passo = 'Transcribing…'; marcar(2); janela('chamada'); icone(); desenhaFalas();
    dizer('A transcrição e a separação das vozes acontecem no Mac.');
    depois(() => { const d = gerar(); if (d.motivo && (!d.tr.length || ia() === 'nao')) return pronto(d); escrever(() => pronto(gerar())); }, 1500);
  }
  function escrever(f) { S.passo = 'Writing minutes…'; icone(); dizer(ia() === 'mac' ? 'A IA do próprio Mac escreve a ata.' : 'Só o texto da transcrição vai para a IA escolhida.'); depois(f, 1600); }
  function pronto(d) {
    S.doc = d; S.sel = 'a'; S.fase = 'pronto'; S.passo = ''; icone(); desenhaFalas();
    if (S.jan === 'atas') atas();
    avisar(d.motivo ? 'Transcript saved, but no minutes' : 'Minutes ready ✓', d.motivo ? `${d.motivo}. Click to open the file.` : '2026-07-14_09-30_Meeting.md — click to open.');
    dizer(!d.motivo ? 'A ata está pronta. Abra pelo aviso ou pela janela Atas.' : !d.tr.length ? 'A gravação parou antes da primeira fala. Grave de novo e ouça até o fim.' : ia() === 'nao' ? 'Sem IA, o arquivo traz só a transcrição. Para ter a ata, escolha uma IA nas opções e use Regenerate Minutes.' : 'A IA não respondeu, mas nada se perdeu. Abra o menu do Prosa e use Regenerate Minutes.');
  }
  function refazer() {
    if (!S.doc || S.fase === 'processa') return;
    if (ia() === 'nao') return dizer('Escolha uma IA em Opções da demonstração e tente de novo.');
    $('#falha').checked = false; $('#noti').hidden = true; S.fase = 'processa';
    escrever(() => { S.ouvidas = S.doc.n; pronto(gerar()); });
  }
  function avisar(t, s) { $('#notib b').textContent = t; $('#notib span').textContent = s; $('#noti').hidden = false; }
  $('#notib').onclick = () => { S.sel = 'a'; janela('atas'); $('.doc').focus({ preventScroll: true }); };

  function desenhaFalas(novas) {
    const f = $('#falas'), l = FALAS.slice(0, S.ouvidas);
    const quem = { v: 'Você', l: 'Lia', o: 'Outra voz' };
    if (S.fase === 'grava') {
      const fim = S.seg >= FIM;
      f.innerHTML = l.map((x) => `<p><b>${quem[x.q]}:</b> ${x.s}</p>`).join('') + (fim ? '<p class="sis"><b>A conversa acabou.</b> Aperte ⌘⇧R de novo para parar.</p>' : l.length ? '' : '<p class="sis">A conversa vai começar…</p>');
      f.scrollTop = f.scrollHeight;
    } else if (S.fase === 'processa') f.innerHTML = '<p class="sis"><b>A conversa está virando texto.</b> Você pode continuar usando o Mac.</p>';
    else if (S.fase === 'pronto') f.innerHTML = '<p class="sis"><b>Pronto.</b> Veja o resultado na janela Atas.</p>';
    else f.innerHTML = '<p class="sis"><b>A reunião está para começar.</b> Avise as pessoas e aperte ⌘⇧R.</p>';
    const at = S.fase === 'grava' && S.seg < FIM && l.length ? l[l.length - 1].q : '';
    $$('.gente li').forEach((li) => li.classList.toggle('fala', li.dataset.q === at));
  }
  function icone() {
    const g = S.fase === 'grava';
    $('#icone .rec').hidden = !g || S.mudo; $('#icone svg').style.display = g ? 'none' : ''; $('#icone').classList.toggle('pro', g && !!S.mudo);
    $('#icotxt').textContent = g ? (S.mudo ? '⚠︎ ' : '') + ms(Math.min(59, Math.floor(S.seg))) : S.passo ? `⌛ ${S.passo}` : '';
    $('#iconome').textContent = g ? (S.mudo ? 'Gravando com um problema, menu do Prosa' : 'Gravando, menu do Prosa') : 'Menu do Prosa';
    $('#kgravar').classList.toggle('grava', g); $('#kgravar span').textContent = g ? 'Parar' : 'Gravar';
    $('#kgravar').setAttribute('aria-disabled', S.fase === 'processa' || !!S.dit); $('#kditar').setAttribute('aria-disabled', g || S.fase === 'processa');
  }

  // ── Animação da demonstração (só enquanto algo acontece) ─
  let ult = 0;
  function ligar() { if (!quadro) { ult = performance.now(); quadro = requestAnimationFrame(passoAnim); } }
  function passoAnim(t) {
    const dt = Math.min(0.1, (t - ult) / 1000); ult = t; quadro = 0;
    if (S.fase === 'grava') {
      const s = Math.min(FIM, ((t - S.ini) / 1000) * VEL), n = FALAS.filter((f) => f.t <= s).length;
      const mudou = Math.floor(s) !== Math.floor(S.seg), fim = s >= FIM && S.seg < FIM; S.seg = s;
      if (n !== S.ouvidas || fim) { S.ouvidas = n; desenhaFalas(); if (fim) dizer('A conversa acabou. Aperte ⌘⇧R de novo para parar.'); }
      if (mudou) icone();
    }
    const falando = S.fase === 'grava' && S.seg >= FALAS[0].t && S.seg < FIM;
    S.amp += ((S.fase === 'grava' ? (falando ? 1 : 0.35) : S.fase === 'processa' ? 1 : 0) - S.amp) * Math.min(1, dt * 5);
    if (S.fase === 'processa') S.reta = Math.max(-0.5, S.reta - dt * 0.75);
    S.fimDit += dt; palco(t / 1000); if (S.dit) pilula(t / 1000);
    if (S.fase === 'grava' || S.fase === 'processa' || S.dit || S.amp > 0.01) ligar();
  }
  function palco(t) {
    const a = calmo ? (S.fase === 'grava' ? 14 : 0) : 18 * S.amp, f = calmo ? 0 : t * 5;
    [['#p1', 40], ['#p2', 80]].forEach(([id, y]) => $(id).setAttribute('d', onda(20, y, 560, a, 150, f, S.reta, 5)));
  }
  function pilula(t) {
    const a = S.dit.fase === 'fim' ? 2.2 : 3.4, f = calmo ? 0 : t * 4;
    $('#q1').setAttribute('d', onda(2, 8.5, 68, a, 56, f, 1, 2)); $('#q2').setAttribute('d', onda(2, 17.5, 68, a, 56, f, 1, 2));
  }

  // ── Janelas e menu ─────────────────────────────────────
  function janela(n) {
    S.jan = n;
    $$('.jan').forEach((j) => { j.hidden = j.id !== `j-${n}`; });
    $$('.dock button').forEach((b) => b.setAttribute('aria-pressed', b.dataset.j === n));
    $('#nomejan').textContent = { chamada: 'Chamada', atas: 'Prosa', email: 'E-mail' }[n];
    if (n === 'atas') { $('#noti').hidden = true; $('#j-atas').classList.remove('lst'); atas(); if (!S.doc) dizer('Estas são atas antigas de exemplo. Grave a reunião para fazer a sua.'); }
  }
  $$('.dock button').forEach((b) => { b.onclick = () => janela(b.dataset.j); });
  function menu(abre, foco = true) {
    const m = $('#menu'); if (m.hidden === !abre) return;
    m.hidden = !abre; $('#icone').setAttribute('aria-expanded', abre);
    if (!abre) { if (foco) $('#icone').focus(); return; }
    const g = S.fase === 'grava', it = [];
    const st = g ? `Recording${S.mudo ? ' (with a problem)' : ''} — ${ms(Math.floor(S.seg))}` : S.passo || 'Ready — ⌘⇧R to record';
    it.push(`<p>${st}</p>${g && S.mudo ? `<p>⚠︎ ${SEM_SOM}</p>` : ''}<hr>`);
    if (S.fase !== 'processa') it.push(`<button type="button" data-a="gravar">${g ? 'Stop Recording' : 'Start Recording'}</button><hr>`);
    it.push('<button type="button" data-a="atas">Open Minutes…</button>');
    if (S.doc && S.fase === 'pronto') it.push('<button type="button" data-a="refazer">Regenerate Minutes from .md…</button>');
    it.push(`<hr><p>Meeting Language: Portuguese (Brazil)</p><p>Minutes Written By: ${IAS[ia()][0]}</p><p>Dictation: ⌥Space</p>`);
    m.innerHTML = it.join('');
    $$('button', m).forEach((b) => { b.onclick = () => { menu(false); ({ gravar, refazer, atas: () => { if (S.doc) S.sel = 'a'; janela('atas'); } })[b.dataset.a](); }; });
    $('button', m).focus();
  }
  $('#icone').onclick = () => menu($('#menu').hidden);
  $('#menu').onkeydown = (e) => {
    const b = $$('#menu button'), i = b.indexOf(document.activeElement);
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); b[(i + (e.key === 'ArrowDown' ? 1 : b.length - 1)) % b.length].focus(); }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); menu(false); } else if (e.key === 'Tab') menu(false);
  };
  document.addEventListener('pointerdown', (e) => { if (!$('#menu').hidden && !e.target.closest('#menu,#icone')) menu(false, false); });
  $('#kgravar').onclick = gravar;

  // ── Ditado ─────────────────────────────────────────────
  const DITO = 'Oi, Lia, é, a gente se fala na terça, não, na quarta, sobre as barracas.'.split(' ');
  const LIMPO = 'Oi, Lia, a gente se fala na quarta sobre as barracas.';
  const campo = $('#texto'); let ap = 0, ultimoLimpo = 0;
  function ditar() {
    if (S.dit || S.fase === 'grava' || S.fase === 'processa') { if (!S.dit) dizer(S.fase === 'grava' ? 'Na demonstração, pare a gravação antes de ditar.' : 'Espere um instante: o Mac está preparando a ata.'); return false; }
    janela('email'); clearTimeout(ultimoLimpo); $('#noti').hidden = true;
    const base = campo.value && !/\s$/.test(campo.value) ? campo.value + ' ' : campo.value;
    S.dit = { base, n: 0, maos: false, fase: 'ouve' };
    $('#pil').hidden = false; $('#pil i').hidden = true; $('#kditar').classList.add('aperta'); $('#dnota').textContent = ''; icone();
    dizer('Ouvindo. O texto é de exemplo: seu microfone não é usado.');
    const diz = () => { if (!S.dit || S.dit.fase !== 'ouve') return; if (S.dit.n < DITO.length) { S.dit.n += 1; campo.value = S.dit.base + DITO.slice(0, S.dit.n).join(' '); depois(diz, 240); } else dizer(S.dit.maos ? 'Aperte de novo para terminar.' : 'Solte para terminar.'); };
    depois(diz, 350); ligar(); return true;
  }
  function soltar() {
    const d = S.dit; if (!d || d.fase !== 'ouve') return;
    d.fase = 'fim'; $('#kditar').classList.remove('aperta');
    depois(() => {
      const tudo = d.n === DITO.length; S.dit = null; $('#pil').hidden = true; $('#kditar span').textContent = 'Segure e dite'; icone();
      if (d.n < 3) { campo.value = d.base; dizer('Segure um pouco mais, até as palavras aparecerem.'); return; }
      if (!tudo) campo.value = campo.value.replace(/[,.]?$/, '.');
      marcar(4);
      if (!tudo || ia() === 'nao' || $('#falha').checked) { $('#dnota').textContent = ia() === 'nao' ? 'Sem IA, o texto fica como foi dito.' : $('#falha').checked ? 'A IA não respondeu: o texto fica como foi dito.' : ''; dizer('O texto ficou onde estava o cursor.'); return; }
      const visto = campo.value; dizer('O texto já está no lugar. A IA ainda vai limpar a fala.');
      ultimoLimpo = depois(() => { if (campo.value !== visto) { $('#dnota').textContent = 'Você mexeu no texto, então a limpeza foi deixada de lado.'; return; } campo.value = d.base + LIMPO; $('#dnota').textContent = 'A IA tirou o “é” e deixou só a versão final: quarta.'; dizer('Ditado pronto, no lugar do cursor.'); }, 1700);
    }, 220);
  }
  const kd = $('#kditar');
  const aperta = () => { if (S.dit?.maos) { soltar(); ap = 0; return; } ap = ditar() ? performance.now() : 0; };
  const larga = () => { if (!ap || !S.dit) return; if (performance.now() - ap < 300) { S.dit.maos = true; $('#pil i').hidden = false; $('#kditar span').textContent = 'Terminar'; dizer('Mãos livres: aperte de novo para terminar.'); } else soltar(); ap = 0; };
  kd.addEventListener('pointerdown', (e) => { if (e.button) return; try { kd.setPointerCapture(e.pointerId); } catch { /* sem captura */ } aperta(); });
  kd.addEventListener('pointerup', larga); kd.addEventListener('pointercancel', larga);
  kd.addEventListener('contextmenu', (e) => e.preventDefault());
  kd.addEventListener('keydown', (e) => { if ((e.key === ' ' || e.key === 'Enter') && !e.repeat) { e.preventDefault(); aperta(); } else if (e.key === ' ' || e.key === 'Enter') e.preventDefault(); });
  kd.addEventListener('keyup', (e) => { if (e.key === ' ' || e.key === 'Enter') { e.preventDefault(); larga(); } });
  kd.addEventListener('blur', () => { if (S.dit && !S.dit.maos) soltar(); });
  // Leitores de tela mandam só o clique: vira mãos livres.
  kd.addEventListener('click', (e) => { if (e.detail === 0) { aperta(); larga(); } });

  // ── Opções, tela cheia e começo ────────────────────────
  function opcoes() { $('#sai').textContent = IAS[ia()][1]; $('#falha').disabled = ia() === 'nao'; }
  $$('input[name=ia]').forEach((r) => { r.onchange = opcoes; });
  $('#reiniciar').onclick = () => { zerar(); dizer('Demonstração recomeçada.'); };
  function zerar() {
    tempos.forEach(clearTimeout); tempos.clear(); cancelAnimationFrame(quadro); quadro = 0; olho?.disconnect();
    S = novo(); ap = 0; campo.value = ''; $('#dnota').textContent = ''; $('#pil').hidden = true; $('#noti').hidden = true; $('#kditar span').textContent = 'Segure e dite'; kd.classList.remove('aperta');
    menu(false, false); janela('chamada'); icone(); desenhaFalas(); tarefas(); opcoes(); palco(0); dizer('Comece pela tecla ⌘⇧R.');
  }
  const cheia = $('#cheia'), demo = $('#demo');
  $('#abrir').onclick = () => { cheia.append(demo); cheia.showModal(); document.documentElement.style.overflow = 'hidden'; cheia.scrollTop = 0; $('#voltar').focus(); };
  $('#voltar').onclick = () => cheia.close();
  cheia.addEventListener('cancel', (e) => { if (!$('#menu').hidden) { e.preventDefault(); menu(false); } });
  cheia.addEventListener('close', () => { $('#lugar').append(demo); document.documentElement.style.overflow = ''; $('#abrir').focus(); });
  matchMedia('(min-width:901px)').addEventListener('change', (e) => { if (e.matches && cheia.open) cheia.close(); });
  $$('.levar').forEach((b) => { b.onclick = async () => {
    const u = 'https://github.com/AugustoNaves/prosa', ok = await paraArea(u);
    $(`#${b.dataset.aviso}`).textContent = ok ? 'Endereço copiado. Abra no seu computador.' : `Abra no seu computador: ${u}`;
  }; });
  $$('.copiar-cmd').forEach((b) => { b.onclick = async () => {
    const ok = await paraArea($('#comando').textContent.trim());
    $(`#${b.dataset.aviso}`).textContent = ok ? 'Comando copiado. Cole no Terminal e aperte Enter.' : 'Não deu para copiar. Selecione o comando e copie.';
  }; });

  // ── Telas ──────────────────────────────────────────────
  const abas = $$('.abas [role=tab]');
  function aba(n, foco) {
    abas.forEach((a, k) => { a.setAttribute('aria-selected', k === n); a.tabIndex = k === n ? 0 : -1; $(`#${a.getAttribute('aria-controls')}`).hidden = k !== n; });
    if (foco) abas[n].focus();
  }
  abas.forEach((a, n) => {
    a.onclick = () => aba(n);
    a.onkeydown = (e) => { const p = { ArrowRight: (n + 1) % abas.length, ArrowLeft: (n + abas.length - 1) % abas.length, Home: 0, End: abas.length - 1 }[e.key]; if (p !== undefined) { e.preventDefault(); aba(p, true); } };
  });
  document.documentElement.classList.add('js'); $('.abas').hidden = false; aba(0);
  zerar();
})();
