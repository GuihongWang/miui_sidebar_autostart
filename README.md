# MIUI Sidebar AutoStart（开机自动恢复 MIUI 全局侧边栏）

修复 **root（KernelSU）后 MIUI「全局侧边栏」失效、每次都要手动关一下再开一下** 的问题。

---

## 一、根因（真机实测）

重启后的现场（uptime 24h）：

| 检查项 | 结果 |
|---|---|
| `settings get global dock_switch_status` | **1**（开关状态重启后保持为「开」） |
| `settings get secure sidebar_bounds` | 有值（上次的坐标也还在） |
| `dumpsys window windows` 里的 `DockAssistantView` | **完全不存在** |
| `dumpsys activity services` 里的 `DockMonitorService` | **没有在运行** |

**结论：开关是开着的，但承载侧边栏的服务 `com.miui.dock.DockMonitorService`
开机后不会自启，所以 `DockAssistantView` 窗口永远建不出来 → 侧边栏"失效"。**

你平时的「手动开启」之所以有效，是因为设置页的开关回调同时做了两件事：

```
DockSettingsFragment.onPreferenceChange()
   ├─ 写入 Settings.Global.dock_switch_status   (0 → 1)
   └─ context.startService(DockMonitorService)  ← 关键，把服务拉起来了
```

服务一旦跑起来，就会读取已持久化的 `dock_switch_status=1` 并把窗口建出来。

### 问题二：视频应用里不显示「影片场景」面板

设置里「影片中開啟」勾着、影片应用列表也有 B 站，但侧边栏在视频 App 里
仍是普通面板。反编译 + 日志实测的根因：

| 检查项 | 结果 |
|---|---|
| `dumpsys activity services` 里的 `VideoToolBoxService` | **没有在运行** |
| logcat 里的 `Enter Vtb pkg=...` | **从未出现** |
| `enterDockMode` 的 mode | 一直是 **4**（普通面板），从没变成 **3** |

`DockWindowType` 枚举（反编译 `h7.a`）：

| mode | 视图 | 含义 |
|---|---|---|
| 0 | DefaultAssistantView | 默认 |
| 1 | FloatAssistantView | 浮窗（游戏） |
| **3** | **VtbAssistantView** | **影片场景面板（VTB = Video Tool Box）** |
| 4 | DockAssistantView | 普通侧边栏 |
| 5 | ConversationAssistant | 会议 |

**结论：影片场景识别由 `com.miui.gamebooster.service.VideoToolBoxService`
的前台监听驱动，该服务开机后也没在跑**（本应由 `Application.
initRemoteProcessOnIdle` 拉起，实测没生效），所以永远走不到 mode=3。

手动拉起它（需 root，shell 无该签名权限）：

```sh
su -c "am startservice -n com.miui.securitycenter/com.miui.gamebooster.service.VideoToolBoxService"
```

启动日志（真机）：`isSupportVideoBox: true` → `videobox switch: true` →
`set default vtb apps = [tv.danmaku.bili, youtube, mediaviewer]`。
之后一切自动：切到 B 站 → `Enter Vtb pkg=tv.danmaku.bili` →
`enterDockMode: m=3` → `VtbAssistantView` 窗口创建 → 面板变成影片场景版。

---

## 二、触发链路（logcat 实证）

手动开关一次时的完整日志：

```
DockSettingsFragment: onPreferenceChange: tagValue=true
GlobalDock-MonitorService: onDockSwitchChange: dockSwitch=true dockShow=true isBound=false
GlobalDock-MonitorService: onDockSwitchChange: bind to ui
   ← com.miui.dock.DockMonitorService$c.onChange:11   (服务里注册了 Settings 观察者)
DockWindowManagerService: onCreate (跑在 com.miui.securitycenter:ui 进程)
GDAppManager: loadDockApps: mDockAppList=[微信,QQ,酷安,B站,邮箱,...]
DockWindowManager: showSidebar → addSidebarView → getSidebarY y=656
DockWindowManager: saveSidebarBounds: [{"l":0,"t":656,"r":89,"b":935}]
```

**决定性实验：** 在「开关=1 但服务没跑、无窗口」的状态下，只执行

```sh
am startservice -n com.miui.securitycenter/com.miui.dock.DockMonitorService
```

不碰任何设置，1 秒后两个 `DockAssistantView` 窗口（面板 + 左侧小白条）
就全部出现，`isVisible=true`。→ 模组只需要做这一件事（外加保险置开关=1）。

**补充实测：** 熄屏 12 秒不会把 `dock_switch_status` 打成 0，窗口也依然存在，
所以不需要常驻守护，开机修一次即可。

影片场景面板的完整触发链（服务在跑时自动完成，无需任何设置改动）：

```
VideoToolBoxService onCreate (读 pref_videobox_switch_status=true, 载入 vtb 应用列表)
   → 注册前台应用监听
切到视频App: onForegroundInfoChanged: Enter Vtb pkg=tv.danmaku.bili
   → u6.m 绑定 DockWindowManagerService
   → enterDockMode: m=3 p=tv.danmaku.bili
   → updateSidebarWrapperAssistant, mDockWindowType = 3
   → 创建 VtbAssistantView 窗口（影片场景版面板）
```

