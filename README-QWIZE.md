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

**Logo e imagens** (origem: `qwize-br/site-qwize`, `public/logo-qwize/`; ainda não há SVG oficial):
- `apps/remix/app/components/general/branding-logo.tsx`, `branding-logo-icon.tsx` e `branding-logo-data.ts` (mesma API; variantes clara e escura)
- `apps/remix/public/static/logo.png` (logo dos e-mails e do certificado de assinatura), `og-share-frame2.png`
- `apps/remix/public/`: `favicon.ico`, `favicon-16x16.png`, `favicon-32x32.png`, `apple-touch-icon.png`, `android-chrome-*.png`, `opengraph-image.jpg`, `site.webmanifest`, `.well-known/security.txt`
- `packages/assets/`: cópias dos mesmos ícones e `logo.png`, `logo_icon.png`

**Textos visíveis** "Documenso" trocados por "QWize Assinaturas" (apenas o que a pessoa vê): `apps/remix/app/utils/meta.ts`, rotas de assinatura, convite, verificação de e-mail, diálogos, `packages/email/**` (templates e rodapé), `packages/ui/primitives/**` (seletor de remetente), mensagens de e-mail em `packages/lib/**`, emissor do 2FA e nome do passkey.
Padrões em código: `packages/lib/constants/email.ts` (remetente padrão), `packages/lib/constants/app.ts` (motivo da assinatura digital e e-mail de suporte). `NEXT_PRIVATE_SMTP_FROM_NAME`, `NEXT_PRIVATE_SIGNING_REASON` e `NEXT_PUBLIC_SUPPORT_EMAIL` continuam valendo por variável de ambiente.

**Traduções:** `packages/lib/translations/en/web.po` e `pt-BR/web.po` (extração e tradução das frases alteradas). Os demais idiomas ficam como no upstream (caem no inglês nas frases alteradas).

**Link Código-fonte:** `apps/remix/app/components/general/public-legal-links.tsx` (login, página de assinatura v2 e menu do signatário), `apps/remix/app/routes/_authenticated+/_layout.tsx` (rodapé do app) e `app-nav-mobile.tsx`.

**Entrega:**
- `.github/workflows/qwize-image.yml` (build da imagem `ghcr.io/qwize-br/documenso-qwize`)
- Workflows do upstream removidos (`ci`, `codeql`, `deploy`, `publish`, `e2e`, `translations-*`, `stale` etc.) e `dependabot.yml`/`labeler.yml`: eles dependem de segredos e runners do upstream. O `deploy.yml` do upstream, por exemplo, tenta empurrar a branch `release` a cada tag.
- `deploy/docker-compose.hml.yml` e `deploy/env.example` (homologação no Dokploy; só nomes de variáveis, sem valores)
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
git fetch upstream --tags
git checkout -b feature/atualiza-<nova-tag> qwize/main
git rebase <nova-tag>          # conflitos quase sempre nos arquivos de marca listados acima
npm ci && npm run translate    # reextrai o catálogo; confira os .po de en e pt-BR
# teste local, abra PR para qwize/main (revisão de uma pessoa), depois de aprovado:
git tag qwize-v<nova-tag>-1 && git push origin qwize-v<nova-tag>-1
```

Depois: homologação (`assina-hml`) antes de produção, backup manual antes de subir a versão e, para voltar, trocar `IMAGE_TAG` para a tag anterior e fazer Redeploy.
Atualize também o campo "Versão base" acima.
