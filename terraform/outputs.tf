output "ui_url" {
  description = "部署后的 Master 管理界面"
  value       = "http://${local.host_only}:${var.ui_port}/ddh/"
}

output "jenkins_job_url" {
  description = "编译流水线任务"
  value       = "${var.jenkins_url}/job/${var.job_name}/"
}

output "deploy_dir" {
  description = "目标机上的 Master 部署目录"
  value       = var.deploy_dir
}

output "release_records" {
  description = "发布记录目录（每次构建的 BUILD_INFO / sha256 / RELEASE.txt）"
  value       = "${var.remote_dir}/releases"
}

output "target" {
  description = "目标服务器"
  value       = var.ssh_host
}
