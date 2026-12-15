#!/usr/bin/env bash
# Deploy do QWize Assinaturas no Dokploy (compose raw).
#
#   dokploy-deploy.sh status          só lê e valida o estado do compose (ensaio)
#   dokploy-deploy.sh deploy <tag>    troca IMAGE_TAG, faz o deploy, confere a saúde e,
#                                     com evidência de falha, volta para a tag anterior
#
# Nunca imprime o env do compose nem respostas cruas da API: o env tem segredos.
# A rede até o painel e até a URL pública perde conexões: toda leitura é repetida,
# todo POST é reconciliado relendo o estado, e timeout nunca conta como falha de saúde.
#
# Obrigatórias: DOKPLOY_URL, DOKPLOY_API_KEY, DOKPLOY_COMPOSE_ID,
#   DOKPLOY_COMPOSE_APPNAME (appName esperado do compose), DOKPLOY_ENV_MIN_KEYS
#   (mínimo de chaves no env).
# Opcionais (padrão entre parênteses):
#   EXPECTED_WEBAPP_URL (https://assinaturas.qwize.io)  NEXT_PUBLIC_WEBAPP_URL exigida no env
#   DOKPLOY_ENV_REQUIRED_KEYS (lista abaixo)             chaves que precisam existir com valor
#   DOKPLOY_APP_SERVICE (documenso)                      serviço do app no compose
#   HEALTH_URL (https://assinaturas.qwize.io/api/health)
#   AUTO_ROLLBACK (auto)   auto: volta sozinho só se o diff entre as tags não mexer em
#                          MIGRATIONS_PATH (packages/prisma/migrations; exige git); true; false
#   API_RETRIES (8) API_RETRY_DELAY (3) API_CONNECT_TIMEOUT (10) API_MAX_TIME (30)
#   DEPLOY_ATTEMPTS (3) DEPLOY_RETRY_WAIT (30) DEPLOY_TIMEOUT (900) DEPLOY_APPEAR_TIMEOUT (300)
#   POLL_INTERVAL (10)
#   HEALTH_TIMEOUT (600) HEALTH_INTERVAL (10) HEALTH_GRACE (120)
#   HEALTH_CONTAINER_OK (3) HEALTH_CONTAINER_FAIL (3) HEALTH_CONTAINER_MISSING (6) HEALTH_HTTP_CONFIRM (2)
#   HEALTH_OK_CHECKS (5) HEALTH_FAIL_CHECKS (6)
#   HEALTH_PROBE_TRIES (4) HEALTH_PROBE_DELAY (2) HEALTH_CONNECT_TIMEOUT (5) HEALTH_MAX_TIME (15)
#   JOB_BUDGET (0 = sem limite)  segundos que o script pode usar; passado o prazo, para de
#                                esperar e termina com result=unknown/timeout e a tag relida
#
#   PROBE_TRIES (3) PROBE_DELAY (2) PROBE_CONNECT_TIMEOUT (5) PROBE_MAX_TIME (10)
#                             sondagem do painel antes de qualquer chamada
#
# Saída: 0 sucesso; 1 falhou (ver mensagem e result no GITHUB_OUTPUT); 2 uso ou configuração
# inválidos; 3 sem contato com o painel a partir deste runner (nada foi alterado).

set -Eeuo pipefail
umask 077

EXPECTED_WEBAPP_URL="${EXPECTED_WEBAPP_URL:-https://assinaturas.qwize.io}"
DOKPLOY_ENV_REQUIRED_KEYS="${DOKPLOY_ENV_REQUIRED_KEYS:-IMAGE_TAG NEXT_PUBLIC_WEBAPP_URL NEXT_PRIVATE_DATABASE_URL NEXTAUTH_SECRET NEXT_PRIVATE_ENCRYPTION_KEY NEXT_PRIVATE_ENCRYPTION_SECONDARY_KEY NEXT_PRIVATE_RESEND_API_KEY}"
DOKPLOY_APP_SERVICE="${DOKPLOY_APP_SERVICE:-documenso}"
HEALTH_URL="${HEALTH_URL:-https://assinaturas.qwize.io/api/health}"
AUTO_ROLLBACK="${AUTO_ROLLBACK:-auto}"
MIGRATIONS_PATH="${MIGRATIONS_PATH:-packages/prisma/migrations}"
API_RETRIES="${API_RETRIES:-8}"
API_RETRY_DELAY="${API_RETRY_DELAY:-3}"
API_CONNECT_TIMEOUT="${API_CONNECT_TIMEOUT:-10}"
API_MAX_TIME="${API_MAX_TIME:-30}"
DEPLOY_ATTEMPTS="${DEPLOY_ATTEMPTS:-3}"
DEPLOY_RETRY_WAIT="${DEPLOY_RETRY_WAIT:-30}"
DEPLOY_TIMEOUT="${DEPLOY_TIMEOUT:-900}"
DEPLOY_APPEAR_TIMEOUT="${DEPLOY_APPEAR_TIMEOUT:-300}"
POLL_INTERVAL="${POLL_INTERVAL:-10}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-600}"
HEALTH_INTERVAL="${HEALTH_INTERVAL:-10}"
HEALTH_GRACE="${HEALTH_GRACE:-120}"
HEALTH_CONTAINER_OK="${HEALTH_CONTAINER_OK:-3}"
HEALTH_CONTAINER_FAIL="${HEALTH_CONTAINER_FAIL:-3}"
HEALTH_CONTAINER_MISSING="${HEALTH_CONTAINER_MISSING:-6}"
HEALTH_HTTP_CONFIRM="${HEALTH_HTTP_CONFIRM:-2}"
HEALTH_OK_CHECKS="${HEALTH_OK_CHECKS:-5}"
HEALTH_FAIL_CHECKS="${HEALTH_FAIL_CHECKS:-6}"
HEALTH_PROBE_TRIES="${HEALTH_PROBE_TRIES:-4}"
HEALTH_PROBE_DELAY="${HEALTH_PROBE_DELAY:-2}"
HEALTH_CONNECT_TIMEOUT="${HEALTH_CONNECT_TIMEOUT:-5}"
HEALTH_MAX_TIME="${HEALTH_MAX_TIME:-15}"
JOB_BUDGET="${JOB_BUDGET:-0}"
PROBE_TRIES="${PROBE_TRIES:-3}"
PROBE_DELAY="${PROBE_DELAY:-2}"
PROBE_CONNECT_TIMEOUT="${PROBE_CONNECT_TIMEOUT:-5}"
PROBE_MAX_TIME="${PROBE_MAX_TIME:-10}"
EXIT_NO_CONTACT=3