---

## 三、模组做了什么

`service.sh`（KernelSU late_start service，开机后执行）：

1. 等待 `sys.boot_completed=1`（最多 120s）
2. 等待 `com.miui.securitycenter` 与 settings provider 就绪
3. 确保 `Settings.Global.dock_switch_status = 1`（不是 1 才写）
4. `am startservice -n .../com.miui.dock.DockMonitorService`
   → 用 `dumpsys window windows | grep DockAssistantView` 校验窗口，
   最多重试 12 次 × 5s
5. `am startservice -n .../com.miui.gamebooster.service.VideoToolBoxService`
   → 用 `dumpsys activity services | grep VideoToolBoxService` 校验服务，
   最多重试 12 次 × 5s
6. 结果写入 `/data/adb/modules/miui_sidebar_autostart/boot.log`

> 注意：`VideoToolBoxService` 只能由 root 拉起——它带
> `ACCESS_SECURITY_CENTER_PROVIDER`（签名权限），普通 adb shell 会报
> `Requires permission`；root/system uid 在 `checkComponentPermission` 中直接放行。

---

## 四、安装

1. 打开 KernelSU → **模块** → **从本地安装**
2. 选择 `miui-sidebar-autostart-v1.1.zip`
3. 安装完成后 **重启**
4. 验证：
   ```sh
   adb shell dumpsys window windows | grep DockAssistantView
   adb shell dumpsys activity services com.miui.securitycenter | grep VideoToolBoxService
   adb shell cat /data/adb/modules/miui_sidebar_autostart/boot.log
   ```
   日志里同时出现 `OK sidebar up` 和 `OK VideoToolBoxService running` 即成功。
5. 打开 B 站等视频应用，呼出侧边栏 → 应为影片场景版面板
   （若还是普通面板，点模块卡片的「执行」按钮再试）。

> 也可以直接把 `miui-sidebar-autostart/` 文件夹整个拷进
> `/data/adb/modules/` 后重启（KernelSU 会识别）。

---

## 五、可选功能

### 1. 手动立即修复
KernelSU 模块卡片上的 **「执行」** 按钮（`action.sh`），
不等重启立刻把侧边栏拉起来，适合哪天它又抽风的时候点一下。

### 2. 持续守护（默认关闭）
```sh
adb shell su -c "touch /data/adb/modules/miui_sidebar_autostart/keepalive"
```
之后每 60 秒检查一次：窗口消失 → 重新拉起 `DockMonitorService`；
`VideoToolBoxService` 不在 → 重新拉起（保证影片场景面板一直可用）。
**副作用：你手动关闭侧边栏会在 60 秒内被重新打开。**
取消守护：
```sh
adb shell su -c "rm /data/adb/modules/miui_sidebar_autostart/keepalive"
```

---

## 六、文件说明

| 文件 | 作用 |
|---|---|
| `module.prop` | 模块元数据 |
| `service.sh` | 开机自启逻辑（核心） |
| `action.sh` | KernelSU「执行」按钮：立即修复 |
| `customize.sh` | 安装时的提示与权限设置 |
| `README.md` | 本文档 |

## 七、卸载

KernelSU → 模块 → 移除本模块 → 重启。
（不会改动系统分区，卸载即完全还原；侧边栏本身的开关状态仍在 `settings` 里。）

---

## 八、关键信息速查

```
包名      : com.miui.securitycenter  (versionName 8.2.0-230828.0.2, /product/priv-app)
服务1     : com.miui.securitycenter/com.miui.dock.DockMonitorService          (进程 :remote)
服务2     : com.miui.securitycenter/com.miui.gamebooster.service.VideoToolBoxService (进程 :remote)
窗口服务  : com.miui.securitycenter:ui 进程里的 DockWindowManagerService
窗口名    : DockAssistantView(普通) / VtbAssistantView(影片场景)
            type=2026 DISPLAY_OVERLAY   mBaseLayer=291000
mode枚举  : 0=Default 1=Float(游戏) 3=Vtb(影片) 4=Dock(普通) 5=Conversation(会议)
开关      : Settings.Global.dock_switch_status   (1=开 0=关)
影片开关  : Settings.Secure.pref_videobox_switch_status (1=开)
影片应用  : shared_prefs/remote_provider_preferences.xml -> pref_video_box_app_list
坐标      : Settings.Secure.sidebar_bounds  (显示后由 app 回写)
设置页    : am start -a com.miui.dock.ACTION_SETTINGS
日志 tag  : GlobalDock-MonitorService / DockWindowManager / DockWindowManagerService
            VideoToolBoxService / VideoBoxUtils
反编译    : apktool d MIUISecurityCenter.apk
            DockWindowType=h7.a  DockWindowManager=k8.h  VTB检测=VideoToolBoxService$c
```
