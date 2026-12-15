#!/usr/bin/env bash
# Testa dokploy-deploy.sh contra o servidor falso (fake_dokploy.py) e choose-tag.sh
# num repositório git temporário. Não toca a API real.
#   bash deploy/scripts/tests/run.sh
set -Eeuo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../dokploy-deploy.sh"
CHOOSE="$HERE/../choose-tag.sh"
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
APP="documenso-prod-test"
SECRETS=(
  "postgres://documenso:Sup3rS3cretPw@db:5432/documenso"
  "re_live_FAKE_resend_key_987"
  "Sup3rS3cretPw"
  "nextauth-FAKE-secret-555"
  "enc-key-FAKE-primary-111"
  "enc-key-FAKE-secondary-222"
  "abcd"
  "LEAKED-BODY-SECRET"
  "$API_KEY"
)
env_lines() { # $1 = IMAGE_TAG; demais argumentos: chaves a omitir
  local tag="$1"; shift
  local lines=(
    "NEXT_PUBLIC_WEBAPP_URL=https://assinaturas.qwize.io"
    "NEXT_PRIVATE_DATABASE_URL=postgres://documenso:Sup3rS3cretPw@db:5432/documenso"
    "NEXT_PRIVATE_RESEND_API_KEY=re_live_FAKE_resend_key_987"
    "IMAGE_TAG=$tag"
    "NEXTAUTH_SECRET=nextauth-FAKE-secret-555"
    "NEXT_PRIVATE_ENCRYPTION_KEY=enc-key-FAKE-primary-111"
    "NEXT_PRIVATE_ENCRYPTION_SECONDARY_KEY=enc-key-FAKE-secondary-222"
    "POSTGRES_PASSWORD=Sup3rS3cretPw"
    "NEXT_PRIVATE_SIGNING_PASSPHRASE=abcd"
    "# comentário"
    "PORT=3000"
  )
  local l skip k
  for l in "${lines[@]}"; do
    skip=0
    for k in "$@"; do [[ "$l" == "$k="* ]] && skip=1; done
    ((skip)) || printf '%s\n' "$l"
  done
}
BASE_ENV="$(env_lines sha-0ld0001)"$'\n'

start_server() { # $1 = cenário JSON; $2 = env (opcional)
  local scenario="$TMP/scenario.json" env="${2:-$BASE_ENV}"
  jq -n --argjson s "$1" --arg k "$API_KEY" --arg c "$COMPOSE_ID" --arg e "$env" --arg a "$APP" \
    '{api_key: $k, compose_id: $c, env: $e, app_name: $a, error_body_secret: "LEAKED-BODY-SECRET"} + $s' >"$scenario"
  rm -f "$TMP/port"
  python3 -I "$HERE/fake_dokploy.py" "$scenario" "$TMP/port" &
  SERVER_PID=$!
  for _ in $(seq 50); do [[ -s "$TMP/port" ]] && break; sleep 0.1; done
  PORT="$(cat "$TMP/port")"
}

stop_server() { kill "$SERVER_PID" 2>/dev/null || true; wait "$SERVER_PID" 2>/dev/null || true; SERVER_PID=""; }

X=()     # variáveis extras para o próximo run_script (sobrepõem os padrões)
CWD="$PWD"
run_script() { # roda o script; guarda saída em $OUT, código em $RC e estado em $STATE
  RC=0
  OUT="$(cd "$CWD" && env -i PATH="$PATH" HOME="$HOME" \
    DOKPLOY_URL="http://127.0.0.1:$PORT/" DOKPLOY_API_KEY="$API_KEY" \
    DOKPLOY_COMPOSE_ID="$COMPOSE_ID" DOKPLOY_COMPOSE_APPNAME="$APP" DOKPLOY_ENV_MIN_KEYS=10 \
    HEALTH_URL="http://127.0.0.1:$PORT/api/health" AUTO_ROLLBACK=true \
    API_RETRIES=3 API_RETRY_DELAY=0 API_CONNECT_TIMEOUT=2 API_MAX_TIME=3 \
    POLL_INTERVAL=0.05 DEPLOY_RETRY_WAIT=0 DEPLOY_TIMEOUT=5 DEPLOY_APPEAR_TIMEOUT=2 \
    HEALTH_TIMEOUT=3 HEALTH_INTERVAL=0.05 HEALTH_GRACE=0 \
    HEALTH_CONTAINER_OK=2 HEALTH_CONTAINER_FAIL=2 HEALTH_HTTP_CONFIRM=1 \
    HEALTH_OK_CHECKS=3 HEALTH_FAIL_CHECKS=3 \
    HEALTH_PROBE_TRIES=2 HEALTH_PROBE_DELAY=0 HEALTH_CONNECT_TIMEOUT=1 HEALTH_MAX_TIME=1 \
    PROBE_DELAY=0 PROBE_CONNECT_TIMEOUT=1 PROBE_MAX_TIME=2 \
    GITHUB_STEP_SUMMARY="$TMP/summary" GITHUB_OUTPUT="$TMP/output" \
    "${X[@]}" bash "$SCRIPT" "$@" 2>&1)" || RC=$?
  X=()
  STATE="$(curl -s "http://127.0.0.1:$PORT/_state")"
}