TAG_RE='^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$'
IMAGE_TAG_LINE_RE='^[[:space:]]*(export[[:space:]]+)?IMAGE_TAG[[:space:]]*='

WORKDIR="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dokploy.XXXXXX")"
trap 'rm -rf "$WORKDIR"' EXIT

HTTP_CODE=000     # código da última chamada à API
API_ATTEMPTS=0
HEALTH_WHY=""
C_OBS=none
C_DESC=""
C_ID=""           # containerId da última observação
C_UP=-1           # uptime (s) da última observação
PRE_CONTAINER_ID="" # containerId do app antes do deploy
ATT_ERROR=0       # tentativas de deploy que terminaram em error
ATT_NOCREATE=0    # tentativas em que nenhum deployment foi criado
ATT_NOLIST=0      # tentativas em que não deu para listar os deployments
DEADLINE=0
[[ "$JOB_BUDGET" =~ ^[0-9]+$ ]] || JOB_BUDGET=0
((JOB_BUDGET > 0)) && DEADLINE=$(($(date +%s) + JOB_BUDGET))
READ_TAG=""       # IMAGE_TAG da última leitura bem-sucedida do compose
DEPLOY_START=0    # início do último deploy (epoch), para saber se o contêiner é novo
ROLLBACK_OK=true
ROLLBACK_WHY=""

