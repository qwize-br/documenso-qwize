# QWize Assinaturas (fork do Documenso)

Fork do [Documenso](https://github.com/documenso/documenso) (Community Edition, AGPL-3.0) com a marca QWize, mantido em `qwize-br/documenso-qwize`.

- **Versão base:** `v2.23.0` (tag do upstream). Branch de trabalho: `qwize/main`.
- **Upstream:** https://github.com/documenso/documenso
- **Código-fonte desta versão:** https://github.com/qwize-br/documenso-qwize (a AGPL-3.0, seção 13, exige oferecer o código a quem usa a versão modificada pela rede; o link está no rodapé do app).
- **Licença:** `LICENSE` (AGPL-3.0) e os avisos de copyright do upstream foram mantidos. O diretório `packages/ee/` continua sob a licença comercial da Documenso (`packages/ee/LICENSE`) e **não** deve ser usado sem licença.

## O que mudou em relação ao upstream

Só marca, rodapé e entrega. Nenhuma regra de negócio.

**Cores** (primária `#00e3b5`, texto sobre a primária `#0a1415`, fundo escuro `#0a1516`, extraídas do CSS publicado em qwize.io):
- `packages/ui/styles/theme.css` (`:root` e `.dark`; escala `--new-primary-*`)
- `packages/lib/constants/theme.ts` (cores usadas pelos e-mails e pelo seletor de cor; manter em sincronia com o `theme.css`)
- `packages/tailwind-config/index.cjs` (escala `documenso`, usada em `text-documenso-*`/`bg-documenso-*`)

**Logo e imagens** (origem: SVGs oficiais de `qwize-br/prototipo-prefeituras`, `apresentacao-qwize/assets/logo/`: `qwize-logotipo-*.svg` e `qwize-simbolo-*.svg`; as versões papel e preto só diferem na cor, então o código usa um desenho com `currentColor`; PNGs, ícones e Open Graph são rasterizados desses SVGs):
- `apps/remix/app/components/general/branding-logo.tsx`, `branding-logo-icon.tsx` (SVG inline com `fill="currentColor"`: herda a cor do texto, então acompanha o tema e o selo Powered by sobre a cor primária)
- `apps/remix/public/static/logo.png` (logo dos e-mails, servido em `NEXT_PUBLIC_WEBAPP_URL/static/logo.png`, e dos PDFs de certificado e audit log; versão escura para fundo branco), `packages/email/static/logo.png` (só para o preview de e-mails), `og-share-frame2.png`
- `apps/remix/public/`: `favicon.ico`, `favicon-16x16.png`, `favicon-32x32.png`, `apple-touch-icon.png`, `android-chrome-*.png`, `opengraph-image.jpg`, `site.webmanifest`, `.well-known/security.txt` (e a cópia na raiz; contato e Canonical apontam para o fork e para `assinaturas.qwize.io`, `Expires` em 2027-12-11, renovar antes)
- `packages/assets/`: cópias dos mesmos ícones e `logo.png`, `logo_icon.png`

**Textos visíveis** "Documenso" trocados por "QWize Assinaturas" (apenas o que a pessoa vê): `apps/remix/app/utils/meta.ts`, rotas de assinatura, convite, verificação de e-mail, diálogos, `packages/email/**` (templates e rodapé), `packages/ui/primitives/**` (seletor de remetente), mensagens de e-mail em `packages/lib/**`, emissor do 2FA e nome do passkey.
Padrões em código: `packages/lib/constants/email.ts`, `send-forgot-password.ts` e `send-reset-password.ts` (remetente padrão `QWize Assinaturas <noreply@qwize.io>`; defina `NEXT_PRIVATE_SMTP_FROM_ADDRESS` para o endereço real, com SPF/DKIM/DMARC do domínio), `packages/lib/constants/app.ts` (motivo da assinatura digital e e-mail de suporte). `NEXT_PRIVATE_SMTP_FROM_NAME`, `NEXT_PRIVATE_SIGNING_REASON` e `NEXT_PUBLIC_SUPPORT_EMAIL` continuam valendo por variável de ambiente.

**Traduções:** `packages/lib/translations/en/web.po` e `pt-BR/web.po`: o catálogo do upstream mais só as entradas novas com "QWize" e "Source code" (pt-BR: "Código-fonte") (não rode `translate:extract --clean` para commitar: reordena milhares de linhas e conflita a cada release). Os demais idiomas ficam como no upstream (caem no inglês nas frases alteradas).

**Idioma padrão:** pt-BR. Ordem de escolha: 1) cookie `lang` (o servidor grava esse cookie em toda requisição, inclusive na primeira visita, com o idioma resolvido, e ele vale por 2 anos: quem já acessou fica com o idioma detectado na época, e mudar `Accept-Language` ou `NEXT_PUBLIC_DEFAULT_LOCALE` não surte efeito para essa pessoa; para validar, limpe o cookie `lang` ou troque no seletor de idioma); 2) `Accept-Language` do navegador, para qualquer idioma suportado (o upstream não reconhecia `pt-BR`, porque comparava só o prefixo `pt`; agora casa a tag completa e depois o idioma base, então `pt-PT` vira pt-BR); 3) `NEXT_PUBLIC_DEFAULT_LOCALE` (um dos idiomas suportados; padrão `pt-BR`). A origem do catálogo continua `en`. Mudanças em `packages/lib/constants/locales.ts` (`getDefaultLanguage`), `packages/lib/utils/i18n.ts` (`extractLocaleData`, `parseLanguageFromLocale`, teste em `i18n.test.ts`) e `packages/lib/utils/organisations.ts` (só o valor inicial de `documentLanguage` de **organizações novas**; times herdam; nada é migrado e o `@default("en")` do Prisma não mudou). Documentos e e-mails já existentes mantêm o idioma gravado. E-mails de conta sem idioma explícito (confirmação, redefinição de senha, conta desativada) e `getI18nInstance()` sem argumento usam `getDefaultLanguage()` (`i18n-server.tsx`, `render-email-with-i18n.tsx`). Embeds com `language` ativam sempre o idioma pedido, inclusive `en`.