check() { # check <descrição> <comando...>
  local desc="$1"; shift
  if "$@"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); printf '  FALHOU: %s\n' "$desc"; fi
}
st() { jq -r "$1" <<<"$STATE"; }
out_has() { grep -qF -- "$1" <<<"$OUT"; }
out_lacks() { ! grep -qF -- "$1" <<<"$OUT"; }
result_is() { grep -qx "result=$1" "$TMP/output"; }
posts() { st "[.requests[] | select(. == [\"POST\", \"/api/$1\"])] | length"; }
tag_now() { st '.env' | grep -E '^IMAGE_TAG=' | head -1 | cut -d= -f2 | tr -d '\r'; }
no_secrets() { # nenhum segredo fora das linhas ::add-mask::
  local s
  for s in "${SECRETS[@]}"; do
    if grep -v '^::add-mask::' <<<"$OUT" | grep -qF -- "$s"; then printf '    vazou: %s...\n' "${s:0:4}"; return 1; fi
    if grep -v '^::add-mask::' "$TMP/summary" "$TMP/output" 2>/dev/null | grep -qF -- "$s"; then printf '    vazou no summary/output\n'; return 1; fi
  done
}
env_has() { st .env | grep -q "$1"; }
not_masked() { ! grep -qxF "::add-mask::$1" <<<"$OUT"; }
rest_unchanged() { # env igual ao original, exceto IMAGE_TAG
  [[ "$(st .env | grep -v '^IMAGE_TAG=')" == "$(printf '%s' "$BASE_ENV" | grep -v '^IMAGE_TAG=')" ]]
}
show() { [[ -n "${DEBUG:-}" ]] && printf '%s\n' "$OUT" | sed 's/^/    | /'; return 0; }

t() { printf '%s\n' "$1"; rm -f "$TMP/summary" "$TMP/output"; }

# ---------------------------------------------------------------- caminhos principais
t "1. deploy feliz (contêiner saudável + /api/health)"
start_server '{}'
run_script deploy sha-new0001; show
check "rc 0" test "$RC" = 0
check "IMAGE_TAG nova" test "$(tag_now)" = sha-new0001
check "resto do env intacto" rest_unchanged
check "1 deploy" test "$(st .deploy_calls)" = 1
check "consultou o contêiner" test "$(st '[.requests[] | select(.[1] == "/api/docker.getContainersByAppNameMatch")] | length')" -ge 2
check "sem segredos na saída" no_secrets
check "previous_tag no output" grep -qx 'previous_tag=sha-0ld0001' "$TMP/output"
check "result=ok" result_is ok
stop_server

t "2. error duas vezes, depois done"
start_server '{"deploy_results": ["error", "error", "done"]}'
run_script deploy sha-new0002; show
check "rc 0" test "$RC" = 0
check "3 deploys" test "$(st .deploy_calls)" = 3
check "tag no ar" test "$(st .deployed_tag)" = sha-new0002
check "avisou nova tentativa" out_has "nova tentativa"
stop_server

t "3. error nas 3 tentativas: restaura IMAGE_TAG, produção segue na anterior"
start_server '{"deploy_results": ["error", "error", "error"]}'
run_script deploy sha-new0003; show
check "rc 1" test "$RC" = 1
check "3 deploys, sem deploy de volta" test "$(st .deploy_calls)" = 3
check "IMAGE_TAG restaurado" test "$(tag_now)" = sha-0ld0001
check "resto do env intacto" rest_unchanged
check "mensagem com a tag relida" out_has "Produção segue em sha-0ld0001, saudável; IMAGE_TAG relida: sha-0ld0001"
check "result=failed" result_is failed
check "sem segredos" no_secrets
stop_server

t "4. contêiner unhealthy depois do done: volta para a anterior"
start_server '{"bad_tags": ["sha-bad0004"]}'
run_script deploy sha-bad0004; show
check "rc 1" test "$RC" = 1
check "2 deploys (ida e volta)" test "$(st .deploy_calls)" = 2
check "updates ida e volta" test "$(st '.updates | join(",")')" = "sha-bad0004,sha-0ld0001"
check "anterior no ar" test "$(st .deployed_tag)" = sha-0ld0001
check "motivo é o contêiner" out_has "unhealthy"
check "mensagem de volta" out_has "Produção voltou para sha-0ld0001"
check "result=rolled-back" result_is rolled-back
check "resto do env intacto" rest_unchanged
stop_server

t "5. saúde falha e a volta também falha"
start_server '{"bad_tags": ["sha-bad0005", "sha-0ld0001"]}'
run_script deploy sha-bad0005; show
check "rc 1" test "$RC" = 1
check "mensagem de intervenção" out_has "TAMBÉM FALHOU"
check "result=rollback-failed" result_is rollback-failed
stop_server

t "6. error no deploy da volta é repetido"
start_server '{"bad_tags": ["sha-bad0006"], "deploy_results": ["done", "error", "done"]}'
run_script deploy sha-bad0006; show
check "rc 1" test "$RC" = 1
check "3 deploys" test "$(st .deploy_calls)" = 3
check "anterior no ar" test "$(st .deployed_tag)" = sha-0ld0001
check "voltou" out_has "Produção voltou para sha-0ld0001"
stop_server

