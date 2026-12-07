**Versão de teste, para poucos convidados.** Sem assinatura digital: o Windows vai mostrar um aviso na instalação. Como instalar e o que mandar de volta: [LEIA-ME](https://github.com/AugustoNaves/prosa/blob/windows-v0.1.1/windows/LEIA-ME.md).

O que esta versão faz:
- Grava o microfone e o som do computador em duas faixas, a partir do ícone na bandeja.
- Ao parar, transcreve **no próprio PC** (whisper.cpp, modelo small de cerca de 190 MB, baixado na primeira vez e conferido pelo SHA-256).
- Gera a ata `.md` em `Documentos\Meeting Minutes`, no mesmo formato do Prosa para Mac.
- **Novo na 0.1.1:** resumo por IA **com a sua conta, sem chave de API**, pelo Claude Code instalado e conectado no PC (sua assinatura do Claude). A janela de configurações mostra a conta em uso e o comando para entrar. Também pelo Gemini no Antigravity CLI (sua conta Google), para reuniões de até cerca de 25 minutos.
- Resumo com a sua própria chave de API (Claude, OpenAI, Gemini, Ollama ou outro serviço compatível) continua disponível. "Sem IA" é o padrão. Só o texto sai do PC, nunca o áudio.

Ainda não faz: separar as vozes das pessoas, ditado, atualização automática.

Arquivos:
- `Prosa-0.1.1-x64-setup.exe`: instalador, por usuário, sem senha de administrador.
- `Prosa-0.1.1-x64-portable.zip`: a mesma coisa sem instalar (descompacte e abra `Prosa.exe`).
- `SHA256SUMS.txt`: para conferir os arquivos.

Requisitos: Windows 11 (ou Windows 10 com WebView2), processador x64 com AVX2 (quase todos de 2015 para cá), 1 GB de memória livre durante a transcrição.
