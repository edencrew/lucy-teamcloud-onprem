#!/bin/sh

set -e

set -a
. /run/secrets/secrets.env
set +a

# tc-be 의 OIDC 클라이언트 자격증명 (Lucy TeamCloud web client)
export OIDC_CLIENT_SECRET=$TC_OIDC_CLIENT_SECRET

# tc-be 가 Gitea 관리자로 인증할 때 쓰는 비밀번호. git/gitea-entrypoint.sh 가 Gitea 에 같은 값을 맞춘다:
# secrets.env 의 TC_GIT_PASSWORD(새 설치), 없으면 compose 가 넣은 GIT_PASSWORD(기존 설치, LUCY_ADMIN_PASSWORD).
export GIT_PASSWORD="${TC_GIT_PASSWORD:-$GIT_PASSWORD}"

# 계정 상태 연동(탈퇴·복구)의 공유 비밀값. auth-be 가 tc-be 내부 API 를 부를 때 쓴다(auth/auth-entrypoint.sh 의
# ACCOUNT_SERVICES). 비어 있으면 tc-be 의 연동이 꺼진다. secrets.env 에 따로 두지 않고 TC_OIDC_CLIENT_SECRET 에서
# 파생한다 — secrets.env 를 다시 만들지 않는 기존 설치도 업데이트만으로 두 서비스가 같은 값을 갖는다.
# auth/auth-entrypoint.sh 와 같은 계산이어야 한다.
if [ -z "${ACCOUNT_SERVICE_SECRET:-}" ]; then
  if [ -z "${TC_OIDC_CLIENT_SECRET:-}" ]; then
    echo "[tc-entrypoint] ERROR: secrets.env 에 TC_OIDC_CLIENT_SECRET 이 없습니다" >&2
    exit 1
  fi
  ACCOUNT_SERVICE_SECRET=$(node -e 'process.stdout.write(require("crypto").createHmac("sha256", process.env.TC_OIDC_CLIENT_SECRET).update("lucy-account-service").digest("hex"))')
fi
export ACCOUNT_SERVICE_SECRET

cd /app
exec ./entrypoint.sh
