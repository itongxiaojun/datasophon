# DataSophon 编译与部署（CI/CD 资产）

本目录存放把 DataSophon 从「源码」交付到「192.168.100.103 上可访问的 Master」所需的
Jenkins 任务、部署脚本与工具链准备脚本。整体按
《从编译到部署的方法论》（`itongxiaojun/alldata-deploy: docs/编译到部署方法论.md`）组织：
**编译交给 Jenkins、依赖本地化到 Nexus、每阶段硬断言、产物与指纹可追溯、编译与部署解耦**。

## 1. 阶段模型（对应方法论 S0–S8）

| 阶段 | 方法论原则 | 本仓库实现 | 断言 |
|---|---|---|---|
| S1 取源码 | P4 只取必需源码 | Jenkins `S1`：`git clone --filter=blob:none --depth 1` + 非 cone sparse（`/pom.xml /style /conf /bin` + 8 个模块目录） | 父 pom、8 个模块、`style/checkstyle.xml` 存在 |
| S2 配置归一 | P3 依赖本地化 | Jenkins `S2`：生成 `maven-settings.xml`（mirror → Nexus `maven-public`，`<server id="nexus">` 带凭据）；npm → Nexus `npm-group`（内含 npmmirror/huawei/tencent 代理）或直连 npmmirror | Nexus `maven-public` 返回 200 |
| S3 编译 | P2 编译交给 Jenkins | Jenkins `S3`：`docker run maven:3.9-eclipse-temurin-21`，挂载源码、`/opt/ci-cache/m2`、Go、npm 缓存 | 模块 jar ≥ 8、`datasophon-ui-v2/dist/index.html` 存在、assembly tar.gz > 100MB |
| S4 发布 | 产物可追溯 | Jenkins `S4`：`mvn deploy` → Nexus `maven-snapshots`；tar.gz/sha256/`BUILD_INFO.txt` → Nexus `raw` | 上传 HTTP 2xx、Nexus search 能查回资产 |
| S5 归档 | P8 可断言 | Jenkins `S5`：产物复制到 workspace 并 `archiveArtifacts` | 归档目录非空 |
| 部署 | P2 编译与部署解耦 | 主机侧 `scripts/ddh-release.sh`：触发构建 → 轮询 → 校验 sha256 → `ds-deploy.sh` 解包重启 → 冒烟 | UI 200、gRPC 18081 监听、登录 200 |

## 2. 文件清单

| 文件 | 用途 |
|---|---|
| `jenkins/datasophon-build.xml` | Jenkins Pipeline 任务定义（`http://192.168.100.103:8089/job/datasophon-build/`）。可用 `POST /createItem?name=datasophon-build` 导入 |
| `scripts/ddh-release.sh` | 主机侧一键发布：提交构建（带 `FINGERPRINT`）→ 等待 → 失败打印 console 尾部 → 校验 sha256 → 部署 → 冒烟 |
| `scripts/ds-deploy.sh` | 解包 assembly tar.gz 到部署目录（保留 `conf/api.local.properties`）并重启 Master |
| `scripts/setup-ci-tools.sh` | 准备无外网/镜像拉取慢时的构建工具链（Maven、Go、m2/gopath 硬链接缓存） |
| `../terraform/` | Terraform 编排：S0 环境断言 → S1 脚本同步 → S2 提交构建并校验产物 → S3 部署 + 冒烟，一条 `terraform apply` 交付 |

## 3. 任务参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `FINGERPRINT` | `manual` | 构建指纹，写入 `BUILD_INFO.txt`，用于回滚追溯 |
| `SOURCE_URL` | `https://github.com/itongxiaojun/datasophon.git` | 源码仓库 |
| `SOURCE_REF` | `main` | 分支 / tag / commit |
| `CI_HOME` | `/opt/ci-cache/datasophon` | 构建目录（Jenkins 容器与宿主同路径） |
| `NPM_REGISTRY` | `https://registry.npmmirror.com` | 前端源；改成 `http://192.168.100.103:8081/repository/npm-group/` 可完全走 Nexus（元数据代理较慢） |
| `NEXUS_USER` / `NEXUS_PASS` | `admin` / `admin123` | Nexus 凭据 |
| `FORCE_REBUILD` | `false` | 为 `true` 时先删 `node_modules` 再构建 |

## 4. 用法

```bash
# 一键：编译 + 部署 + 冒烟（在 192.168.100.103 上）
/home/fireflyer/ddh/ddh-release.sh main 0350419c

# 只编译：Jenkins UI 或
curl -u admin:<token> -X POST \
  "http://192.168.100.103:8089/job/datasophon-build/buildWithParameters?SOURCE_REF=main&FINGERPRINT=manual"
```

产物位置：

- 主机：`/opt/ci-cache/datasophon/artifacts/datasophon-3.0-SNAPSHOT-<stamp>-<rev>.tar.gz`（含 `.sha256`、`BUILD_INFO.txt`）
- Nexus：`maven-snapshots/com/datasophon/**` 与 `raw/datasophon/3.0-SNAPSHOT/**`
- 部署目录：`/home/fireflyer/ddh/datasophon-manager-3.0-SNAPSHOT`

## 5. 运行期配置

部署目录下 `conf/api.local.properties` 覆盖 `conf/api.properties`（**优先级高于命令行 `-Dserver.port`**）：

```properties
server.port=8084            # 8080 已被宿主其它服务占用
mysql.password=localmysql
nexus.ip=10.205.52.1        # 宿主 nginx 代理（/v2 → Nexus docker 8083，其余 → 8081）
nexus.port=18085
nexus.password=admin123
```

启动：`conf/..` 无变化时可直接 `bin/datasophon-api.sh start|stop|restart`。

## 6. 已知坑（均已在本流程中处理）

1. **npm 直连 npmjs 仅 ~34 KB/s**：默认改走 npmmirror；Nexus `npm-group` 代理元数据约 22 s/包，首次构建慎用。
2. **Go 构建报 `error obtaining VCS status`**：容器内 `/src` 属主与进程 uid 不一致，需 `GOFLAGS=-buildvcs=false`。
3. **`altDeploymentRepository` 格式**：Maven 3 的 deploy 插件为 `id::url`，写成 `id::default::url` 会报
   `Cannot access default:http://...`。
4. **Go 不在非登录 shell PATH**：`datasophon-cli-go` 用 exec 插件调 `go build`，必须显式注入 `PATH=/usr/local/go/bin:...`。
5. **端口 8080 被占用**：Master 改 8084；改端口必须改 `conf/api.local.properties`。
6. **首次经 Nexus 拉依赖较慢**：`-Dmaven.legacyLocalRepo=true` 复用本地缓存，避免按 repo id 重下。

## 7. 回滚

产物不可变 + 指纹可追溯：用旧 `BUILD_INFO.txt` 里的 tar.gz 重新执行
`DEPLOY_DIR=... ds-deploy.sh <旧 tar.gz>` 即可回退；Nexus `raw/datasophon/3.0-SNAPSHOT/` 保留历史构建包与 sha256。
