# Prosa para Windows 0.1.1: versão de teste

Obrigado por testar! O Prosa grava uma reunião (o seu microfone e o som do computador) e escreve a ata **no próprio PC**. O áudio nunca sai do computador.

Esta é uma versão de teste: além de ver se funciona, ela mede **quanto tempo um PC comum leva para transcrever**. É a informação que mais falta.

## 1. Instalar (5 minutos)

1. Na [página da versão](https://github.com/AugustoNaves/prosa/releases/tag/windows-v0.1.1), baixe `Prosa-0.1.1-x64-setup.exe`.
2. Abra o arquivo. Como esta versão não tem assinatura digital, o Windows mostra **"O Windows protegeu o computador"**. Clique em **Mais informações** e depois em **Executar assim mesmo**. Não desligue nenhuma proteção do Windows: não é preciso.
3. A instalação é só para o seu usuário e não pede senha de administrador.

Se o instalador não abrir, use `Prosa-0.1.1-x64-portable.zip`: descompacte numa pasta e abra `Prosa.exe` (o mesmo aviso pode aparecer).

## 2. Primeira vez

1. Abre a janela de configurações. Clique em **Baixar o modelo** (cerca de 190 MB, uma vez só).
2. Idioma das reuniões: Português.
3. Resumo por IA: escolha **Claude Code (sua conta Claude, sem chave)** e siga "Resumo com a sua conta" abaixo. Só o texto da transcrição vai para o Claude, nunca o áudio. (Também dá para usar uma chave de API, cobrada à parte, ou deixar **Sem IA**.)
4. Clique em **Salvar**.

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

## 3. Testar

Use áudio de teste, não uma reunião real de outras pessoas sem o consentimento delas. Por exemplo: um podcast ou vídeo em português tocando nos alto-falantes (ou nos fones), e você comentando por cima de vez em quando.

1. Clique no ícone do Prosa e em **Iniciar gravação**. O ícone ganha um ponto vermelho.
2. Deixe tocar e fale por **pelo menos 10 minutos** (se puder, faça também um teste de 30 minutos).
3. Clique no ícone e em **Parar e gerar a ata**. O Prosa transcreve; o andamento aparece ao passar o mouse no ícone.
4. Quando terminar, aparece o aviso **Ata pronta**. Abra pelo ícone: **Abrir a última ata**.

Enquanto ele transcreve, use o PC normalmente e repare se ele ficou lento.

## 4. O que mandar de volta

1. **O registro de eventos**: ícone do Prosa → **Abrir o registro de eventos** (o arquivo é `%LOCALAPPDATA%\Prosa\logs\prosa.log`). Mande o arquivo.
   - Ele traz o modelo do processador, a memória, a versão do Windows, os nomes dos dispositivos de áudio e os tempos de cada etapa. **Não traz nada do que foi dito.** Dê uma olhada antes de mandar, se quiser.
   - A linha mais importante começa com `Measurement: meeting of`: é o tempo de transcrição dividido pela duração do áudio.
2. Suas impressões, em poucas linhas:
   - O resumo saiu? Os nomes das pessoas apareceram certos?
   - O texto ficou bom? As falas do **[Você]** e da **[Reunião]** saíram do lado certo?
   - Quanto tempo levou, mais ou menos? O PC ficou lento enquanto transcrevia?
   - Algo deu errado ou confundiu?
3. A ata (`.md`) só se o áudio era de teste e você quiser.

## Se algo der errado

- **Não gravou o microfone**: Configurações do Windows → Privacidade e segurança → Microfone → ligue "Permitir que aplicativos da área de trabalho acessem o microfone".
- **A ata não foi gerada**: a gravação fica guardada. No ícone, use **Processar gravações pendentes**.
- **"Este processador não tem AVX2"**: esta versão de teste não roda nesse PC. Conte para mim.

## Desinstalar

Configurações do Windows → Aplicativos → Aplicativos instalados → Prosa → Desinstalar. As atas ficam em `Documentos\Meeting Minutes`; o modelo e o registro, em `%LOCALAPPDATA%\Prosa` (pode apagar essa pasta).

## O que esta versão ainda não faz

Separar as vozes de cada pessoa, ditado e atualização automática.
