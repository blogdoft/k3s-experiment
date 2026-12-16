#!/usr/bin/env bash
#
# Atualiza o Forgejo (servidor + runners) sem perder dados.
#
# Uso (a partir de forgejo/):
#   ./upgrade.sh [TAG]                 # fluxo completo, TAG padrão: 17.0.3
#   ./upgrade.sh --backup-only [TAG]   # só preflight + backup
#   ./upgrade.sh --verify-only [TAG]   # só a verificação do servidor (+ runners, se confirmar)
#   ./upgrade.sh --runners-only        # só a fase dos runners
#   ./upgrade.sh --skip-runners [TAG]  # servidor sem mexer nos runners
#   ./upgrade.sh --use-backup <dir> [TAG]  # atualiza reaproveitando um backup já feito (não gera outro)
#   ./upgrade.sh --rollback <dir>      # restaura o backup <dir> (backups/forgejo-...)
#
# NUNCA rode forgejo/configure.sh numa atualização: ele DROPA o banco.
#
# A imagem do servidor é trocada por commit em blogdoft/k3s-apps (o ArgoCD tem
# selfHeal; mudanças feitas direto no cluster seriam revertidas).

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
. ../.env

# ---------------------------------------------------------------- configuração
KCTX="${KUBE_CONTEXT:-default}"
NS="forgejo"
APP="forgejo"
ARGO_NS="argocd"
PVC="forgejo-data-pvc"

APPS_REPO="${APPS_REPO:-git@github.com:blogdoft/k3s-apps.git}"
APPS_MANIFEST="artifacts/platform/forgejo/manifests/apply.yaml"
FORGEJO_IMAGE_REPO="codeberg.org/forgejo/forgejo"

RUNNER_TARGET="${RUNNER_TARGET:-13.3.0}"

SSH_TARGET="${SSH_TARGET:-${ANSIBLE_MORGUL}@${HOST_NAME}}"
PG_CONTAINER="${PG_CONTAINER:-postgres}"
DB_NAME="${FORGEJO_DB_NAME:-forgejodb}"
DB_OWNER="${FORGEJO_DB_USER:-forgejo}"

DEFAULT_TAG="17.0.3"
BACKUP_ROOT="../backups"

MODE="upgrade"
TARGET_TAG=""
ROLLBACK_DIR=""
USE_BACKUP=""
SKIP_RUNNERS=0

while [ $# -gt 0 ]; do
  case "$1" in
    --backup-only)  MODE="backup" ;;
    --runners-only) MODE="runners" ;;
    --verify-only)  MODE="verify" ;;
    --skip-runners) SKIP_RUNNERS=1 ;;
    --use-backup)   shift; USE_BACKUP="${1:?informe o diretório de backup}" ;;
    --rollback)     MODE="rollback"; shift; ROLLBACK_DIR="${1:?informe o diretório de backup}" ;;
    -h|--help)      sed -n 2,16p "$0"; exit 0 ;;
    -*)             echo "Opção desconhecida: $1" >&2; exit 2 ;;
    *)              TARGET_TAG="$1" ;;
  esac
  shift
done
TARGET_TAG="${TARGET_TAG:-$DEFAULT_TAG}"

# ---------------------------------------------------------------------- helpers
k()  { kubectl --context "$KCTX" "$@"; }
kf() { k -n "$NS" exec deploy/forgejo -- "$@"; }                   # como root
fj() { kf su-exec git:git forgejo --config /data/gitea/conf/app.ini "$@"; }  # como git

# Postgres roda como container docker em morgul. A senha vai como variável de ambiente.
pg_exec() { # pg_exec <comando e args do container, ex.: psql ...>
  ssh -o BatchMode=yes "$SSH_TARGET" \
    "docker exec -i -e PGPASSWORD='${DATABASE_PASSWORD}' ${PG_CONTAINER} $*"
}
# O SQL vai por stdin: evita problemas de aspas no ssh/docker exec.
psql_q() { printf '%s\n' "$2" | pg_exec psql -U "${DATABASE_USER}" -d "$1" -tA -v ON_ERROR_STOP=1; }

step()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()    { printf '  \033[32mOK\033[0m   %s\n' "$*"; }
warn()  { printf '  \033[33mWARN\033[0m %s\n' "$*"; }
die()   { printf '  \033[31mERRO\033[0m %s\n' "$*" >&2; exit 1; }
confirm() {
  local r; read -r -p "$1 (y/yes para confirmar): " r
  [[ "$r" =~ ^([yY]|[yY][eE][sS])$ ]]
}

