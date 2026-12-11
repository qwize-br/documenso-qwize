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
- `.github/workflows/qwize-check.yml` (PR para `qwize/main`: Biome, vitest de `packages/lib` e typecheck do remix; só `contents: read`, sem segredos)
- Workflows do upstream removidos (`ci`, `codeql`, `deploy`, `publish`, `e2e`, `translations-*`, `stale` etc.) e `dependabot.yml`/`labeler.yml`: eles dependem de segredos e runners do upstream. O `deploy.yml` do upstream, por exemplo, tenta empurrar a branch `release` a cada tag.
- `deploy/docker-compose.hml.yml` e `deploy/env.example` (homologação no Dokploy; só nomes de variáveis, sem valores)
- **E-mail pelo Resend da QWize** (domínio `qwize.io` verificado): `NEXT_PRIVATE_SMTP_TRANSPORT=resend`, `NEXT_PRIVATE_RESEND_API_KEY` (segredo, só na aba Environment), `NEXT_PRIVATE_SMTP_FROM_ADDRESS=assinaturas@qwize.io`, `NEXT_PRIVATE_SMTP_FROM_NAME=QWize Assinaturas`. O Mailpit fica no profile opcional `mailpit` do compose, só para teste local (`docker compose --profile mailpit up`, com transporte `smtp-auth`, host `mailpit`, porta 1025). Migração de um ambiente que já rodava o Mailpit sem profile: o profile não remove o container existente. Troque primeiro o env para o Resend, faça o redeploy e então remova o órfão: `docker rm -f <appName>-mailpit-1` (ou `docker compose -p <appName> --profile mailpit rm -sf mailpit`); na homologação, `docker rm -f documenso-hml-iqb5yu-mailpit-1` no QWIZE2.
- `README-QWIZE.md` (este arquivo)

## Imagem

| Gatilho | Tags geradas |
|---|---|
| push em `feature/**` ou `qwize/**` | `<sha curto>` e `<nome-do-branch>` (barras viram `-`) |
| push de tag `qwize-v*` | `<sha curto>`, a própria tag e `latest` |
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

Depois: homologação (`assinaturas-hml.qwize.io`; produção será `assinaturas.qwize.io`) antes de produção, backup manual antes de subir a versão e, para voltar, trocar `IMAGE_TAG` para a tag anterior e fazer Redeploy.
Atualize também o campo "Versão base" acima.
