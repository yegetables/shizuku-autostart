# 更新日志

## v1.5

- 自动以 root 身份启动 Shizuku，支持将 adb 模式（uid 2000）的 Shizuku 替换为 root 模式（uid 0）
- 已是 root 模式时幂等跳过；启动失败自动重试并校验 uid
- 仅在 root 会话生效，完整重启后的无 root 状态不运行
- 日志写入 `/data/local/tmp/shizuku-autostart.log`