**Link Código-fonte:** `apps/remix/app/components/general/public-legal-links.tsx` (login, assinatura v2 e menu do signatário), `_recipient+/_layout.tsx` (concluído, expirado, rejeitado, aguardando e denúncia), `sign.$token+/_index.tsx` e `d.$token+/_index.tsx` (assinatura v1), `_authenticated+/_layout.tsx` (rodapé do app) e `app-nav-mobile.tsx`. Aviso de copyright do menu: "© QWize. Baseado no Documenso © Documenso, Inc., licenciado sob AGPL-3.0".

**Entrega:**
- `.github/workflows/qwize-image.yml` (build da imagem `ghcr.io/qwize-br/documenso-qwize`; em tag `qwize-v*` exige que o commit esteja na `qwize/main`)
- `.github/workflows/qwize-check.yml` (PR para `qwize/main`: Biome, vitest de `packages/lib` e typecheck do remix; só `contents: read`, sem segredos; o job `deploy-scripts` roda actionlint, shellcheck e os testes do deploy contra um Dokploy falso)
- `.github/workflows/qwize-deploy.yml`, `deploy/scripts/choose-tag.sh`, `deploy/scripts/tentativas.sh` e `deploy/scripts/dokploy-deploy.sh` (deploy automático de produção; ver "Deploy automático" abaixo). Testes: `bash deploy/scripts/tests/run.sh` (sobe `deploy/scripts/tests/fake_dokploy.py` local, com falhas de rede simuladas, e testa a escolha da tag num repositório git temporário; não chama o Dokploy real)
- Workflows do upstream removidos (`ci`, `codeql`, `deploy`, `publish`, `e2e`, `translations-*`, `stale` etc.) e `dependabot.yml`/`labeler.yml`: eles dependem de segredos e runners do upstream. O `deploy.yml` do upstream, por exemplo, tenta empurrar a branch `release` a cada tag.
- `deploy/docker-compose.hml.yml` e `deploy/env.example` (homologação no Dokploy; só nomes de variáveis, sem valores)
- **E-mail pelo Resend da QWize** (domínio `qwize.io` verificado): `NEXT_PRIVATE_SMTP_TRANSPORT=resend`, `NEXT_PRIVATE_RESEND_API_KEY` (segredo, só na aba Environment), `NEXT_PRIVATE_SMTP_FROM_ADDRESS=assinaturas@qwize.io`, `NEXT_PRIVATE_SMTP_FROM_NAME=QWize Assinaturas`. O Mailpit fica no profile opcional `mailpit` do compose, só para teste local (`docker compose --profile mailpit up`, com transporte `smtp-auth`, host `mailpit`, porta 1025). Migração de um ambiente que já rodava o Mailpit sem profile: o profile não remove o container existente. Troque primeiro o env para o Resend, faça o redeploy e então remova o órfão: `docker rm -f <appName>-mailpit-1` (ou `docker compose -p <appName> --profile mailpit rm -sf mailpit`); na homologação, `docker rm -f documenso-hml-iqb5yu-mailpit-1` no QWIZE2.
- `README-QWIZE.md` (este arquivo)

