#!/usr/bin/env bash
# Deploy do QWize Assinaturas no Dokploy (compose raw).
#
#   dokploy-deploy.sh status          só lê o estado do compose (ensaio)
#   dokploy-deploy.sh deploy <tag>    troca IMAGE_TAG, faz o deploy, confere a saúde
#                                     e volta para a tag anterior se a saúde falhar
#
# Nunca imprime o env do compose nem respostas cruas da API: o env tem segredos.
#
# Variáveis obrigatórias: DOKPLOY_URL, DOKPLOY_API_KEY, DOKPLOY_COMPOSE_ID.
# Opcionais (padrão entre parênteses):
#   HEALTH_URL (https://assinaturas.qwize.io/api/health)
#   DEPLOY_ATTEMPTS (3)       tentativas de deploy quando o Dokploy termina em error
#   DEPLOY_RETRY_WAIT (30)    espera entre tentativas, em segundos
#   DEPLOY_TIMEOUT (1200)     prazo de cada deploy, em segundos
#   POLL_INTERVAL (10)        intervalo entre consultas ao Dokploy
#   HEALTH_CHECKS (5)         checagens 200 seguidas exigidas
#   HEALTH_INTERVAL (10)      intervalo entre checagens
#   HEALTH_TIMEOUT (600)      prazo para conseguir as checagens seguidas
#
# Códigos de saída: 0 sucesso; 1 deploy falhou (ver mensagem); 2 uso ou configuração inválidos.

set -Eeuo pipefail
umask 077

HEALTH_URL="${HEALTH_URL:-https://assinaturas.qwize.io/api/health}"
DEPLOY_ATTEMPTS="${DEPLOY_ATTEMPTS:-3}"
DEPLOY_RETRY_WAIT="${DEPLOY_RETRY_WAIT:-30}"
DEPLOY_TIMEOUT="${DEPLOY_TIMEOUT:-1200}"
POLL_INTERVAL="${POLL_INTERVAL:-10}"
HEALTH_CHECKS="${HEALTH_CHECKS:-5}"
HEALTH_INTERVAL="${HEALTH_INTERVAL:-10}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-600}"

TAG_RE='^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$'
IMAGE_TAG_LINE_RE='^[[:space:]]*IMAGE_TAG[[:space:]]*='

WORKDIR="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dokploy.XXXXXX")"
trap 'rm -rf "$WORKDIR"' EXIT

