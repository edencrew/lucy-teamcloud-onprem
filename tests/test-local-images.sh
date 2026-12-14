#!/usr/bin/env bash
# 패키지가 직접 빌드하는 nginx·Mosquitto·Gitea 이미지: Compose 태그 = Dockerfile FROM 태그, DMZ 사본 = 본체.
# 정적 검사만 한다(엔진·빌드 없음).
set -euo pipefail
ROOT="$(cd -P "$(dirname "$0")/.." && pwd -P)"
fails=0
ok() { printf 'ok   %s\n' "$1"; }
ng() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }

from_tag() { sed -n 's/^FROM [^:]*:\([^[:space:]]*\)$/\1/p' "$1"; }

check() { # compose-file image-name dockerfile
  local compose="$1" name="$2" dockerfile="$3" want got
  want="$(from_tag "$ROOT/$dockerfile")"
  [ -n "$want" ] || { ng "$dockerfile has no FROM tag"; return; }
  got="$(sed -n "s#^[[:space:]]*image:[[:space:]]*\(localhost/\)\{0,1\}$name:\(.*\)\$#\2#p" "$ROOT/$compose" | sort -u)"
  if [ -z "$got" ]; then ng "$compose does not use $name"
  elif [ "$got" = "$want" ]; then ok "$compose $name:$got"
  else ng "$compose $name tag '$got' != $dockerfile FROM tag '$want'"
  fi
}

for f in compose.docker.yml compose.podman.yml; do
  check "$f" lucy-teamcloud-onprem-nginx build/nginx/Dockerfile
  check "$f" lucy-teamcloud-onprem-mosquitto build/mosquitto/Dockerfile
  check "$f" lucy-teamcloud-onprem-gitea build/gitea/Dockerfile
done
for f in dmz/compose.docker.yml dmz/compose.docker.wss.yml dmz/compose.podman.yml dmz/compose.podman.wss.yml; do
  check "$f" lucy-teamcloud-onprem-nginx dmz/build/nginx/Dockerfile
done

# 문서의 빌드·확인 명령에 적힌 태그도 Dockerfile 과 같아야 한다.
for pair in nginx:build/nginx/Dockerfile mosquitto:build/mosquitto/Dockerfile gitea:build/gitea/Dockerfile; do
  name="lucy-teamcloud-onprem-${pair%%:*}"; want="$(from_tag "$ROOT/${pair#*:}")"
  bad="$(cd "$ROOT" && grep -rnoE "$name:[A-Za-z0-9._-]+" --include='*.md' . | grep -v ":$name:$want\$" || true)"
  if [ -z "$bad" ]; then ok "docs $name:$want"; else ng "docs tag mismatch: $bad"; fi
done

if cmp -s "$ROOT/build/nginx/Dockerfile" "$ROOT/dmz/build/nginx/Dockerfile"; then
  ok "dmz/build/nginx/Dockerfile = build/nginx/Dockerfile"
else
  ng "dmz/build/nginx/Dockerfile differs from build/nginx/Dockerfile"
fi

# 상시 서비스는 공식 nginx·Mosquitto·Gitea 이미지를 직접 쓰지 않는다(보안 패치 반영 이미지로만).
if grep -nE '^[[:space:]]*image:[[:space:]]*(docker\.io/library/(nginx|eclipse-mosquitto)|docker\.gitea\.com/gitea):' \
  "$ROOT"/compose.docker.yml "$ROOT"/compose.podman.yml "$ROOT"/dmz/compose.*.yml; then
  ng "official nginx/Mosquitto/Gitea image used directly"
else
  ok "no direct official nginx/Mosquitto/Gitea image"
fi

[ "$fails" -eq 0 ] && echo PASS || { echo "FAIL ($fails)"; exit 1; }