## Imagem

| Gatilho | Tags geradas |
|---|---|
| push em `feature/**` ou `qwize/**` | `sha-<sha curto de 7>` e `<nome-do-branch>` (barras viram `-`) |
| push de tag `qwize-v*` | `sha-<sha curto de 7>`, a própria tag e `latest` |
| `workflow_dispatch` | conforme a ref escolhida |

O pacote do GHCR nasce **privado**. Para o Dokploy puxar sem credencial, torne-o público uma vez em Package settings, ou cadastre o registro `ghcr.io` no Dokploy com um token `read:packages`.

## Como atualizar para uma nova versão do upstream (runbook, seção 11)

```bash
git fetch upstream --tags && git fetch origin
git checkout -b feature/atualiza-<nova-tag> origin/qwize/main
git merge <nova-tag>           # conflitos quase sempre nos arquivos de marca listados acima
npm ci && npm run translate:compile   # confira os .po de en e pt-BR; só acrescente entradas novas
# teste local, abra PR para qwize/main (revisão de uma pessoa); depois do merge:
git fetch origin && git tag qwize-v<nova-tag>-1 origin/qwize/main && git push origin qwize-v<nova-tag>-1
```

A tag deve apontar para o commit que está na `qwize/main` (o workflow recusa se não estiver). Use merge, não rebase: rebase duplica o histórico.

Depois: homologação (`assinaturas-hml.qwize.io`) antes de produção e backup manual antes do merge na `qwize/main`, porque o merge já sobe a versão em produção (ver "Deploy automático"). Para voltar, veja "Como voltar uma versão".
Atualize também o campo "Versão base" acima.

## Deploy automático (produção)

Produção é o compose raw `assinaturas` (appName `documenso-prod-wrvqjj`) no Dokploy de `painel.qwize.io` (servidor opus-qwize1), com `image: ghcr.io/qwize-br/documenso-qwize:${IMAGE_TAG}`, `pull_policy: always` e `healthcheck` no serviço `documenso`. URL pública `https://assinaturas.qwize.io`, saúde em `/api/health`.

**Como funciona** (`.github/workflows/qwize-deploy.yml`, lógica em `deploy/scripts/choose-tag.sh` e `deploy/scripts/dokploy-deploy.sh`):