t "7. ensaio (status) não altera nada"
start_server '{}'
X=(TARGET_TAG=sha-would01); run_script status; show
check "rc 0" test "$RC" = 0
check "nenhum POST" test "$(st '[.requests[] | select(.[0] == "POST")] | length')" = 0
check "mostra tag atual" out_has "IMAGE_TAG atual: sha-0ld0001"
check "mostra o contêiner" out_has "Contêiner: running, Up"
check "valida o compose" out_has "validação OK"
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
start_server '{}' "$(env_lines x IMAGE_TAG)"$'\nEXTRA=1\n'
run_script deploy sha-new0009; show
check "rc 2" test "$RC" = 2
check "nenhum POST" test "$(st '[.requests[] | select(.[0] == "POST")] | length')" = 0
check "explica" out_has "0 linhas IMAGE_TAG"
check "result=invalid-config" result_is invalid-config
stop_server

t "10. chave errada: não imprime o corpo da resposta"
start_server '{}'
X=(DOKPLOY_API_KEY=wrong-key); run_script deploy sha-new0010; show
check "rc 1" test "$RC" = 1
check "mostra HTTP 401" out_has "HTTP 401"
check "não repete 401" test "$(st '[.requests[] | select(.[1] == "/api/compose.one")] | length')" = 1
check "não imprime corpo" no_secrets
stop_server

t "11. deploy que não termina: prazo, com a tag relida"
start_server '{"hang": true}'
X=(DEPLOY_TIMEOUT=1); run_script deploy sha-new0011; show
check "rc 1" test "$RC" = 1
check "1 deploy só" test "$(st .deploy_calls)" = 1
check "mensagem de prazo com tag relida" out_has "IMAGE_TAG relida: sha-new0011"
check "result=timeout" result_is timeout
stop_server

t "12. no Actions, segredos só aparecem em ::add-mask::"
start_server '{"bad_tags": ["sha-bad0012"]}'
X=(GITHUB_ACTIONS=true); run_script deploy sha-bad0012; show
check "rc 1" test "$RC" = 1
check "mascara a chave" grep -qxF "::add-mask::$API_KEY" <<<"$OUT"
check "mascara a senha do banco" grep -qxF "::add-mask::postgres://documenso:Sup3rS3cretPw@db:5432/documenso" <<<"$OUT"
check "mascara segredo curto" grep -qxF "::add-mask::abcd" <<<"$OUT"
check "não mascara IMAGE_TAG" not_masked sha-0ld0001
check "não mascara URL pública (L2)" not_masked https://assinaturas.qwize.io
check "anotação ::error::" grep -q '^::error::Saúde falhou' <<<"$OUT"
check "sem segredos fora das máscaras" no_secrets
stop_server

t "13. IMAGE_TAG entre aspas e CRLF; redeploy da mesma tag"
CRLF_ENV="$(env_lines sha-0ld0001 | sed 's/^IMAGE_TAG=.*/IMAGE_TAG="sha-0ld0001"/; s/$/\r/')"$'\n'
start_server '{}' "$CRLF_ENV"
run_script deploy sha-0ld0001; show
check "rc 0" test "$RC" = 0
check "env intacto (sem POST de update)" test "$(posts compose.update)" = 0
check "previous_tag sem aspas" grep -qx 'previous_tag=sha-0ld0001' "$TMP/output"
stop_server

t "14. configuração ausente"
RC=0; OUT="$(env -i PATH="$PATH" bash "$SCRIPT" status 2>&1)" || RC=$?
check "rc 2" test "$RC" = 2
check "lista o que falta" out_has "DOKPLOY_URL DOKPLOY_API_KEY DOKPLOY_COMPOSE_ID DOKPLOY_COMPOSE_APPNAME DOKPLOY_ENV_MIN_KEYS"

# ---------------------------------------------------------------- T1: saúde com rede ruim
t "15. T1: saúde intermitente (timeouts e quedas no meio dos 200) com o contêiner saudável"
start_server '{"health_pattern": ["drop", "sleep", "drop", "200", "drop"]}'
X=(HEALTH_HTTP_CONFIRM=3 HEALTH_TIMEOUT=20); run_script deploy sha-new0015; show
check "rc 0" test "$RC" = 0
check "sem rollback" test "$(st .deploy_calls)" = 1
check "result=ok" result_is ok
check "passou por timeouts" out_has "HTTP 000"
stop_server

t "16. T1: sem acesso aos contêineres (403), só URL, quedas misturadas"
start_server '{"containers": "403", "health_pattern": ["drop", "200", "drop", "sleep", "200", "drop", "200"]}'
X=(HEALTH_TIMEOUT=8); run_script deploy sha-new0016; show
check "rc 0" test "$RC" = 0
check "avisa que segue só com a URL" out_has "sigo só com a URL pública"
check "sem rollback" test "$(st .deploy_calls)" = 1
stop_server

t "17. T1: nada responde (só timeouts) e sem contêiner: unknown, sem rollback"
start_server '{"containers": "403", "health_pattern": ["drop"]}'
run_script deploy sha-new0017; show
check "rc 1" test "$RC" = 1
check "result=unknown" result_is unknown
check "sem rollback" test "$(st .deploy_calls)" = 1
check "IMAGE_TAG fica na nova" test "$(tag_now)" = sha-new0017
check "mensagem" out_has "não consegui confirmar a saúde"
stop_server

