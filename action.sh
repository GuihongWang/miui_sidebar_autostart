#!/system/bin/sh
# KernelSU 模块「执行」按钮：立即修复侧边栏(不等重启)
# 输出会显示在 KernelSU 模块界面上

export PATH=/system/bin:/system/xbin:/vendor/bin

PKG=com.miui.securitycenter
SVC="$PKG/com.miui.dock.DockMonitorService"
VTB_SVC="$PKG/com.miui.gamebooster.service.VideoToolBoxService"
KEY=dock_switch_status

# 判断侧边栏窗口(窗口名随场景变化: Dock/Vtb/Float AssistantView)
sidebar_up() {
    dumpsys window windows 2>/dev/null | grep -qE "AssistantView|ConversationAssistant"
}

echo "=== MIUI 侧边栏立即修复 ==="

if ! pm path "$PKG" >/dev/null 2>&1; then
    echo "错误: 未安装 $PKG"
    exit 1
fi

ok=1

# ---- 1. 侧边栏本体 ----
cur="$(settings get global "$KEY")"
if [ "$cur" != "1" ]; then
    settings put global "$KEY" 1
    echo "[1] 开关 dock_switch_status: $cur -> 1"
else
    echo "[1] 开关 dock_switch_status: 已是 1"
fi

if sidebar_up; then
    echo "[1] 侧边栏窗口: 已存在，正常"
else
    echo "[1] 侧边栏窗口: 不存在，正在启动 DockMonitorService ..."
    am startservice -n "$SVC" >/dev/null 2>&1
    i=0
    found=0
    while [ "$i" -lt 10 ]; do
        sleep 2
        i=$((i + 2))
        if sidebar_up; then
            found=1
            break
        fi
    done
    if [ "$found" = "1" ]; then
        echo "[1] 侧边栏窗口: 成功创建 (用时 ${i}s)"
        echo "    bounds: $(settings get secure sidebar_bounds)"
    else
        echo "[1] 侧边栏窗口: 失败，仍未出现"
        ok=0
    fi
fi

# ---- 2. 影片场景(影片工具箱服务) ----
if dumpsys activity services "$PKG" 2>/dev/null | grep -q "VideoToolBoxService"; then
    echo "[2] VideoToolBoxService: 已在运行，影片场景面板可用"
else
    echo "[2] VideoToolBoxService: 未运行，正在启动 ..."
    am startservice -n "$VTB_SVC" >/dev/null 2>&1
    i=0
    found=0
    while [ "$i" -lt 10 ]; do
        sleep 2
        i=$((i + 2))
        if dumpsys activity services "$PKG" 2>/dev/null | grep -q "VideoToolBoxService"; then
            found=1
            break
        fi
    done
    if [ "$found" = "1" ]; then
        echo "[2] VideoToolBoxService: 启动成功 (用时 ${i}s)"
        echo "    切到视频App再呼出侧边栏即为影片场景版"
    else
        echo "[2] VideoToolBoxService: 启动失败"
        echo "    排查: logcat -d | grep -E 'VideoToolBox|VideoBoxUtils'"
        ok=0
    fi
fi

if [ "$ok" = "1" ]; then
    echo "结果: 全部正常"
    exit 0
fi
echo "结果: 有项目失败，见上方排查命令"
exit 1