log() { printf '%s\n' "$*"; }
gh_cmd() { [[ "${GITHUB_ACTIONS:-}" == "true" ]] && printf '::%s::%s\n' "$1" "$2"; return 0; }
# Vai para stderr: funções que devolvem valor por stdout também podem falhar.
err() {
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then printf '::error::%s\n' "$*" >&2; else printf 'ERRO: %s\n' "$*" >&2; fi
}
mask() { [[ -n "$1" ]] && gh_cmd add-mask "$1"; return 0; }
summary() { [[ -n "${GITHUB_STEP_SUMMARY:-}" ]] && printf '%s\n' "$*" >>"$GITHUB_STEP_SUMMARY"; return 0; }
output() { [[ -n "${GITHUB_OUTPUT:-}" ]] && printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"; return 0; }
now() { date +%s; }

require_config() {
  local missing=()
  [[ -n "${DOKPLOY_URL:-}" ]] || missing+=(DOKPLOY_URL)
  [[ -n "${DOKPLOY_API_KEY:-}" ]] || missing+=(DOKPLOY_API_KEY)
  [[ -n "${DOKPLOY_COMPOSE_ID:-}" ]] || missing+=(DOKPLOY_COMPOSE_ID)
  if ((${#missing[@]})); then
    err "Configuração ausente: ${missing[*]} (Secrets/Variables do Environment production)."
    exit 2
  fi
  for cmd in curl jq; do
    command -v "$cmd" >/dev/null || { err "Comando $cmd não encontrado."; exit 2; }
  done
  mask "$DOKPLOY_API_KEY"
  mask "$DOKPLOY_URL"
  API="${DOKPLOY_URL%/}/api"
  # A chave vai num arquivo de cabeçalho para não aparecer na linha de comando.
  printf 'x-api-key: %s\n' "$DOKPLOY_API_KEY" >"$WORKDIR/auth-header"
}

# api METHOD PATH [BODY_FILE] -> grava a resposta em $WORKDIR/resp.json
# Nunca imprime o corpo: em erro, só o código HTTP.
api() {
  local method="$1" path="$2" body="${3:-}" code
  local args=(-sS -o "$WORKDIR/resp.json" -w '%{http_code}' --max-time 60
    -H "@$WORKDIR/auth-header" -H 'accept: application/json')
  if [[ "$method" == GET ]]; then
    args+=(--retry 3 --retry-delay 5 --retry-all-errors)
  else
    args+=(-X "$method" -H 'content-type: application/json' --data-binary "@$body")
  fi
  if ! code="$(curl "${args[@]}" "$API/$path" 2>/dev/null)"; then
    err "Falha de rede ao chamar $method /api/${path%%\?*}."
    return 1
  fi
  if [[ "$code" != 2* ]]; then
    err "A API do Dokploy respondeu HTTP $code em $method /api/${path%%\?*}."
    return 1
  fi
}

compose_one() {
  api GET "compose.one?composeId=$(jq -rn --arg v "$DOKPLOY_COMPOSE_ID" '$v|@uri')" || return 1
  if ! jq -e 'type == "object" and (.env | type == "string")' "$WORKDIR/resp.json" >/dev/null 2>&1; then
    err "Resposta inesperada de compose.one (sem campo env)."
    return 1
  fi
  mv "$WORKDIR/resp.json" "$WORKDIR/compose.json"
  mask_env_values "$WORKDIR/compose.json"
}

# Mascara no log do Actions os valores do env que possam ser segredo.
mask_env_values() {
  [[ "${GITHUB_ACTIONS:-}" == "true" ]] || return 0
  local value
  while IFS= read -r value; do
    mask "$value"
  done < <(jq -r '
    .env | split("\n")[] | sub("\r$"; "")
    | select(test("^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*[[:space:]]*="))
    | capture("^[[:space:]]*(?<k>[A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=(?<v>.*)$")
    | select(.k != "IMAGE_TAG")
    | (.v | sub("^[\"\\x27]"; "") | sub("[\"\\x27]$"; "")) as $v
    | select(($v | length) >= 8
        or (($v | length) >= 4 and (.k | test("SECRET|PASS|TOKEN|KEY|PRIVATE|CREDENTIAL|DATABASE|AUTH"; "i"))))
    | $v' "$1")
}

# Tag atual a partir de $WORKDIR/compose.json. Exige exatamente uma linha IMAGE_TAG.
current_tag() {
  local count
  count="$(jq --arg re "$IMAGE_TAG_LINE_RE" '[.env | split("\n")[] | select(test($re))] | length' "$WORKDIR/compose.json")"
  if [[ "$count" != 1 ]]; then
    err "O env do compose tem $count linhas IMAGE_TAG; esperado exatamente 1. Corrija no painel do Dokploy."
    return 1
  fi
  jq -r --arg re "$IMAGE_TAG_LINE_RE" '
    .env | split("\n")[] | select(test($re))
    | sub("\r$"; "") | sub($re; "") | gsub("^[[:space:]]+|[[:space:]]+$"; "")
    | sub("^[\"\\x27]"; "") | sub("[\"\\x27]$"; "")' "$WORKDIR/compose.json"
}

# env sem a linha IMAGE_TAG, para conferir que nada mais mudou.
env_without_tag() {
  jq -r --arg re "$IMAGE_TAG_LINE_RE" \
    '[.env | split("\n")[] | select(test($re) | not)] | join("\n") | sub("[[:space:]]+$"; "")' "$1"
}

# Troca só a linha IMAGE_TAG e confere relendo o compose.
set_tag() {
  local tag="$1" before
  compose_one || return 1
  current_tag >/dev/null || return 1
  env_without_tag "$WORKDIR/compose.json" >"$WORKDIR/rest-before"
  jq --arg re "$IMAGE_TAG_LINE_RE" --arg tag "$tag" --arg id "$DOKPLOY_COMPOSE_ID" '
    {composeId: $id,
     env: (.env | split("\n")
           | map(if test($re) then "IMAGE_TAG=" + $tag else . end)
           | join("\n"))}' "$WORKDIR/compose.json" >"$WORKDIR/update.json"
  api POST compose.update "$WORKDIR/update.json" || return 1
  rm -f "$WORKDIR/update.json"

  compose_one || return 1
  before="$(current_tag)" || return 1
  if [[ "$before" != "$tag" ]]; then
    err "Depois do compose.update, IMAGE_TAG ainda não é $tag."
    return 1
  fi
  if ! env_without_tag "$WORKDIR/compose.json" | cmp -s - "$WORKDIR/rest-before"; then
    err "O resto do env mudou durante a troca de IMAGE_TAG. Confira o env no painel do Dokploy."
    return 1
  fi
  log "IMAGE_TAG agora é $tag."
}

deployment_ids() {
  api GET "deployment.allByCompose?composeId=$(jq -rn --arg v "$DOKPLOY_COMPOSE_ID" '$v|@uri')" || return 1
  if ! jq -e 'type == "array"' "$WORKDIR/resp.json" >/dev/null 2>&1; then
    err "Resposta inesperada de deployment.allByCompose."
    return 1
  fi
  mv "$WORKDIR/resp.json" "$WORKDIR/deployments.json"
}

# Dispara um deploy e espera o registro novo terminar.
# Retorno: 0 done, 1 error/cancelado, 3 prazo esgotado, 4 falha da API.
deploy_once() {
  local known status deadline id=""
  deployment_ids || return 4
  known="$(jq -c '[.[].deploymentId]' "$WORKDIR/deployments.json")"
  jq -n --arg id "$DOKPLOY_COMPOSE_ID" '{composeId: $id}' >"$WORKDIR/deploy.json"
  api POST compose.deploy "$WORKDIR/deploy.json" || return 4
  log "compose.deploy aceito; aguardando o Dokploy."

  deadline=$(($(now) + DEPLOY_TIMEOUT))
  while (($(now) < deadline)); do
    sleep "$POLL_INTERVAL"
    deployment_ids || continue
    if [[ -z "$id" ]]; then
      id="$(jq -r --argjson known "$known" '
        [.[] | select(.deploymentId | IN($known[]) | not)]
        | sort_by(.createdAt) | last | .deploymentId // empty' "$WORKDIR/deployments.json")"
      [[ -n "$id" ]] || continue
      log "Deployment $id criado."
    fi
    status="$(jq -r --arg id "$id" '.[] | select(.deploymentId == $id) | .status // ""' "$WORKDIR/deployments.json")"
    case "$status" in
      done) log "Deployment $id: done."; return 0 ;;
      error | cancelled | failed) log "Deployment $id: $status."; return 1 ;;
      *) ;;
    esac
  done
  err "Prazo de ${DEPLOY_TIMEOUT}s esgotado esperando o deployment ${id:-(ainda não criado)}."
  return 3
}

# Repete o deploy quando o Dokploy termina em error (ex.: docker pull falhou).
# Retorno: 0 done, 1 error em todas as tentativas, 3 prazo, 4 API.
deploy_with_retries() {
  local attempt rc
  for ((attempt = 1; attempt <= DEPLOY_ATTEMPTS; attempt++)); do
    log "Deploy: tentativa $attempt de $DEPLOY_ATTEMPTS."
    rc=0
    deploy_once || rc=$?
    case "$rc" in
      0) return 0 ;;
      1) if ((attempt < DEPLOY_ATTEMPTS)); then
           log "Deploy terminou em error; nova tentativa em ${DEPLOY_RETRY_WAIT}s."
           sleep "$DEPLOY_RETRY_WAIT"
         fi ;;
      *) return "$rc" ;;
    esac
  done
  return 1
}