t "18. T1: só URL, respostas 500 reais seguidas: volta"
start_server '{"containers": "403", "bad_tags": ["sha-bad0018"]}'
run_script deploy sha-bad0018; show
check "rc 1" test "$RC" = 1
check "result=rolled-back" result_is rolled-back
check "motivo HTTP" out_has "/api/health respondeu erro"
check "anterior no ar" test "$(st .deployed_tag)" = sha-0ld0001
stop_server

t "19. T1: lista de contêineres sem o serviço: cai para a URL"
start_server '{"containers": "missing"}'
run_script deploy sha-new0019; show
check "rc 0" test "$RC" = 0
check "avisa" out_has "nenhum contêiner do serviço documenso"
stop_server

t "20. T1: contêiner não recriado depois do deploy de outra tag: unknown, sem rollback"
start_server '{"not_recreated": true}'
run_script deploy sha-new0020; show
check "rc 1" test "$RC" = 1
check "result=unknown" result_is unknown
check "explica" out_has "não foi recriado"
check "sem rollback" test "$(st .deploy_calls)" = 1
stop_server

t "21. T1: 502 enquanto o contêiner sobe não conta como falha"
start_server '{"starting_polls": 4, "health_pattern": ["502", "502", "502", "502", "200", "200", "200", "200"]}'
run_script deploy sha-new0021; show
check "rc 0" test "$RC" = 0
check "sem rollback" test "$(st .deploy_calls)" = 1
stop_server

# ---------------------------------------------------------------- T2: POST com resposta perdida
t "22. T2: compose.update aplicado, mas toda resposta é 502"
start_server '{"faults": [{"method": "POST", "path": "/api/compose.update", "nth": "all", "action": "apply_then_502"}]}'
run_script deploy sha-new0022; show
check "rc 0 (decidiu pelo estado relido)" test "$RC" = 0
check "repetiu o update" test "$(posts compose.update)" = 3
check "IMAGE_TAG nova" test "$(tag_now)" = sha-new0022
check "relida" out_has "IMAGE_TAG relida: sha-new0022"
stop_server

t "23. T2: compose.update nunca chega"
start_server '{"faults": [{"method": "POST", "path": "/api/compose.update", "nth": "all", "action": "drop"}]}'
run_script deploy sha-new0023; show
check "rc 1" test "$RC" = 1
check "nenhum deploy" test "$(posts compose.deploy)" = 0
check "diz a relida" out_has "relida: sha-0ld0001"
check "result=failed" result_is failed
stop_server

t "24. T2: compose.deploy criado, resposta perdida: acompanha sem repetir"
start_server '{"faults": [{"method": "POST", "path": "/api/compose.deploy", "nth": [1], "action": "apply_then_drop"}]}'
run_script deploy sha-new0024; show
check "rc 0" test "$RC" = 0
check "um POST de deploy" test "$(posts compose.deploy)" = 1
check "um deploy" test "$(st .deploy_calls)" = 1
check "explica" out_has "esperando até"
check "sem ERRO quando reconciliou" out_lacks "ERRO:"
stop_server

t "25. T2: compose.deploy perdido antes de chegar: confere e repete"
start_server '{"faults": [{"method": "POST", "path": "/api/compose.deploy", "nth": [1], "action": "drop"}]}'
run_script deploy sha-new0025; show
check "rc 0" test "$RC" = 0
check "dois POST de deploy" test "$(posts compose.deploy)" = 2
check "um deploy criado" test "$(st .deploy_calls)" = 1
stop_server

t "26. T2: compose.deploy nunca chega: restaura a anterior"
start_server '{"faults": [{"method": "POST", "path": "/api/compose.deploy", "nth": "all", "action": "502"}]}'
run_script deploy sha-new0026; show
check "rc 1" test "$RC" = 1
check "nenhum deploy" test "$(st .deploy_calls)" = 0
check "IMAGE_TAG restaurado" test "$(tag_now)" = sha-0ld0001
check "mensagem" out_has "Nenhum deploy de sha-new0026 foi criado"
check "diz a relida" out_has "IMAGE_TAG relida: sha-0ld0001"
stop_server

t "27. T2: releitura depois do update falha: unknown, sem deploy"
start_server '{"faults": [{"method": "GET", "path": "/api/compose.one", "nth": [2, 3, 4], "action": "drop"}]}'
run_script deploy sha-new0027; show
check "rc 1" test "$RC" = 1
check "result=unknown" result_is unknown
check "nenhum deploy" test "$(posts compose.deploy)" = 0
check "mensagem" out_has "não consegui reler o compose"
stop_server

t "28. T2: GETs com quedas passageiras são repetidos"
start_server '{"faults": [{"method": "GET", "path": "/api/compose.one", "nth": [1, 2], "action": "drop"}, {"method": "GET", "path": "/api/deployment.allByCompose", "nth": [1], "action": "502"}]}'
run_script deploy sha-new0028; show
check "rc 0" test "$RC" = 0
check "result=ok" result_is ok
stop_server

t "37. N4: resposta do compose.deploy perdida e fila lenta do Dokploy: não duplica"
start_server '{"appear_delay": 3, "faults": [{"method": "POST", "path": "/api/compose.deploy", "nth": [1], "action": "apply_then_drop"}]}'
X=(DEPLOY_APPEAR_TIMEOUT=6); run_script deploy sha-new0037; show
check "rc 0" test "$RC" = 0
check "um POST de deploy" test "$(posts compose.deploy)" = 1
check "um deploy" test "$(st .deploy_calls)" = 1
stop_server