current_version() { kf forgejo --version 2>/dev/null | sed -E 's/^forgejo version ([0-9.]+).*/\1/'; }
live_image()      { k -n "$NS" get deploy forgejo -o jsonpath='{.spec.template.spec.containers[0].image}'; }

# ------------------------------------------------------------------- 1. preflight
preflight() {
  step "1/8 Preflight (somente leitura)"

  k -n "$NS" get deploy forgejo >/dev/null || die "não achei deploy/forgejo no contexto '$KCTX'"
  ok "contexto kubectl: $KCTX"

  local sync
  sync=$(k -n "$ARGO_NS" get application "$APP" -o jsonpath='{.status.sync.status}/{.status.health.status}')
  [ "$sync" = "Synced/Healthy" ] || die "Application $APP está '$sync' (esperado Synced/Healthy)"
  ok "ArgoCD: $sync"

  CURRENT_VERSION="$(current_version)"
  CURRENT_IMAGE="$(live_image)"
  ok "versão atual: ${CURRENT_VERSION} (imagem ${CURRENT_IMAGE})"
  [ "$CURRENT_VERSION" != "$TARGET_TAG" ] || warn "já está na ${TARGET_TAG}"

  # a tag existe no registry?
  local token code
  token=$(curl -s "https://codeberg.org/v2/token?service=container_registry&scope=repository:forgejo/forgejo:pull" \
    | sed -E 's/.*"token":"([^"]+)".*/\1/')
  code=$(curl -s -o /dev/null -w '%{http_code}' \
    -H "Authorization: Bearer ${token}" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json' \
    "https://codeberg.org/v2/forgejo/forgejo/manifests/${TARGET_TAG}")
  [ "$code" = "200" ] || die "a imagem ${FORGEJO_IMAGE_REPO}:${TARGET_TAG} não existe (HTTP ${code})"
  ok "imagem ${FORGEJO_IMAGE_REPO}:${TARGET_TAG} existe"

  # Postgres em morgul
  local pgv
  pgv=$(psql_q postgres "SHOW server_version_num") || die "sem acesso ao Postgres via ssh ${SSH_TARGET}"
  [ "${pgv:-0}" -ge 150000 ] || die "Postgres ${pgv} < 15 (requisito do Forgejo 17)"
  ok "Postgres server_version_num=${pgv} (>= 15)"

  # chaves ssh-dss deixam de funcionar na 17.0.3
  local dss
  dss=$(psql_q "$DB_NAME" "SELECT count(*) FROM public_key WHERE content LIKE 'ssh-dss%'" 2>/dev/null \
        | tr -d '[:space:]' || true)
  if [ -z "$dss" ]; then
    warn "não consegui contar chaves ssh-dss; confira manualmente"
  elif [ "$dss" != "0" ]; then
    warn "${dss} chave(s) ssh-dss cadastradas: pararão de funcionar na 17.0.3"
    confirm "Continuar mesmo assim?" || exit 1
  else
    ok "nenhuma chave ssh-dss"
  fi

  # 17.0.0: durations estritas no app.ini
  local dur
  dur=$(kf grep -nE '^[A-Z_]*(DURATION|TIMEOUT|INTERVAL|TTL|EXPIRE|AGE)[A-Z_]* *=' /data/gitea/conf/app.ini || true)
  if [ -n "$dur" ]; then
    warn "chaves de duration no app.ini (parse estrito na 17): confira o formato (ex.: 30s, 5m)"
    echo "$dur" | sed 's/^/        /'
  else
    ok "app.ini sem chaves de duration"
  fi

  local trusted
  trusted=$(kf grep -n '^REVERSE_PROXY_TRUSTED_PROXIES' /data/gitea/conf/app.ini || true)
  ok "REVERSE_PROXY_TRUSTED_PROXIES: ${trusted:-<não definido>}"

  if [ -z "$USE_BACKUP" ]; then
    mkdir -p "$BACKUP_ROOT"
    local free_kb
    free_kb=$(df -k "$BACKUP_ROOT" | awk 'NR==2{print $4}')
    [ "$free_kb" -gt 10485760 ] || die "menos de 10 GiB livres em $BACKUP_ROOT (use --use-backup <dir> para reaproveitar um backup)"
    ok "espaço livre local: $((free_kb / 1024 / 1024)) GiB"
  fi
}

# --------------------------------------------------------------------- 2. backup
backup() {
  step "2/8 Backup"
  local stamp; stamp="$(date +%Y%m%d-%H%M%S)"
  BACKUP_DIR="${BACKUP_ROOT}/forgejo-${stamp}"
  mkdir -p "$BACKUP_DIR"

  step "2a. flush-queues (as filas não são compatíveis entre versões)"
  fj manager flush-queues --timeout 120s || warn "flush-queues não concluiu; siga mesmo assim só se estiver tudo ocioso"

  step "2b. pg_dump ${DB_NAME}"
  pg_exec pg_dump -U "${DATABASE_USER}" -Fc "$DB_NAME" > "${BACKUP_DIR}/${DB_NAME}.dump"
  pg_exec pg_restore --list < "${BACKUP_DIR}/${DB_NAME}.dump" >/dev/null \
    || die "o dump gerado é inválido (pg_restore --list falhou)"
  ok "dump válido: $(du -h "${BACKUP_DIR}/${DB_NAME}.dump" | cut -f1)"

  step "2c. cópia do /data (fora do Longhorn)"
  set +e
  kf tar czf - -C / data > "${BACKUP_DIR}/forgejo-data.tgz"
  local rc=$?
  set -e
  # rc=1 do tar = "arquivo mudou durante a leitura": aceitável num servidor vivo
  [ "$rc" -le 1 ] || die "tar do /data falhou (rc=$rc)"
  tar tzf "${BACKUP_DIR}/forgejo-data.tgz" >/dev/null || die "tar do /data está corrompido"
  ok "data: $(du -h "${BACKUP_DIR}/forgejo-data.tgz" | cut -f1)"

  step "2d. snapshot Longhorn"
  local vol snap
  vol=$(k -n "$NS" get pvc "$PVC" -o jsonpath='{.spec.volumeName}')
  snap="pre-forgejo-$(echo "$TARGET_TAG" | tr . -)-${stamp}"
  snap="${snap//[^a-z0-9-]/-}"
  k apply -f - <<EOF
apiVersion: longhorn.io/v1beta2
kind: Snapshot
metadata:
  name: ${snap}
  namespace: longhorn-system
spec:
  volume: ${vol}
  createSnapshot: true
EOF
  local i ready=""
  for i in $(seq 1 60); do
    ready=$(k -n longhorn-system get snapshots.longhorn.io "$snap" -o jsonpath='{.status.readyToUse}' 2>/dev/null || true)
    [ "$ready" = "true" ] && break
    sleep 5
  done
  [ "$ready" = "true" ] || die "snapshot ${snap} não ficou pronto em 5 min; nada foi alterado no cluster"
  ok "snapshot ${snap} pronto (local: mesma réplica/disco)"

  # Backup fora do disco só se houver backup target disponível
  if [ "$(k -n longhorn-system get backuptargets.longhorn.io default -o jsonpath='{.status.available}' 2>/dev/null)" = "true" ]; then
    k apply -f - <<EOF || warn "não consegui criar o Backup do Longhorn (siga com o tar/pg_dump)"
apiVersion: longhorn.io/v1beta2
kind: Backup
metadata:
  name: ${snap}
  namespace: longhorn-system
  labels:
    backup-volume: ${vol}
spec:
  snapshotName: ${snap}
  backupMode: incremental
EOF
    ok "Backup do Longhorn solicitado"
  else
    warn "Longhorn sem backup target disponível: o snapshot é só local"
  fi

  k -n "$NS" get deploy forgejo -o yaml > "${BACKUP_DIR}/deploy-forgejo.yaml"
  cat > "${BACKUP_DIR}/meta.env" <<EOF
PREV_VERSION=${CURRENT_VERSION}
PREV_IMAGE=${CURRENT_IMAGE}
TARGET_TAG=${TARGET_TAG}
SNAPSHOT_NAME=${snap}
VOLUME=${vol}
DB_NAME=${DB_NAME}
EOF
  ( cd "$BACKUP_DIR" && shasum -a 256 ./* > SHA256SUMS )
  ok "backup completo em ${BACKUP_DIR}"
}

# Reaproveita um backup existente, validando-o em vez de gerar outro.
reuse_backup() {
  step "2/8 Reaproveitando o backup ${USE_BACKUP}"
  BACKUP_DIR="${USE_BACKUP%/}"
  [ -f "${BACKUP_DIR}/meta.env" ] || die "${BACKUP_DIR}/meta.env não existe"
  ( cd "$BACKUP_DIR" && shasum -a 256 -c SHA256SUMS >/dev/null ) || die "checksums do backup não conferem"
  ok "checksums conferem"
  # shellcheck disable=SC1091
  . "${BACKUP_DIR}/meta.env"
  [ "$PREV_VERSION" = "$CURRENT_VERSION" ] || die "o backup é da ${PREV_VERSION}, mas o cluster roda ${CURRENT_VERSION}"
  [ "$(k -n longhorn-system get snapshots.longhorn.io "$SNAPSHOT_NAME" -o jsonpath='{.status.readyToUse}' 2>/dev/null)" = "true" ] \
    || die "o snapshot ${SNAPSHOT_NAME} não existe/não está pronto no Longhorn"
  ok "snapshot ${SNAPSHOT_NAME} pronto"
  warn "tudo que for gravado no Forgejo depois do backup (${BACKUP_DIR##*/}) se perde num rollback"
  fj manager flush-queues --timeout 120s || warn "flush-queues não concluiu; siga só se estiver tudo ocioso"
}