log() { printf '%s\n' "$*"; }
# Vai para stderr: funções que devolvem valor por stdout também podem falhar.
err() {
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then printf '::error::%s\n' "$*" >&2; else printf 'ERRO: %s\n' "$*" >&2; fi
}
warn() {
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then printf '::warning::%s\n' "$*" >&2; else printf 'AVISO: %s\n' "$*" >&2; fi
}
mask() { [[ -n "$1" && "${GITHUB_ACTIONS:-}" == "true" ]] && printf '::add-mask::%s\n' "$1"; return 0; }
summary() { [[ -n "${GITHUB_STEP_SUMMARY:-}" ]] && printf '%s\n' "$*" >>"$GITHUB_STEP_SUMMARY"; return 0; }
output() { [[ -n "${GITHUB_OUTPUT:-}" ]] && printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"; return 0; }
now() { date +%s; }
uri() { jq -rn --arg v "$1" '$v|@uri'; }
# Limita um prazo ao prazo total do job (JOB_BUDGET).
cap() { if ((DEADLINE > 0 && $1 > DEADLINE)); then echo "$DEADLINE"; else echo "$1"; fi; }
budget_over() { ((DEADLINE > 0 && $(now) >= DEADLINE)); }

# Encerra com result no GITHUB_OUTPUT, linha no resumo e anotação de erro.
finish() {
  local code="$1" result="$2" message="$3"
  output result "$result"
  summary "| Resultado | $result |"
  summary "| Detalhe | ${message//|/\\|} |"
  # Sem contato vira aviso aqui: quem decide se é erro (última tentativa) é o workflow.
  if ((code == 0)); then log "$message"; elif ((code == EXIT_NO_CONTACT)); then warn "$message"; else err "$message"; fi
  exit "$code"
}

require_config() {
  local missing=() cmd
  for v in DOKPLOY_URL DOKPLOY_API_KEY DOKPLOY_COMPOSE_ID DOKPLOY_COMPOSE_APPNAME DOKPLOY_ENV_MIN_KEYS; do
    [[ -n "${!v:-}" ]] || missing+=("$v")
  done
  if ((${#missing[@]})); then
    err "Configuração ausente: ${missing[*]} (Secrets/Variables do Environment production)."
    exit 2
  fi
  if [[ ! "$DOKPLOY_ENV_MIN_KEYS" =~ ^[1-9][0-9]*$ ]]; then
    err "DOKPLOY_ENV_MIN_KEYS precisa ser um número inteiro positivo."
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

# Sondagem antes de qualquer outra chamada. Alguns runners do GitHub não alcançam o
# painel de jeito nenhum (tudo ou nada por runner), e repetir no mesmo runner não
# adianta. Qualquer resposta HTTP, inclusive 401 ou 404, prova que há contato; sem
# nenhuma, termina com result=sem-contato e código próprio, sem ter alterado nada.
# Vai sem a chave: só interessa se a conexão abre.
require_contact() {
  local i code
  for ((i = 1; i <= PROBE_TRIES; i++)); do
    code="$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout "$PROBE_CONNECT_TIMEOUT" \
      --max-time "$PROBE_MAX_TIME" "$API/" 2>/dev/null)" || true
    if [[ "$code" =~ ^[1-9][0-9][0-9]$ ]]; then
      log "Painel alcançável a partir deste runner (sondagem: HTTP $code)."
      return 0
    fi
    log "Sondagem $i de $PROBE_TRIES: sem resposta do painel."
    ((i < PROBE_TRIES)) && sleep "$PROBE_DELAY"
  done
  finish "$EXIT_NO_CONTACT" sem-contato "Sem contato com o painel do Dokploy a partir deste runner: nenhuma resposta HTTP em $PROBE_TRIES sondagens. Nada foi alterado."
}

# Uma chamada. Define HTTP_CODE (000 = sem resposta) e grava o corpo em resp.json.
http_once() {
  local method="$1" path="$2" body="${3:-}"
  local args=(-sS -o "$WORKDIR/resp.json" -w '%{http_code}'
    --connect-timeout "$API_CONNECT_TIMEOUT" --max-time "$API_MAX_TIME"
    -H "@$WORKDIR/auth-header" -H 'accept: application/json')
  [[ "$method" == POST ]] && args+=(-X POST -H 'content-type: application/json' --data-binary "@$body")
  rm -f "$WORKDIR/resp.json"
  HTTP_CODE="$(curl "${args[@]}" "$API/$path" 2>/dev/null)" || true
  [[ "$HTTP_CODE" =~ ^[1-9][0-9][0-9]$ ]] || HTTP_CODE=000
}

transient() { [[ "$1" =~ ^(000|408|429|500|502|503|504)$ ]]; }

# api TENTATIVAS METHOD PATH [BODY]. Repete só falhas transitórias.
# Nunca imprime o corpo: em erro, só o código HTTP.
api() {
  local tries="$1" method="$2" path="$3" body="${4:-}" i
  for ((i = 1; i <= tries; i++)); do
    API_ATTEMPTS="$i"
    http_once "$method" "$path" "$body"
    [[ "$HTTP_CODE" == 2* ]] && return 0
    transient "$HTTP_CODE" || break
    if ((i < tries)); then
      log "Dokploy: $method /api/${path%%\?*} sem resposta útil (HTTP $HTTP_CODE); tentativa $((i + 1)) de $tries."
      sleep "$API_RETRY_DELAY"
    fi
  done
  local msg
  msg="A API do Dokploy respondeu HTTP $HTTP_CODE em $method /api/${path%%\?*}$( ((tries > 1)) && printf ' depois de %s tentativas' "$API_ATTEMPTS")."
  # POST é sempre reconciliado relendo o estado; o erro definitivo vem do chamador.
  if [[ "$method" == POST ]]; then warn "$msg"; else err "$msg"; fi
  return 1
}

compose_one() {
  api "$API_RETRIES" GET "compose.one?composeId=$(uri "$DOKPLOY_COMPOSE_ID")" || return 1
  if ! jq -e 'type == "object" and (.env | type == "string")' "$WORKDIR/resp.json" >/dev/null 2>&1; then
    err "Resposta inesperada de compose.one (sem campo env)."
    return 1
  fi
  mv "$WORKDIR/resp.json" "$WORKDIR/compose.json"
  mask_env_values "$WORKDIR/compose.json"
  READ_TAG="$(current_tag 2>/dev/null || true)"
}

# jq: pares {k, v} do env (aceita "export ", CRLF e aspas em volta do valor).
JQ_KV='def kv: .env | split("\n") | map(sub("\r$"; "")
  | capture("^[[:space:]]*(export[[:space:]]+)?(?<k>[A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=(?<v>.*)$")?
  | .v |= (gsub("^[[:space:]]+|[[:space:]]+$"; "") | sub("^[\"\\x27]"; "") | sub("[\"\\x27]$"; "")));'

# Mascara no log do Actions os valores do env que possam ser segredo. Não mascara
# IMAGE_TAG, URLs http(s) sem credencial nem palavras curtas só com letras minúsculas,
# para o log continuar legível.
mask_env_values() {
  [[ "${GITHUB_ACTIONS:-}" == "true" ]] || return 0
  local value
  while IFS= read -r value; do
    mask "$value"
  done < <(jq -r "$JQ_KV"'
    kv[] | select(.k != "IMAGE_TAG") | select(.v | length >= 4)
    | if (.k | test("SECRET|PASS|TOKEN|KEY|PRIVATE|CREDENTIAL|DATABASE|AUTH|DSN"; "i")) then .v
      elif (.v | length) < 8 then empty
      elif (.v | test("^https?://[^@[:space:]]+$")) then empty
      elif (.v | test("^[a-z_-]{1,16}$")) then empty
      else .v end' "$1")
}

# Tag atual a partir de compose.json. Exige exatamente uma linha IMAGE_TAG.
current_tag() {
  local count
  count="$(jq --arg re "$IMAGE_TAG_LINE_RE" '[.env | split("\n")[] | select(test($re))] | length' "$WORKDIR/compose.json")"
  if [[ "$count" != 1 ]]; then
    err "O env do compose tem $count linhas IMAGE_TAG; esperado exatamente 1. Corrija no painel do Dokploy."
    return 1
  fi
  jq -r "$JQ_KV"' [kv[] | select(.k == "IMAGE_TAG")][0].v' "$WORKDIR/compose.json"
}

# Confere que o compose lido é o de produção do assinaturas e que o env está inteiro,
# antes de qualquer POST. Não imprime valores do env.
validate_compose() {
  local problems
  problems="$(jq -r "$JQ_KV"'
    ([kv[] | .k] | unique) as $keys
    | (reduce kv[] as $p ({}; .[$p.k] = $p.v)) as $vars
    | [ (if (.appName // "") != $app then "appName do compose é \"\(.appName // "")\", esperado \"\($app)\"" else empty end),
        (if (.composeId // $id) != $id then "composeId da resposta não é o pedido" else empty end),
        ([.env | split("\n")[] | select(test($re))] | length) as $n
        | (if $n != 1 then "o env tem \($n) linhas IMAGE_TAG (esperado 1)" else empty end),
        (if ($keys | length) < $min then "o env tem \($keys | length) chaves, menos que o mínimo de \($min)" else empty end),
        ($req | split(" ")[] | select(length > 0) | select(($vars[.] // "") == "") | "falta a chave \(.) (ou está vazia)"),
        (if (($vars.NEXT_PUBLIC_WEBAPP_URL // "") | rtrimstr("/")) != ($url | rtrimstr("/"))
           then "NEXT_PUBLIC_WEBAPP_URL não é \($url)" else empty end)
      ] | .[]' \
    --arg app "$DOKPLOY_COMPOSE_APPNAME" --arg id "$DOKPLOY_COMPOSE_ID" --arg url "$EXPECTED_WEBAPP_URL" \
    --arg req "$DOKPLOY_ENV_REQUIRED_KEYS" --arg re "$IMAGE_TAG_LINE_RE" --argjson min "$DOKPLOY_ENV_MIN_KEYS" \
    "$WORKDIR/compose.json")"
  if [[ -n "$problems" ]]; then
    while IFS= read -r line; do err "Compose recusado: $line."; done <<<"$problems"
    return 1
  fi
}

# env sem a linha IMAGE_TAG, para conferir que nada mais mudou.
env_without_tag() {
  jq -r --arg re "$IMAGE_TAG_LINE_RE" \
    '[.env | split("\n")[] | select(test($re) | not)] | join("\n") | sub("[[:space:]]+$"; "")' "$1"
}

# Troca só a linha IMAGE_TAG e decide pelo estado relido, não pela resposta do POST.
# Retorno: 0 tag aplicada e conferida; 1 não aplicada (READ_TAG = relida);
#          2 compose recusado antes de gravar; 3 estado desconhecido (releitura falhou);
#          4 gravado, mas a releitura não validou ou o resto do env mudou (READ_TAG = relida).
set_tag() {
  local tag="$1"
  compose_one || return 3
  validate_compose || return 2
  if [[ "$READ_TAG" == "$tag" ]]; then
    log "IMAGE_TAG já é $tag."
    return 0
  fi
  env_without_tag "$WORKDIR/compose.json" >"$WORKDIR/rest-before"
  jq --arg re "$IMAGE_TAG_LINE_RE" --arg tag "$tag" --arg id "$DOKPLOY_COMPOSE_ID" '
    {composeId: $id,
     env: (.env | split("\n")
           | map(if test($re) then "IMAGE_TAG=" + $tag else . end)
           | join("\n"))}' "$WORKDIR/compose.json" >"$WORKDIR/update.json"
  # compose.update é idempotente: pode repetir.
  api "$API_RETRIES" POST compose.update "$WORKDIR/update.json" ||
    log "compose.update sem confirmação; relendo o compose para saber o estado real."
  rm -f "$WORKDIR/update.json"

  if ! compose_one; then
    READ_TAG=""
    err "Não consegui reler o compose depois de pedir IMAGE_TAG=$tag; o estado real é desconhecido."
    return 3
  fi
  validate_compose || return 4
  if [[ "$READ_TAG" != "$tag" ]]; then
    err "A troca não foi aplicada: IMAGE_TAG relida é ${READ_TAG:-(ilegível)}."
    return 1
  fi
  if ! env_without_tag "$WORKDIR/compose.json" | cmp -s - "$WORKDIR/rest-before"; then
    err "O resto do env mudou durante a troca de IMAGE_TAG (alguém editou no painel?). IMAGE_TAG relida: $READ_TAG."
    return 4
  fi
  log "IMAGE_TAG relida: $tag."
}

deployments() {
  api "$API_RETRIES" GET "deployment.allByCompose?composeId=$(uri "$DOKPLOY_COMPOSE_ID")" || return 1
  if ! jq -e 'type == "array"' "$WORKDIR/resp.json" >/dev/null 2>&1; then
    err "Resposta inesperada de deployment.allByCompose."
    return 1
  fi
  mv "$WORKDIR/resp.json" "$WORKDIR/deployments.json"
}

newest_unknown_deployment() { # $1 = JSON com os ids conhecidos
  jq -r --argjson known "$1" '
    [.[] | select(.deploymentId | IN($known[]) | not)]
    | sort_by(.createdAt) | last | .deploymentId // empty' "$WORKDIR/deployments.json"
}

# Dispara um deploy e acompanha o deployment novo.
# Retorno: 0 done; 1 error/cancelado; 3 prazo com deployment em andamento;
#          4 não consegui listar os deployments antes; 5 nenhum deployment foi criado.
deploy_once() {
  local known status deadline id="" lost=0 extended=0
  deployments || return 4
  known="$(jq -c '[.[].deploymentId]' "$WORKDIR/deployments.json")"
  jq -n --arg id "$DOKPLOY_COMPOSE_ID" '{composeId: $id}' >"$WORKDIR/deploy.json"
  # compose.deploy não é idempotente: uma chamada só; se a resposta se perder,
  # procura o deployment antes de pensar em repetir. O Dokploy só cria o registro
  # quando o worker (compartilhado com os outros projetos) pega o job, então a
  # espera é longa e, se o compose estiver em "running", ela se estende.
  if api 1 POST compose.deploy "$WORKDIR/deploy.json"; then
    log "compose.deploy aceito; aguardando o Dokploy."
    deadline="$(cap $(($(now) + DEPLOY_TIMEOUT)))"
  elif [[ "$HTTP_CODE" == 4* ]] && ! transient "$HTTP_CODE"; then
    return 5
  else
    lost=1
    log "compose.deploy sem confirmação (HTTP $HTTP_CODE); esperando até ${DEPLOY_APPEAR_TIMEOUT}s o Dokploy criar o deployment antes de pensar em repetir."
    deadline="$(cap $(($(now) + DEPLOY_APPEAR_TIMEOUT)))"
  fi

  while true; do
    if (($(now) >= deadline)); then
      if [[ -z "$id" ]] && ((lost && !extended)) && ! budget_over && compose_one &&
        [[ "$(jq -r '.composeStatus // ""' "$WORKDIR/compose.json")" == running ]]; then
        log "O compose está em running no Dokploy: um deploy está em andamento; continuo esperando."
        extended=1
        deadline="$(cap $(($(now) + DEPLOY_TIMEOUT)))"
        continue
      fi
      break
    fi
    sleep "$POLL_INTERVAL"
    deployments || continue
    if [[ -z "$id" ]]; then
      id="$(newest_unknown_deployment "$known")"
      [[ -n "$id" ]] || continue
      log "Deployment $id criado."
      deadline="$(cap $(($(now) + DEPLOY_TIMEOUT)))"
    fi
    status="$(jq -r --arg id "$id" '.[] | select(.deploymentId == $id) | .status // ""' "$WORKDIR/deployments.json")"
    case "$status" in
      done) log "Deployment $id: done."; return 0 ;;
      error | cancelled | failed) log "Deployment $id: $status."; return 1 ;;
      *) ;;
    esac
  done
  if [[ -z "$id" ]]; then
    log "Nenhum deployment novo apareceu no Dokploy."
    return 5
  fi
  err "Prazo esgotado esperando o deployment $id (ainda em andamento no Dokploy)."
  return 3
}

# Repete quando o Dokploy termina em error (ex.: docker pull falhou) ou quando
# nenhum deployment foi criado. Devolve o código da última tentativa.
deploy_with_retries() {
  local attempt rc=0
  DEPLOY_START="$(now)"
  ATT_ERROR=0
  ATT_NOCREATE=0
  ATT_NOLIST=0
  # containerId do app antes do deploy: prova de recriação na checagem de saúde.
  PRE_CONTAINER_ID=""
  if fetch_app_container; then
    PRE_CONTAINER_ID="$(jq -r '.containerId // ""' "$WORKDIR/container.json")"
  fi
  for ((attempt = 1; attempt <= DEPLOY_ATTEMPTS; attempt++)); do
    if budget_over; then
      err "Prazo total do job esgotado antes da tentativa $attempt de deploy."
      return 6
    fi
    log "Deploy: tentativa $attempt de $DEPLOY_ATTEMPTS."
    rc=0
    deploy_once || rc=$?
    case "$rc" in
      0 | 3) return "$rc" ;;
      1) ATT_ERROR=$((ATT_ERROR + 1)) ;;
      4) ATT_NOLIST=$((ATT_NOLIST + 1)) ;;
      *) ATT_NOCREATE=$((ATT_NOCREATE + 1)) ;;
    esac
    if ((attempt < DEPLOY_ATTEMPTS)); then
      log "Tentativa sem sucesso (código $rc); nova tentativa em ${DEPLOY_RETRY_WAIT}s."
      sleep "$DEPLOY_RETRY_WAIT"
    fi
  done
  return "$rc"
}

# Resumo das tentativas que não deram certo, para a mensagem final.
attempts_summary() {
  local tag="$1"
  if ((ATT_ERROR > 0 && ATT_NOCREATE + ATT_NOLIST == 0)); then
    echo "Deploy de $tag terminou em error nas $ATT_ERROR tentativas (provável falha no docker pull)."
  elif ((ATT_ERROR == 0 && ATT_NOLIST == 0)); then
    echo "Nenhum deploy de $tag foi criado no Dokploy em $ATT_NOCREATE tentativas."
  else
    echo "Deploy de $tag não concluiu: $ATT_ERROR tentativas em error, $ATT_NOCREATE sem deployment criado e $ATT_NOLIST sem conseguir listar os deployments."
  fi
}

# "Up 15 minutes (healthy)" -> segundos (limite inferior); -1 se não der para ler.
uptime_secs() {
  local s="$1" n mult
  [[ "$s" =~ ^Up[[:space:]]+(.*)$ ]] || { echo -1; return; }
  s="${BASH_REMATCH[1]%% (*}"
  case "$s" in
    "Less than a second") echo 0; return ;;
    "About a minute") echo 60; return ;;
    "About an hour") echo 3600; return ;;
  esac
  if [[ "$s" =~ ^([0-9]+)[[:space:]]+(second|minute|hour|day|week|month|year)s?$ ]]; then
    n="${BASH_REMATCH[1]}"
    case "${BASH_REMATCH[2]}" in
      second) mult=1 ;; minute) mult=60 ;; hour) mult=3600 ;; day) mult=86400 ;;
      week) mult=604800 ;; month) mult=2592000 ;; *) mult=31536000 ;;
    esac
    echo $((n * mult))
  else
    echo -1
  fi
}

