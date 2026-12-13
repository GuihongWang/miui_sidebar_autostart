#!/system/bin/sh
# 安装时的提示信息 (KernelSU / Magisk 安装器会执行本脚本)

ui_print "********************************************"
ui_print " MIUI Sidebar AutoStart  v1.1"
ui_print " 开机自动恢复 MIUI 全局侧边栏(小白条)"
ui_print " + 影片场景面板(视频应用内)"
ui_print "********************************************"
ui_print "- 开关键 : Settings.Global.dock_switch_status"
ui_print "- 服务1  : com.miui.dock.DockMonitorService"
ui_print "           -> 侧边栏窗口 DockAssistantView"
ui_print "- 服务2  : com.miui.gamebooster.service.VideoToolBoxService"
ui_print "           -> 影片场景面板 VtbAssistantView"
ui_print "- 动作   : 开机后 置开关=1 + 拉起两个服务 + 校验"
ui_print "- 日志   : /data/adb/modules/miui_sidebar_autostart/boot.log"
ui_print "- 手动修复: 模块卡片上的「执行」按钮(action.sh)"
ui_print ""

# 脚本可执行权限(安装器若不提供 set_perm 则跳过)
if type set_perm >/dev/null 2>&1; then
    set_perm "$MODPATH/service.sh" 0 0 0755
    set_perm "$MODPATH/action.sh" 0 0 0755
fi

# 真机检查(失败不影响安装)
if type pm >/dev/null 2>&1; then
    if pm path com.miui.securitycenter >/dev/null 2>&1; then
        ui_print "- 检测到 com.miui.securitycenter ✓"
    else
        ui_print "! 未检测到 com.miui.securitycenter，本模块可能不适用"
    fi
fi
