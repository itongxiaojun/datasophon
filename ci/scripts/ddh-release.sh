#!/usr/bin/env bash
# DataSophon 从编译到部署的编排脚本（对应《从编译到部署的方法论》：
# 65-jenkins-build = 提交构建 + 轮询 + 失败打印日志；90-verify = 链路探针）
#
# 用法: ddh-release.sh [SOURCE_REF] [FINGERPRINT]
#   SOURCE_REF   分支/tag/commit，默认 main
#   FINGERPRINT  构建指纹，默认取 CI 源码 HEAD
set -euo pipefail

JENKINS_URL="${JENKINS_URL:-http://192.168.100.103:8089}"
JOB="${JOB:-datasophon-build}"
J_USER="${JENKINS_USER:-admin}"
J_PASS="${JENKINS_PASS:-Sz2sDNDHthUFZFym}"

CI_HOME="${CI_HOME:-/opt/ci-cache/datasophon}"
DEPLOY_DIR="${DEPLOY_DIR:-/home/fireflyer/ddh/datasophon-manager-3.0-SNAPSHOT}"
RELEASES="${RELEASES:-/home/fireflyer/ddh/releases}"
REF="${1:-main}"
# ATTACH=1 时不触发新构建，直接使用最近一次成功构建的产物（回滚/重部署场景）
ATTACH="${ATTACH:-0}"
FINGERPRINT="${2:-$(git -C "$CI_HOME/src" rev-parse --short HEAD 2>/dev/null || date +%Y%m%d%H%M%S)}"

log() { echo "[$(date '+%F %T')] $*"; }
die() { echo "[$(date '+%F %T')] FATAL: $*" >&2; exit 1; }

JAR=$(mktemp)
trap 'rm -f "$JAR"' EXIT

crumb() {
  curl -s -m 10 -b "$JAR" -c "$JAR" "$JENKINS_URL/crumbIssuer/api/json" \
    | sed -n 's/.*"crumb":"\([^"]*\)".*/\1/p'
}

# S0 断言：Jenkins 可达 + 登录成功
curl -sf -m 10 -o /dev/null "$JENKINS_URL/api/json" || die "jenkins unreachable: $JENKINS_URL"
C=$(crumb)
curl -s -m 10 -o /dev/null -b "$JAR" -c "$JAR" -H "Jenkins-Crumb: $C" \
  --data-urlencode "j_username=$J_USER" --data-urlencode "j_password=$J_PASS" --data-urlencode 'from=/' \
  "$JENKINS_URL/j_spring_security_check"
C=$(crumb)
who=$(curl -s -m 10 -b "$JAR" "$JENKINS_URL/whoAmI/api/json" | sed -n 's/.*"name":"\([^"]*\)".*/\1/p')
[ "$who" = "$J_USER" ] || die "jenkins login failed (who=$who)"
log "jenkins ok (user=$who)"

# S1 提交构建（带 FINGERPRINT，便于追溯）
PREV=$(curl -s -m 10 -b "$JAR" "$JENKINS_URL/job/$JOB/api/json?tree=lastBuild%5Bnumber%5D" \
  | sed -n 's/.*"number":\([0-9][0-9]*\).*/\1/p')
PREV=${PREV:-0}

if [ "$ATTACH" = "1" ]; then
  log "ATTACH=1: 复用最近一次构建（不触发新构建）"
  json=$(curl -s -m 10 -b "$JAR" "$JENKINS_URL/job/$JOB/api/json?tree=lastBuild%5Bnumber,building,result%5D")
  num=$(echo "$json" | sed -n 's/.*"number":\([0-9][0-9]*\).*/\1/p')
  result=$(echo "$json" | sed -n 's/.*"result":"\([A-Z]*\)".*/\1/p')
  [ "$result" = "SUCCESS" ] || die "last build #$num is not SUCCESS ($result)"
  log "attach build #$num"
fi
if [ "$ATTACH" != "1" ]; then
  # CI 工作区里的 .git 会被容器内 git 插件写脏（root 属主），构建前修正以免 checkout 失败
sudo -n chown -R "$(id -u):$(id -g)" "$CI_HOME/src/.git" 2>/dev/null || true
log "trigger $JOB (prev=#$PREV ref=$REF fingerprint=$FINGERPRINT)"
  curl -s -m 15 -o /dev/null -b "$JAR" -c "$JAR" -H "Jenkins-Crumb: $C" -X POST \
    "$JENKINS_URL/job/$JOB/buildWithParameters?SOURCE_REF=$(printf %s "$REF" | sed 's/ /%20/g')&FINGERPRINT=$FINGERPRINT"
fi

