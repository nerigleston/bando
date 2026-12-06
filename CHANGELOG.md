# Mudanças

## Não lançado

### Canvas da equipe

- O zoom do Canvas não mexe mais no terminal. O terminal de cada nó guarda o tamanho de 100% (mesmas colunas e linhas, mesma fonte) e o zoom só amplia ou reduz o desenho, como numa imagem. Antes, cada passo de zoom mudava colunas e linhas, o tmux redimensionava a janela e o agente redesenhava a tela, e com a fonte padrão (13 pt) a letra travava em 8 pt a partir de 67% de zoom, enquanto a janela continuava encolhendo.
- Abaixo de 80% de zoom, a letra do terminal e o texto do cabeçalho e do rodapé param de diminuir (ficam em 80%, uns 9,6 pt) e o nó segue encolhendo: o terminal mostra menos colunas e linhas, e a letra fica maior em relação ao nó. Um nó padrão (390 × 290) mostra uns 31 × 7 caracteres a 50%; um nó grande, mais. A grade do tmux só muda quando o zoom assenta (cerca de 0,2 s depois do último gesto), não a cada passo do pinça. Quando não cabe um terminal legível (menos de 150 × 64 pontos), o nó vira um cartão compacto com nome, estado e modelo em letra fixa. Nós em cartão compacto e nós fora da tela desanexam o terminal (o tmux segue rodando).
- Ligações em linha contínua, só com retas e cantos de 90 graus, sem curva e sem tracejado. A linha sai pela direita do nó de origem e entra pela esquerda do destino. Quando o destino está atrás, a linha contorna os nós por uma faixa livre, desviando dos demais nós. Ligações entre o mesmo par correm lado a lado.
- Bolinhas animadas seguem o caminho da ligação, com velocidade constante. O rótulo fica sobre o caminho e desliza para não cobrir outro rótulo.
- Correções na comunicação entre nós:
  - nó trabalhando deixava todas as ligações dele acesas e animava no sentido errado; agora só anima o que aconteceu entre os dois nós (delegação, leitura, retorno) e a tarefa entregue ainda em andamento;
  - ligação continuava acesa até o fim da última troca da equipe inteira; agora cada ligação apaga na hora do próprio vencimento;
  - sair de "iniciando" para "ocioso" e marcar a sessão como vista contavam como retorno ao orquestrador;
  - sequência e repasse registravam retorno do filho ao pai; agora só a delegação devolve resultado;
  - cada delegação aparecia duas vezes no feed;
  - o rodapé do orquestrador nunca mostrava o que ele mesmo delegou; agora o rodapé mostra a última comunicação de qualquer lado, com seta de envio ou de recebimento;
  - o terminal mudava de altura quando chegava a primeira comunicação; o rodapé agora tem altura fixa.

### Interação entre agentes

- Retorno automático: quando um membro termina a tarefa que um agente delegou, o Bando cola o resultado no terminal de quem delegou, numa mensagem `[Bando · retorno da equipe]`, sem o orquestrador consultar o estado em laço. Se o delegante está trabalhando ou com uma pergunta aberta, o retorno espera ele voltar ao prompt e sai numa mensagem só. Vale para delegação feita por `team_delegate` e por `bando team delegate`; delegar pela interface não cria espera.
- `team_delegate` aceita `tasks` com vários membros numa chamada, e as entregas saem em paralelo (duas entregas levam o tempo de uma).
- Comando novo `bando team report "<resumo>"`: o membro manda um resumo exato ao delegante. Sem ele, o Bando devolve o fim do terminal, sem a moldura do agente. É comando, não ferramenta MCP, porque só o orquestrador recebe a ponte.
- Delegar a um nó que espera permissão do usuário é recusado, para o texto não aprovar nada por engano.
- Delegação entre nós sem ligação cria a ligação de delegação no Canvas.
- Envio ao terminal mais rápido: depois de colar, o Bando espera a tela mudar e a janela pós-colagem dos agentes passar (no mínimo 0,55 s, até 1,2 s se a tela não mudar) em vez de 0,85 s fixos, e confere o envio 0,3 s depois do Enter em vez de 0,45 s. Espera por um nó que ainda está iniciando acorda no aviso do banco, sem dormir em laço.
- Banco: colunas `session.reportTo` e `event.peerId`, criadas por migração (o Bando faz cópia do banco antes).

