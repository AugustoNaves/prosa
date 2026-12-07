(() => {
  'use strict';
  // Versão de teste para Windows. Nunca usa /releases/latest, que é a versão para Mac.
  const GH = 'https://github.com/AugustoNaves/prosa';
  const RESERVA = `${GH}/releases/tag/windows-v0.2.0`;
  const API = 'https://api.github.com/repos/AugustoNaves/prosa/releases?per_page=30';
  const BAIXA = `${GH}/releases/download/`;
  const plat = navigator.userAgentData?.platform || navigator.userAgent || '';
  const ehWindows = /windows/i.test(plat);
  const botoes = [...document.querySelectorAll('.win-baixar')];
  const mb = (n) => `${(n / 1e6).toLocaleString('pt-BR', { maximumFractionDigits: 1 })} MB`;
  let achada = null, busca = null;

  // Pergunta ao GitHub qual é a versão de teste mais nova e pega o instalador dela.
  function buscar() {
    busca ??= (async () => {
      const parar = new AbortController(), t = setTimeout(() => parar.abort(), 5000);
      try {
        const r = await fetch(API, { signal: parar.signal, credentials: 'omit', referrerPolicy: 'no-referrer', headers: { Accept: 'application/vnd.github+json' } });
        if (!r.ok) throw new Error(String(r.status));
        const v = (await r.json())
          .filter((x) => !x.draft && /^windows-v\d/.test(x.tag_name))
          .sort((a, b) => Date.parse(b.published_at) - Date.parse(a.published_at))[0];
        const a = v?.assets?.find((x) => /-setup\.exe$/i.test(x.name) && String(x.browser_download_url).startsWith(BAIXA + v.tag_name + '/'));
        if (!a) throw new Error('sem instalador');
        achada = { url: a.browser_download_url, tag: v.tag_name, ver: v.tag_name.replace(/^windows-v/, ''), tam: a.size, pag: `${GH}/releases/tag/${v.tag_name}` };
        botoes.forEach((b) => { b.href = achada.url; });
        document.querySelectorAll('.win-info').forEach((e) => { e.textContent = `Versão ${achada.ver} · instalador de ${mb(achada.tam)}`; });
        document.querySelectorAll('.win-pag').forEach((e) => { e.href = achada.pag; });
        document.querySelectorAll('.win-guia').forEach((e) => { e.href = `${GH}/blob/${achada.tag}/windows/LEIA-ME.md`; });
      } catch { achada = null; } finally { clearTimeout(t); }
      return achada;
    })();
    return busca;
  }

  // Um clique baixa. Se o GitHub não responder, abre a página da versão.
  botoes.forEach((b) => b.addEventListener('click', async (e) => {
    if (achada) return;
    e.preventDefault();
    const v = await buscar();
    location.assign(v ? v.url : RESERVA);
  }));

  if (ehWindows) {
    document.documentElement.classList.add('win');
    document.querySelectorAll('[data-win]').forEach((e) => { e.textContent = e.dataset.win; });
    buscar();
  }
})();