# Estado do contêiner do app pelo Dokploy. Define C_OBS e C_DESC.
# C_OBS: ok | bad | pending | none (sem resposta) | off (sem acesso ou sem contêiner do serviço)
# Lê a lista de contêineres do compose e separa o do app em container.json.
# Retorno: 0 achou; 1 lista sem o serviço; 2 sem resposta; 3 sem acesso ou rota inexistente.
fetch_app_container() {
  local i
  for ((i = 1; i <= 2; i++)); do
    http_once GET "docker.getContainersByAppNameMatch?appName=$(uri "$DOKPLOY_COMPOSE_APPNAME")&appType=docker-compose"
    transient "$HTTP_CODE" || break
  done
  case "$HTTP_CODE" in
    2*) ;;
    000 | 408 | 429 | 5*) return 2 ;;
    *) return 3 ;;
  esac
  jq --arg svc "$DOKPLOY_APP_SERVICE" '
    if type == "array" then . else [] end
    | [.[] | select(((.name // .Names // "") | ltrimstr("/")) as $n
                    | ($n | test("[-_]" + $svc + "[-_][0-9]+$")))]
    | sort_by(if .state == "running" then 0 else 1 end) | first // empty' \
    "$WORKDIR/resp.json" >"$WORKDIR/container.json" 2>/dev/null || true
  [[ -s "$WORKDIR/container.json" ]] || return 1
}

# Estado do contêiner do app pelo Dokploy. Define C_OBS, C_DESC, C_ID e C_UP.
# C_OBS: ok | bad | pending | missing (lista sem o serviço) | none (sem resposta)
#        | off (sem acesso à lista)
container_observation() {
  local expect_fresh="$1" rc=0 state status elapsed
  C_OBS=none
  C_DESC="sem resposta do Dokploy"
  C_ID=""
  C_UP=-1
  fetch_app_container || rc=$?
  case "$rc" in
    0) ;;
    1) C_OBS=missing; C_DESC="nenhum contêiner do serviço $DOKPLOY_APP_SERVICE na lista do Dokploy"; return ;;
    2) return ;;
    *) C_OBS=off; C_DESC="a chave não tem acesso à lista de contêineres (HTTP $HTTP_CODE)"; return ;;
  esac
  state="$(jq -r '.state // ""' "$WORKDIR/container.json")"
  status="$(jq -r '.status // ""' "$WORKDIR/container.json")"
  C_ID="$(jq -r '.containerId // ""' "$WORKDIR/container.json")"
  C_UP="$(uptime_secs "$status")"
  C_DESC="${state:-?}, ${status:-?}"
  case "$state" in
    running) ;;
    restarting | exited | dead) C_OBS=bad; return ;;
    *) C_OBS=pending; return ;;
  esac
  if [[ "$expect_fresh" == true ]]; then
    # Prova direta: o containerId mudou. Sem o id de antes, estima pelo "Up N".
    if [[ -n "$PRE_CONTAINER_ID" ]]; then
      if [[ "$C_ID" == "$PRE_CONTAINER_ID" ]]; then
        C_OBS=pending
        C_DESC="$C_DESC; mesmo contêiner de antes do deploy (não foi recriado)"
        return
      fi
    else
      elapsed=$(($(now) - DEPLOY_START))
      if ((C_UP > elapsed + 60)); then
        C_OBS=pending
        C_DESC="$C_DESC; anterior ao deploy (não foi recriado)"
        return
      fi
    fi
  fi
  case "$status" in
    *"(unhealthy)"*) C_OBS=bad ;;
    *"health: starting"*) C_OBS=pending ;;
    *) C_OBS=ok ;;
  esac
}