# Exige HEALTH_CHECKS respostas 200 seguidas dentro de HEALTH_TIMEOUT.
health_ok() {
  local ok=0 code deadline
  deadline=$(($(now) + HEALTH_TIMEOUT))
  log "Checando saúde: $HEALTH_CHECKS respostas 200 seguidas em até ${HEALTH_TIMEOUT}s."
  while (($(now) < deadline)); do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "$HEALTH_URL" 2>/dev/null || true)"
    if [[ "$code" == 200 ]]; then
      ok=$((ok + 1))
      if ((ok >= HEALTH_CHECKS)); then
        log "Saúde OK ($ok/$HEALTH_CHECKS)."
        return 0
      fi
    else
      ((ok > 0)) && log "Saúde respondeu ${code:-000}; recomeçando a contagem."
      ok=0
    fi
    sleep "$HEALTH_INTERVAL"
  done
  err "Saúde não ficou estável: ${HEALTH_CHECKS} respostas 200 seguidas não vieram em ${HEALTH_TIMEOUT}s."
  return 1
}

# Volta IMAGE_TAG para a tag anterior e refaz o deploy.
rollback() {
  local prev="$1" reason="$2" rc=0
  log "Voltando para $prev: $reason"
  if set_tag "$prev" && deploy_with_retries && health_ok; then
    err "$reason Produção voltou para $prev e está saudável."
    summary "| Resultado | falhou; voltou para \`$prev\` (saudável) |"
    output result rolled-back
  else
    rc=$?
    err "$reason A VOLTA PARA $prev TAMBÉM FALHOU (código $rc). Intervenção manual no painel do Dokploy."
    summary "| Resultado | falhou; **volta para \`$prev\` falhou**, intervenção manual |"
    output result rollback-failed
  fi
  exit 1
}

