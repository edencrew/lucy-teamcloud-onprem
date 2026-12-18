#!/bin/sh

set -e

set -a
. /run/secrets/secrets.env
set +a

export OIDC_CLIENT_ID=lucy-auth-oidc-client-id
export OIDC_CLIENT_SECRET=$AUTH_OIDC_CLIENT_SECRET
export OIDC_CLIENTS_PRESET=$(cat <<EOF
[{
  "clientId":"lucy-auth-oidc-client-id",
  "clientSecret":"${AUTH_OIDC_CLIENT_SECRET}",
  "clientName":"Lucy Auth",
  "applicationType":"web",
  "redirectUris":["${EXTERNAL_URL}/auth/callback"],
  "grantTypes":["authorization_code","refresh_token"],
  "scopes":["openid","email","profile","offline_access"],
  "postLogoutRedirectUris":["${EXTERNAL_URL}/auth/"],
  "displayName":"Lucy TeamCloud",
  "appUrl":"${EXTERNAL_URL}",
  "signedInButtonLabel":"Open Lucy TeamCloud"
},{
  "clientId":"lucy-teamcloud-oidc-client-id",
  "clientSecret":"${TC_OIDC_CLIENT_SECRET}",
  "clientName":"Lucy TeamCloud",
  "applicationType":"web",
  "redirectUris":["${EXTERNAL_URL}/callback"],
  "grantTypes":["authorization_code","refresh_token"],
  "scopes":["openid","email","profile","offline_access"]
},{
  "clientId":"lucy-studio-oidc-client-id",
  "clientName":"Lucy Studio",
  "applicationType":"native",
  "redirectUris":["com.edencrew.lucystudio://auth", "http://127.0.0.1/auth"],
  "grantTypes":["authorization_code","refresh_token"],
  "scopes":["openid","email","profile","offline_access"],
  "token_endpoint_auth_method":"none"
},{
  "clientId":"lucy-player-oidc-client-id",
  "clientName":"Lucy Player",
  "applicationType":"native",
  "redirectUris":["com.edencrew.lucyplayer://"],
  "grantTypes":["authorization_code","refresh_token"],
  "scopes":["openid","email","profile","offline_access"],
  "token_endpoint_auth_method":"none"
}]
EOF
)

# 계정 상태 연동(탈퇴·복구). auth-be 가 탈퇴 전 확인과 계정 상태 변경 알림을 tc-be 에 보낸다.
# - clientId: tc-be 가 auth 내부 API 를 부를 때 쓰는 OIDC client(위 프리셋의 lucy-teamcloud-oidc-client-id)
# - baseUrl: 컨테이너 내부 주소. auth-be 는 리다이렉트를 따라가지 않으므로 gw(공개 주소)를 거치지 않는다.
#   tc-be 를 다른 호스트로 분리할 때만 override 파일에서 auth-be 에 TC_INTERNAL_URL 을 준다.
# - secret: tc/tc-entrypoint.sh 와 같은 계산으로 TC_OIDC_CLIENT_SECRET 에서 파생한다(secrets.env 에 따로 두지 않음).
if [ -z "${ACCOUNT_SERVICE_SECRET:-}" ]; then
  if [ -z "${TC_OIDC_CLIENT_SECRET:-}" ]; then
    echo "[auth-entrypoint] ERROR: secrets.env 에 TC_OIDC_CLIENT_SECRET 이 없습니다" >&2
    exit 1
  fi
  ACCOUNT_SERVICE_SECRET=$(node -e 'process.stdout.write(require("crypto").createHmac("sha256", process.env.TC_OIDC_CLIENT_SECRET).update("lucy-account-service").digest("hex"))')
fi
export ACCOUNT_SERVICES=$(cat <<EOF
[{
  "clientId":"lucy-teamcloud-oidc-client-id",
  "name":"Lucy TeamCloud",
  "baseUrl":"${TC_INTERNAL_URL:-http://tc-be}/api",
  "secret":"${ACCOUNT_SERVICE_SECRET}"
}]
EOF
)

cd /app
exec ./entrypoint.sh