# GET na URL pública. Imprime o primeiro código HTTP real; 000 se todas as tentativas
# ficaram sem resposta.
probe_http() {
  local i code=000
  for ((i = 1; i <= HEALTH_PROBE_TRIES; i++)); do
    code="$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout "$HEALTH_CONNECT_TIMEOUT" \
      --max-time "$HEALTH_MAX_TIME" "$HEALTH_URL" 2>/dev/null)" || true
    [[ "$code" =~ ^[1-9][0-9][0-9]$ ]] || code=000
    [[ "$code" != 000 ]] && break
    ((i < HEALTH_PROBE_TRIES)) && sleep "$HEALTH_PROBE_DELAY"
  done
  printf '%s' "$code"
}

# Veredito de saúde. Sinal principal: contêiner do app pelo Dokploy (running, novo e
# healthy). Segundo sinal: /api/health pela URL pública. Sem acesso aos contêineres,
# só a URL. Timeout/sem resposta não conta para nenhum lado; só respostas HTTP reais
# diferentes de 200 contam como falha.
# Retorno: 0 saudável; 1 falha comprovada; 2 não deu para confirmar.
health_verdict() {
  local expect_fresh="$1" start deadline elapsed code round=0
  local c_on=1 c_ok=0 c_bad=0 c_missing=0 h_ok=0 h_bad=0 h_none=0 count_bad
  local prev_id="" prev_up=-1
  start="$(now)"
  deadline="$(cap $((start + HEALTH_TIMEOUT)))"
  log "Checando saúde por até ${HEALTH_TIMEOUT}s (contêiner pelo Dokploy e /api/health)."
  while (($(now) < deadline)); do
    round=$((round + 1))
    if ((c_on)); then
      container_observation "$expect_fresh"
      # Mesmo contêiner com uptime menor que na leitura anterior: reiniciou no meio.
      if [[ -n "$C_ID" && "$C_ID" == "$prev_id" ]] && ((C_UP >= 0 && prev_up >= 0 && C_UP < prev_up)) &&
        [[ "$C_OBS" == ok || "$C_OBS" == pending ]]; then
        C_OBS=bad
        C_DESC="$C_DESC; reiniciou desde a última checagem"
      fi
      if [[ -n "$C_ID" ]]; then prev_id="$C_ID"; prev_up="$C_UP"; fi
      [[ "$C_OBS" == missing ]] || c_missing=0
      case "$C_OBS" in
        ok) c_ok=$((c_ok + 1)); c_bad=0 ;;
        bad) c_bad=$((c_bad + 1)); c_ok=0 ;;
        # Subindo de novo depois de uma leitura ruim (reinício em laço) não zera c_bad.
        pending) c_ok=0 ;;
        missing)
          c_ok=0
          c_missing=$((c_missing + 1))
          if ((c_missing >= HEALTH_CONTAINER_MISSING)); then
            c_on=0
            log "Contêiner: $C_DESC em $c_missing checagens seguidas; sigo só com a URL pública."
          fi
          ;;
        off) c_on=0; log "Contêiner: $C_DESC; sigo só com a URL pública." ;;
        *) ;;
      esac
    fi
    code="$(probe_http)"
    elapsed=$(($(now) - start))
    # Erro HTTP só conta com o contêiner já saudável (ou, sem o sinal do contêiner,
    # depois da carência de subida); antes disso é o app ainda subindo.
    count_bad=0
    if ((c_on)); then
      if [[ "$C_OBS" == ok ]]; then count_bad=1; fi
    elif ((elapsed >= HEALTH_GRACE)); then
      count_bad=1
    fi
    case "$code" in
      200) h_ok=$((h_ok + 1)); h_bad=0 ;;
      000) h_none=$((h_none + 1)) ;;
      *) h_ok=0; ((count_bad)) && h_bad=$((h_bad + 1)) ;;
    esac
    if ((c_on)); then
      log "Saúde #$round: contêiner $C_DESC [ok $c_ok/$HEALTH_CONTAINER_OK, ruim $c_bad/$HEALTH_CONTAINER_FAIL]; HTTP $code [200 seguidos $h_ok/$HEALTH_HTTP_CONFIRM, ruins $h_bad/$HEALTH_FAIL_CHECKS]"
      if ((c_bad >= HEALTH_CONTAINER_FAIL)); then
        HEALTH_WHY="contêiner $C_DESC em $c_bad checagens seguidas"
        return 1
      fi
      if ((c_ok >= HEALTH_CONTAINER_OK && h_ok >= HEALTH_HTTP_CONFIRM)); then
        log "Saúde OK: contêiner saudável e /api/health com 200."
        return 0
      fi
    else
      log "Saúde #$round: HTTP $code [200 seguidos $h_ok/$HEALTH_OK_CHECKS, ruins $h_bad/$HEALTH_FAIL_CHECKS]"
      if ((h_ok >= HEALTH_OK_CHECKS)); then
        log "Saúde OK: $h_ok respostas 200 seguidas."
        return 0
      fi
    fi
    if ((h_bad >= HEALTH_FAIL_CHECKS)); then
      HEALTH_WHY="/api/health respondeu erro (último HTTP $code) em $h_bad checagens seguidas"
      return 1
    fi
    sleep "$HEALTH_INTERVAL"
  done
  budget_over && HEALTH_WHY="prazo total do job esgotado; " || HEALTH_WHY=""
  HEALTH_WHY="${HEALTH_WHY}sem confirmação em ${HEALTH_TIMEOUT}s (contêiner: ${C_DESC:-sem dado}; $h_none checagens HTTP sem resposta)"
  return 2
}

