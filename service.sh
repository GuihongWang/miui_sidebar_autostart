#!/system/bin/sh
#
# MIUI Sidebar AutoStart - KernelSU / Magisk late_start service
# 开机自动恢复 MIUI「全局侧边栏」(小白条)
#
# 根因(实测，两个服务缺一不可)：
#   1) com.miui.dock.DockMonitorService 不会自启 -> DockAssistantView
#      窗口永远建不出来 -> 侧边栏"失效"，必须手动开关一次才救活。
#   2) com.miui.gamebooster.service.VideoToolBoxService 也不自启 ->
#      视频应用里场景识别失效，侧边栏停在普通面板(DockAssistantView)，
#      不会切换到影片场景面板(VtbAssistantView)。
#      (该服务本应由 Application.initRemoteProcessOnIdle 拉起，实测未生效)
#
# 本脚本做的事：
#   1. 等待开机完成
#   2. 确保 Settings.Global.dock_switch_status = 1
#   3. am startservice 拉起 DockMonitorService，校验侧边栏窗口
#   4. am startservice 拉起 VideoToolBoxService，校验服务在运行
#   5. (可选)创建 keepalive 文件则进入持续守护模式
#

MODDIR=${0%/*}
LOG="$MODDIR/boot.log"

PKG=com.miui.securitycenter
SVC="$PKG/com.miui.dock.DockMonitorService"
VTB_SVC="$PKG/com.miui.gamebooster.service.VideoToolBoxService"
KEY=dock_switch_status

export PATH=/system/bin:/system/xbin:/vendor/bin

BOOT_WAIT=120     # 最多等待开机完成 120 秒
READY_WAIT=60     # 最多等待 pm/settings 就绪 60 秒
RETRY=12          # 侧边栏窗口未出现时的重试次数
INTERVAL=5        # 重试间隔(秒)

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }

# 日志轮转，避免无限增长
if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 131072 ]; then
    mv -f "$LOG" "$LOG.old"
fi

# 判断侧边栏窗口是否已存在
# 注意：窗口名随场景变化，不能只认 DockAssistantView：
#   DockAssistantView(普通) / VtbAssistantView(影片) /
#   FloatAssistantView(游戏) / ConversationAssistant(会议)
sidebar_up() {
    /system/bin/dumpsys window windows 2>/dev/null | grep -qE "AssistantView|ConversationAssistant"
}

# 判断影片工具箱服务是否在运行(影片场景面板的前提)
vtb_up() {
    /system/bin/dumpsys activity services "$PKG" 2>/dev/null | grep -q "VideoToolBoxService"
}

log "===== service start ====="

# ---------- 1. 等待开机完成 ----------
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt "$BOOT_WAIT" ]; do
    sleep 2
    i=$((i + 2))
done
if [ "$(getprop sys.boot_completed)" != "1" ]; then
    log "timeout waiting for sys.boot_completed, abort"
    exit 0
fi
log "boot completed, waited ${i}s"

# ---------- 2. 等待手机管家 / settings provider 就绪 ----------
i=0
while [ "$i" -lt "$READY_WAIT" ]; do
    if /system/bin/pm path "$PKG" >/dev/null 2>&1 && \
       /system/bin/settings get global "$KEY" >/dev/null 2>&1; then
        break
    fi
    sleep 2
    i=$((i + 2))
done
if ! /system/bin/pm path "$PKG" >/dev/null 2>&1; then
    log "$PKG not found (非 MIUI 设备?), abort"
    exit 0
fi
log "package ready (waited ${i}s)"

# ---------- 3. 确保开关为「开」 ----------
cur="$(/system/bin/settings get global "$KEY" 2>/dev/null)"
if [ "$cur" != "1" ]; then
    /system/bin/settings put global "$KEY" 1
    log "dock_switch_status: '$cur' -> 1"
else
    log "dock_switch_status already 1"
fi

# ---------- 4. 拉起服务并校验窗口 ----------
n=0
while [ "$n" -lt "$RETRY" ]; do
    if sidebar_up; then
        log "sidebar window already present (try $n)"
        break
    fi
    /system/bin/am startservice -n "$SVC" >>"$LOG" 2>&1
    log "am startservice DockMonitorService (try $n)"
    sleep "$INTERVAL"
    n=$((n + 1))
done

if sidebar_up; then
    log "OK sidebar up, bounds=$(/system/bin/settings get secure sidebar_bounds)"
else
    log "WARN sidebar window (*AssistantView) still missing after $RETRY tries"
fi

# ---------- 5. 拉起影片工具箱服务(视频应用里的影片场景面板) ----------
n=0
while [ "$n" -lt "$RETRY" ]; do
    if vtb_up; then
        log "VideoToolBoxService already running (try $n)"
        break
    fi
    /system/bin/am startservice -n "$VTB_SVC" >>"$LOG" 2>&1
    log "am startservice VideoToolBoxService (try $n)"
    sleep "$INTERVAL"
    n=$((n + 1))
done

if vtb_up; then
    log "OK VideoToolBoxService running (影片场景面板可用)"
else
    log "WARN VideoToolBoxService not running (视频应用里侧边栏只有普通面板)"
fi

# ---------- 6. 可选：持续守护 ----------
# 开启方法：touch /data/adb/modules/miui_sidebar_autostart/keepalive
# 注意：开启后，你手动关闭侧边栏会在 60 秒内被重新打开(要手动关就先删掉该文件)
if [ -f "$MODDIR/keepalive" ]; then
    log "keepalive mode ON"
    while true; do
        sleep 60
        if ! sidebar_up; then
            if [ "$(/system/bin/settings get global "$KEY")" != "1" ]; then
                /system/bin/settings put global "$KEY" 1
            fi
            /system/bin/am startservice -n "$SVC" >/dev/null 2>&1
            log "keepalive: sidebar missing -> service restarted"
        fi
        if ! vtb_up; then
            /system/bin/am startservice -n "$VTB_SVC" >/dev/null 2>&1
            log "keepalive: VideoToolBoxService missing -> restarted"
        fi
    done
fi

log "===== service end ====="
exit 0
