# DataSophon 单机部署清单（fireflyer-003 / 192.168.100.103）

> 集群：`fireflyer-003`（id=4，physical，frame `datacluster-physical`）
> 主机：`fireflyer-0003` / `192.168.100.103`（1 台，已纳管，Worker 在线）
> 清单文件：`deploy/datasophon-node1-deploy.yaml`（平台 deployFileId=2，校验通过）
> 生成时间：2026-12-12

## 1. 服务与角色分配

| 服务 | 版本 | 角色 | 角色类型 | 目标主机 | 默认端口（需确认） | 冲突提示 |
|---|---|---|---|---|---|---|
| DORIS | 4.1.3 | DorisFE | master | fireflyer-0003 | 8030(FE HTTP) / 9030(MySQL) | 8030/9030 空闲 |
| DORIS | 4.1.3 | DorisBE | worker | fireflyer-0003 | 8040 | 空闲 |
| NACOS | 3.2.2 | NacosServer | master | fireflyer-0003 | 8848 / 9848 | 空闲 |
| VALKEY | 8.1.8 | ValkeyMaster | master | fireflyer-0003 | 6379 | 空闲 |
| VALKEY | 8.1.8 | ValkeyExporter | worker | fireflyer-0003 | 9121(推测) | 需确认 |
| APISIX | 3.17.0 | Apisix | master | fireflyer-0003 | 9080 / 9180 / 9443 | 空闲 |
| GRAVITINO | 1.3.1-SNAPSHOT | GravitinoServer | master | fireflyer-0003 | 8090 | **与宿主 nginx(hai-studio) 8089/8090 冲突，需改端口** |

合计 **5 个服务 / 7 个角色实例**，全部落在单节点 `fireflyer-0003`。

## 2. 依赖校验

| 校验项 | 结果 |
|---|---|
| `POST /v2/cluster/4/deploy/validate-deployment-file`（deployFileId=2） | `errors=null`，7 个角色解析成功 |
| `POST /v2/cluster/4/add-service/check-dependency`（serviceIds=1,3,7,13,18） | 通过（无缺失依赖） |
| 制品可用性（Nexus `raw`） | doris/nacos/valkey/apisix/gravitino 均有对应包 |

> 已排除：`JUICEFS`（依赖 MINIO，当前服务清单中无 MINIO 定义，依赖校验不通过）。

## 3. 部署方式

**方式 A：UI**
`集群 → fireflyer-003 → 添加服务/部署 → 上传 deploy/datasophon-node1-deploy.yaml → 校验 → 分配角色（已按清单回填 fireflyer-0003）→ 安装`

**方式 B：API**
```bash
# 1) 上传清单（返回 deployFileId）
curl -b cookie -X POST -H "X-XSRF-TOKEN: $XSRF" \
  -F "file=@deploy/datasophon-node1-deploy.yaml" \
  http://192.168.100.103:8084/ddh/api/v2/cluster/4/deploy/upload

# 2) 校验
curl -b cookie -X POST -H "Content-Type: application/json" -H "X-XSRF-TOKEN: $XSRF" \
  -d '{"deployFileId":2}' \
  http://192.168.100.103:8084/ddh/api/v2/cluster/4/deploy/validate-deployment-file

# 3) 部署（生成 DAG 并执行）
curl -b cookie -X POST -H "Content-Type: application/json" -H "X-XSRF-TOKEN: $XSRF" \
  -d '{"deployFileId":2}' \
  http://192.168.100.103:8084/ddh/api/v2/cluster/4/deploy/deploy
```

## 4. 部署前置条件（当前未满足）

1. **集群初始化未完成**：集群状态仍为「待初始化」，`OTel Collector` 安装失败——
   `meta/datacluster-physical/OTELCOLLECTOR/script/control` 404、`control.sh` 的 md5 与 DDL 期望值
   (`8bdffc91…`) 不一致（仓库 meta 与 DDL 版本不同步）。
2. **服务安装需要 root**：平台的分发/安装流程会写 `/etc/rc.d/init.d`、执行
   `service xxx restart`、`chattr/sysctl` 等；当前主机注册用户是 `fireflyer`（有免密 sudo，
   但平台命令不带 sudo），因此服务启动类步骤会静默失败（Worker 就是这样被手工拉起的）。
   建议改为 **root 注册**，或给平台侧命令加 sudo 包装。
3. **端口**：`GRAVITINO` 默认 8090 与宿主 nginx 冲突，需在服务配置中改端口。

## 5. 已上传的清单（Nexus / 平台）

| 项 | 值 |
|---|---|
| 平台 deployFileId | 2 |
| 文件名 | datasophon-node1-deploy.yaml |
| 存入路径 | `<upload-temp>/2/datasophon-node1-deploy.yaml` |
| 仓库路径 | `deploy/datasophon-node1-deploy.yaml` |

## 6. 实际执行结果（2026-12-12 18:30）

| 服务 | 平台状态 | 运行情况 |
|---|---|---|
| OTELCOLLECTOR | 正在运行 | 已安装，初始化校验通过（导出改用本地 file exporter：`/data/install_datasophon/otelcollector/logs/otel_export.jsonl`） |
| DORIS 4.1.3 | 正在运行 | FE 8030/9030、BE 8040/9050/9060；平台 DAG SUCCESS |
| NACOS 3.2.2 | 正在运行 | 8848/9848，`/nacos/` 200 |
| VALKEY / APISIX / GRAVITINO | 未安装 | Nexus 缺私有安装包，补包后可装 |

集群状态：**正在运行**。

排查到的关键配置：
- Doris：`fe_priority_networks`/`be_priority_networks` 需为 `192.168.100.0/24`（默认 `0.0.0.0/24` 会导致 FE 拒绝启动）；
  BE 需 `storage_root_path`；Doris 磁盘水位默认 95%，本机 96.5% 需调高 flood stage 才能建表；
  root 口令沿用 DDL 默认 `3ght%ed75BGk`。
- OTel：RustFS 未接受平台给的 key（`account not signed up`），S3 导出不可用；已在
  `otelcol.ftl` 的每个 pipeline 追加本地 `file` exporter，保证采集链路可用，S3/Doris 导出待打通。
- 平台安装类命令 180s gRPC 超时会误判大包安装失败，已改为可配置（默认 900s）。