# Resolve uma tag de imagem para o commit (sha-<7> ou qwize-v*), no git do checkout.
tag_commit() {
  if [[ "$1" =~ ^sha-([0-9a-f]{7})$ ]]; then
    git rev-parse --verify -q "${BASH_REMATCH[1]}^{commit}" 2>/dev/null
  elif [[ "$1" =~ ^qwize-v ]]; then
    git rev-parse --verify -q "refs/tags/$1^{commit}" 2>/dev/null
  else
    return 1
  fi
}

# Rollback automático só quando não há migração entre as duas versões: a anterior
# não sabe desfazer o schema que a nova aplicou.
decide_rollback() {
  local prev="$1" tag="$2" a b
  case "$AUTO_ROLLBACK" in
    true) ROLLBACK_OK=true; ROLLBACK_WHY="AUTO_ROLLBACK=true" ;;
    false) ROLLBACK_OK=false; ROLLBACK_WHY="AUTO_ROLLBACK=false" ;;
    *)
      ROLLBACK_OK=false
      if ! a="$(tag_commit "$prev")" || ! b="$(tag_commit "$tag")"; then
        ROLLBACK_WHY="não deu para achar os commits de $prev e $tag no git para conferir as migrações"
      elif ! git diff --quiet "$a" "$b" -- "$MIGRATIONS_PATH" 2>/dev/null; then
        ROLLBACK_WHY="o diff entre $prev e $tag mexe em $MIGRATIONS_PATH"
      else
        ROLLBACK_OK=true
        ROLLBACK_WHY="sem mudança em $MIGRATIONS_PATH entre $prev e $tag"
      fi
      ;;
  esac
  if [[ "$ROLLBACK_OK" == true ]]; then
    log "Rollback automático: ligado ($ROLLBACK_WHY)."
  else
    warn "Rollback automático desligado: $ROLLBACK_WHY. Se a saúde falhar, volte à mão, com backup."
  fi
}

