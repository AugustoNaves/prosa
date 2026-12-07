**Versão de teste, para poucos convidados.** Sem assinatura digital: o Windows vai mostrar um aviso na instalação. Como instalar, testar e o que mandar de volta: [LEIA-ME](https://github.com/AugustoNaves/prosa/blob/windows-v0.2.1/windows/LEIA-ME.md).

**Novo na 0.2.1** (depois do primeiro teste num PC de verdade):
- A primeira vez é um **passo a passo**, como no Mac: testa o microfone e o som do computador, baixa o modelo de fala, escolhe o atalho do ditado e a IA, e pergunta se o Prosa abre com o Windows.
- O atalho do ditado é **gravado apertando as teclas**, e o Prosa avisa na hora se outro programa já o usa.
- O ditado tem **limite de tempo**, mostra a porcentagem e o tempo, tem um botão **Cancelar** (na barrinha e no ícone) e explica o erro quando não dá certo.
- **Testar o resumo**: escreve a ata de uma conversa inventada com a IA escolhida e diz o que fazer quando não funciona. Para o Claude Code, um botão **Entrar na conta** abre o login, e se a assinatura não tiver o modelo escolhido, ele usa o modelo padrão da conta.
- As listas de opções ficaram legíveis no modo escuro.

O que esta versão faz:
- Grava o microfone e o som do computador em duas faixas, a partir do ícone na bandeja.
- Ao parar, transcreve **no próprio PC** (whisper.cpp, modelo small de cerca de 190 MB, baixado na primeira vez e conferido pelo SHA-256).
- **Novo na 0.2: separa as pessoas da reunião pela voz**, no próprio PC: as falas do som do computador saem como **[Pessoa 1]**, **[Pessoa 2]**… (com uma voz só, ou se a separação falhar, **[Reunião]**). Usa sherpa-onnx com os modelos pyannote segmentation 3.0 e WeSpeaker ResNet34 (cerca de 33 MB, baixados na primeira reunião e conferidos pelo SHA-256). No CI (4 núcleos), ela acrescentou de 1 a 2 minutos a uma reunião de 10 minutos e de 4 a 10 minutos a uma de 50 (varia com a máquina).
- **Novo na 0.2: ditado em qualquer aplicativo.** Toque em **Ctrl+Alt+Espaço** para começar e de novo para parar, ou segure enquanto fala. O texto é transcrito no PC, corrigido pelo glossário e colado onde está o cursor; a área de transferência volta a ser o que era. No CI, o texto ficou pronto cerca de 10 s depois de parar um ditado de 10 s, e 33 s depois de um de 1 minuto. Opcional: a IA escolhida corrige o texto antes de colar.
- Gera a ata `.md` em `Documentos\Meeting Minutes`, no mesmo formato do Prosa para Mac.
- Resumo por IA com a sua conta (Claude Code ou Gemini no Antigravity), sem chave de API, ou com a sua própria chave (Claude, OpenAI, Gemini, Ollama ou outro serviço compatível). "Sem IA" é o padrão. Só o texto sai do PC, nunca o áudio.

Ainda não faz: digitar o ditado enquanto você fala (o texto aparece no fim), separar as vozes de quem está na mesma sala pelo microfone, atualização automática.

Arquivos:
- `Prosa-0.2.1-x64-setup.exe`: instalador, por usuário, sem senha de administrador.
- `Prosa-0.2.1-x64-portable.zip`: a mesma coisa sem instalar (descompacte e abra `Prosa.exe`).
- `SHA256SUMS.txt`: para conferir os arquivos.

Requisitos: Windows 11 (ou Windows 10 com WebView2), processador x64 com AVX2 (quase todos de 2015 para cá), 1 GB de memória livre durante a transcrição.
