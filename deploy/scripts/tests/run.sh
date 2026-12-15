#!/usr/bin/env bash
# Testa dokploy-deploy.sh contra o servidor falso (fake_dokploy.py). Não toca a API real.
#   bash deploy/scripts/tests/run.sh
set -Eeuo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../dokploy-deploy.sh"
TMP="$(mktemp -d)"
SERVER_PID=""
PASS=0
FAIL=0

cleanup() {
  [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null || true
  rm -rf "$TMP"
}
trap cleanup EXIT

API_KEY="fake-api-key-0123456789"
COMPOSE_ID="kcTESTcompose"
SECRETS=(
  "postgres://documenso:Sup3rS3cretPw@db:5432/documenso"
  "re_live_FAKE_resend_key_987"
  "Sup3rS3cretPw"
  "abcd"
  "LEAKED-BODY-SECRET"
  "$API_KEY"
)
BASE_ENV=$'NEXT_PUBLIC_WEBAPP_URL=https://assinaturas.qwize.io\nNEXT_PRIVATE_DATABASE_URL=postgres://documenso:Sup3rS3cretPw@db:5432/documenso\nNEXT_PRIVATE_RESEND_API_KEY=re_live_FAKE_resend_key_987\nIMAGE_TAG=sha-0ld0001\nPOSTGRES_PASSWORD=Sup3rS3cretPw\nNEXT_PRIVATE_SIGNING_PASSPHRASE=abcd\n# comentário\nPORT=3000\n'

start_server() { # $1 = cenário JSON (sem api_key/compose_id/env, que vêm do padrão)
  local scenario="$TMP/scenario.json" env="${2:-$BASE_ENV}"
  jq -n --argjson s "$1" --arg k "$API_KEY" --arg c "$COMPOSE_ID" --arg e "$env" \
    '{api_key: $k, compose_id: $c, env: $e, error_body_secret: "LEAKED-BODY-SECRET"} + $s' >"$scenario"
  rm -f "$TMP/port"
  python3 -I "$HERE/fake_dokploy.py" "$scenario" "$TMP/port" &
  SERVER_PID=$!
  for _ in $(seq 50); do [[ -s "$TMP/port" ]] && break; sleep 0.1; done
  PORT="$(cat "$TMP/port")"
}

stop_server() { kill "$SERVER_PID" 2>/dev/null || true; wait "$SERVER_PID" 2>/dev/null || true; SERVER_PID=""; }

run_script() { # roda o script; guarda saída em $OUT e código em $RC
  RC=0
  OUT="$(env -i PATH="$PATH" HOME="$HOME" \
    DOKPLOY_URL="http://127.0.0.1:$PORT/" DOKPLOY_API_KEY="${KEY_OVERRIDE:-$API_KEY}" \
    DOKPLOY_COMPOSE_ID="$COMPOSE_ID" HEALTH_URL="http://127.0.0.1:$PORT/api/health" \
    POLL_INTERVAL=0.05 DEPLOY_RETRY_WAIT=0 DEPLOY_TIMEOUT="${DEPLOY_TIMEOUT:-5}" \
    HEALTH_CHECKS=3 HEALTH_INTERVAL=0.05 HEALTH_TIMEOUT=3 \
    GITHUB_ACTIONS="${GA:-}" GITHUB_STEP_SUMMARY="$TMP/summary" GITHUB_OUTPUT="$TMP/output" \
    bash "$SCRIPT" "$@" 2>&1)" || RC=$?
  STATE="$(curl -s "http://127.0.0.1:$PORT/_state")"
}