# Volta IMAGE_TAG para a tag anterior e refaz o deploy. Sempre termina o job com falha.
# $3: true quando o contêiner precisa ser recriado pela volta (a versão nova chegou a subir).
rollback() {
  local prev="$1" reason="$2" fresh="${3:-true}" rc=0
  if [[ "$ROLLBACK_OK" != true ]]; then
    finish 1 unhealthy "$reason Rollback automático desligado ($ROLLBACK_WHY). IMAGE_TAG relida: ${READ_TAG:-desconhecida}. Para voltar, confira o backup e rode o workflow com a tag $prev."
  fi
  # Sem prazo para a volta inteira, não começa: trocar a tag sem conseguir implantar
  # deixaria o env e o contêiner divergentes.
  if budget_over; then
    finish 1 unhealthy "$reason Prazo total do job esgotado antes da volta; nada foi revertido. IMAGE_TAG relida: ${READ_TAG:-desconhecida}. Para voltar, rode o workflow com a tag $prev."
  fi
  log "Voltando para $prev: $reason"
  set_tag "$prev" || rc=$?
  if ((rc != 0)); then
    finish 1 rollback-failed "$reason A volta para $prev falhou ao trocar IMAGE_TAG (relida: ${READ_TAG:-desconhecida}). Intervenção manual no painel do Dokploy."
  fi
  deploy_with_retries || rc=$?
  if ((rc != 0)); then
    compose_one >/dev/null 2>&1 || READ_TAG=""
    finish 1 rollback-failed "$reason O deploy da volta para $prev não concluiu ($(attempts_summary "$prev" | sed 's/\.$//')$( ((rc == 3)) && printf '; prazo esgotado com deployment em andamento')$( ((rc == 6)) && printf '; prazo total do job esgotado')). IMAGE_TAG relida: ${READ_TAG:-desconhecida}. Intervenção manual no painel do Dokploy."
  fi
  health_verdict "$fresh" || rc=$?
  case "$rc" in
    0) finish 1 rolled-back "$reason Produção voltou para $prev e está saudável." ;;
    1) finish 1 rollback-failed "$reason A VOLTA PARA $prev TAMBÉM FALHOU: $HEALTH_WHY. Intervenção manual no painel do Dokploy." ;;
    *) finish 1 unknown "$reason Voltou para $prev, mas não consegui confirmar a saúde: $HEALTH_WHY. Confira https://assinaturas.qwize.io e o painel." ;;
  esac
}

