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
- `.github/workflows/qwize-deploy.yml` e `deploy/scripts/dokploy-deploy.sh` (deploy automático de produção; ver "Deploy automático" abaixo). Testes: `bash deploy/scripts/tests/run.sh` (sobe `deploy/scripts/tests/fake_dokploy.py` local; não chama o Dokploy real)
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

Produção é o compose raw `assinaturas` no Dokploy de `painel.qwize.io` (servidor opus-qwize1), com `image: ghcr.io/qwize-br/documenso-qwize:${IMAGE_TAG}` e `pull_policy: always`. URL pública `https://assinaturas.qwize.io`, saúde em `/api/health`.

**Como funciona** (`.github/workflows/qwize-deploy.yml`):

1. Merge na `qwize/main` → o `QWize image` publica `sha-<7 caracteres>` do commit.
2. Quando ele termina com sucesso, o `QWize deploy` roda no Environment `production`. Se o commit já não for a ponta da `qwize/main` (um build antigo refeito, por exemplo), ele não faz nada: o deploy do commit mais novo cuida disso.
3. Confere que a imagem existe no GHCR, lê o compose (`compose.one`), guarda a `IMAGE_TAG` atual como tag anterior (aparece no resumo do job) e troca **só** a linha `IMAGE_TAG` do env com `jq` (`compose.update`). Relê o compose e confere que o resto do env ficou igual. O env nunca é impresso; os valores dele e a chave são mascarados no log.
4. Dispara `compose.deploy` e acompanha `deployment.allByCompose` até `done` ou `error` (prazo de 20 min). Em `error` (o caso comum é o `docker pull` do ghcr.io falhar na rede da OpusTech, com o contêiner antigo ainda no ar), espera 30 s e repete, até 3 tentativas.
5. Depois do `done`, exige 5 respostas 200 seguidas de `/api/health` (a cada 10 s, em até 10 min).
6. Se a saúde não estabilizar: volta `IMAGE_TAG` para a tag anterior, refaz o deploy (com as mesmas repetições), confere a saúde e **falha o job** dizendo se a volta deu certo. Se os 3 deploys terminarem em `error`: restaura `IMAGE_TAG` para a anterior (a produção continua no contêiner antigo), confere a saúde e falha o job; só refaz o deploy da anterior se a saúde tiver caído.

Fila: o job usa `concurrency: qwize-deploy-production` com `cancel-in-progress: false`. Dois merges seguidos não rodam em paralelo; o que está rodando termina, e da fila o GitHub mantém só o mais novo.

**Configuração (uma vez, feita pelo André; o workflow não cria nada):**

Em Settings → Environments → **New environment** `production`:
- **Secrets:** `DOKPLOY_URL` (`https://painel.qwize.io`, sem `/api`) e `DOKPLOY_API_KEY`.
- **Variables:** `DOKPLOY_COMPOSE_ID` = `kc8lMCh81NB8HSzjQZXoy`. Opcional: `QWIZE_HEALTH_URL` (padrão `https://assinaturas.qwize.io/api/health`).
- **Deployment branches and tags:** "Selected branches" com só `qwize/main`, para que nenhum outro branch use os segredos. Required reviewers é opcional (se ligar, cada deploy espera aprovação).
- **Chave do Dokploy:** gere a API key com um usuário do Dokploy criado só para isso, com acesso apenas ao projeto `assinaturas` (permissão de ler e fazer deploy desse compose, sem acesso a outros projetos, servidores ou configurações). Não use a chave de um admin: `compose.one` devolve o env inteiro com segredos.
- O pacote do GHCR precisa ser legível pelo Dokploy (público, ou registro `ghcr.io` cadastrado no Dokploy) e pelo workflow (o repositório já tem acesso ao pacote que ele publica).

**Como voltar uma versão:** Actions → **QWize deploy** → Run workflow (ref `qwize/main`), `modo: deploy`, `tag:` a tag desejada (ex.: a "Tag anterior" do resumo do último deploy, ou `sha-<7>` de qualquer commit da `qwize/main` cujo build passou). Vazio implanta `sha-<7>` da ref escolhida, o que serve para refazer o deploy atual. Pela linha de comando:

```bash
gh workflow run qwize-deploy.yml -R qwize-br/documenso-qwize --ref qwize/main -f modo=deploy -f tag=sha-1a2b3c4
gh workflow run qwize-deploy.yml -R qwize-br/documenso-qwize --ref qwize/main -f modo=ensaio   # só lê o estado
```

`modo: ensaio` (padrão do disparo manual) só lê: mostra a `IMAGE_TAG` atual, a tag que seria aplicada, os últimos deployments e o HTTP da saúde. Não muda nada e não entra na fila dos deploys.

**Se o deploy falhar:** a mensagem de erro do job diz o que aconteceu e em que tag a produção ficou.
- *"Produção segue em X, saudável; IMAGE_TAG restaurado"*: os 3 deploys deram `error`. Veja o log do deployment no Dokploy; se foi o pull, rode de novo o workflow com a mesma tag (`modo: deploy`).
- *"Produção voltou para X e está saudável"*: a versão nova subiu mas a saúde não passou. Investigue a versão nova (logs do contêiner no Dokploy) antes de tentar de novo.
- *"A VOLTA PARA X TAMBÉM FALHOU"*: intervenção manual. No painel, confira `IMAGE_TAG` no env do compose, ajuste para uma tag boa e faça Redeploy; confira `https://assinaturas.qwize.io/api/health`.
- *"não terminou no prazo"* ou *"A API do Dokploy falhou"*: a `IMAGE_TAG` ficou na tag nova. Acompanhe o deployment no painel; para voltar, rode o workflow com a tag anterior indicada na mensagem.
- *"não existe no GHCR"*: a tag está errada ou o build ainda não terminou.
- *HTTP 401/403*: `DOKPLOY_API_KEY` errada, expirada ou sem acesso ao compose.