# S2 等待构建结束（轮询到 number 前进且 !building）
if [ "$ATTACH" != "1" ]; then
log "waiting for build ..."
while :; do
  sleep 15
  json=$(curl -s -m 10 -b "$JAR" "$JENKINS_URL/job/$JOB/api/json?tree=lastBuild%5Bnumber,building,result%5D")
  num=$(echo "$json" | sed -n 's/.*"number":\([0-9][0-9]*\).*/\1/p')
  num=${num:-0}
  [ "$num" -ge "$PREV" ] || continue
  if [ "$num" -gt "$PREV" ] && ! echo "$json" | grep -q '"building":true'; then
    result=$(echo "$json" | sed -n 's/.*"result":"\([A-Z]*\)".*/\1/p')
    [ "$num" -gt "$PREV" ] && break
  fi
done

if [ "$result" != "SUCCESS" ]; then
  log "BUILD #$num FAILED ($result) — console tail:"
  curl -s -m 20 -b "$JAR" "$JENKINS_URL/job/$JOB/$num/consoleText" | tail -80
  exit 1
fi
log "build #$num SUCCESS"
fi

# S3 取产物 + 校验 sha256
BUILD_INFO="$CI_HOME/artifacts/BUILD_INFO.txt"
[ -f "$BUILD_INFO" ] || die "BUILD_INFO missing: $BUILD_INFO"
TARBALL=$(sed -n 's/^tarball=//p' "$BUILD_INFO")
SHA_EXPECT=$(sed -n 's/^sha256=//p' "$BUILD_INFO")
REV=$(sed -n 's/^revision=//p' "$BUILD_INFO")
ART="$CI_HOME/artifacts/$TARBALL"
[ -f "$ART" ] || die "artifact missing: $ART"
SHA_ACTUAL=$(sha256sum "$ART" | awk '{print $1}')
[ "$SHA_EXPECT" = "$SHA_ACTUAL" ] || die "sha256 mismatch: expect=$SHA_EXPECT actual=$SHA_ACTUAL"
log "artifact ok: $ART ($(du -h "$ART" | cut -f1), rev=$REV)"

mkdir -p "$RELEASES/$num"
echo "$ART" > "$RELEASES/$num/artifact.path"

# BUILD_ONLY=1：只编译/发布并校验产物，供 Terraform 的 build 阶段使用
if [ "${BUILD_ONLY:-0}" = "1" ]; then
  log "BUILD_ONLY: build #$num, artifact=$ART"
  exit 0
fi
cp "$BUILD_INFO" "$RELEASES/$num/" 2>/dev/null || true
echo "$SHA_ACTUAL" > "$RELEASES/$num/artifact.sha256"

# S4 部署（重启 Master，保留 conf/api.local.properties）
log "deploying to $DEPLOY_DIR ..."
DEPLOY_DIR="$DEPLOY_DIR" bash /home/fireflyer/ddh/ds-deploy.sh "$ART"

# S5 冒烟验证（不验"进程在跑"，验链路通）
PORT=$(grep -E '^server\.port=' "$DEPLOY_DIR/conf/api.local.properties" 2>/dev/null | cut -d= -f2 | tr -d ' ')
PORT=${PORT:-8080}

check_http() { # url expected label
  local url="$1" expect="$2" label="$3" code
  code=$(curl -s -o /dev/null -m 10 -w '%{http_code}' "$url" || true)
  if [ "$code" = "$expect" ]; then log "  [ OK ] $label -> HTTP $code"; else log "  [FAIL] $label -> HTTP $code (expect $expect)"; return 1; fi
}

fail=0
check_http "http://127.0.0.1:${PORT}/ddh/" 200 "UI /ddh/" || fail=1
# gRPC 端口可能在 Web 起来后 1-2 秒才 bind，轮询最多 60s
grpc_ok=0
for _ in $(seq 1 30); do
  SS_OUT=$(ss -lnt 2>/dev/null || true)
  if printf '%s\n' "$SS_OUT" | grep -q ':18081'; then grpc_ok=1; break; fi
  sleep 2
done
if [ "$grpc_ok" = "1" ]; then
  log "  [ OK ] gRPC 18081 listening"
else
  log "  [FAIL] gRPC 18081 not listening"; fail=1
fi

# 登录链路（admin 口令沿用库内账号）
LOGIN_CODE=$(curl -s -o /dev/null -m 10 -w '%{http_code}' -X POST "http://127.0.0.1:${PORT}/ddh/api/login" \
  --data-urlencode 'username=admin' --data-urlencode 'password=DJEutbydS@U%f7Jb' || true)
if [ "$LOGIN_CODE" = "200" ]; then log "  [ OK ] login admin -> HTTP 200"; else log "  [WARN] login admin -> HTTP $LOGIN_CODE（如口令已改可忽略此项）"; fi

if [ "$fail" -ne 0 ]; then
  log "SMOKE TEST FAILED — 查看 $DEPLOY_DIR/logs/api-\$(hostname).out"
  exit 1
fi

cat > "$RELEASES/$num/RELEASE.txt" <<EOF
build=$num
revision=$REV
tarball=$TARBALL
sha256=$SHA_ACTUAL
deployed_at=$(date -Iseconds)
url=http://192.168.100.103:${PORT}/ddh/
EOF
log "RELEASE OK -> build #$num, ui http://192.168.100.103:${PORT}/ddh/"