1. Merge na `qwize/main` → o `QWize image` publica `sha-<7 caracteres>` do commit.
2. Quando ele termina com sucesso, o job **prepare** (sem Environment e fora da fila) escolhe a versão: `sha-<7>` do commit, só se ele ainda for a ponta da `qwize/main` (um build antigo refeito não faz nada). Confere que a imagem existe no GHCR e que o label `org.opencontainers.image.revision` dela é esse commit.
3. O job **deploy** roda no Environment `production`, na fila. Confere de novo se o commit ainda é a ponta (pode ter entrado outro enquanto esperava). Lê o compose (`compose.one`) e, antes de qualquer escrita, recusa se: o `appName` não for `DOKPLOY_COMPOSE_APPNAME`; o env não tiver exatamente uma linha `IMAGE_TAG`; tiver menos chaves que `DOKPLOY_ENV_MIN_KEYS`; faltar alguma chave obrigatória (`NEXT_PRIVATE_DATABASE_URL`, `NEXTAUTH_SECRET`, `NEXT_PRIVATE_ENCRYPTION_KEY`, `NEXT_PRIVATE_ENCRYPTION_SECONDARY_KEY`, `NEXT_PRIVATE_RESEND_API_KEY`, `NEXT_PUBLIC_WEBAPP_URL`); ou `NEXT_PUBLIC_WEBAPP_URL` não for `https://assinaturas.qwize.io`.
4. Guarda a `IMAGE_TAG` atual como tag anterior (resumo do job) e troca **só** essa linha com `jq` (`compose.update`). Depois relê o compose e decide pelo que leu, não pela resposta do POST: se a resposta se perdeu mas a troca entrou, segue; se não entrou, para e diz a tag relida. O resto do env precisa continuar igual. O env nunca é impresso; os valores com cara de segredo e a chave são mascarados no log.
5. Dispara `compose.deploy` (uma chamada só, porque não é idempotente) e acompanha `deployment.allByCompose` até `done` ou `error` (prazo de 15 min). Se a resposta do POST se perder, espera até 5 min o deployment aparecer (o Dokploy só cria o registro quando o worker, compartilhado com os outros projetos do painel, pega o job) e, se o compose estiver em `running`, continua esperando; só então repete o POST. Nota: um `composeStatus` preso em `running` no Dokploy (deploy anterior travado) estende essa espera uma vez, para cerca de 20 min no total, antes de repetir o POST. Se o Dokploy só marcar `running` quando o worker pega o job, a extensão não acontece com o job ainda na fila; depois dos 5 min pode haver um segundo POST, inofensivo com a mesma imagem. Em `error` (o caso comum é o `docker pull` do ghcr.io falhar na rede da OpusTech, com o contêiner antigo ainda no ar), espera 30 s e repete, até 3 tentativas. Se nenhum deploy chegou a ser criado, volta a `IMAGE_TAG` para a anterior.
6. Saúde, por até 10 min. Sinal principal: o contêiner do serviço `documenso` pelo Dokploy (`docker.getContainersByAppNameMatch`), que precisa estar `running`, ser outro contêiner (o `containerId` muda em relação ao de antes do deploy; sem o id de antes, vale o "Up N") e estar `(healthy)` em 3 checagens seguidas. Segundo sinal: `/api/health` pela URL pública com 200 (2 seguidas). Se a chave não tiver acesso à lista de contêineres (401/403/404) ou o serviço sumir da lista por 6 checagens seguidas, usa só a URL (5 respostas 200 seguidas); uma lista vazia passageira durante a troca não desliga o sinal. Timeout ou conexão perdida não contam para nenhum lado; cada checagem já repete a conexão internamente.
7. Só volta sozinho com evidência de falha: contêiner `unhealthy`, `restarting` ou parado em 3 checagens seguidas (um reinício em laço conta: voltar a "subindo" depois de `restarting`, ou o uptime do mesmo contêiner diminuir, não zera a contagem), ou 6 respostas HTTP reais diferentes de 200 seguidas. Aí volta `IMAGE_TAG` para a anterior, refaz o deploy, confere a saúde e **falha o job** dizendo se a volta deu certo. Se não deu para confirmar nada (rede fora, contêiner não recriado), o job falha com `result=unknown` e **não** volta.

Prazo: o job tem `timeout-minutes: 270`, e o script recebe `JOB_BUDGET` de 240 min. Esgotado esse prazo, ele para de esperar, não começa uma volta e termina com `result` (`timeout` ou `unknown`) e a `IMAGE_TAG` relida, antes de o GitHub matar o job. Na prática um deploy leva minutos; o limite só pesa quando a rede ou a fila do Dokploy travam.

