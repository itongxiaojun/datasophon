#!/bin/bash
# 准备 Jenkins 无 Docker 构建工具链到 /opt/ci-cache/tools
set -euo pipefail

mkdir -p /opt/ci-cache/tools

# 1) Maven：复用 wrapper 缓存里的 3.8.4
SRC=$(ls -d /home/fireflyer/.m2/wrapper/dists/apache-maven-3.8.4-bin/*/apache-maven-3.8.4 2>/dev/null | head -1 || true)
if [ -n "${SRC:-}" ] && [ ! -x /opt/ci-cache/tools/maven/bin/mvn ]; then
  cp -a "$SRC" /opt/ci-cache/tools/maven
fi
if [ -x /opt/ci-cache/tools/maven/bin/mvn ]; then
  echo "maven ok: $(/opt/ci-cache/tools/maven/bin/mvn -v 2>/dev/null | head -1)"
else
  echo "maven missing"
fi

# 2) Go 1.22（cli-go 模块要求 go>=1.21）
if [ ! -x /opt/ci-cache/tools/go/bin/go ]; then
  if [ ! -f /opt/ci-cache/tools/go1.22.12.tar.gz ]; then
    curl -sSL --retry 3 -o /opt/ci-cache/tools/go1.22.12.tgz.tmp \
      https://mirrors.aliyun.com/golang/go1.22.12.linux-amd64.tar.gz
    mv /opt/ci-cache/tools/go1.22.12.tgz.tmp /opt/ci-cache/tools/go1.22.12.tar.gz
  fi
  mkdir -p /opt/ci-cache/tools/go-extract
  tar -xzf /opt/ci-cache/tools/go1.22.12.tar.gz -C /opt/ci-cache/tools/go-extract
  mv /opt/ci-cache/tools/go-extract/go /opt/ci-cache/tools/go
  rm -rf /opt/ci-cache/tools/go-extract
fi
/opt/ci-cache/tools/go/bin/go version || echo "go missing"

# 3) Maven 本地仓库：用硬链接从 ~/.m2 复制，避免重复下载（同一文件系统，秒级完成）
if [ ! -d /opt/ci-cache/m2/repository ]; then
  mkdir -p /opt/ci-cache/m2
  cp -al /home/fireflyer/.m2/repository /opt/ci-cache/m2/repository 2>/dev/null || \
    cp -a /home/fireflyer/.m2/repository /opt/ci-cache/m2/repository
fi
du -sh /opt/ci-cache/m2/repository

# 4) Go module 缓存同样硬链接
if [ ! -d /opt/ci-cache/gopath/pkg/mod ]; then
  mkdir -p /opt/ci-cache/gopath/pkg
  cp -al /home/fireflyer/go/pkg/mod /opt/ci-cache/gopath/pkg/mod 2>/dev/null || \
    cp -a /home/fireflyer/go/pkg/mod /opt/ci-cache/gopath/pkg/mod
fi
du -sh /opt/ci-cache/gopath/pkg/mod
echo "SETUP_DONE"