t "38. N4: fila mais lenta que a espera, mas o compose em running estende a espera"
start_server '{"appear_delay": 4, "queued_running": true, "faults": [{"method": "POST", "path": "/api/compose.deploy", "nth": [1], "action": "apply_then_drop"}]}'
X=(DEPLOY_APPEAR_TIMEOUT=1 DEPLOY_TIMEOUT=10); run_script deploy sha-new0038; show
check "rc 0" test "$RC" = 0
check "um POST de deploy" test "$(posts compose.deploy)" = 1
check "explica" out_has "continuo esperando"
stop_server

t "39. N6: mensagem conta as tentativas pelo que aconteceu"
start_server '{"deploy_results": ["error"], "faults": [{"method": "POST", "path": "/api/compose.deploy", "nth": [2, 3], "action": "drop"}]}'
run_script deploy sha-new0039; show
check "rc 1" test "$RC" = 1
check "mensagem precisa" out_has "1 tentativas em error, 2 sem deployment criado e 0 sem conseguir listar"
check "IMAGE_TAG restaurado" test "$(tag_now)" = sha-0ld0001
stop_server

t "40. N7: env editado no painel logo depois da gravação: restaura a anterior"
start_server '{"mutate_after_update": 1}'
run_script deploy sha-new0040; show
check "rc 2" test "$RC" = 2
check "nenhum deploy" test "$(posts compose.deploy)" = 0
check "IMAGE_TAG restaurado" test "$(tag_now)" = sha-0ld0001
check "edição do painel preservada" env_has '^EDITED_IN_PANEL=1$'
check "mensagem" out_has "IMAGE_TAG restaurada; relida: sha-0ld0001"
stop_server

t "41. N1: lista de contêineres vazia logo depois do deploy não desliga o sinal"
start_server '{"empty_polls": 2}'
run_script deploy sha-new0041; show
check "rc 0" test "$RC" = 0
check "viu a lista vazia" out_has "nenhum contêiner do serviço documenso"
check "não desligou o contêiner" out_lacks "sigo só com a URL pública"
check "confirmou pelo contêiner" out_has "Saúde OK: contêiner saudável"
stop_server

t "42. N2: reinício em laço (restarting e subindo de novo) é falha comprovada"
start_server '{"bad_tags": ["sha-bad0042"], "crash_seq": ["restarting", "starting"], "bad_health": "502"}'
run_script deploy sha-bad0042; show
check "rc 1" test "$RC" = 1
check "result=rolled-back" result_is rolled-back
check "anterior no ar" test "$(st .deployed_tag)" = sha-0ld0001
stop_server

t "43. N2: reinício no mesmo contêiner (uptime volta) é falha comprovada"
start_server '{"bad_tags": ["sha-bad0043"], "crash_seq": ["up:40", "up:2"], "bad_health": "drop"}'
run_script deploy sha-bad0043; show
check "rc 1" test "$RC" = 1
check "result=rolled-back" result_is rolled-back
check "explica" out_has "reiniciou desde a última checagem"
stop_server

t "44. N10: prazo total do job limita as esperas"
start_server '{"hang": true}'
SECONDS=0
X=(JOB_BUDGET=2 DEPLOY_TIMEOUT=60); run_script deploy sha-new0044; show
check "terminou cedo" test "$SECONDS" -lt 15
check "rc 1" test "$RC" = 1
check "result=timeout" result_is timeout
stop_server

t "45. T5: linha com export é mascarada"
start_server '{}' "$BASE_ENV"$'export NEXT_PRIVATE_EXTRA_TOKEN=tok-FAKE-export-333\n'
X=(GITHUB_ACTIONS=true); run_script status; show
check "rc 0" test "$RC" = 0
check "mascara valor com export" grep -qxF "::add-mask::tok-FAKE-export-333" <<<"$OUT"
SECRETS+=("tok-FAKE-export-333")
check "sem segredos" no_secrets
stop_server

t "46. sem contato com o painel: para na sondagem, sem nenhuma outra chamada"
start_server '{"unreachable": true}'
run_script deploy sha-new0046; show
check "rc 3" test "$RC" = 3
check "result=sem-contato" result_is sem-contato
check "só as 3 sondagens" test "$(st '.requests | length')" = 3
check "todas em /api/" test "$(st '[.requests[] | select(. != ["GET", "/api/"])] | length')" = 0
check "diz que nada mudou" out_has "Nada foi alterado"
check "aviso, não erro" out_lacks "ERRO:"
run_script status
check "ensaio também: rc 3" test "$RC" = 3
check "ensaio: só sondagens" test "$(st '.requests | length')" = 6
stop_server

t "47. sondagem: quedas passageiras e 401 contam como contato"
start_server '{"faults": [{"method": "GET", "path": "/api/", "nth": [1, 2], "action": "drop"}]}'
run_script deploy sha-new0047; show
check "rc 0" test "$RC" = 0
check "401 é contato" out_has "sondagem: HTTP 401"
check "3 sondagens" test "$(st '[.requests[] | select(. == ["GET", "/api/"])] | length')" = 3
stop_server
start_server '{}'
X=(DOKPLOY_API_KEY=wrong-key); run_script deploy sha-new0047
check "chave errada não é sem-contato (rc 1)" test "$RC" = 1
check "chave errada: result=failed" result_is failed
stop_server

