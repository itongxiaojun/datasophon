###############################################################################
# DataSophon 从编译到部署 —— Terraform 编排（对应《从编译到部署的方法论》）
#
# 设计原则（与 alldata-deploy 方法论一致）：
#   P2 编译与部署解耦：Terraform 不直接跑 mvn，只「提交构建 + 等结果 + 校验产物」
#   P3 依赖本地化：全部依赖与产物经 Nexus（由流水线与脚本内部保证）
#   P8 每阶段可断言：S0 环境 / S1 脚本同步 / S2 编译发布 / S3 部署冒烟
#
# 只使用内置 terraform_data，不依赖任何 provider，内网可离线 init/plan。
###############################################################################

locals {
  ssh_opts = "-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new"
  ssh      = "ssh ${local.ssh_opts} ${var.ssh_host}"
  scp      = "scp -q ${local.ssh_opts}"

  scripts_dir = "${path.module}/../ci/scripts"
  scripts_hash = md5(join("", [
    for f in sort(fileset(local.scripts_dir, "*.sh")) : filemd5("${local.scripts_dir}/${f}")
  ]))

  # 留空表示 auto：由流水线取 CI 源码 HEAD 作为 FINGERPRINT
  revision  = var.source_revision == "" ? "auto" : var.source_revision
  host_only = element(split("@", var.ssh_host), length(split("@", var.ssh_host)) - 1)
}

###############################################################################
# S0 环境断言：目标机 docker/java 可用，Nexus 与 Jenkins 可达
###############################################################################
resource "terraform_data" "preflight" {
  triggers_replace = {
    ssh_host   = var.ssh_host
    remote_dir = var.remote_dir
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      ${local.ssh} bash -s <<'REMOTE'
      set -euo pipefail
      echo "[S0] host=$(hostname)"
      command -v docker >/dev/null 2>&1 || { echo "FATAL: docker 不存在"; exit 1; }
      docker info >/dev/null 2>&1 || { echo "FATAL: docker daemon 不可用"; exit 1; }
      command -v java >/dev/null 2>&1 || { echo "FATAL: java 不存在"; exit 1; }
      command -v curl >/dev/null 2>&1 || { echo "FATAL: curl 不存在"; exit 1; }
      curl -sf -m 8 ${var.nexus_url}/service/rest/v1/status >/dev/null || { echo "FATAL: Nexus 不可达"; exit 1; }
      curl -sf -m 8 ${var.jenkins_url}/api/json >/dev/null || { echo "FATAL: Jenkins 不可达"; exit 1; }
      mkdir -p ${var.remote_dir}/releases
      echo "[S0] ok: docker / java / nexus / jenkins"
      REMOTE
    EOT
  }
}

###############################################################################
# S1 发布脚本同步：把 ci/scripts 下的脚本推到目标机（内容变化才重跑）
###############################################################################
resource "terraform_data" "scripts" {
  triggers_replace = {
    scripts    = local.scripts_hash
    remote_dir = var.remote_dir
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      ${local.scp} ${local.scripts_dir}/ddh-release.sh ${local.scripts_dir}/ds-deploy.sh ${var.ssh_host}:${var.remote_dir}/
      ${local.ssh} "chmod +x ${var.remote_dir}/ddh-release.sh ${var.remote_dir}/ds-deploy.sh"
      echo "[S1] 发布脚本已同步: ci/scripts (${local.scripts_hash})"
    EOT
  }

  depends_on = [terraform_data.preflight]
}

###############################################################################
# S2 编译 + 发布 Nexus：提交 Jenkins 构建，轮询到结束，校验 sha256
#    失败时由 ddh-release.sh 直接打印 console 尾部 80 行
###############################################################################
resource "terraform_data" "build" {
  triggers_replace = {
    ref      = var.source_ref
    revision = local.revision
    rebuild  = var.force_rebuild ? "force" : "no"
    scripts  = local.scripts_hash
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      echo "[S2] 提交构建: ref=${var.source_ref} revision=${local.revision} force_rebuild=${var.force_rebuild}"
      ${local.ssh} "cd ${var.remote_dir} && BUILD_ONLY=1 ./ddh-release.sh ${var.source_ref} ${local.revision}"
    EOT
  }

  depends_on = [terraform_data.scripts]
}

###############################################################################
# S3 部署 + S4 冒烟：解包 CI 产物 → 重启 Master → 验 UI/ gRPC / 登录
###############################################################################
resource "terraform_data" "deploy" {
  triggers_replace = {
    build      = terraform_data.build.id
    deploy_dir = var.deploy_dir
    ui_port    = tostring(var.ui_port)
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      echo "[S3] 部署最近一次成功构建 -> ${var.deploy_dir}"
      ${local.ssh} "cd ${var.remote_dir} && ATTACH=1 ./ddh-release.sh ${var.source_ref} ${local.revision}"
      echo "[S4] 冒烟通过（UI ${var.ui_port} / gRPC 18081 / admin 登录）"
    EOT
  }

  depends_on = [terraform_data.build]
}