check() { # check <descrição> <comando...>
  local desc="$1"; shift
  if "$@"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); printf '  FALHOU: %s\n' "$desc"; fi
}
st() { jq -r "$1" <<<"$STATE"; }
out_has() { grep -qF -- "$1" <<<"$OUT"; }
no_secrets() { # nenhum segredo fora das linhas ::add-mask::
  local s
  for s in "${SECRETS[@]}"; do
    if grep -v '^::add-mask::' <<<"$OUT" | grep -qF -- "$s"; then printf '    vazou: %s\n' "${s:0:4}..."; return 1; fi
    if grep -v '^::add-mask::' "$TMP/summary" "$TMP/output" 2>/dev/null | grep -qF -- "$s"; then printf '    vazou no summary/output\n'; return 1; fi
  done
}
not_masked() { ! grep -qxF "::add-mask::$1" <<<"$OUT"; }
rest_unchanged() { # env igual ao original, exceto IMAGE_TAG
  [[ "$(st .env | grep -v '^IMAGE_TAG=')" == "$(printf '%s' "$BASE_ENV" | grep -v '^IMAGE_TAG=')" ]]
}

t() { printf '%s\n' "$1"; rm -f "$TMP/summary" "$TMP/output"; }

t "1. deploy feliz"
start_server '{}'
run_script deploy sha-new0001
check "rc 0" test "$RC" = 0
check "IMAGE_TAG nova" test "$(st .env | grep '^IMAGE_TAG=')" = IMAGE_TAG=sha-new0001
check "resto do env intacto" rest_unchanged
check "1 deploy" test "$(st .deploy_calls)" = 1
check "tag no ar" test "$(st .deployed_tag)" = sha-new0001
check "sem segredos na saída" no_secrets
check "previous_tag no output" grep -qx 'previous_tag=sha-0ld0001' "$TMP/output"
check "result=ok" grep -qx 'result=ok' "$TMP/output"
stop_server

t "2. error duas vezes, depois done"
start_server '{"deploy_results": ["error", "error", "done"]}'
run_script deploy sha-new0002
check "rc 0" test "$RC" = 0
check "3 deploys" test "$(st .deploy_calls)" = 3
check "tag no ar" test "$(st .deployed_tag)" = sha-new0002
check "avisou nova tentativa" out_has "nova tentativa"
stop_server

t "3. error nas 3 tentativas: restaura IMAGE_TAG, produção segue na anterior"
start_server '{"deploy_results": ["error", "error", "error"]}'
run_script deploy sha-new0003
check "rc 1" test "$RC" = 1
check "3 deploys, sem deploy de volta" test "$(st .deploy_calls)" = 3
check "IMAGE_TAG restaurado" test "$(st .env | grep '^IMAGE_TAG=')" = IMAGE_TAG=sha-0ld0001
check "resto do env intacto" rest_unchanged
check "mensagem clara" out_has "Produção segue em sha-0ld0001"
check "sem segredos" no_secrets
stop_server

t "4. saúde falha depois do done: volta para a anterior"
start_server '{"bad_tags": ["sha-bad0004"]}'
run_script deploy sha-bad0004
check "rc 1" test "$RC" = 1
check "2 deploys (ida e volta)" test "$(st .deploy_calls)" = 2
check "updates ida e volta" test "$(st '.updates | join(",")')" = "sha-bad0004,sha-0ld0001"
check "anterior no ar" test "$(st .deployed_tag)" = sha-0ld0001
check "mensagem de volta" out_has "Produção voltou para sha-0ld0001"
check "result=rolled-back" grep -qx 'result=rolled-back' "$TMP/output"
check "resto do env intacto" rest_unchanged
stop_server

t "5. saúde falha e a volta também falha"
start_server '{"bad_tags": ["sha-bad0005", "sha-0ld0001"]}'
run_script deploy sha-bad0005
check "rc 1" test "$RC" = 1
check "mensagem de intervenção" out_has "TAMBÉM FALHOU"
check "result=rollback-failed" grep -qx 'result=rollback-failed' "$TMP/output"
stop_server

t "6. error no deploy da volta é repetido"
start_server '{"bad_tags": ["sha-bad0006"], "deploy_results": ["done", "error", "done"]}'
run_script deploy sha-bad0006
check "rc 1" test "$RC" = 1
check "3 deploys" test "$(st .deploy_calls)" = 3
check "anterior no ar" test "$(st .deployed_tag)" = sha-0ld0001
check "voltou" out_has "Produção voltou para sha-0ld0001"
stop_server