# ---------------------------------------------------------------- T3: env inesperado
t "29. T3: duas linhas IMAGE_TAG"
start_server '{}' "$BASE_ENV"$'IMAGE_TAG=sha-other01\n'
run_script deploy sha-new0029; show
check "rc 2" test "$RC" = 2
check "nenhum POST" test "$(st '[.requests[] | select(.[0] == "POST")] | length')" = 0
check "explica" out_has "2 linhas IMAGE_TAG"
stop_server

t "30. T3: env truncado"
start_server '{}' $'IMAGE_TAG=sha-0ld0001\nNEXT_PUBLIC_WEBAPP_URL=https://assinaturas.qwize.io\nNEXT_PRIVATE_DATABASE_URL=postgres://documenso:Sup3rS3cretPw@db:5432/documenso\n'
run_script deploy sha-new0030; show
check "rc 2" test "$RC" = 2
check "nenhum POST" test "$(st '[.requests[] | select(.[0] == "POST")] | length')" = 0
check "explica o mínimo" out_has "menos que o mínimo de 10"
check "explica a chave" out_has "falta a chave NEXTAUTH_SECRET"
check "sem segredos" no_secrets
stop_server

t "31. T3: env de outro compose (appName diferente)"
start_server '{"response_app_name": "documenso-hml-iqb5yu"}'
run_script deploy sha-new0031; show
check "rc 2" test "$RC" = 2
check "nenhum POST" test "$(st '[.requests[] | select(.[0] == "POST")] | length')" = 0
check "explica" out_has 'appName do compose é "documenso-hml-iqb5yu"'
stop_server

t "32. T3: NEXT_PUBLIC_WEBAPP_URL de outro ambiente"
start_server '{}' "$(env_lines sha-0ld0001 | sed 's#^NEXT_PUBLIC_WEBAPP_URL=.*#NEXT_PUBLIC_WEBAPP_URL=https://assinaturas-hml.qwize.io#')"$'\n'
run_script deploy sha-new0032; show
check "rc 2" test "$RC" = 2
check "nenhum POST" test "$(st '[.requests[] | select(.[0] == "POST")] | length')" = 0
check "explica sem imprimir o valor" out_lacks "assinaturas-hml"
check "explica" out_has "NEXT_PUBLIC_WEBAPP_URL não é https://assinaturas.qwize.io"
X=(TARGET_TAG=sha-x); run_script status
check "ensaio também recusa (rc 2)" test "$RC" = 2
stop_server

# ---------------------------------------------------------------- M5: migrações
REPO="$TMP/repo"
git init -q "$REPO"
git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m base
A="$(git -C "$REPO" rev-parse --short=7 HEAD)"
echo x >"$REPO/README"
git -C "$REPO" add README
git -C "$REPO" -c user.email=t@t -c user.name=t commit -q -m sem-migracao
B="$(git -C "$REPO" rev-parse --short=7 HEAD)"
mkdir -p "$REPO/packages/prisma/migrations/20270101_x"
echo 'DROP TABLE x;' >"$REPO/packages/prisma/migrations/20270101_x/migration.sql"
git -C "$REPO" add packages
git -C "$REPO" -c user.email=t@t -c user.name=t commit -q -m com-migracao
C="$(git -C "$REPO" rev-parse --short=7 HEAD)"

t "33. M5: diff com migração desliga o rollback automático"
start_server "{\"bad_tags\": [\"sha-$C\"]}" "$(env_lines "sha-$A")"$'\n'
CWD="$REPO"; X=(AUTO_ROLLBACK=auto); run_script deploy "sha-$C"; show
check "rc 1" test "$RC" = 1
check "result=unhealthy" result_is unhealthy
check "sem deploy de volta" test "$(st .deploy_calls)" = 1
check "avisa" out_has "mexe em packages/prisma/migrations"
stop_server

t "34. M5: diff sem migração mantém o rollback automático"
start_server "{\"bad_tags\": [\"sha-$B\"]}" "$(env_lines "sha-$A")"$'\n'
CWD="$REPO"; X=(AUTO_ROLLBACK=auto); run_script deploy "sha-$B"; show
check "rc 1" test "$RC" = 1
check "result=rolled-back" result_is rolled-back
check "2 deploys" test "$(st .deploy_calls)" = 2
stop_server

t "35. M5: tag anterior sem commit conhecido desliga o rollback"
start_server "{\"bad_tags\": [\"sha-$B\"]}" "$(env_lines latest)"$'\n'
CWD="$REPO"; X=(AUTO_ROLLBACK=auto); run_script deploy "sha-$B"; show
check "result=unhealthy" result_is unhealthy
check "sem deploy de volta" test "$(st .deploy_calls)" = 1
stop_server
CWD="$PWD"

# ---------------------------------------------------------------- T4: escolha da tag
MAINSHA="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" tag qwize-v1.0.0-1 "$B"
git -C "$REPO" checkout -q -b feature/x
git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m feature
FEAT="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" tag qwize-v9.9.9-1 "$FEAT"
git -C "$REPO" checkout -q -