**Runner sem contato com o painel.** Alguns runners do GitHub não alcançam `painel.qwize.io` de jeito nenhum: o padrão é tudo ou nada por runner, e repetir no mesmo runner não adianta. Por isso, antes de qualquer outra chamada, o ensaio e o deploy fazem uma sondagem rápida ao painel (3 tentativas curtas, sem a chave). Qualquer resposta HTTP, mesmo 401 ou 404, prova que há contato e o script segue. Sem nenhuma resposta, ele termina com `result=sem-contato` (código de saída 3) **sem ter alterado nada**.

**Redisparo automático.** Quando o job de deploy termina em `sem-contato`, o job seguinte (`Redisparar em outro runner`, o único com `actions: write`) dispara o mesmo workflow de novo com `gh workflow run` e o `GITHUB_TOKEN`, passando a mesma tag, o mesmo modo, `tentativa` com o número da próxima e `auto`. O run novo cai em outro runner. São no máximo **4 tentativas** no total: as 3 primeiras sem contato ficam verdes, com aviso, e o resumo mostra "Tentativa N de 4"; a 4ª falha em vermelho, com a orientação de conferir o acesso a `painel.qwize.io` de fora da rede da OpusTech e rodar o workflow de novo à mão com a mesma tag. Os inputs `tentativa` e `auto` existem para isso; não é preciso preenchê-los à mão.

Os runs sem contato antes da última tentativa aparecem **verdes de propósito** (o run, o job de deploy e o histórico de Deployments do Environment registram sucesso, embora nada tenha sido implantado): assim o redisparo segue sozinho sem alarme falso. O resultado real está no **último run da cadeia** (o de maior "Tentativa N de 4" no resumo). Quem só recebe notificação de falha só é avisado se a 4ª tentativa também ficar sem contato, que é a que fica vermelha.

Guarda contra versão velha no redisparo: o redisparo de um deploy automático vai com `auto=true` e se comporta como automático. Se a `qwize/main` já tiver andado para outro commit, o prepare (e de novo o deploy, depois da fila) pula, para nunca implantar uma tag mais velha por cima de uma mais nova; o deploy do commit novo cuida disso. Um dispatch manual de deploy com a tag vazia ("a ponta atual") também vai com `auto=true`: se a `qwize/main` andar no meio das tentativas, ele pula em vez de pôr a versão mais velha por cima. Um dispatch manual com tag explícita vai com `auto=false` e segue implantando a tag pedida em todas as tentativas. O redisparo só acontece quando o passo sai com código 3 **e** o script gravou `result=sem-contato`; qualquer outro código 3 é falha comum. Lógica em `deploy/scripts/choose-tag.sh` e `deploy/scripts/tentativas.sh`.

Fila: só o job deploy usa `concurrency: qwize-deploy-production` com `cancel-in-progress: false`. Dois merges seguidos não rodam em paralelo; o que está rodando termina, e da fila o GitHub mantém só o mais novo. O prepare e o ensaio ficam fora dessa fila.

**Migrações e rollback.** O contêiner roda `prisma migrate deploy` ao subir, e o rollback não desfaz o schema. Por isso o rollback automático fica **desligado** quando o diff entre a tag anterior e a nova mexe em `packages/prisma/migrations` (ou quando não dá para achar os commits das duas tags no git). Nesse caso, se a saúde falhar, o job falha com `result=unhealthy` e a produção fica na versão nova para decisão manual. Release com migração não aditiva (remove ou renomeia coluna/tabela, muda tipo): faça backup do banco antes do merge e trate a volta como manual, porque a versão anterior pode não funcionar sobre o schema novo; se precisar voltar, restaure o backup antes de implantar a tag anterior.

**Configuração (uma vez, feita pelo André; o workflow não cria nada):**

