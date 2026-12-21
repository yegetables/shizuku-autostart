# Shizuku 自动启动

在 root 会话可用时自动以 root 身份启动 Shizuku，并在检测到 adb 模式（uid 2000）的 Shizuku 时将其替换为 root 模式（uid 0）。

适用于 SukiSU-Nova / KernelSU 等会在 root 会话或软重启时执行模块 `service.sh` 的管理器；需要 Shizuku 13.6.0 或更新版本（arm64）。

## 功能

- root 会话就绪后自动以 root 身份启动 Shizuku，无需手动点击“启动”。
- 已有 adb 模式的 `shizuku_server` 时，等待 `DELAY` 秒后以 root 身份替换旧进程，并校验新进程 uid 为 0。
- 已经是当前会话的 root 模式（uid 0）时幂等跳过，不重复重启服务；软重启后遗留的陈旧 `shizuku_server`（进程存活但 binder 已失效）会自动重启。
- 完整重启后尚未获取 root 时不运行，不影响通过无线调试使用 adb 模式 Shizuku。
- 多次调用/并发调用通过内核 `flock` 串行执行，执行中被软重启打断后也能在后续调用中自动收敛。
- 模块卡片提供「执行」按钮（`action.sh`）：可手动触发检查/启动 root Shizuku 服务，并输出最近日志。

## 工作原理

1. 等待 `sys.boot_completed=1`，并通过 `pm path moe.shizuku.privileged.api` 定位 Shizuku APK。
2. 读取 `shizuku_server` 进程的 `/proc/<pid>/status`：
   - 无进程：以 root 身份启动；
   - uid 为 0：当前会话的新进程跳过；若启动时间早于当前 zygote（软重启遗留的陈旧进程）则重启；
   - uid 非 0：等待 `DELAY` 秒后再次检查，仍非 0 则执行 `<apk目录>/lib/arm64/libshizuku.so --apk=<apk>` 以 root 身份替换，并校验新进程 uid 为 0（失败会退避重试，最多 5 次）。
3. 使用 `busybox flock` 文件锁串行执行（进程退出或被终止时锁自动释放）；启动 `shizuku_server` 前关闭继承的锁 fd，避免常驻进程持锁。日志写入 `/data/local/tmp/shizuku-autostart.log`。

## 要求

- Android 设备已安装 Shizuku（包名 `moe.shizuku.privileged.api`，13.6.0+，arm64）。
- root 管理器（如 SukiSU-Nova、KernelSU）已在超级用户列表中允许 Shizuku，并在 root 会话/软重启时执行模块 `service.sh`。

## 安装

1. 从 [Releases](https://github.com/yegetables/shizuku-autostart/releases) 下载 `shizuku-autostart-v<version>.zip`。
2. 在 root 管理器的模块页刷入并重启（或软重启）使模块生效。
3. 确认 root 管理器的超级用户列表中已允许 Shizuku。

## 配置（可选）

创建 `/data/adb/shizuku-autostart.conf`：

```sh
DELAY=3   # 检测到非 root 的 shizuku_server 后等待多少秒再替换（默认 3）
SETTLE=3  # 等待 sys.boot_completed=1 连续稳定的秒数（默认 3）
```

## 日志与排查

日志文件：`/data/local/tmp/shizuku-autostart.log`

- `started root shizuku_server pid=... uid=0`：启动/替换成功。
- `already root uid=0; skip`：已是 root 模式，无需处理。
- `stale after soft reboot; restarting root server`：检测到软重启前遗留的失效 server，正在重启。
- `not ready`：未能定位 Shizuku APK，确认 Shizuku 已安装。
- `starter not found`：确认 Shizuku 版本为 13.6.0+ 且设备为 arm64。
- `failed to start root shizuku_server after 5 attempts`：确认 root 管理器已允许 Shizuku 获取 root，并查看日志中的 uid。

## 开发与发布

- 版本号由 `module/module.prop` 中的 `version` 与 `versionCode` 决定，`versionCode` 必须递增。
- 推送 `v*` 标签会触发 GitHub Actions，校验模块并发布不可变 Release，资产名为 `shizuku-autostart-v<version>.zip`，并自动附带 `update.json` 供模块检查更新（`updateJson` 指向最新 Release 的该资产）。
- KernelSU Modules 商店元数据见 `module.yaml`。

## 许可证

[MIT](LICENSE)
