#!/usr/bin/env bash
# Decide qual tag o QWize deploy implanta e se ele roda. Usado pelo job prepare.
#
# Entradas (env): EVENT (workflow_run | workflow_dispatch), RUN_SHA (head_sha do build),
#   TIP_SHA (ponta atual da qwize/main), REF_SHA (github.sha), INPUT_TAG, INPUT_MODO,
#   INPUT_TENTATIVA (número da tentativa; vazio = 1), INPUT_AUTO (true quando o dispatch
#   é o redisparo de um deploy automático), MAX_ATTEMPTS (4),
#   MAIN_REF (ref local da qwize/main; padrão origin/qwize/main). Roda dentro do checkout
#   com histórico completo.
# Saídas (GITHUB_OUTPUT): tag, mode, skip, commit (commit esperado na imagem),
#   attempt, auto.
#
# Manual: só sha-<7 hex> de um commit da qwize/main ou uma tag git qwize-v* da qwize/main.
# Automático (workflow_run, ou dispatch com auto=true): só implanta se o commit ainda for a
# ponta da qwize/main, para nunca pôr uma versão mais velha por cima de uma mais nova.
set -Eeuo pipefail

MAIN_REF="${MAIN_REF:-origin/qwize/main}"
MAX_ATTEMPTS="${MAX_ATTEMPTS:-4}"

fail() {
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then printf '::error::%s\n' "$*" >&2; else printf 'ERRO: %s\n' "$*" >&2; fi
  exit 1
}
notice() {
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then printf '::notice::%s\n' "$*"; else printf 'AVISO: %s\n' "$*"; fi
}

skip=false
attempt="${INPUT_TENTATIVA:-1}"
if [[ ! "$attempt" =~ ^[1-9][0-9]*$ ]] || ((attempt > MAX_ATTEMPTS)); then
  fail "Tentativa inválida: use um número de 1 a $MAX_ATTEMPTS."
fi

case "${EVENT:-}" in
  workflow_run)
    mode=deploy
    auto=true
    [[ "${RUN_SHA:-}" =~ ^[0-9a-f]{40}$ ]] || fail "head_sha do build inválido."
    commit="$RUN_SHA"
    tag="sha-${RUN_SHA:0:7}"
    ;;
  workflow_dispatch)
    mode="${INPUT_MODO:-}"
    [[ "$mode" == ensaio || "$mode" == deploy ]] || fail "Modo inválido: use ensaio ou deploy."
    case "${INPUT_AUTO:-false}" in
      true | false) auto="${INPUT_AUTO:-false}" ;;
      *) fail "auto inválido: use true ou false." ;;
    esac
    tag="${INPUT_TAG:-}"
    if [[ -z "$tag" ]]; then
      [[ "${REF_SHA:-}" =~ ^[0-9a-f]{40}$ ]] || fail "github.sha inválido."
      tag="sha-${REF_SHA:0:7}"
    fi
    if [[ "$tag" =~ ^sha-([0-9a-f]{7})$ ]]; then
      commit="$(git rev-parse --verify -q "${BASH_REMATCH[1]}^{commit}" 2>/dev/null)" ||
        fail "O commit ${BASH_REMATCH[1]} não existe no repositório (ou o prefixo é ambíguo)."
    elif [[ "$tag" =~ ^qwize-v[0-9A-Za-z._-]+$ ]]; then
      commit="$(git rev-parse --verify -q "refs/tags/$tag^{commit}" 2>/dev/null)" ||
        fail "A tag git $tag não existe."
    else
      fail "Tag não aceita: use sha-<7 caracteres hex> de um commit da qwize/main ou uma tag qwize-v*."
    fi
    git merge-base --is-ancestor "$commit" "$MAIN_REF" 2>/dev/null ||
      fail "O commit de $tag ($commit) não está na qwize/main; só código revisado vai para produção."
    ;;
  *)
    fail "Evento não suportado: ${EVENT:-vazio}."
    ;;
esac

# Guarda da ponta: um build antigo refeito, ou o redisparo de um deploy automático depois
# que a qwize/main andou, não pode passar na frente do commit mais novo.
if [[ "$auto" == true && "${TIP_SHA:-}" != "$commit" ]]; then
  notice "$tag ($commit) não é mais a ponta da qwize/main (${TIP_SHA:-desconhecida}); o deploy do commit mais novo cuida disso."
  skip=true
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "tag=$tag"
    echo "mode=$mode"
    echo "skip=$skip"
    echo "commit=$commit"
    echo "attempt=$attempt"
    echo "auto=$auto"
  } >>"$GITHUB_OUTPUT"
fi
echo "Modo: $mode; tag: $tag; commit: $commit; tentativa: $attempt de $MAX_ATTEMPTS; automático: $auto; pular: $skip"
