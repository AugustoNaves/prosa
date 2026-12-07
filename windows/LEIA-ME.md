# Prosa para Windows 0.1: versão de teste

Obrigado por testar! O Prosa grava uma reunião (o seu microfone e o som do computador) e escreve a ata **no próprio PC**. O áudio nunca sai do computador.

Esta é uma versão de teste: além de ver se funciona, ela mede **quanto tempo um PC comum leva para transcrever**. É a informação que mais falta.

## 1. Instalar (5 minutos)

1. Na [página da versão](https://github.com/AugustoNaves/prosa/releases/tag/windows-v0.1.0), baixe `Prosa-0.1.0-x64-setup.exe`.
2. Abra o arquivo. Como esta versão não tem assinatura digital, o Windows mostra **"O Windows protegeu o computador"**. Clique em **Mais informações** e depois em **Executar assim mesmo**. Não desligue nenhuma proteção do Windows: não é preciso.
3. A instalação é só para o seu usuário e não pede senha de administrador.

Se o instalador não abrir, use `Prosa-0.1.0-x64-portable.zip`: descompacte numa pasta e abra `Prosa.exe` (o mesmo aviso pode aparecer).

## 2. Primeira vez

1. Abre a janela de configurações. Clique em **Baixar o modelo** (cerca de 190 MB, uma vez só).
2. Idioma das reuniões: Português.
3. Resumo por IA: pode deixar **Sem IA**. Se quiser testar o resumo, há dois jeitos. Nos dois, só o texto vai para o serviço, nunca o áudio:
   - **Com a sua conta, sem chave** (na próxima versão de teste): veja "Resumo com a sua conta" abaixo.
   - **Com uma chave de API** (Claude, OpenAI ou Gemini): escolha o serviço, cole a chave, clique em **Testar a conexão** e escolha o modelo. O uso é cobrado à parte.
4. Clique em **Salvar**.

### Resumo com a sua conta, sem chave de API

O Prosa usa o programa da IA já instalado e conectado no seu PC, com a sua assinatura:

- **Claude Code (sua conta Claude)**. Instale pelo PowerShell com `irm https://claude.ai/install.ps1 | iex`. Na janela do Prosa, escolha essa opção e clique em **Verificar a conta**. Se não estiver conectado, o Prosa mostra o comando para entrar (`claude auth login`): clique em **Copiar**, cole no PowerShell e siga o navegador. Ele mostra qual conta está em uso. Se você tem mais de uma conta, cada uma fica numa pasta própria do Claude Code: informe a pasta em **Pasta da conta** (em branco, a conta padrão). Se houver uma chave de API no ambiente do Windows, o Prosa a ignora, para não cobrar à parte.
- **Gemini pelo Antigravity (sua conta Google)**. Instale pelo PowerShell com `irm https://antigravity.google/cli/install.ps1 | iex`, rode `agy` uma vez e entre com a sua conta Google. No Windows ele só aceita reuniões de até cerca de 25 minutos; para as mais longas, use o Claude Code.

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