choose() { # choose VAR=valor...
  RC=0
  rm -f "$TMP/output"
  OUT="$(cd "$REPO" && env -i PATH="$PATH" HOME="$HOME" MAIN_REF="$(git -C "$REPO" branch --show-current)" \
    GITHUB_OUTPUT="$TMP/output" "$@" bash "$CHOOSE" 2>&1)" || RC=$?
}
o() { grep -qx "$1" "$TMP/output"; }

t "36. T4: escolha da tag"
choose EVENT=workflow_run RUN_SHA="$MAINSHA" TIP_SHA="$MAINSHA"
check "workflow_run na ponta: deploy" o "tag=sha-${MAINSHA:0:7}"
check "workflow_run na ponta: não pula" o "skip=false"
check "workflow_run: commit esperado" o "commit=$MAINSHA"
choose EVENT=workflow_run RUN_SHA="$(git -C "$REPO" rev-parse "$A")" TIP_SHA="$MAINSHA"
check "workflow_run atrás da ponta: pula" o "skip=true"
choose EVENT=workflow_dispatch INPUT_MODO=ensaio REF_SHA="$MAINSHA"
check "dispatch vazio: sha da ref" o "tag=sha-${MAINSHA:0:7}"
check "dispatch: modo" o "mode=ensaio"
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-$A" REF_SHA="$MAINSHA"
check "dispatch sha- da qwize/main" test "$RC" = 0
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-${FEAT:0:7}" REF_SHA="$MAINSHA"
check "dispatch sha- de feature recusado" test "$RC" = 1
check "explica" out_has "não está na qwize/main"
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG=qwize-v1.0.0-1 REF_SHA="$MAINSHA"
check "dispatch qwize-v* existente" o "commit=$(git -C "$REPO" rev-parse "$B")"
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG=qwize-v9.9.9-1 REF_SHA="$MAINSHA"
check "dispatch qwize-v* fora da qwize/main recusado" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG=qwize-v0.0.0-0 REF_SHA="$MAINSHA"
check "dispatch qwize-v* inexistente recusado" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG=feature-x REF_SHA="$MAINSHA"
check "dispatch tag de branch recusado" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG=latest REF_SHA="$MAINSHA"
check "dispatch latest recusado" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG=sha-ABCDEF0 REF_SHA="$MAINSHA"
check "dispatch sha- maiúsculo recusado" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG=sha-0000000 REF_SHA="$MAINSHA"
check "dispatch sha- inexistente recusado" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=talvez REF_SHA="$MAINSHA"
check "modo inválido recusado" test "$RC" = 1
choose EVENT=push
check "evento desconhecido recusado" test "$RC" = 1

t "48. choose-tag: tentativa e guarda da ponta no redisparo automático"
choose EVENT=workflow_run RUN_SHA="$MAINSHA" TIP_SHA="$MAINSHA"
check "workflow_run: auto=true" o "auto=true"
check "workflow_run: tentativa 1" o "attempt=1"
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-${MAINSHA:0:7}" INPUT_TENTATIVA=2 INPUT_AUTO=true TIP_SHA="$MAINSHA" REF_SHA="$MAINSHA"
check "redisparo automático na ponta: implanta" o "skip=false"
check "redisparo: tentativa 2" o "attempt=2"
check "redisparo: auto segue true" o "auto=true"
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-$A" INPUT_TENTATIVA=3 INPUT_AUTO=true TIP_SHA="$MAINSHA" REF_SHA="$MAINSHA"
check "redisparo automático com a main andada: pula" o "skip=true"
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-$A" INPUT_TENTATIVA=3 INPUT_AUTO=false TIP_SHA="$MAINSHA" REF_SHA="$MAINSHA"
check "manual com tag explícita mais velha: implanta" o "skip=false"
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-$A" INPUT_TENTATIVA=5 REF_SHA="$MAINSHA"
check "tentativa acima do limite recusada" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-$A" INPUT_TENTATIVA=x REF_SHA="$MAINSHA"
check "tentativa inválida recusada" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-$A" INPUT_AUTO=talvez REF_SHA="$MAINSHA"
check "auto inválido recusado" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-$A" INPUT_TENTATIVA=18446744073709551616 REF_SHA="$MAINSHA"
check "B1: tentativa 2^64 recusada" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-$A" INPUT_TENTATIVA=99 REF_SHA="$MAINSHA"
check "B1: tentativa 99 recusada" test "$RC" = 1
choose EVENT=workflow_dispatch INPUT_MODO=deploy REF_SHA="$MAINSHA" TIP_SHA="$MAINSHA"
check "B2: manual com tag vazia vira auto=true" o "auto=true"
check "B2: na ponta, implanta" o "skip=false"
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TENTATIVA=2 INPUT_TAG="sha-$A" INPUT_AUTO=true REF_SHA="$MAINSHA" TIP_SHA="$MAINSHA"
check "B2: redisparo dele com a main andada pula" o "skip=true"
choose EVENT=workflow_dispatch INPUT_MODO=deploy REF_SHA="$(git -C "$REPO" rev-parse "$A")" TIP_SHA="$MAINSHA"
check "B2: tag vazia de uma ref que já não é a ponta pula" o "skip=true"
choose EVENT=workflow_dispatch INPUT_MODO=ensaio REF_SHA="$MAINSHA" TIP_SHA="$MAINSHA"
check "B2: ensaio com tag vazia segue auto=false" o "auto=false"
choose EVENT=workflow_dispatch INPUT_MODO=deploy INPUT_TAG="sha-$A" REF_SHA="$MAINSHA" TIP_SHA="$MAINSHA"
check "B2: manual com tag explícita segue auto=false" o "auto=false"

