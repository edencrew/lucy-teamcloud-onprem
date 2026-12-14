#!/bin/sh
# tc-be ↔ Gitea 관리자 비밀번호(공유키): init-secrets 가 새 설치에 TC_GIT_PASSWORD 를 만들고, tc/tc-entrypoint.sh 가
# 그 값을 GIT_PASSWORD 로 넣는다(없으면 compose 의 GIT_PASSWORD 그대로). Gitea 쪽 동기화는
# tests/test-rootless-data-ownership.sh 가 본다. 컨테이너 엔진 없이 실제 스크립트를 경로만 바꿔 실행한다.
# Run: sh tests/test-git-shared-key.sh
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT INT TERM

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok   $*"; }

# ---------- tc/tc-entrypoint.sh ----------
TC="$ROOT/tc/tc-entrypoint.sh"
sh -n "$TC" || fail "tc-entrypoint syntax"
tc_run() { # $1 case dir; $2 secrets.env content; rest: env. Prints GIT_PASSWORD seen by the app entrypoint.
  T="$1"; mkdir -p "$T"; printf '%s' "$2" > "$T/secrets.env"; shift 2
  sed -e "s|/run/secrets/secrets.env|$T/secrets.env|" -e "s|^cd /app$|cd $T|" "$TC" > "$T/tc.sh"
  grep -q "^cd $T$" "$T/tc.sh" && grep -q "$T/secrets.env" "$T/tc.sh" || fail "tc-entrypoint path seam changed"
  printf '#!/bin/sh\nprintf "%%s\\n" "$GIT_PASSWORD"\n' > "$T/entrypoint.sh"; chmod +x "$T/entrypoint.sh"
  env -i PATH=/usr/bin:/bin "$@" sh "$T/tc.sh"
}
[ "$(tc_run "$WORK/tc1" 'TC_OIDC_CLIENT_SECRET=o
TC_GIT_PASSWORD=sharedkey
' GIT_PASSWORD=adminpw)" = sharedkey ] || fail "shared key must become GIT_PASSWORD"
[ "$(tc_run "$WORK/tc2" 'TC_OIDC_CLIENT_SECRET=o
' GIT_PASSWORD=adminpw)" = adminpw ] || fail "without a shared key GIT_PASSWORD must stay the compose value"
[ "$(tc_run "$WORK/tc3" 'TC_GIT_PASSWORD=
' GIT_PASSWORD=adminpw)" = adminpw ] || fail "empty shared key must fall back to the compose value"
pass "tc-entrypoint: GIT_PASSWORD = TC_GIT_PASSWORD, else the compose value"

# ---------- init-secrets ----------
IS="$ROOT/init-secrets/docker-entrypoint.sh"
sh -n "$IS" || fail "init-secrets syntax"
command -v openssl >/dev/null 2>&1 || { echo "skip init-secrets checks: openssl not found"; IS=""; }
is_run() { # $1 case dir. Existing cert files skip certificate generation (not under test here).
  T="$1"; mkdir -p "$T/certs"; : > "$T/certs/server.crt"; : > "$T/certs/server.key"
  sed -e "s|^SECRETS=/secrets/secrets.env$|SECRETS=$T/secrets/secrets.env|" -e "s|^CERT_DIR=/certs$|CERT_DIR=$T/certs|" \
      -e "s|mkdir -p /secrets$|mkdir -p $T/secrets|" "$IS" > "$T/is.sh"
  grep -q "^SECRETS=$T/secrets/secrets.env$" "$T/is.sh" && grep -q "mkdir -p $T/secrets$" "$T/is.sh" || fail "init-secrets path seam changed"
  env -i PATH=/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin EXTERNAL_URL=https://tc.example.com sh "$T/is.sh" > "$T/out" 2>&1 \
    || { cat "$T/out" >&2; fail "init-secrets run"; }
}
key_of() { sed -n 's/^TC_GIT_PASSWORD=//p' "$1/secrets/secrets.env"; }
if [ -n "$IS" ]; then
  is_run "$WORK/is1"; is_run "$WORK/is2"
  [ "$(grep -c '^TC_GIT_PASSWORD=' "$WORK/is1/secrets/secrets.env")" = 1 ] || fail "secrets.env must have one TC_GIT_PASSWORD"
  key_of "$WORK/is1" | grep -Eqx '[0-9a-f]{64}' || fail "TC_GIT_PASSWORD must be 64 hex chars"
  [ "$(key_of "$WORK/is1")" != "$(key_of "$WORK/is2")" ] || fail "TC_GIT_PASSWORD must be random per install"
  cp "$WORK/is1/secrets/secrets.env" "$WORK/is1.before"
  is_run "$WORK/is1"
  cmp -s "$WORK/is1.before" "$WORK/is1/secrets/secrets.env" || fail "existing secrets.env must not be rewritten"
  pass "init-secrets: new installs get a random TC_GIT_PASSWORD; existing secrets.env is left alone"
fi

# ---------- compose wiring (docker, podman) ----------
# svc FILE SERVICE -> that service's block
svc() { awk -v s="  $2:" '$0==s{p=1;next} p&&/^  [^ ]/{p=0} p&&/^[^ ]/{p=0} p' "$ROOT/$1"; }
for f in compose.docker.yml compose.podman.yml; do
  svc "$f" tc-be | grep -q 'tc-entrypoint.sh:/tc-entrypoint.sh' || fail "$f tc-be must mount tc-entrypoint.sh"
  svc "$f" tc-be | grep -q 'entrypoint: \["/bin/sh", "/tc-entrypoint.sh"\]' || fail "$f tc-be must run tc-entrypoint.sh"
  svc "$f" tc-be | grep -qx '      GIT_PASSWORD: ${LUCY_ADMIN_PASSWORD:-}' || fail "$f tc-be GIT_PASSWORD default for installs without a shared key"
  svc "$f" tc-be | grep -A1 '^      git:$' | grep -q 'condition: service_healthy' || fail "$f tc-be must wait for git healthy"
  for s in git tc-be; do
    svc "$f" "$s" | grep -q '\./secrets:/run/secrets:ro' || fail "$f $s must mount secrets"
  done
  # both sides must fall back to the same variables (git: wrapper reads LUCY_ADMIN_*; tc-be: GIT_* from them)
  svc "$f" tc-be | grep -qx '      GIT_USERNAME: ${LUCY_ADMIN_NAME}' || fail "$f tc-be GIT_USERNAME"
  svc "$f" git | grep -qx '      - LUCY_ADMIN_NAME=${LUCY_ADMIN_NAME}' || fail "$f git LUCY_ADMIN_NAME"
  svc "$f" git | grep -qx '      - LUCY_ADMIN_PASSWORD=${LUCY_ADMIN_PASSWORD:-}' || fail "$f git LUCY_ADMIN_PASSWORD"
  # the admin account is created on first access, not from env values
  svc "$f" auth-be | grep -E '^ +ADMIN_(EMAIL|PASSWORD|NAME):' && fail "$f auth-be must not seed the admin from env"
  grep -q 'LUCY_ADMIN_EMAIL' "$ROOT/$f" && fail "$f must not read LUCY_ADMIN_EMAIL"
done
# the wrapper and tc-entrypoint pick the same value: shared key first, then the LUCY_ADMIN_PASSWORD-based default
grep -qx 'GIT_ADMIN_PASSWORD="${TC_GIT_PASSWORD:-$LUCY_ADMIN_PASSWORD}"' "$ROOT/git/gitea-entrypoint.sh" || fail "gitea wrapper password rule"
grep -qx 'export GIT_PASSWORD="${TC_GIT_PASSWORD:-$GIT_PASSWORD}"' "$TC" || fail "tc-entrypoint password rule"
pass "compose: tc-be reads the shared key via tc-entrypoint.sh and waits for git (docker, podman)"

# new installs: no admin email/password in the env template; the Gitea admin name stays
grep -Eq '^(LUCY_ADMIN_EMAIL|LUCY_ADMIN_PASSWORD)=' "$ROOT/.env.example" && fail ".env.example must not set the admin email/password"
grep -qx 'LUCY_ADMIN_NAME=admin' "$ROOT/.env.example" || fail ".env.example must keep LUCY_ADMIN_NAME=admin"
pass ".env.example: admin account comes from first access, LUCY_ADMIN_NAME stays"
echo "all git shared key tests passed"
