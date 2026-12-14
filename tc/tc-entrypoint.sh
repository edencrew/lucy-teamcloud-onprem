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

cd /app
exec ./entrypoint.sh