cmd_status() {
  local tag code deploys
  require_config
  require_contact
  compose_one || finish 1 failed "Não consegui ler o compose."
  if ! validate_compose; then
    finish 2 invalid-config "O compose não passou na validação; o deploy recusaria este compose."
  fi
  tag="$(current_tag)"
  [[ "$tag" =~ $TAG_RE ]] || finish 1 failed "IMAGE_TAG atual no Dokploy não parece uma tag válida."
  deployments || finish 1 failed "Não consegui listar os deployments."
  deploys="$(jq -r 'sort_by(.createdAt) | reverse | .[:5][] | "  \(.createdAt // "?")  \(.status // "?")  \(.deploymentId // "?")"' "$WORKDIR/deployments.json")"
  DEPLOY_START=0
  container_observation false
  code="$(probe_http)"
  log "Ensaio: nada foi alterado."
  log "Compose: appName $(jq -r '.appName' "$WORKDIR/compose.json"), $(jq -r "$JQ_KV"'[kv[] | .k] | unique | length' "$WORKDIR/compose.json") chaves no env, validação OK."
  log "IMAGE_TAG atual: $tag"
  [[ -n "${TARGET_TAG:-}" ]] && log "Tag que seria aplicada: $TARGET_TAG"
  [[ -n "${TARGET_TAG:-}" && "$TARGET_TAG" != "$tag" ]] && decide_rollback "$tag" "$TARGET_TAG"
  log "Últimos deployments:"
  log "${deploys:-  (nenhum)}"
  log "Contêiner: $C_DESC"
  log "Saúde pública: HTTP $code"
  output current_tag "$tag"
  summary "### Ensaio do deploy (nada foi alterado)"
  summary ""
  summary "| | |"
  summary "|---|---|"
  summary "| IMAGE_TAG atual | \`$tag\` |"
  [[ -n "${TARGET_TAG:-}" ]] && summary "| Tag que seria aplicada | \`$TARGET_TAG\` |"
  summary "| Último deployment | $(jq -r 'sort_by(.createdAt) | last | .status // "nenhum"' "$WORKDIR/deployments.json") |"
  summary "| Contêiner | $C_DESC |"
  summary "| Saúde pública | HTTP $code |"
  output result ok
}

cmd_deploy() {
  local tag="$1" prev rc=0 why
  require_config
  require_contact
  compose_one || finish 1 failed "Não consegui ler o compose; nada foi alterado."
  validate_compose || finish 2 invalid-config "O compose não passou na validação; nada foi alterado."
  prev="$(current_tag)"
  [[ "$prev" =~ $TAG_RE ]] || finish 1 failed "IMAGE_TAG atual no Dokploy não parece uma tag válida; corrija no painel antes."
  log "Tag anterior: $prev"
  log "Tag nova:     $tag"
  output previous_tag "$prev"
  summary "### Deploy de produção"
  summary ""
  summary "| | |"
  summary "|---|---|"
  summary "| Tag anterior | \`$prev\` |"
  summary "| Tag nova | \`$tag\` |"
  if [[ "$prev" == "$tag" ]]; then
    ROLLBACK_OK=false
    ROLLBACK_WHY="a tag anterior é a mesma"
  else
    decide_rollback "$prev" "$tag"
  fi
  summary "| Rollback automático | $ROLLBACK_OK ($ROLLBACK_WHY) |"

  set_tag "$tag" || rc=$?
  case "$rc" in
    0) ;;
    1) finish 1 failed "IMAGE_TAG não foi trocada (relida: ${READ_TAG:-desconhecida}); nada foi implantado." ;;
    2) finish 2 invalid-config "Compose recusado antes da troca; nada foi alterado (IMAGE_TAG relida: ${READ_TAG:-desconhecida})." ;;
    4)
      # A gravação entrou, mas o compose relido não validou ou mudou por fora: volta a
      # linha IMAGE_TAG para a anterior (sem deploy) para um Redeploy manual não subir
      # uma versão que ninguém conferiu.
      log "Troca abortada depois da gravação (IMAGE_TAG relida: ${READ_TAG:-desconhecida}); restaurando IMAGE_TAG=$prev sem deploy."
      rc=0
      set_tag "$prev" || rc=$?
      if ((rc == 0)); then
        finish 2 invalid-config "Troca de IMAGE_TAG abortada depois da gravação (o env mudou por fora ou o compose relido não validou). IMAGE_TAG restaurada; relida: $READ_TAG. Nada foi implantado. Confira o env no painel."
      fi
      finish 2 invalid-config "Troca de IMAGE_TAG abortada depois da gravação e não consegui restaurar a anterior. IMAGE_TAG relida: ${READ_TAG:-desconhecida}. Restaure IMAGE_TAG=$prev no painel antes de qualquer Redeploy."
      ;;
    *) finish 1 unknown "Pedi IMAGE_TAG=$tag mas não consegui reler o compose; nada foi implantado. Confira IMAGE_TAG no painel (anterior: $prev)." ;;
  esac

  rc=0
  deploy_with_retries || rc=$?
  case "$rc" in
    0)
      if [[ "$prev" != "$tag" ]]; then health_verdict true || rc=$?; else health_verdict false || rc=$?; fi
      case "$rc" in
        0) finish 0 ok "Deploy de $tag concluído e saudável." ;;
        2) finish 1 unknown "Deploy de $tag concluído, mas não consegui confirmar a saúde: $HEALTH_WHY. Sem rollback; confira https://assinaturas.qwize.io e o painel. Tag anterior: $prev." ;;
      esac
      [[ "$prev" == "$tag" ]] && finish 1 unhealthy "Saúde falhou depois do deploy de $tag ($HEALTH_WHY), e não há tag anterior diferente para voltar."
      rollback "$prev" "Saúde falhou depois do deploy de $tag: $HEALTH_WHY."
      ;;
    3 | 6)
      compose_one >/dev/null 2>&1 || READ_TAG=""
      ((rc == 6)) && finish 1 unknown "Prazo total do job esgotado antes de concluir o deploy de $tag. IMAGE_TAG relida: ${READ_TAG:-desconhecida} (anterior: $prev). Confira o painel; para voltar, rode o workflow com a tag $prev."
      finish 1 timeout "O deploy de $tag não terminou no prazo. IMAGE_TAG relida: ${READ_TAG:-desconhecida} (anterior: $prev). Acompanhe no painel; para voltar, rode o workflow com a tag $prev."
      ;;
  esac

  why="$(attempts_summary "$tag")"
  if [[ "$prev" != "$tag" ]]; then
    log "$why Restaurando IMAGE_TAG=$prev."
    rc=0
    set_tag "$prev" || rc=$?
    ((rc == 0)) || finish 1 failed "$why Não consegui restaurar IMAGE_TAG=$prev (relida: ${READ_TAG:-desconhecida}). Restaure no painel."
  fi
  rc=0
  health_verdict false || rc=$?
  case "$rc" in
    0) finish 1 failed "$why Produção segue em $prev, saudável; IMAGE_TAG relida: $READ_TAG." ;;
    2) finish 1 unknown "$why IMAGE_TAG relida: $READ_TAG. Não consegui confirmar a saúde: $HEALTH_WHY. Confira o painel." ;;
  esac
  [[ "$prev" == "$tag" ]] && finish 1 unhealthy "$why A saúde caiu ($HEALTH_WHY) e não há tag anterior diferente."
  # Um deploy em error pode ter subido a versão nova e rodado a migração antes de falhar,
  # então a regra do rollback automático vale aqui também.
  rollback "$prev" "$why A saúde caiu: $HEALTH_WHY." false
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