cmd_status() {
  require_config
  compose_one
  local tag deploys code
  tag="$(current_tag)"
  deployment_ids
  deploys="$(jq -r 'sort_by(.createdAt) | reverse | .[:5][] | "  \(.createdAt // "?")  \(.status // "?")  \(.deploymentId // "?")"' "$WORKDIR/deployments.json")"
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "$HEALTH_URL" 2>/dev/null || true)"
  log "Ensaio: nada foi alterado."
  log "Compose: $(jq -r '.name // "?"' "$WORKDIR/compose.json") (status $(jq -r '.composeStatus // "?"' "$WORKDIR/compose.json"))"
  log "IMAGE_TAG atual: $tag"
  [[ -n "${TARGET_TAG:-}" ]] && log "Tag que seria aplicada: $TARGET_TAG"
  log "Últimos deployments:"
  log "${deploys:-  (nenhum)}"
  log "Saúde: HTTP ${code:-000}"
  output current_tag "$tag"
  summary "### Ensaio do deploy (nada foi alterado)"
  summary ""
  summary "| | |"
  summary "|---|---|"
  summary "| IMAGE_TAG atual | \`$tag\` |"
  [[ -n "${TARGET_TAG:-}" ]] && summary "| Tag que seria aplicada | \`$TARGET_TAG\` |"
  summary "| Último deployment | $(jq -r 'sort_by(.createdAt) | last | .status // "nenhum"' "$WORKDIR/deployments.json") |"
  summary "| Saúde | HTTP ${code:-000} |"
}

cmd_deploy() {
  local tag="$1" prev rc=0
  require_config
  compose_one || exit 1
  prev="$(current_tag)" || exit 1
  if [[ ! "$prev" =~ $TAG_RE ]]; then
    err "IMAGE_TAG atual no Dokploy não parece uma tag válida; corrija no painel antes."
    exit 1
  fi
  log "Tag anterior: $prev"
  log "Tag nova:     $tag"
  output previous_tag "$prev"
  summary "### Deploy de produção"
  summary ""
  summary "| | |"
  summary "|---|---|"
  summary "| Tag anterior | \`$prev\` |"
  summary "| Tag nova | \`$tag\` |"

  set_tag "$tag" || { err "Não consegui trocar IMAGE_TAG; nada foi implantado."; exit 1; }

  deploy_with_retries || rc=$?
  case "$rc" in
    0) ;;
    1)
      log "Deploy terminou em error nas $DEPLOY_ATTEMPTS tentativas; restaurando IMAGE_TAG=$prev."
      if [[ "$prev" == "$tag" ]]; then
        err "Deploy de $tag falhou $DEPLOY_ATTEMPTS vezes. Confira os logs do deployment no Dokploy."
        summary "| Resultado | deploy falhou |"
        output result failed
        exit 1
      fi
      set_tag "$prev" || { err "Deploy falhou e não consegui restaurar IMAGE_TAG=$prev. Restaure no painel."; exit 1; }
      if health_ok; then
        err "Deploy de $tag falhou $DEPLOY_ATTEMPTS vezes (provável falha no docker pull). Produção segue em $prev, saudável; IMAGE_TAG restaurado."
        summary "| Resultado | deploy falhou; produção segue em \`$prev\` |"
        output result failed
        exit 1
      fi
      rollback "$prev" "Deploy de $tag falhou $DEPLOY_ATTEMPTS vezes e a saúde caiu."
      ;;
    3)
      err "O deploy de $tag não terminou no prazo. IMAGE_TAG ficou em $tag (anterior: $prev). Acompanhe no painel; para voltar, rode o workflow com a tag $prev."
      summary "| Resultado | prazo esgotado; conferir no painel |"
      output result timeout
      exit 1
      ;;
    *)
      err "A API do Dokploy falhou durante o deploy. IMAGE_TAG está em $tag (anterior: $prev). Confira no painel; para voltar, rode o workflow com a tag $prev."
      summary "| Resultado | erro da API; conferir no painel |"
      output result api-error
      exit 1
      ;;
  esac

  if health_ok; then
    log "Deploy de $tag concluído."
    summary "| Resultado | OK, saudável |"
    output result ok
    exit 0
  fi
  if [[ "$prev" == "$tag" ]]; then
    err "Saúde falhou depois do deploy de $tag, e não há tag anterior diferente para voltar."
    summary "| Resultado | saúde falhou; sem tag anterior |"
    output result failed
    exit 1
  fi
  rollback "$prev" "Saúde falhou depois do deploy de $tag."
}

main() {
  case "${1:-}" in
    status) cmd_status ;;
    deploy)
      local tag="${2:-}"
      if [[ ! "$tag" =~ $TAG_RE ]]; then
        err "Tag inválida. Use uma tag de imagem como sha-1a2b3c4 ou qwize-v2.23.0-1."
        exit 2
      fi
      cmd_deploy "$tag"
      ;;
    *)
      printf 'uso: %s status | deploy <tag>\n' "$0" >&2
      exit 2
      ;;
  esac
}

main "$@"