t "7. ensaio (status) não altera nada"
start_server '{}'
TARGET_TAG=sha-would01 run_script status
check "rc 0" test "$RC" = 0
check "nenhum POST" test "$(st '[.requests[] | select(.[0] == "POST")] | length')" = 0
check "mostra tag atual" out_has "IMAGE_TAG atual: sha-0ld0001"
check "sem segredos" no_secrets
stop_server

t "8. tag inválida (quebra de linha) é recusada sem chamar a API"
start_server '{}'
run_script deploy $'sha-x\nEVIL=1'
check "rc 2" test "$RC" = 2
check "nenhuma requisição" test "$(st '.requests | length')" = 0
run_script deploy 'sha x'
check "rc 2 (espaço)" test "$RC" = 2
stop_server

t "9. env sem IMAGE_TAG"
start_server '{}' $'FOO=bar\nNEXT_PRIVATE_DATABASE_URL=postgres://documenso:Sup3rS3cretPw@db:5432/documenso\n'
run_script deploy sha-new0009
check "rc 1" test "$RC" = 1
check "nenhum POST" test "$(st '[.requests[] | select(.[0] == "POST")] | length')" = 0
check "explica" out_has "0 linhas IMAGE_TAG"
stop_server

t "10. chave errada: não imprime o corpo da resposta"
start_server '{}'
KEY_OVERRIDE=wrong-key run_script deploy sha-new0010
check "rc 1" test "$RC" = 1
check "mostra HTTP 401" out_has "HTTP 401"
check "não imprime corpo" no_secrets
stop_server

t "11. deploy que não termina: prazo"
start_server '{"hang": true}'
DEPLOY_TIMEOUT=1 run_script deploy sha-new0011
check "rc 1" test "$RC" = 1
check "1 deploy só" test "$(st .deploy_calls)" = 1
check "mensagem de prazo" out_has "não terminou no prazo"
stop_server

t "12. no Actions, segredos só aparecem em ::add-mask::"
start_server '{"bad_tags": ["sha-bad0012"]}'
GA=true run_script deploy sha-bad0012
check "rc 1" test "$RC" = 1
check "mascara a chave" grep -qxF "::add-mask::$API_KEY" <<<"$OUT"
check "mascara a senha do banco" grep -qxF "::add-mask::postgres://documenso:Sup3rS3cretPw@db:5432/documenso" <<<"$OUT"
check "mascara segredo curto" grep -qxF "::add-mask::abcd" <<<"$OUT"
check "não mascara IMAGE_TAG" not_masked sha-0ld0001
check "anotação ::error::" grep -q '^::error::Saúde falhou' <<<"$OUT"
check "sem segredos fora das máscaras" no_secrets
stop_server

t "13. IMAGE_TAG entre aspas e CRLF; redeploy da mesma tag"
start_server '{}' $'A=1\r\nIMAGE_TAG="sha-0ld0001"\r\nB=2\r\n'
run_script deploy sha-0ld0001
check "rc 0" test "$RC" = 0
check "env preservado fora da linha" jq -e '.env == "A=1\r\nIMAGE_TAG=sha-0ld0001\nB=2\r\n"' <<<"$STATE" >/dev/null
check "previous_tag sem aspas" grep -qx 'previous_tag=sha-0ld0001' "$TMP/output"
stop_server

t "14. configuração ausente"
RC=0; OUT="$(env -i PATH="$PATH" bash "$SCRIPT" status 2>&1)" || RC=$?
check "rc 2" test "$RC" = 2
check "lista o que falta" out_has "DOKPLOY_URL DOKPLOY_API_KEY DOKPLOY_COMPOSE_ID"

printf '\n%d ok, %d falharam\n' "$PASS" "$FAIL"
((FAIL == 0))
