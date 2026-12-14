#!/usr/bin/env bash
set -Eeo pipefail

SCRIPT_VERSION="2.1.0"

log() {
  printf '\n\033[1;34m[INFO]\033[0m %s\n' "$*"
}

die() {
  printf '\n\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2
  exit 1
}

show_help() {
  cat <<'EOF'
export-compose-images-podman.sh

DESCRIPTION
  Export images required by compose.podman.yml and
  compose.podman.init-secrets.yml into a tar.gz archive.

USAGE
  ./scripts/export-compose-images-podman.sh [OPTIONS]

OPTIONS
  -h, --help
      Show this help message and exit.

  -v, --version
      Show script version and exit.

  --skip-remote-digest-check
      Accepted for compatibility. Remote digest verification is not performed.

ENVIRONMENT
  PROJECT_ROOT
      Project root. Defaults to the parent of ./scripts.

  TARGET_PLATFORM
      Target platform. Defaults to linux/amd64.

  OUTPUT_DIR
      Output directory. Defaults to <project-root>/images.

  OUTPUT_NAME
      Output archive name. Defaults to
      lucy-teamcloud-onprem-podman-images-<platform>.tar.gz.
EOF
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

require_docker_save_platform() {
  docker save --help 2>&1 | grep -q -- '--platform' || die "Docker CLI does not support 'docker save --platform'. Install or update to a recent Docker Desktop or Docker Engine version."
}

require_docker_buildx() {
  docker buildx version >/dev/null 2>&1 || die "Docker buildx is required. Install or update to a recent Docker Desktop or Docker Engine version."
}

image_platform() {
  docker image inspect \
    --format '{{.Os}}/{{.Architecture}}{{if .Variant}}/{{.Variant}}{{end}}' \
    "$1"
}

assert_image_platform() {
  local image="$1"
  local expected="$2"
  local actual

  actual="$(image_platform "$image" 2>/dev/null)" || die "Built image not found: $image"
  [ "$actual" = "$expected" ] || die "Built image has wrong platform: $image is $actual, expected $expected"
}

# 이 패키지가 직접 빌드하는 이미지와 빌드 디렉터리(프로젝트 루트 기준). 그 밖의 이미지는 레지스트리에서 받는다.
local_build_context() {
  case "$1" in
    localhost/lucy-teamcloud-onprem-init-secrets:*) printf '%s\n' init-secrets ;;
    localhost/lucy-teamcloud-onprem-nginx:*) printf '%s\n' build/nginx ;;
    localhost/lucy-teamcloud-onprem-mosquitto:*) printf '%s\n' build/mosquitto ;;
    localhost/lucy-teamcloud-onprem-gitea:*) printf '%s\n' build/gitea ;;
    *) return 1 ;;
  esac
}

script_dir() {
  cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd
}

resolve_root() {
  local sdir="$1"
  if [ -n "${PROJECT_ROOT:-}" ]; then
    cd "$PROJECT_ROOT" >/dev/null 2>&1 && pwd
  else
    cd "$sdir/.." >/dev/null 2>&1 && pwd
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h|--help)
      show_help
      exit 0
      ;;
    -v|--version)
      printf '%s\n' "$SCRIPT_VERSION"
      exit 0
      ;;
    --skip-remote-digest-check)
      shift
      ;;
    *)
      die "Unknown argument: $1"
      ;;
  esac
done

require_cmd docker
docker compose version >/dev/null 2>&1 || die "Docker Compose plugin is required: docker compose version"
docker info >/dev/null 2>&1 || die "Docker daemon is not reachable"
require_docker_save_platform
require_docker_buildx

SCRIPT_DIR="$(script_dir)"
ROOT_DIR="$(resolve_root "$SCRIPT_DIR")"
TARGET_PLATFORM="${TARGET_PLATFORM:-${PLATFORM:-linux/amd64}}"
PLATFORM_SAFE="$(printf '%s' "$TARGET_PLATFORM" | tr '/:' '--')"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/images}"
OUTPUT_NAME="${OUTPUT_NAME:-lucy-teamcloud-onprem-podman-images-$PLATFORM_SAFE.tar.gz}"
ARCHIVE_PATH="$OUTPUT_DIR/$OUTPUT_NAME"
COMPOSE_ARGS=(
  --env-file "$ROOT_DIR/.env.example"
  -f "$ROOT_DIR/compose.podman.yml"
  -f "$ROOT_DIR/compose.podman.init-secrets.yml"
)