Em Settings → Environments → **New environment** `production`:
- **Secrets:** `DOKPLOY_URL` (`https://painel.qwize.io`, sem `/api`) e `DOKPLOY_API_KEY`.
- **Variables:** `DOKPLOY_COMPOSE_ID` = `kc8lMCh81NB8HSzjQZXoy`, `DOKPLOY_COMPOSE_APPNAME` = `documenso-prod-wrvqjj`, `DOKPLOY_ENV_MIN_KEYS` = `27` (número de chaves do env de produção hoje; ajuste se acrescentar ou remover variáveis).
- **Deployment branches and tags:** "Selected branches" com só `qwize/main`, para que nenhum outro branch use os segredos. O workflow também só roda na `qwize/main`. Required reviewers é opcional (se ligar, cada deploy espera aprovação).
- **Chave do Dokploy (risco aceito):** por decisão do André, `DOKPLOY_API_KEY` é a chave atual do Dokploy, que tem acesso a **todos os projetos** de `painel.qwize.io`, e não a de um usuário restrito ao projeto `assinaturas`. Risco aceito: se essa chave vazar pelo GitHub (Secret do Environment, log ou runner comprometido), ela expõe o painel inteiro, inclusive os envs com segredos de todos os composes. O que reduz o risco aqui: o secret só existe no Environment `production`, restrito à `qwize/main`, e só entra no env dos passos de ensaio e deploy; o script só chama o compose de `DOKPLOY_COMPOSE_ID` e confere o `appName` antes de escrever. Para trocar por uma chave restrita depois (usuário do Dokploy com acesso só ao projeto `assinaturas`), basta atualizar o secret `DOKPLOY_API_KEY`; nada no workflow muda. Se a chave restrita não puder listar contêineres, o deploy funciona só com a URL pública.
- O pacote do GHCR precisa ser legível pelo Dokploy (público, ou registro `ghcr.io` cadastrado no Dokploy) e pelo workflow (o repositório já tem acesso ao pacote que ele publica).
- Depois de cadastrar, rode um **ensaio** (abaixo): ele valida o compose com as mesmas regras do deploy (inclusive a contagem de chaves contra `DOKPLOY_ENV_MIN_KEYS`) e mostra o contêiner, a saúde e se o rollback automático estaria ligado.

**Primeira ativação (nesta ordem):**
1. Faça o merge do PR **sem** cadastrar nada no Environment. O merge dispara o `QWize image` e o `QWize deploy`: o prepare confere a imagem e o label do commit; o deploy vê o Environment sem configuração, termina verde com um aviso no resumo ("falta configurar o Environment production") e não chama o Dokploy. Configuração pela metade (só parte dos secrets/variables) termina em erro, também sem chamar o Dokploy.
2. Cadastre os secrets e variables acima.
3. Rode o workflow à mão em `modo: ensaio` e confira no resumo: validação OK, `IMAGE_TAG` atual (precisa ser `sha-<7>` ou `qwize-v*` para o rollback automático funcionar), contêiner `running ... (healthy)` lido pelo Dokploy (se aparecer "sem acesso à lista de contêineres", o deploy vai usar só a URL) e saúde 200.
4. Rode o workflow à mão em `modo: deploy` (tag vazia = ponta da `qwize/main`). A partir daí, cada merge na `qwize/main` faz o deploy sozinho.

**Como voltar uma versão:** Actions → **QWize deploy** → Run workflow (ref `qwize/main`), `modo: deploy`, `tag:` a versão desejada. Só são aceitas `sha-<7 hex>` de um commit que está na `qwize/main` (ex.: a "Tag anterior" do resumo do último deploy) ou uma tag git `qwize-v*` da `qwize/main`; imagens de branch `feature/**` são recusadas. Vazio implanta `sha-<7>` da ponta da `qwize/main`, o que serve para refazer o deploy atual. Antes de voltar para trás de uma migração, leia "Migrações e rollback". Pela linha de comando:

```bash
gh workflow run qwize-deploy.yml -R qwize-br/documenso-qwize --ref qwize/main -f modo=deploy -f tag=sha-1a2b3c4
gh workflow run qwize-deploy.yml -R qwize-br/documenso-qwize --ref qwize/main -f modo=ensaio   # só lê o estado
```

