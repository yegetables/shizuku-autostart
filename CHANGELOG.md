# 更新日志

## v1.7

- 新增模块自动更新：`updateJson` 指向本仓库最新 Release 的 `update.json` 资产，由发布工作流按版本自动生成；管理器检查更新后可提示下载对应 Release 的模块 zip

## v1.6

- 修复软重启时旧调用持锁重试、新调用被锁挡住导致 Shizuku 未启动的问题
- 改用内核 flock 串行执行，进程被强杀时自动释放锁，不再依赖 pid 文件判断
- 启动前等待 `sys.boot_completed=1` 连续稳定，启动后要求 uid 0 连续校验通过（最多 5 次重试）
- 启动 Shizuku 时关闭继承的锁文件描述符，避免常驻的 shizuku_server 持锁阻塞后续调用
- 启动前从 zygote/adbd 进程补齐 Android 运行时环境变量，修复 late-load 阶段 app_process 启动后立即退出的问题
- 软重启后检测并重启早于当前 zygote 的旧 shizuku_server（进程存活但 binder 已失效）
- 新增 `action.sh`：模块卡片「执行」按钮可手动触发检查/启动 root Shizuku 服务并输出最近日志
- 启动重试时重新采样 Android 运行时环境，并无法校验 zygote 时按陈旧 server 处理，提升执行中软重启/反复调用的收敛性

## v1.5

- 自动以 root 身份启动 Shizuku，支持将 adb 模式（uid 2000）的 Shizuku 替换为 root 模式（uid 0）
- 已是 root 模式时幂等跳过；启动失败自动重试并校验 uid
- 仅在 root 会话生效，完整重启后的无 root 状态不运行
- 日志写入 `/data/local/tmp/shizuku-autostart.log`