TENT="$HERE/../tentativas.sh"
FAKE_GH="$TMP/fake-gh"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s"\n' "$TMP/gh-calls" >"$FAKE_GH"
chmod +x "$FAKE_GH"
tent() { # tent VAR=valor... -- argumentos
  local vars=()
  while [[ "$1" != -- ]]; do vars+=("$1"); shift; done
  shift
  RC=0
  rm -f "$TMP/output" "$TMP/summary" "$TMP/gh-calls"
  # O dokploy-deploy.sh grava result no mesmo GITHUB_OUTPUT do passo.
  [[ -n "${PRE_RESULT:-}" ]] && printf 'previous_tag=sha-0ld0001\nresult=%s\n' "$PRE_RESULT" >"$TMP/output"
  OUT="$(env -i PATH="$PATH" GITHUB_OUTPUT="$TMP/output" GITHUB_STEP_SUMMARY="$TMP/summary" GH="$FAKE_GH" \
    REPO=qwize-br/documenso-qwize "${vars[@]}" bash "$TENT" "$@" 2>&1)" || RC=$?
}
sum_has() { grep -qF -- "$1" "$TMP/summary"; }
gh_not_called() { [[ ! -s "$TMP/gh-calls" ]]; }

t "49. tentativas.sh: resultado e redisparo"
tent ATTEMPT=1 MODE=deploy TAG=sha-abc1234 -- resultado 0
check "sucesso passa adiante" test "$RC" = 0
check "sucesso: sem_contato=false" o "sem_contato=false"
check "resumo mostra a tentativa" sum_has "Tentativa 1 de 4"
tent ATTEMPT=2 MODE=deploy TAG=sha-abc1234 -- resultado 1
check "falha comum passa adiante (rc 1)" test "$RC" = 1
check "falha comum não redispara" o "sem_contato=false"
PRE_RESULT=sem-contato
tent ATTEMPT=1 MODE=deploy TAG=sha-abc1234 -- resultado 3
check "sem contato antes da última: verde" test "$RC" = 0
check "sem contato: sem_contato=true" o "sem_contato=true"
check "sem contato: aviso" out_has "WARNING:"
check "resumo anuncia a próxima" sum_has "A tentativa 2 vai rodar num run novo"
tent ATTEMPT=4 MODE=deploy TAG=sha-abc1234 -- resultado 3
check "última sem contato: vermelho" test "$RC" = 1
check "última: não redispara" o "sem_contato=false"
check "última: orientação" out_has "Sem contato com o painel do Dokploy em 4 tentativas"
check "última: resumo" sum_has "Nada foi alterado"
PRE_RESULT=failed
tent ATTEMPT=1 MODE=deploy TAG=sha-abc1234 -- resultado 3
check "B3: código 3 com outro result não redispara" o "sem_contato=false"
check "B3: segue como falha (rc 3)" test "$RC" = 3
check "B3: explica" out_has "sem result=sem-contato"
PRE_RESULT=
tent ATTEMPT=1 MODE=deploy TAG=sha-abc1234 -- resultado 3
check "B3: código 3 sem result não redispara" o "sem_contato=false"
check "B3: sem result, rc 3" test "$RC" = 3
tent ATTEMPT=18446744073709551616 MODE=deploy TAG=sha-abc1234 -- resultado 0
check "B1: tentativa gigante recusada no resultado" test "$RC" = 1
tent ATTEMPT=18446744073709551616 MODE=deploy TAG=sha-abc1234 AUTO=true -- redisparar
check "B1: tentativa gigante não redispara" gh_not_called
tent ATTEMPT=1 MODE=deploy TAG=sha-abc1234 AUTO=true -- redisparar
check "redispara: rc 0" test "$RC" = 0
check "redispara com a próxima tentativa e os mesmos dados" grep -qxF \
  "workflow run qwize-deploy.yml -R qwize-br/documenso-qwize --ref qwize/main -f modo=deploy -f tag=sha-abc1234 -f tentativa=2 -f auto=true" "$TMP/gh-calls"
tent ATTEMPT=3 MODE=ensaio TAG=qwize-v2.23.0-2 AUTO=false -- redisparar
check "redispara ensaio manual" grep -qF -- "-f modo=ensaio -f tag=qwize-v2.23.0-2 -f tentativa=4 -f auto=false" "$TMP/gh-calls"
tent ATTEMPT=4 MODE=deploy TAG=sha-abc1234 AUTO=true -- redisparar
check "não passa do limite" test "$RC" = 1
check "não chamou o gh no limite" gh_not_called
tent ATTEMPT=1 MODE=deploy TAG=feature-x AUTO=true -- redisparar
check "tag inválida não redispara" test "$RC" = 1
check "tag inválida: gh não chamado" gh_not_called
tent ATTEMPT=1 MODE=deploy TAG=sha-abc1234 AUTO=sim -- redisparar
check "auto inválido não redispara" test "$RC" = 1
tent ATTEMPT=0 MODE=deploy TAG=sha-abc1234 -- resultado 3
check "tentativa 0 recusada" test "$RC" = 1

printf '\n%d ok, %d falharam\n' "$PASS" "$FAIL"
((FAIL == 0))