mkdir -p "$OUTPUT_DIR"

log "Project root: $ROOT_DIR"
log "Compose files: compose.podman.yml compose.podman.init-secrets.yml"
log "Target platform: $TARGET_PLATFORM"

log "Validating compose config..."
docker compose "${COMPOSE_ARGS[@]}" config --quiet

TMP_IMAGES="$(mktemp "${TMPDIR:-/tmp}/lucy-compose-images.XXXXXX")"
trap 'rm -f "$TMP_IMAGES"' EXIT

docker compose "${COMPOSE_ARGS[@]}" config --images | sort -u > "$TMP_IMAGES"

log "Pulling registry images..."
while IFS= read -r image; do
  [ -n "$image" ] || continue
  if local_build_context "$image" >/dev/null; then
    printf '  \033[1;34mSKIP\033[0m build image: %s\n' "$image"
  else
    case "$image" in
      localhost/lucy-teamcloud-onprem-*) die "No build directory for local image: $image" ;;
    esac
    docker pull --platform "$TARGET_PLATFORM" "$image"
  fi
done < "$TMP_IMAGES"

# 베이스 이미지를 새로 받고(--pull) 캐시 없이(--no-cache) 빌드해, 내보내는 시점의 보안 패치를 넣는다.
while IFS= read -r image; do
  [ -n "$image" ] || continue
  context="$(local_build_context "$image")" || continue
  log "Building local image: $image"
  docker buildx build \
    --platform "$TARGET_PLATFORM" \
    --pull \
    --no-cache \
    --load \
    -t "$image" \
    "$ROOT_DIR/$context" </dev/null
  assert_image_platform "$image" "$TARGET_PLATFORM"
done < "$TMP_IMAGES"

IMAGES_FILE="$OUTPUT_DIR/${OUTPUT_NAME%.tar.gz}.images.txt"
ARCHIVE_IMAGES_FILE="$OUTPUT_DIR/${OUTPUT_NAME%.tar.gz}.archive-images.txt"
SERVICES_FILE="$OUTPUT_DIR/${OUTPUT_NAME%.tar.gz}.services.txt"
CHECKSUM_FILE="$ARCHIVE_PATH.sha256"

log "Collecting image list..."
cp "$TMP_IMAGES" "$IMAGES_FILE"
cp "$IMAGES_FILE" "$ARCHIVE_IMAGES_FILE"
docker compose "${COMPOSE_ARGS[@]}" config --services | sort -u > "$SERVICES_FILE"
chmod 644 "$IMAGES_FILE" "$ARCHIVE_IMAGES_FILE" "$SERVICES_FILE"

[ -s "$IMAGES_FILE" ] || die "No images found in compose config"

log "Testing docker save image by image..."
while IFS= read -r image; do
  [ -n "$image" ] || continue
  docker save --platform "$TARGET_PLATFORM" "$image" >/dev/null || die "docker save failed: $image"
done < "$IMAGES_FILE"

log "Saving images to: $ARCHIVE_PATH"
docker save --platform "$TARGET_PLATFORM" $(cat "$IMAGES_FILE") | gzip -c > "$ARCHIVE_PATH"

log "Writing checksum..."
(
  cd "$OUTPUT_DIR"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$OUTPUT_NAME"
  else
    shasum -a 256 "$OUTPUT_NAME"
  fi
) > "$CHECKSUM_FILE"
chmod 644 "$CHECKSUM_FILE"

log "Export complete."
ls -lh "$ARCHIVE_PATH" "$CHECKSUM_FILE" "$IMAGES_FILE" "$ARCHIVE_IMAGES_FILE" "$SERVICES_FILE"
