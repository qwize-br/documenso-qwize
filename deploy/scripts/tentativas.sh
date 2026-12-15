#!/usr/bin/env bash
# Tentativas do QWize deploy quando o runner não alcança o painel do Dokploy.
#
# Alguns runners do GitHub não chegam ao painel de jeito nenhum (tudo ou nada por
# runner). O dokploy-deploy.sh sai com código 3 (sem-contato) sem alterar nada, e a
# saída é um run novo, que cai em outro runner.
#
#   tentativas.sh resultado <código>   no passo do deploy/ensaio: registra a tentativa no
#                                      resumo; sem contato antes da última vira aviso e
#                                      sem_contato=true; na última, erro
#   tentativas.sh redisparar           no job seguinte: dispara o workflow de novo com a
#                                      mesma tag, o mesmo modo, auto e a próxima tentativa
#
# Entradas (env): ATTEMPT, MAX_ATTEMPTS (4), MODE, TAG, AUTO, REPO, WORKFLOW
#   (qwize-deploy.yml), REF (qwize/main), GH (comando gh; os testes trocam por um falso).
set -Eeuo pipefail

MAX_ATTEMPTS="${MAX_ATTEMPTS:-4}"
WORKFLOW="${WORKFLOW:-qwize-deploy.yml}"
REF="${REF:-qwize/main}"
GH="${GH:-gh}"
EXIT_NO_CONTACT=3

annotate() { # annotate <error|warning|notice> <mensagem>
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then printf '::%s::%s\n' "$1" "$2"; else printf '%s: %s\n' "${1^^}" "$2"; fi
}
summary() { [[ -n "${GITHUB_STEP_SUMMARY:-}" ]] && printf '%s\n' "$*" >>"$GITHUB_STEP_SUMMARY"; return 0; }
output() { [[ -n "${GITHUB_OUTPUT:-}" ]] && printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"; return 0; }
fail() { annotate error "$*"; exit 1; }

check_attempt() {
  # No máximo dois dígitos: números gigantes estouram a aritmética do bash.
  if [[ ! "${ATTEMPT:-}" =~ ^[1-9][0-9]?$ ]] || ((ATTEMPT > MAX_ATTEMPTS)); then
    fail "Tentativa inválida: ${ATTEMPT:-vazia} (de 1 a $MAX_ATTEMPTS)."
  fi
}

cmd_resultado() {
  local rc="${1:-}"
  [[ "$rc" =~ ^[0-9]+$ ]] || fail "uso: tentativas.sh resultado <código de saída>"
  check_attempt
  summary ""
  summary "**Tentativa $ATTEMPT de $MAX_ATTEMPTS** (run novo a cada falta de contato com o painel)."
  if ((rc != EXIT_NO_CONTACT)); then
    output sem_contato false
    exit "$rc"
  fi
  # Código 3 só vale como sem contato se o dokploy-deploy.sh gravou result=sem-contato
  # neste mesmo passo; qualquer outro 3 é falha comum e nunca redispara.
  if [[ -z "${GITHUB_OUTPUT:-}" ]] || [[ "$(grep -E '^result=' "$GITHUB_OUTPUT" 2>/dev/null | tail -1)" != result=sem-contato ]]; then
    output sem_contato false
    annotate error "O passo saiu com código 3 sem result=sem-contato; tratado como falha comum, sem redisparo."
    exit "$rc"
  fi
  if ((ATTEMPT < MAX_ATTEMPTS)); then
    output sem_contato true
    annotate warning "Sem contato com o painel do Dokploy a partir deste runner (tentativa $ATTEMPT de $MAX_ATTEMPTS). Nada foi alterado; o workflow vai disparar a tentativa $((ATTEMPT + 1)) num run novo, em outro runner."
    summary ""
    summary "Sem contato com o painel a partir deste runner; nada foi alterado. A tentativa $((ATTEMPT + 1)) vai rodar num run novo do QWize deploy."
    exit 0
  fi
  output sem_contato false
  summary ""
  summary "**Sem contato com o painel em $MAX_ATTEMPTS tentativas seguidas, em runners diferentes. Nada foi alterado.**"
  summary "Confira se https://painel.qwize.io responde de fora da rede da OpusTech (firewall, rota ou Cloudflare). Quando voltar, rode o QWize deploy à mão com a mesma tag (\`modo: ${MODE:-deploy}\`, \`tag: ${TAG:-}\`)."
  fail "Sem contato com o painel do Dokploy em $MAX_ATTEMPTS tentativas seguidas (runners diferentes). Nada foi alterado. Confira o acesso a painel.qwize.io de fora da rede da OpusTech e rode o workflow de novo à mão com a tag ${TAG:-}."
}

cmd_redisparar() {
  local next
  check_attempt
  ((ATTEMPT < MAX_ATTEMPTS)) || fail "Já foram $MAX_ATTEMPTS tentativas; não redisparo."
  [[ "${TAG:-}" =~ ^(sha-[0-9a-f]{7}|qwize-v[0-9A-Za-z._-]+)$ ]] || fail "Tag inválida para redisparo: ${TAG:-vazia}."
  [[ "${MODE:-}" == deploy || "${MODE:-}" == ensaio ]] || fail "Modo inválido para redisparo: ${MODE:-vazio}."
  [[ "${AUTO:-}" == true || "${AUTO:-}" == false ]] || fail "auto inválido para redisparo: ${AUTO:-vazio}."
  [[ -n "${REPO:-}" ]] || fail "REPO vazio."
  next=$((ATTEMPT + 1))
  "$GH" workflow run "$WORKFLOW" -R "$REPO" --ref "$REF" \
    -f "modo=$MODE" -f "tag=$TAG" -f "tentativa=$next" -f "auto=$AUTO"
  annotate notice "Tentativa $next de $MAX_ATTEMPTS disparada num run novo do QWize deploy (tag $TAG, modo $MODE, automático: $AUTO)."
  summary "Tentativa $next de $MAX_ATTEMPTS disparada num run novo (tag \`$TAG\`, modo \`$MODE\`, automático: \`$AUTO\`). Veja em Actions → QWize deploy."
}

case "${1:-}" in
  resultado) shift; cmd_resultado "$@" ;;
  redisparar) cmd_redisparar ;;
  *) printf 'uso: %s resultado <código> | redisparar\n' "$0" >&2; exit 2 ;;
esac