# ------------------------------------------------------------ 3. troca da imagem
bump_image_in_apps_repo() { # bump_image_in_apps_repo <imagem-completa> <mensagem>
  local new_image="$1" msg="$2" tmp
  tmp="$(mktemp -d)"
  git clone --quiet --depth 1 "$APPS_REPO" "$tmp"
  sed -i.bak -E "s#${FORGEJO_IMAGE_REPO}:[A-Za-z0-9._-]+#${new_image}#" "${tmp}/${APPS_MANIFEST}"
  rm -f "${tmp}/${APPS_MANIFEST}.bak"
  if git -C "$tmp" diff --quiet; then
    warn "k3s-apps já usa ${new_image}; nada a commitar"
    rm -rf "$tmp"; return 0
  fi
  git -C "$tmp" --no-pager diff
  confirm "Commitar e dar push dessa mudança em k3s-apps?" || { rm -rf "$tmp"; die "abortado antes do push"; }
  git -C "$tmp" commit --quiet -am "$msg"
  git -C "$tmp" push --quiet origin HEAD
  ok "push feito: $(git -C "$tmp" rev-parse --short HEAD)"
  rm -rf "$tmp"
}

wait_for_image() { # wait_for_image <imagem>
  local want="$1" i
  k -n "$ARGO_NS" annotate application "$APP" argocd.argoproj.io/refresh=hard --overwrite >/dev/null
  for i in $(seq 1 60); do
    [ "$(live_image)" = "$want" ] && break
    sleep 5
  done
  [ "$(live_image)" = "$want" ] || die "o ArgoCD não aplicou ${want} em 5 min; veja o app no ArgoCD"
  k -n "$NS" rollout status deploy/forgejo --timeout=15m
}

