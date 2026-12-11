#!/usr/bin/env bash
# DataSophon Master 部署：解包 assembly tar.gz 到 DEPLOY_DIR，保留本地配置并重启
# tar 结构: datasophon-3.0-SNAPSHOT/datasophon-manager-3.0-SNAPSHOT/...
set -euo pipefail
TARBALL="${1:?usage: ds-deploy.sh <datasophon-3.0-SNAPSHOT.tar.gz>}"
DEPLOY_DIR="${DEPLOY_DIR:-/home/fireflyer/ddh/datasophon-manager-3.0-SNAPSHOT}"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-21-openjdk-amd64}"
export OTEL_JAVAAGENT_ENABLED=false
log(){ echo "[$(date "+%F %T")] $*"; }

test -f "$TARBALL" || { echo "tarball not found: $TARBALL"; exit 2; }
log "deploy $(basename "$TARBALL") -> $DEPLOY_DIR"

if [ -x "$DEPLOY_DIR/bin/datasophon-api.sh" ]; then
  log "stopping master ..."
  "$DEPLOY_DIR/bin/datasophon-api.sh" stop >/dev/null 2>&1 || true
  for i in $(seq 1 20); do pgrep -f "datasophon-manager" >/dev/null 2>&1 || break; sleep 1; done
fi

KEEP=$(mktemp -d)
[ -f "$DEPLOY_DIR/conf/api.local.properties" ] && cp "$DEPLOY_DIR/conf/api.local.properties" "$KEEP/"

STAGE=$(mktemp -d)
tar -xzf "$TARBALL" -C "$STAGE"
# 定位 manager 目录（assembly 带一层 datasophon-3.0-SNAPSHOT 基目录）
NEW=$(find "$STAGE" -mindepth 1 -maxdepth 3 -type d -name 'datasophon-manager-*' | head -1)
if [ -z "${NEW:-}" ]; then
  NEW=$(find "$STAGE" -mindepth 1 -maxdepth 1 -type d | head -1)
fi
[ -n "${NEW:-}" ] || { echo "FATAL: empty tarball layout"; exit 3; }
log "unpacked manager: $(basename "$NEW")"

mkdir -p "$DEPLOY_DIR"
if command -v rsync >/dev/null 2>&1; then
  rsync -a --delete "$NEW"/ "$DEPLOY_DIR"/
else
  find "$DEPLOY_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  cp -a "$NEW"/. "$DEPLOY_DIR"/
fi
[ -f "$KEEP/api.local.properties" ] && cp "$KEEP/api.local.properties" "$DEPLOY_DIR/conf/api.local.properties"

log "starting master ..."
"$DEPLOY_DIR/bin/datasophon-api.sh" start

PORT=$(grep -E "^server\.port=" "$DEPLOY_DIR/conf/api.local.properties" 2>/dev/null | cut -d= -f2 | tr -d " " || true)
PORT=${PORT:-8080}
for i in $(seq 1 60); do
  code=$(curl -s -o /dev/null -m 3 -w "%{http_code}" "http://127.0.0.1:${PORT}/ddh/" || true)
  if [ "$code" = "200" ]; then log "master ready: http://127.0.0.1:${PORT}/ddh/"; exit 0; fi
  sleep 2
done
log "WARN: master not ready after 120s; tail $DEPLOY_DIR/logs/api-$(hostname).out"
exit 4