`modo: ensaio` (padrão do disparo manual) só lê: valida o compose, mostra a `IMAGE_TAG` atual, a tag que seria aplicada, se o rollback automático estaria ligado, os últimos deployments, o contêiner e o HTTP da saúde. Não muda nada e não entra na fila dos deploys.

Cuidados: não edite o env do compose no painel nem clique em Redeploy enquanto o workflow roda. Uma edição feita no segundo entre a leitura e a gravação seria perdida, e um Redeploy manual pode ser confundido com o deployment do workflow.

**Se o deploy falhar:** a mensagem de erro do job diz o que aconteceu e qual `IMAGE_TAG` o script releu no Dokploy. O `result` fica no resumo do job.
- `failed` *"Produção segue em X, saudável; IMAGE_TAG relida: X"*: os 3 deploys deram `error`, ou nenhum deploy foi criado. Veja o log do deployment no Dokploy; se foi o pull, rode o workflow de novo com a mesma tag (`modo: deploy`).
- `failed` *"A troca não foi aplicada"* / *"IMAGE_TAG não foi trocada"*: o `compose.update` não entrou; nada foi implantado. Rode de novo.
- `rolled-back` *"Produção voltou para X e está saudável"*: a versão nova subiu e falhou na saúde. Investigue a versão nova (logs do contêiner no Dokploy) antes de tentar de novo.
- `unhealthy` *"Rollback automático desligado"*: a versão nova falhou na saúde, mas há migração entre as versões. Decida a volta à mão (backup antes), como em "Migrações e rollback".
- `unknown` *"não consegui confirmar a saúde"*: o deploy terminou, mas nem o Dokploy nem a URL confirmaram nada (ou o contêiner não foi recriado, ou o prazo total do job acabou). Abra `https://assinaturas.qwize.io` e o contêiner no painel; se estiver tudo bem, não há o que fazer. Também aparece quando o compose não pôde ser relido depois da troca: confira `IMAGE_TAG` no painel.
- `rollback-failed` *"A VOLTA PARA X TAMBÉM FALHOU"*: intervenção manual. No painel, confira `IMAGE_TAG` no env do compose, ajuste para uma tag boa e faça Redeploy; confira `https://assinaturas.qwize.io/api/health`.
- `timeout` *"não terminou no prazo"*: o deployment segue no Dokploy e a `IMAGE_TAG` relida está na mensagem. Acompanhe no painel; para voltar, rode o workflow com a tag anterior indicada.
- `sem-contato` *"Sem contato com o painel do Dokploy a partir deste runner"*: o runner não alcançou o painel; nada foi alterado. Antes da 4ª tentativa o próprio workflow abre um run novo (veja "Runner sem contato com o painel"); acompanhe em Actions → QWize deploy. Na 4ª, o job fica vermelho: confira se `painel.qwize.io` responde de fora da rede da OpusTech (firewall, rota) e rode o workflow à mão com a mesma tag.
- `invalid-config` *"Compose recusado: ..."*: o compose lido não bate com o esperado (appName, chaves, URL, linhas `IMAGE_TAG`). Nada foi alterado. Confira as variáveis do Environment e o env no painel.
- `invalid-config` *"Troca de IMAGE_TAG abortada depois da gravação"*: o env mudou por fora durante a troca (alguém editou no painel). O script volta a `IMAGE_TAG` para a anterior, sem deploy, e diz a tag relida; se não conseguir, a mensagem pede para restaurar no painel antes de qualquer Redeploy.
- Aviso *"Environment production sem configuração"* (job verde): faltam todos os secrets e variables; veja "Primeira ativação".
- No prepare: *"não existe no GHCR"* (tag errada ou build não terminou), *"foi construída do commit ..."* (a tag não é desse commit), *"não está na qwize/main"* (versão sem revisão).
- *HTTP 401/403* em `compose.one`: `DOKPLOY_API_KEY` errada, expirada ou sem acesso ao compose.
