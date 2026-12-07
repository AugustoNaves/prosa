# Prosa para Windows 0.2: versão de teste

Obrigado por testar! O Prosa grava uma reunião (o seu microfone e o som do computador) e escreve a ata **no próprio PC**. O áudio nunca sai do computador.

Esta é uma versão de teste: além de ver se funciona, ela mede **quanto tempo um PC comum leva para transcrever**. É a informação que mais falta.

**Novo na 0.2:** a ata separa as pessoas da reunião pela voz (**[Pessoa 1]**, **[Pessoa 2]**…) e há **ditado** em qualquer aplicativo, com um atalho de teclado. Os dois funcionam no próprio PC.

## 1. Instalar (5 minutos)

1. Na [página da versão](https://github.com/AugustoNaves/prosa/releases/tag/windows-v0.2.0), baixe `Prosa-0.2.0-x64-setup.exe`.
2. Abra o arquivo. Como esta versão não tem assinatura digital, o Windows mostra **"O Windows protegeu o computador"**. Clique em **Mais informações** e depois em **Executar assim mesmo**. Não desligue nenhuma proteção do Windows: não é preciso.
3. A instalação é só para o seu usuário e não pede senha de administrador.

Se o instalador não abrir, use `Prosa-0.2.0-x64-portable.zip`: descompacte numa pasta e abra `Prosa.exe` (o mesmo aviso pode aparecer).

## 2. Primeira vez

1. Abre a janela de configurações. Clique em **Baixar o modelo** (cerca de 190 MB, uma vez só).
2. Idioma das reuniões: Português.
3. Resumo por IA: escolha **Claude Code (sua conta Claude, sem chave)** e siga "Resumo com a sua conta" abaixo. Só o texto da transcrição vai para o Claude, nunca o áudio. (Também dá para usar uma chave de API, cobrada à parte, ou deixar **Sem IA**.)
4. **Áudio**: deixe ligado **Separar as pessoas da reunião pela voz**. Na primeira reunião, o Prosa baixa os modelos de voz (cerca de 33 MB, uma vez só); o andamento aparece ao passar o mouse no ícone.
5. **Ditado**: deixe ligado. O atalho padrão é **Ctrl+Alt+Espaço** (dá para trocar ali mesmo).
6. Clique em **Salvar**.

### Resumo com a sua conta, sem chave de API

O Prosa usa o Claude Code instalado e conectado no seu PC, com a sua assinatura do Claude (Pro, Max ou de equipe). Uma vez só:

1. Abra o **PowerShell** (menu Iniciar → digite "PowerShell") e rode o instalador oficial do Claude Code:
   ```
   irm https://claude.ai/install.ps1 | iex
   ```
   Não precisa ser administrador. Se ao final ele avisar que a pasta não está no PATH, tudo bem: o Prosa acha o programa sozinho.
2. Na janela do Prosa, escolha **Claude Code (sua conta Claude, sem chave)** e clique em **Verificar a conta**.
3. Se aparecer "sem conta conectada", clique em **Copiar** ao lado do comando (`claude auth login`), cole no PowerShell, aperte Enter e entre na sua conta no navegador que abrir. Depois clique de novo em **Verificar a conta**: aparece a conta em uso.
4. Modelo: pode deixar o sugerido. Clique em **Salvar**.

Se você tem mais de uma conta, cada uma fica numa pasta própria do Claude Code: informe a pasta em **Pasta da conta** (em branco, a conta padrão). Se houver uma chave de API no ambiente do Windows, o Prosa a ignora, para não cobrar à parte.

Alternativa: **Gemini pelo Antigravity (sua conta Google)**. Instale com `irm https://antigravity.google/cli/install.ps1 | iex`, rode `agy` uma vez e entre com a sua conta Google. No Windows ele só aceita reuniões de até cerca de 25 minutos.

O Prosa fica no **ícone da bandeja**, perto do relógio. Se não aparecer, ele está escondido na setinha **^**: arraste-o para fora, para ficar sempre à vista.

## 3. Testar a gravação

Use áudio de teste, não uma reunião real de outras pessoas sem o consentimento delas. Por exemplo: um podcast ou vídeo em português **com duas ou mais pessoas conversando**, tocando nos alto-falantes (ou nos fones), e você comentando por cima de vez em quando.

1. Clique no ícone do Prosa e em **Iniciar gravação**. O ícone ganha um ponto vermelho.
2. Deixe tocar e fale por **pelo menos 10 minutos** (se puder, faça também um teste de 30 minutos).
3. Clique no ícone e em **Parar e gerar a ata**. O Prosa transcreve; o andamento aparece ao passar o mouse no ícone.
4. Quando terminar, aparece o aviso **Ata pronta**. Abra pelo ícone: **Abrir a última ata**.

Enquanto ele transcreve, use o PC normalmente e repare se ele ficou lento.

Na ata, as falas do som do computador aparecem como **[Pessoa 1]**, **[Pessoa 2]**… (numeradas na ordem em que falam pela primeira vez). Se só uma voz foi ouvida, ou se a separação não deu certo, aparecem como **[Reunião]**, como antes. Com a IA ligada, ela troca "Pessoa 1" pelo nome quando a conversa deixa claro quem é.

## 4. Testar o ditado

1. Abra o Bloco de Notas (ou o Word, o navegador, um chat) e clique onde quer escrever.
2. **Toque** em **Ctrl+Alt+Espaço** e solte. Aparece uma barrinha escura embaixo da tela, **Ouvindo…**. Fale uma ou duas frases.
3. Toque de novo em **Ctrl+Alt+Espaço**. A barrinha mostra **Escrevendo…** e, em alguns segundos, o texto aparece onde estava o cursor.
4. Agora o outro jeito: **segure** **Ctrl+Alt+Espaço** enquanto fala e **solte** no fim.
5. Faça um ditado curto (uns 10 segundos) e um longo (cerca de 1 minuto) e repare quanto tempo o texto leva para aparecer depois que você para.
6. Copie alguma coisa antes de ditar e cole (Ctrl+V) depois: deve voltar o que você tinha copiado, não o texto ditado.

O ditado ouve no máximo 10 minutos. Se não der para colar (por exemplo, num programa aberto como administrador), o texto fica na área de transferência e um aviso diz para usar Ctrl+V. Se escolheu uma IA, dá para ligar **Pedir à IA que corrija o texto ditado**: ela tira os "é…", acerta a pontuação, e o texto demora um pouco mais; se você digitar ou clicar enquanto isso, o texto é colado sem a correção.

## 5. O que mandar de volta

1. **O registro de eventos**: ícone do Prosa → **Abrir o registro de eventos** (o arquivo é `%LOCALAPPDATA%\Prosa\logs\prosa.log`). Mande o arquivo.
   - Ele traz o modelo do processador, a memória, a versão do Windows, os nomes dos dispositivos de áudio e os tempos de cada etapa. **Não traz nada do que foi dito.** Dê uma olhada antes de mandar, se quiser.
   - A linha mais importante começa com `Measurement: meeting of`: é o tempo de transcrição dividido pela duração do áudio.
   - `Measurement: voices` mostra quantas pessoas foram separadas e quanto tempo isso levou; `Measurement: dictation` mostra quanto tempo o ditado levou do fim da fala até o texto.
2. Suas impressões, em poucas linhas:
   - O resumo saiu? Os nomes das pessoas apareceram certos?
   - O texto ficou bom? As falas do **[Você]** e das outras pessoas saíram do lado certo?
   - As pessoas foram separadas certo? Quantas eram e quantas o Prosa achou?
   - O ditado colou o texto no lugar certo? Quanto tempo levou? O atalho atrapalhou algum programa?
   - Quanto tempo levou, mais ou menos? O PC ficou lento enquanto transcrevia?
   - Algo deu errado ou confundiu?
3. A ata (`.md`) só se o áudio era de teste e você quiser.

## Se algo der errado

- **Não gravou o microfone**: Configurações do Windows → Privacidade e segurança → Microfone → ligue "Permitir que aplicativos da área de trabalho acessem o microfone".
- **A ata não foi gerada**: a gravação fica guardada. No ícone, use **Processar gravações pendentes**.
- **O atalho do ditado não funciona**: outro programa pode já usar **Ctrl+Alt+Espaço**. Escolha outro em Configurações → Ditado (por exemplo `Ctrl+Win+D`) e salve.
- **"Este processador não tem AVX2"**: esta versão de teste não roda nesse PC. Conte para mim.

## Desinstalar

Configurações do Windows → Aplicativos → Aplicativos instalados → Prosa → Desinstalar. As atas ficam em `Documentos\Meeting Minutes`; os modelos e o registro, em `%LOCALAPPDATA%\Prosa` (pode apagar essa pasta).

## O que esta versão ainda não faz

- Digitar o ditado enquanto você fala (no Mac ele aparece ao vivo; aqui, no fim).
- Separar as vozes das pessoas que estão na mesma sala que você, pelo microfone (só as do som do computador são separadas).
- Atualização automática.
