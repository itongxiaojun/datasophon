variable "ssh_host" {
  description = "目标服务器（需已配置免密 SSH），格式 user@host"
  type        = string
  default     = "fireflyer@192.168.100.103"
}

variable "remote_dir" {
  description = "目标服务器上的发布工作目录（存放 ddh-release.sh / ds-deploy.sh、releases 记录）"
  type        = string
  default     = "/home/fireflyer/ddh"
}

variable "jenkins_url" {
  description = "Jenkins 地址"
  type        = string
  default     = "http://192.168.100.103:8089"
}

variable "nexus_url" {
  description = "Nexus 地址（S0 断言用）"
  type        = string
  default     = "http://192.168.100.103:8081"
}

variable "job_name" {
  description = "编译流水线任务名"
  type        = string
  default     = "datasophon-build"
}

variable "source_ref" {
  description = "源码分支 / tag"
  type        = string
  default     = "main"
}

variable "source_revision" {
  description = <<-EOT
    期望的 commit（写入 FINGERPRINT，参与 build 触发条件）。
    留空表示 "auto"：由流水线取 CI 源码 HEAD。
    注意：Terraform 不会在 plan 期解析远端 HEAD，想让「新提交自动重建」需显式传值，
    例如：terraform apply -var source_revision=$(git rev-parse --short HEAD)
  EOT
  type        = string
  default     = ""
}

variable "force_rebuild" {
  description = "为 true 时，即使 ref/revision 未变也强制重新编译"
  type        = bool
  default     = false
}

variable "ui_port" {
  description = "Master HTTP 端口（部署目录 conf/api.local.properties 中 server.port）"
  type        = number
  default     = 8084
}

variable "deploy_dir" {
  description = "Master 部署目录（解包目标）"
  type        = string
  default     = "/home/fireflyer/ddh/datasophon-manager-3.0-SNAPSHOT"
}