upgrade_server() {
  step "3/8 Troca da imagem (k3s-apps) -> ${TARGET_TAG}"
  bump_image_in_apps_repo "${FORGEJO_IMAGE_REPO}:${TARGET_TAG}" \
    "chore(forgejo): atualiza imagem para ${TARGET_TAG}"

  step "4/8 Aguardando o ArgoCD e as migrações (strategy Recreate: há indisponibilidade)"
  wait_for_image "${FORGEJO_IMAGE_REPO}:${TARGET_TAG}"
  k -n "$NS" logs deploy/forgejo --tail=40 || true
}

# ------------------------------------------------------------- 5. verificação
verify_server() {
  step "5/8 Verificação"
  local v; v="$(current_version)"
  [ "$v" = "$TARGET_TAG" ] || die "versão em execução é ${v}, esperado ${TARGET_TAG}"
  ok "forgejo --version = ${v}"

  local i health=""
  for i in $(seq 1 24); do
    health=$(kf curl -s http://localhost:3000/api/healthz 2>/dev/null || true)
    echo "$health" | grep -Eq '"status": *"pass"' && break
    sleep 5
  done
  echo "$health" | grep -Eq '"status": *"pass"' || die "healthz não passou: ${health}"
  ok "/api/healthz = pass"

  fj doctor check --all || warn "doctor reportou problemas (veja a saída acima)"

  if ssh -T -p 2222 -o BatchMode=yes -o ConnectTimeout=5 git@forgejo.home.arpa 2>&1 | grep -qiE "successfully authenticated|hi there"; then
    ok "SSH git na porta 2222 autenticou"
  else
    warn "teste SSH na 2222 não confirmou (sua chave pode não estar cadastrada); teste um 'git clone' por SSH"
  fi

  cat <<'EOF'

  Checklist manual:
    [ ] login no https://forgejo.home.arpa (e SSO, se usar)
    [ ] git clone/push por HTTPS e por SSH (porta 2222)
    [ ] registry de containers: docker pull/push em forgejo.home.arpa
    [ ] uma Action de teste conclui
    [ ] links absolutos "/..." em READMEs/issues (17.0: agora relativos à raiz do repo)
EOF
}

# ---------------------------------------------------------------- 6. runners
upgrade_runners() {
  step "6/8 Runners ${RUNNER_TARGET}"
  echo "  Os Deployments forgejo-runner e forgejo-runner-host serão recriados por runner-install.sh"
  echo "  (ele apaga e reaplica os dois, com token novo). Jobs em andamento serão interrompidos."
  confirm "Continuar com os runners?" || { warn "runners ignorados"; return 0; }

  # a imagem custom embute a CA: ela precisa bater com a do cluster
  local ca_file="../home-arpa-ca.crt" cluster_fp local_fp
  cluster_fp=$(k -n cert-manager get secret home-arpa-ca -o jsonpath='{.data.tls\.crt}' \
    | base64 -d | openssl x509 -noout -fingerprint -sha256)
  if [ ! -f "$ca_file" ]; then
    echo "  Exportando a CA para ${ca_file}"
    k -n cert-manager get secret home-arpa-ca -o jsonpath='{.data.tls\.crt}' | base64 -d > "$ca_file"
  fi
  local_fp=$(openssl x509 -noout -fingerprint -sha256 -in "$ca_file")
  [ "$cluster_fp" = "$local_fp" ] || die "${ca_file} não bate com a CA do cluster; reexporte antes (veja CLAUDE.md, seção TLS)"
  ok "CA local == CA do cluster"

  # pinar versões (editando os arquivos do repo)
  sed -i.bak -E "s#(code.forgejo.org/forgejo/runner:)[0-9.]+#\1${RUNNER_TARGET}#" runner.yaml
  sed -i.bak -E "s#^(FROM data.forgejo.org/forgejo/runner:).*#\1${RUNNER_TARGET}#" Dockerfile
  sed -i.bak -E "s#^IMAGE_TAG=.*#IMAGE_TAG=\"${RUNNER_TARGET}\"#" runner-install.sh
  rm -f runner.yaml.bak Dockerfile.bak runner-install.sh.bak
  git --no-pager diff --stat -- runner.yaml Dockerfile runner-install.sh

  echo
  echo "  Agora vai rodar ./runner-install.sh (interativo). Responda:"
  echo "    usuário do Forgejo: $(k -n "$NS" get deploy forgejo-runner-host -o jsonpath='{.spec.template.spec.containers[0].image}' | cut -d/ -f2)"
  echo "    build da imagem: y   (senha do Forgejo será pedida)"
  confirm "Rodar ./runner-install.sh agora?" || { warn "rode ./runner-install.sh manualmente depois"; return 0; }
  # runner-install.sh usa o contexto ATUAL do kubectl (na sua shell pode ser outro cluster).
  # Usa um kubeconfig temporário já no contexto certo, sem mexer no ~/.kube/config.
  local kc; kc="$(mktemp)"
  k config view --minify --flatten > "$kc"
  KUBECONFIG="$kc" kubectl config current-context | grep -qx "$KCTX" || { rm -f "$kc"; die "não consegui fixar o contexto ${KCTX}"; }
  KUBECONFIG="$kc" ./runner-install.sh || { rm -f "$kc"; die "runner-install.sh falhou"; }
  rm -f "$kc"

  step "7/8 Verificação dos runners"
  k -n "$NS" rollout status deploy/forgejo-runner --timeout=5m
  k -n "$NS" rollout status deploy/forgejo-runner-host --timeout=5m
  k -n "$NS" exec deploy/forgejo-runner -c runner -- forgejo-runner --version
  warn "confira em Administração -> Actions -> Runners que estão online e rode uma Action de teste"
}

# ---------------------------------------------------------------- rollback
rollback() {
  step "ROLLBACK a partir de ${ROLLBACK_DIR}"
  [ -f "${ROLLBACK_DIR}/meta.env" ] || die "${ROLLBACK_DIR}/meta.env não existe"
  ( cd "$ROLLBACK_DIR" && shasum -a 256 -c SHA256SUMS ) || die "checksums do backup não conferem"
  # shellcheck disable=SC1091
  . "${ROLLBACK_DIR}/meta.env"

  echo "  Vai restaurar o banco '${DB_NAME}' (DROP + restore) e voltar a imagem para ${PREV_IMAGE}."
  local typed; read -r -p "  Digite o nome do banco (${DB_NAME}) para confirmar: " typed
  [ "$typed" = "$DB_NAME" ] || die "confirmação não confere"

  echo
  echo "  O Application '${APP}' tem autosync (e o app pai, selfHeal). Pause o sync no ArgoCD"
  echo "  (UI: Application forgejo -> App Details -> Disable Auto-Sync; pause também o app pai se ele reverter)."
  confirm "Auto-sync pausado?" || die "pause o autosync e rode de novo"

  k -n "$NS" scale deploy/forgejo --replicas=0
  k -n "$NS" wait --for=delete pod -l app=forgejo --timeout=120s || true

  step "Restaurando o banco"
  psql_q postgres "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${DB_NAME}' AND pid <> pg_backend_pid()" >/dev/null
  psql_q postgres "DROP DATABASE IF EXISTS \"${DB_NAME}\"" >/dev/null
  psql_q postgres "CREATE DATABASE \"${DB_NAME}\" WITH OWNER \"${DB_OWNER}\" TEMPLATE template0 ENCODING 'UTF8' LC_COLLATE 'en_US.UTF-8' LC_CTYPE 'en_US.UTF-8'" >/dev/null
  pg_exec pg_restore -U "${DATABASE_USER}" -d "$DB_NAME" --exit-on-error < "${ROLLBACK_DIR}/${DB_NAME}.dump"
  ok "banco restaurado"

  cat <<EOF

  Volume /data: se a atualização alterou arquivos, reverta o snapshot '${SNAPSHOT_NAME}'
  na UI do Longhorn (https://longhorn.home.arpa -> Volume ${VOLUME} -> Snapshots -> Revert;
  o volume precisa estar detached, o que já ocorre com 0 réplicas).
  Último recurso: o tar em ${ROLLBACK_DIR}/forgejo-data.tgz (restaure com um pod temporário montando ${PVC}).
EOF
  confirm "Volume restaurado/conferido? Voltar a imagem para ${PREV_IMAGE}?" || die "parei antes de voltar a imagem"

  bump_image_in_apps_repo "$PREV_IMAGE" "chore(forgejo): reverte imagem para ${PREV_IMAGE}"
  echo "  Reative o auto-sync no ArgoCD. Ele vai recriar o Deployment com 1 réplica."
  ok "rollback concluído; valide com: kubectl --context ${KCTX} -n ${NS} exec deploy/forgejo -- forgejo --version"
}

# ------------------------------------------------------------------------ main
case "$MODE" in
  rollback) rollback ;;
  runners)  upgrade_runners ;;
  verify)
    verify_server
    if [ "$SKIP_RUNNERS" -eq 0 ]; then upgrade_runners; fi
    ;;
  backup)   preflight; backup ;;
  upgrade)
    echo "Forgejo -> ${TARGET_TAG} (contexto ${KCTX})."
    echo "Rollback exige restaurar banco + volume: o schema novo não permite voltar só a imagem."
    confirm "Prosseguir?" || exit 0
    preflight
    if [ -n "$USE_BACKUP" ]; then reuse_backup; else backup; fi
    confirm "Backup em ${BACKUP_DIR} em ${BACKUP_DIR}. Atualizar o servidor agora?" || exit 0
    upgrade_server
    verify_server
    if [ "$SKIP_RUNNERS" -eq 0 ]; then upgrade_runners; fi
    step "8/8 Fim"
    echo "  Backup mantido em ${BACKUP_DIR}. Se algo falhar: ./upgrade.sh --rollback ${BACKUP_DIR}"
    ;;
esac
