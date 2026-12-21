#!/system/bin/sh
# Run from the SukiSU/KernelSU module action button (or manually as root)
# to check/start the root Shizuku server and print recent logs.
MODDIR=${0%/*}
[ -f "$MODDIR/service.sh" ] || MODDIR=/data/adb/modules/shizuku-autostart
LOG=/data/local/tmp/shizuku-autostart.log
echo "Shizuku 自动启动: 检查并启动 Shizuku root 服务..."
sh "$MODDIR/service.sh"
rc=$?
echo "---- $LOG (tail) ----"
tail -n 12 "$LOG" 2>/dev/null
if [ $rc -ne 0 ]; then
  echo "service.sh exited with $rc"
fi
exit $rc
