# Terraform 编排：DataSophon 从编译到部署

把「提交 Jenkins 构建 → 校验产物 → 部署 Master → 冒烟」写成声明式状态机，一条命令交付。
方法论见 `itongxiaojun/alldata-deploy: docs/编译到部署方法论.md`，脚本实现见 [`../ci/`](../ci/README.md)。

## 1. 阶段与断言

| 资源 | 阶段 | 做什么 | 断言 |
|---|---|---|---|
| `terraform_data.preflight` | S0 环境 | SSH 到目标机检查工具链与服务可达性 | docker/java/curl 存在、docker daemon 可用、Nexus `/service/rest/v1/status` 与 Jenkins `/api/json` 均 200 |
| `terraform_data.scripts` | S1 同步 | 把 `ci/scripts/{ddh-release.sh,ds-deploy.sh}` 推到目标机并 `chmod +x` | 脚本内容哈希（`filemd5`）变化才重跑 |
| `terraform_data.build` | S2 编译 | 调用 `BUILD_ONLY=1 ddh-release.sh`：触发流水线 → 轮询 → 失败打印 console 尾部 → sha256 校验 | 构建结果 `SUCCESS`、产物 sha256 与 `BUILD_INFO.txt` 一致 |
| `terraform_data.deploy` | S3/S4 部署+冒烟 | 调用 `ATTACH=1 ddh-release.sh`：解包 → 重启 Master → 冒烟 | UI `/ddh/` 200、gRPC `18081` 监听、`admin` 登录 200 |

Terraform **不直接执行 Maven/npm**：编译发生在 Jenkins 的容器化流水线里（P2），
依赖与产物全部经 Nexus（P3），Terraform 只负责「提交 + 等待 + 校验 + 部署」。

## 2. 前置条件

- Terraform ≥ 1.4（只用内置 `terraform_data`，**无需下载任何 provider**，内网可离线 `init`）
- 本机到目标机已配置免密 SSH（`ssh fireflyer@192.168.100.103 true` 可直接通过）
- 目标机上已存在 `ci/scripts` 所依赖的两个服务：Jenkins（8089）与 Nexus（8081）
- Jenkins 任务 `datasophon-build` 已存在（可由 `ci/jenkins/datasophon-build.xml` 导入）

## 3. 用法

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # 按需改 ssh_host / ui_port

terraform init            # 无 provider，秒级完成
terraform plan            # 查看将执行哪些阶段
terraform apply           # 编译 + 发布 + 部署 + 冒烟

# 指定提交（推荐，便于追溯与「新提交才重建」）
terraform apply -var source_revision=$(git rev-parse --short HEAD)

# 强制重编（ref/revision 未变时）
terraform apply -var force_rebuild=true

# 只做部署（复用最近一次成功构建，适合回滚/重部署）
terraform apply -target=terraform_data.deploy
```

`apply` 结束输出：

```
ui_url          = "http://192.168.100.103:8084/ddh/"
jenkins_job_url = "http://192.168.100.103:8089/job/datasophon-build/"
release_records = "/home/fireflyer/ddh/releases"
```

## 4. 幂等性（方法论 S8）

- `terraform plan` 在参数未变时必须 **No changes**：所有资源都用 `triggers_replace` 记录
  输入（ref、revision、脚本哈希、构建 id、端口），没有「每次都变」的字段。
- `build` 只在 `ref` / `revision` / `force_rebuild` / 脚本哈希变化时重跑；
  `deploy` 级联在 `build.id` 变化时重跑。
- 真正的幂等由被调脚本保证：`ds-deploy.sh` 保留 `conf/api.local.properties`、
  停旧进程再启动；重复执行结果一致。

## 5. 回滚

产物不可变（Nexus `raw/datasophon/3.0-SNAPSHOT/` + `maven-snapshots/`），
每次发布在 `releases/<build>/` 留下 `BUILD_INFO.txt` / `artifact.sha256` / `RELEASE.txt`：

```bash
# 用历史产物回滚（不重新编译）
ssh fireflyer@192.168.100.103 \
  'DEPLOY_DIR=/home/fireflyer/ddh/datasophon-manager-3.0-SNAPSHOT \
   bash /home/fireflyer/ddh/ds-deploy.sh <旧 tar.gz 路径>'
```

## 6. 变量

| 变量 | 默认 | 说明 |
|---|---|---|
| `ssh_host` | `fireflyer@192.168.100.103` | 目标机（需免密） |
| `remote_dir` | `/home/fireflyer/ddh` | 目标机发布工作目录 |
| `jenkins_url` / `nexus_url` | `:8089` / `:8081` | S0 断言的地址 |
| `job_name` | `datasophon-build` | 流水线任务名 |
| `source_ref` | `main` | 分支 / tag |
| `source_revision` | `""`(auto) | 期望 commit；显式传入才能「新提交自动重建」 |
| `force_rebuild` | `false` | 强制重编 |
| `ui_port` | `8084` | Master HTTP 端口 |
| `deploy_dir` | `/home/fireflyer/ddh/datasophon-manager-3.0-SNAPSHOT` | 解包目标 |

## 7. 文件

```
terraform/
├── versions.tf              # required_version >= 1.4，无 provider
├── variables.tf
├── main.tf                  # S0/S1/S2/S3 四个 terraform_data 阶段
├── outputs.tf
├── terraform.tfvars.example
└── README.md                # 本文件
```