### CLIs dos agentes

- O Bando abria uma cópia antiga da CLI quando havia duas no Mac (por exemplo uma do brew e outra do npm), mesmo com a atualizada no terminal. Ele lia o PATH com `zsh -l -c`, que não carrega o `.zshrc`, e guardava o resultado até fechar o app. Agora lê o PATH do shell de login interativo (`-l -i`), o mesmo do terminal, e esse PATH vem antes do PATH do processo (que, dentro do tmux, é o de quando o servidor subiu). Se o shell não responder em 5 s, cai no PATH de login de antes.
- As versões das CLIs são relidas quando você abre o painel de agentes (no máximo a cada 30 s) e ao voltar para o Bando depois de mandar instalar ou atualizar uma CLI no Terminal. Antes a versão só mudava ao reabrir o app. Passar o mouse sobre a versão mostra o caminho do executável em uso.

## 0.1.44

- Clique duplo na barra de cima maximiza a janela em toda a barra, e arrastar também. O espaço vazio entre os botões dos itens da barra não chegava ao macOS como barra de título, então o clique duplo só pegava nos vãos entre os itens. A ação segue a preferência do sistema (minimizar, nenhuma ou maximizar), e cliques rápidos seguidos contam como pares de clique duplo.
- A janela deixa de reescrever as propriedades da barra de título a cada atualização da tela, inclusive durante a animação de tela cheia.

## 0.1.43

- Retomar uma sessão do Claude Code cuja conversa não existe mais (transcript apagado de `~/.claude/projects` ou projeto movido de pasta) abre uma conversa nova na mesma pasta, sem reenviar a tarefa original. Antes a sessão ficava em "saiu com código 1" e cada "Retomar sessão" falhava de novo. O histórico da sessão registra o evento `resume-missing`.
- Campo opcional `resume_missing` no agente: regex do aviso que ele imprime quando a conversa pedida no resume não existe.

## 0.1.42

- Modo Orquestrador multi-agente: equipes com papéis, agentes, providers e modelos diferentes no mesmo projeto, modelos de equipe (`catalog/teams.toml`, `~/.config/bando/teams.toml`), comando `bando team` e uma ponte MCP (`bando mcp-bridge`) pela qual o orquestrador lista, cria, delega, lê e para membros. Contribuição de @GabaDev2412 (#10).
- Canvas de equipes: plano infinito com pan e pinça, nós redimensionáveis com o terminal ao vivo dentro, conexões animadas e feed de comunicação. Nós fora da área visível soltam o terminal, e a animação só roda com a janela em foco.
- Descoberta de providers conectados e escolha de modelo por papel e por sessão.
- Segurança da ponte: só o orquestrador recebe e usa as ferramentas, uma equipe tem no máximo 8 membros, tarefa que começa com "!" ou "/" é recusada (o terminal do agente rodaria como comando) e o orquestrador não pode parar a si mesmo.
- Texto com várias linhas enviado a uma sessão (bando msg, pedido de resumo da troca de agente) vai como colagem: digitado, cada quebra de linha virava Enter e mandava o pedido pela metade.
- Agentes sem hooks só contam como ociosos depois de três checagens com a tela parada, mesmo que a TUI continue redesenhando.
- Apagar uma sessão não remove o worktree que outro membro da equipe ainda usa.

## 0.1.41

- Projeto com `git init` e nenhum commit abre sessão normalmente: ela roda direto na pasta, sem worktree, como fora do git. Antes falhava com "invalid reference: master". Depois do primeiro commit, as sessões novas voltam a ganhar worktree e branch próprios.

## 0.1.40

- NVIDIA NIM no OpenCode usa o modelo escolhido. Faltava o prefixo `nvidia/` que o OpenCode exige no nome; sem ele o OpenCode voltava para o último modelo usado (de outro provider). Modelo da lista do provider sempre leva o prefixo, mesmo que já comece com ele (`nvidia/nvidia/nemotron-...`).
- Lista de modelos da NVIDIA atualizada com os IDs da API hospedada: DeepSeek V4.1 Flash (padrão), MiniMax M3.1 Flash, GLM 5.3 Flash, Kimi K2.6, Mistral Large 4, Nemotron 3 Ultra, Step 5 Preview e Laguna XS 2.1.

## 0.1.39

- OpenCode recebe o modelo da sessão. A versão 2 não tem `--model` na tela interativa e usava sempre o modelo do `opencode.json`. Agora o Bando passa o modelo em `OPENCODE_CONFIG_CONTENT` e abre o OpenCode com `--standalone`: o servidor compartilhado dele ignorava essa variável, inclusive os servidores MCP do Bando, que também vão nela.
- Prefixo do provider no nome do modelo (`model_prefix` na variante do provider). O OpenCode exige `ollama/`, `openrouter/` ou `venice/` antes do modelo, e o Aider `ollama_chat/`, `openrouter/` ou `lm_studio/`. O Bando acrescenta quando falta.
- Compressão com modelo local: o Headroom passa a esperar até 50 minutos pela resposta. O padrão dele (5 minutos) derrubava os pedidos do Claude Code ao Ollama.

## 0.1.38

- Sessão com provider e sem modelo escolhido usa o modelo padrão do provider (o primeiro da lista). Antes, a janela Nova sessão (⌘N) e o `bando new` sem `-m` deixavam o modelo vazio, e o agente pedia o modelo dele: com o Ollama, o Claude Code pedia Opus e recebia 404.
- Ollama local no Claude Code: o preset passa `API_TIMEOUT_MS` de 50 minutos. Um modelo local lê o primeiro pedido do Claude Code (uns 27 mil tokens) em vários minutos, e com o limite padrão o Claude Code desistia em 5 minutos e recomeçava. O Ollama também precisa de `OLLAMA_CONTEXT_LENGTH` maior que o padrão de 4096.

## 0.1.37

- Sessão com compressão mostra no cabeçalho um selo com o compressor e quanto deixou de ir ao modelo (ex.: "Headroom −56.1k (13%)"). Passando o mouse, aparecem os pedidos e os tokens de entrada antes e depois. O proxy grava uma linha por pedido em `run/<sessão>.compressor.jsonl`, só com contagens de tokens, e o app lê apenas as linhas novas quando a sessão muda de estado. Sessões criadas na 0.1.36 mostram o selo sem números até serem retomadas.

## 0.1.36

- Compressão opcional por sessão, com o [Headroom](https://github.com/headroomlabs-ai/headroom): um proxy local que encolhe saídas de comandos (logs, build, testes) antes de irem ao modelo. Vem desligada. Liga na nova sessão (campo Compressão) ou com `bando new --compressor headroom`. Funciona no Claude Code e no Codex, com ou sem provider. O `bando run` inicia o proxy numa porta livre e o encerra quando a sessão para; nada fica rodando depois. Medido em 13/11/2026 numa tarefa com trechos de log: 27% menos tokens de entrada no último pedido com Codex + Venice e 25% com Claude Code. Sessão curta ou só de leitura de código ganha perto de zero. Requer `uv tool install --python 3.13 "headroom-ai[proxy]"`; `bando compressors` mostra se está instalado.
- Venice no Codex: o preset passa `service_tier="auto"`. Com o modo Fast ligado no `~/.codex/config.toml`, a Venice recusava todo pedido.

## 0.1.35

- O aviso de atualização mostra a versão mais nova. Com uma versão já baixada, o Sparkle não consultava o appcast de novo até o app reiniciar, e o aviso ficava preso nela (ex.: "0.1.31 pronto" com a 0.1.33 publicada). Agora o Bando confere o appcast; ao clicar, instala a baixada, reabre e emenda a mais nova sem outro clique.

## 0.1.34

- Imagem colada com ⌘V na tarefa da nova sessão (e no campo do projeto) vira um PNG e entra como caminho do arquivo. Antes o campo ignorava a imagem. Arquivo copiado no Finder entra pelo caminho.
- Configurar projeto (botão de engrenagem na página do projeto): script de setup do worktree e branch base, que antes só existiam pelo CLI. O setup roda uma vez por worktree; trocar de agente não repete.
- `.worktreeinclude` na raiz do repositório (sintaxe do `.gitignore`, a mesma convenção do Codex): arquivos ignorados que casam com ele são copiados para o worktree novo, além dos `.env`.
- Pergunta de confiança do Claude Code no worktree: se o repositório principal (ou uma pasta acima) já é confiável no `~/.claude.json`, o Bando responde sim, uma vez, no primeiro minuto. O Bando só lê esse arquivo. Sem confiança prévia, a pergunta continua para você.

## 0.1.33

- Nome da sessão sem custo: o Bando lê o título que o agente escreve no terminal (o Claude Code põe "✳ resumo", o Codex põe o nome da conversa). O padrão de cada agente fica no catálogo (`terminal_title`). Para esses agentes, o título por modelo só é pedido se depois de 30 segundos o agente ainda não tiver dado nome.
- Branch com nome legível: o nome inicial tira palavras vazias e fica com até 5 palavras (`bando/veniti-seja-irreconhecivel-b10f` em vez de `bando/veja-o-veniti-pfvr-quero-que-seja-irreco-b10f`). Quando a sessão ganha título, o branch passa a usá-lo (`bando/novo-robo-veniti-6c19`), uma vez só e só se ainda não foi enviado ao remoto. A pasta do worktree mantém o nome inicial.
- Cópia pedida pelo agente (OSC 52) chega à área de transferência. O tmux do Bando descartava essa cópia.

## 0.1.32

- Links clicáveis também no OpenCode: dentro do tmux ele desligava os links OSC 8. As sessões recebem `FORCE_HYPERLINK=1` (a menos que você já defina outro valor), e o ⌘+clique abre o link. O Antigravity já liga os links sozinho quando o tmux anuncia suporte, o que a 0.1.31 passou a fazer. Codex e Gemini CLI mostram o endereço por extenso, que já abria com ⌘+clique.

## 0.1.31

- ⌘+clique abre os links com texto do agente (como as fontes que o Claude Code lista). O tmux descartava o endereço desses links (OSC 8) e só o texto azul chegava ao terminal. O Bando agora liga os hyperlinks no servidor tmux dele, também para sessões já abertas depois que o terminal reconecta.

## 0.1.30

- Texto copiado de uma sessão e colado fora do Bando mantém os acentos. Com o app aberto pelo Dock ou pelo Finder, as sessões rodavam sem `LANG`, e o `pbcopy` do agente gravava o texto como Mac Roman ("só" virava "s√≥"). Agora toda sessão recebe um `LANG` UTF-8 (o idioma do macOS, ou `en_US.UTF-8`), inclusive o shell que fica depois que o agente sai. Sessões já abertas pegam a correção ao parar e retomar.

## 0.1.29

- O painel de arquivos mostra tudo, inclusive o que o git ignora (`.env`, `node_modules`, `.venv`), mais apagado. Só `.git` e `.DS_Store` ficam escondidos.
- Sessão nova em worktree recebe os arquivos de ambiente da pasta principal que o git ignora (`.env`, `.env.local`, `.env-all`, `api/.env`...). Antes o worktree nascia sem eles. Arquivos dentro de pastas ignoradas ficam de fora, e nada é sobrescrito.

## 0.1.28

- Na troca de agente, você escolhe quem escreve o resumo: o agente que sai ou o que entra. Com "escrito pelo novo agente", o Bando exporta a conversa para `.bando/conversa.md` e o agente que entra lê, escreve `.bando/handoff.md` e segue. Funciona mesmo com o agente anterior parado ou sem limite. No terminal: `bando swap --levar resumo-novo`. A exportação só existe a partir do Claude Code.
- Com "escrito pelo agente atual" e o agente parado, o novo agente passa a resumir a conversa exportada em vez de começar só com a tarefa.

## 0.1.27

- Venice AI abre com o DeepSeek V4.1 Flash 1017 Uncensored como modelo padrão. A lista de modelos sugeridos foi atualizada com IDs atuais da Venice (Kimi K3.1 Pro, GLM 5.3, DeepSeek V4 Pro 0813, GPT-6 Sol e Claude Sonnet 5.5).

## 0.1.26

- Venice AI entra no catálogo de providers para Codex, OpenCode, Qwen Code e Goose. A chave fica no Keychain (`bando secret set bando/venice`). Claude Code fica de fora: a Venice não tem endpoint no formato da Anthropic.

## 0.1.25

- O visualizador de arquivos (aba ao lado do Terminal) edita e salva texto UTF-8, com desfazer (⌘Z), busca (⌘F) e ⌘S. A aba ganha um ponto quando há mudança não salva. Se o agente mudou o arquivo depois que você abriu, o Bando não sobrescreve sem perguntar: oferece Recarregar ou Sobrescrever. Arquivo que não é UTF-8 continua só leitura. Contribuição de @webdevpls (#5).
- A edição não salva sobrevive à troca para a aba Terminal e para outra sessão. Fechar o app ainda descarta o que não foi salvo.
- Salvar um link simbólico (por exemplo `CLAUDE.md` apontando para `AGENTS.md`) grava no arquivo de destino e mantém o link.

## 0.1.24

- Retomar volta a funcionar depois que o agente sai. O shell que fica no terminal da sessão impedia o `bando resume` (e o botão Retomar) de abrir o agente de novo, sem aviso. Agora esse shell é fechado e o agente abre na mesma conversa. Se houver outro programa rodando nesse terminal, o Bando avisa qual é e não fecha nada.

## 0.1.23

- Ao fechar e abrir o app, ele volta para a sessão que estava aberta (antes ia para a mais urgente). Grade, colunas e sessões da grade continuam guardadas.
- Cópias de teste do app (abertas com BANDO_STATE_DIR) usam preferências separadas e não mexem mais nas do Bando de uso diário.

## 0.1.22

- O título automático é gerado pelo agente e pelo provider da própria sessão (Claude Code, Codex, OpenCode ou Gemini CLI, com as chaves e o modelo padrão do provider), e não mais sempre pelo Claude. Com a conta do próprio agente, o Claude Code usa o Haiku. Agente sem pergunta única no catálogo (`title`) fica com o nome provisório.

## 0.1.21

- Menos memória: as conversas do Claude Code (algumas passam de 200 MB) eram lidas inteiras a cada resposta para o anel de contexto e o título. Agora são lidas em blocos de 1 MB, o contexto vem do fim do arquivo e os totais vêm do banco. Pico ao abrir caiu de ~530 MB para ~150 MB; uso estável de ~175 MB para ~145 MB com 3 terminais na grade.
- Caminho de imagem ou arquivo arrastado/colado entra como colagem de verdade (bracketed paste): o Claude Code transforma em anexo `[Image #N]`, como no Xirp.

## 0.1.20

- Imagem sem arquivo (print copiado, imagem arrastada do navegador ou da miniatura do print) vira um PNG em `$TMPDIR/bando-uploads/` e o caminho é colado no terminal, como no Xirp. Vale para ⌘V com imagem na área de transferência e para arrastar.
- Sessão criada de dentro do worktree de outra sessão fica no projeto do repositório. Antes o worktree virava um projeto à parte (com o nome dele, como `sessao-f380`).

## 0.1.19

Não publicada (o CI foi cancelado por um commit seguinte); entrou na 0.1.20.

- Arrastar arquivo ou pasta do Finder para o terminal cola o caminho, com espaços e caracteres especiais protegidos (vários de uma vez também). Imagem arrastada vira caminho que o Claude Code lê. Texto e links arrastados entram como estão. Nada é executado: o Enter é seu.

## 0.1.18

- Sessão aberta sem tarefa (vazia) ganha nome a partir da primeira mensagem escrita no agente, no fim da primeira resposta. Antes ficava "sessão 4f66".
- Menu de agente: botão de atualizar visível em todos os agentes instalados e "Atualizar todos os agentes".
- Modelo já vem preenchido com o da sessão ou o padrão do provider, e muda junto com o provider; lista com os modelos do provider.
- O provider padrão passa a se chamar "Conta do agente", com explicação: usa a conta ou a chave que a CLI já tem.

## 0.1.17

- Atualização pronta aparece no rodapé da lateral ("Bando X pronto · Reiniciar e instalar"), sem depender da permissão de notificação do macOS. Antes, sem essa permissão, a versão nova só entrava ao fechar o app, sem aviso.

## 0.1.16

- Reforma da interface: sessões em árvore sob o projeto na lateral, busca, modo Selecionar para parar ou apagar várias de uma vez, confirmação antes de parar ou apagar, modais e popovers no mesmo estilo e grade que escolhe o formato pela quantidade de sessões, com prévia ao arrastar. Contribuição de @webdevpls (#3).
- Painel de arquivos: o começo das linhas ficava escondido embaixo dos números de linha. Os números agora ficam numa coluna à parte.
- Troca de agente: o campo de modelo começa vazio (modelo padrão do agente) e mostra o modelo atual como dica.
- Botão de atualizar em cada agente instalado, na troca de agente. Roda o comando de atualização num Terminal à parte (ex.: `claude update`); agentes sem comando próprio rodam a instalação de novo. Campo novo `update` no `agents.toml`.

## 0.1.15

- Nome das sessões como no Xirp: um nome provisório na hora (começo da tarefa), depois o título que o Claude Code dá à conversa (inclusive o do /rename) ou, sem ele, um título curto gerado pelo Claude Haiku a partir da tarefa, no idioma dela. Nome dado por você nunca é trocado. O menu da sessão ganhou "Gerar nome de novo".
- Inclui o que estava na 0.1.13 e na 0.1.14 (painel de arquivos, microfone, Option no ABNT2), que não chegaram a ser publicadas: os testes travavam no CI.

## 0.1.14

Não publicada (testes travados no CI); entrou na 0.1.15.

- Microfone liberado para os agentes nas sessões (o ditado por voz do Claude Code, por exemplo): o macOS passa a pedir permissão em vez de negar. Contribuição de @webdevpls (#1).
- Option no teclado ABNT2 compõe o caractere no terminal (Option+Q = /, Option+W = ?). Option+Enter e Option+seta continuam como antes (#1).

## 0.1.13

Não publicada (testes travados no CI); entrou na 0.1.15.

- Painel de arquivos à direita da sessão (⌘E): árvore do worktree sem o que o git ignora, marcação do que mudou e visualização do arquivo em aba ao lado do terminal, com busca (⌘F). Só leitura.
- Testes do serviço de sessões: pasta sem git, worktree em repositório, projeto Geral, migração e importação do General do Xirp.

## 0.1.12

- Instalação e atualizações pelo domínio do site: `curl -fsSL https://bando.nerifilho.com.br/install.sh | bash` e download em https://bando.nerifilho.com.br/download.

## 0.1.11

- Com "baixar e instalar automaticamente" ligado, a versão nova era baixada e só entrava quando o app fechava, sem aviso. Agora chega a notificação "Bando X pronto para instalar", e o clique reinicia e instala na hora. O menu Bando também mostra "Reiniciar e instalar a X".

## 0.1.10

- "Não esmaecer os sem foco" fica salvo: antes voltava a esmaecer quando o app reabria (inclusive depois de atualizar).
- Menu da grade mais largo, sem textos cortados.

## 0.1.9

- Cmd+clique num caminho de arquivo no terminal mostra o arquivo no Finder (antes aparecia "Link blocked"). Vale para caminho absoluto, com ~, file:// ou relativo à pasta da sessão, mesmo com ponto final ou :linha:coluna no fim.

## 0.1.8

- Shift+Enter quebra a linha no agente (antes só Option+Enter). O Bando manda a mesma sequência do Option+Enter, que Claude Code e os outros agentes entendem.

## 0.1.7

- Corrige o fechamento inesperado do app: a tela consultava o tmux enquanto desenhava os painéis. Agora a consulta roda em segundo plano.
- O menu ⋯ da sessão volta a responder: o botão some com o mouse fora, e o menu aberto perdia a âncora.

## 0.1.6

- A linha da sessão na lateral não muda mais de altura quando o mouse passa por cima.

## 0.1.5

- "Geral": sessões fora de um projeto (na pasta pessoal) ficam num grupo próprio no topo da lateral, como o "General" do Xirp. Dá para abrir uma sessão nova nele pelo seletor de projeto.
- Pasta sem git não dá mais erro: a sessão roda direto nela, sem worktree.
- A página do projeto usa a largura toda da janela.
- `bando import xirp` traz as sessões do "General" do Xirp para o Geral, e `--so-sessoes` reimporta sem mexer em custos e PRs.

## 0.1.4

- Primeira versão entregue pela atualização automática (sem mudança de recurso).

## 0.1.3

- Corrige "Não foi possível buscar atualizações": faltava conferir o pacote antes de extrair, exigência do Sparkle para feed assinado. Quem tem a 0.1.1 ou a 0.1.2 precisa reinstalar uma vez (`curl -fsSL https://bando.nerifilho.com.br/install.sh | bash`); daí em diante o app se atualiza sozinho.
- Sessões cujo projeto foi removido aparecem em "Sem projeto" na lateral.
- Sessões escondidas ficam em "N ocultas", no fim da lateral.

## 0.1.2

- Grade com mais respiro: margem no terminal, cantos arredondados e espaço entre os painéis.
- Cabeçalho de cada painel com projeto e título num texto só, branch que some quando não cabe e ações ao passar o mouse.
- Clicar dentro do terminal de um painel move o foco para ele.
- O .dmg abre com o atalho para Aplicativos: é só arrastar.

## 0.1.1

Primeira versão publicada.

- Sessões em git worktree + tmux, com qualquer agente configurado em TOML (28 no catálogo) e 53 providers.
- Nova sessão numa caixa de texto central, página de cada projeto e lateral por projeto ou por estado.
- Grade até 4×4 com tamanhos ajustáveis, 15 temas, notificações e selo no Dock.
- Troca de agente na mesma sessão, com resumo ou conversa levados ao novo agente.
- MCP centralizado, uso e custo por sessão, relatórios por dia, semana, mês ou intervalo.
- Importação do Xirp (projetos, sessões, custos e PRs).
- Atualização automática: poucos minutos depois de uma versão nova sair, o app avisa (por notificação, se estiver em segundo plano) e instala com um clique.

## 0.1.0

Não publicada (o build universal falhou no CI).
