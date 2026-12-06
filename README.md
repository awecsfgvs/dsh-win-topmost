# dsh-win-topmost

Pins the **DSH NEXT / DSH desktop main window above every other window** on Windows — agent-popup browser windows, child-process windows and notification windows can no longer cover the composer you are typing into.

No `app.asar` patching, no native module, no admin rights: one tiny PowerShell guard and `SetWindowPos`.

```
SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
             SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOSENDCHANGING)
```

## What it does

| | |
|---|---|
| **Always on top** | The DSH main window stays above ordinary windows |
| **Never steals focus** | `SWP_NOACTIVATE` — the window is not activated, not raised for keyboard focus, never resized or moved |
| **Self-healing** | Every `intervalSec` (default 15 s) it checks `WS_EX_TOPMOST` and re-applies the pin if something reset it |
| **Survives window rebuilds** | Resolves the window by the process' `MainWindowHandle`, falling back to an `EnumWindows` scan by executable name (largest visible area) |
| **One guard only** | A named mutex (`Global\dsh-win-topmost-guard`) keeps plugin hot reloads from accumulating child processes |
| **Follows the host** | The guard dies with the plugin; it also exits itself once the DSH window has been gone for ~5 minutes |
| **No install-directory writes** | `resources/app.asar` is never touched, so DSH upgrades cannot break it |

Why not patch the main process: the DSH main process exposes no IPC channel for `maximize`, `minimize` or `setAlwaysOnTop` at all, and a renderer plugin cannot reach the main process. Doing it from outside with user32 needs no collaboration from the host and keeps working across DSH versions.

## Install

From the marketplace, or straight from GitHub:

```powershell
dsh plugin --profile desktop add "github:awecsfgvs/dsh-win-topmost#v1.0.0"
```

Inside DSH you can also use

```
plugin_manager install_bundle target="github:awecsfgvs/dsh-win-topmost#v1.0.0"
```

Then **quit DSH completely** (tray icon → Quit; closing the window only hides it to the tray) and start it again — a bundle is assembled at startup.

## Configuration

Either the `config` of the row in `cordis.patch.yml`, or `%USERPROFILE%\.dsh\win-topmost\config.json` (the file wins):

| Key | Default | Meaning |
|---|---|---|
| `enabled` | `true` | Set to `false` and the plugin behaves as if it were not installed |
| `intervalSec` | `15` | Check interval in seconds; minimum 2 |
| `forceRaise` | `false` | Re-raise on every check instead of only when the pin was lost. Turn it on if some **other** always-on-top tool still covers DSH |
| `exeName` | `DSH NEXT.exe` | Executable name of the target window |

## Troubleshooting

Log: `%USERPROFILE%\.dsh\win-topmost\guard.log`

```
[2026-12-06T20:44:42] guard start interval=15s forceRaise=0 exe=DSH NEXT.exe
[2026-12-06T20:44:57] pin hwnd=67196 via=process iconic=False ok=True topmost=True
```

- `via=process` is the normal path; `via=scan` means `MainWindowHandle` was 0 at that moment and the fallback enumeration found the window.
- `topmost=False` on a `pin` line means that attempt did not take.
- `another guard already holds the lock, exiting` is normal when the plugin reloads.

Check the current state by hand:

```powershell
Add-Type 'using System;using System.Runtime.InteropServices;public class Q{[DllImport("user32.dll")]public static extern int GetWindowLong(IntPtr h,int i);}'
$p = Get-Process 'DSH NEXT' | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
[bool]([Q]::GetWindowLong($p.MainWindowHandle, -20) -band 0x8)   # True = pinned
```

## Scope and limits

- Windows only. On other platforms the plugin logs `skipped: not win32` and does nothing.
- It pins **one** window: the largest one owned by the target executable. Dialogs, DevTools and helper surfaces are left alone.
- Always-on-top is a z-order property, not "always visible": exclusive-fullscreen 3D games and UWP fullscreen apps still cover it. That is a Windows rule.
- There is no settings UI — edit the config and restart the plugin (or DSH).

## Uninstall

```
dsh plugin --profile desktop remove dsh-win-topmost
```

The guard is killed with the plugin and the window returns to its normal z-order. `app.asar` was never touched.

## License

MIT.

---

# 中文

把 **DSH NEXT / DSH 桌面版主窗口钉在所有窗口之上**（Windows）——agent 弹出的浏览器窗口、子进程窗口、通知窗再也不会盖住你正在打字的输入框。

不用改 `app.asar`、不装原生模块、不需要管理员权限：一个极小的 PowerShell 守护 + `SetWindowPos` 就够。

## 它做什么

| | |
|---|---|
| **窗口置顶** | DSH 主窗口停在普通窗口之上 |
| **绝不抢焦点** | `SWP_NOACTIVATE`：不激活、不为键盘焦点置前、不改位置尺寸 |
| **自愈** | 每 `intervalSec`（默认 15 秒）检查 `WS_EX_TOPMOST`，被重置就补回 |
| **窗口重建也跟得上** | 先取进程 `MainWindowHandle`，退回按 exe 名 `EnumWindows` 扫描取最大面积窗口 |
| **只有一个守护** | 具名互斥 `Global\dsh-win-topmost-guard`，插件热重载不会堆进程 |
| **跟随宿主生命周期** | 插件停用即杀守护；目标窗口消失约 5 分钟后自退 |
| **不写安装目录** | 从不碰 `resources/app.asar`，DSH 升级不会把它弄坏 |

为什么不改主进程：DSH 主进程对 `maximize` / `minimize` / `setAlwaysOnTop` 根本没有对外通道，渲染端插件也够不到主进程；从外面用 user32 做，不需要宿主配合，也不随 DSH 版本失效。

## 安装

市场里搜，或直接从 GitHub 装：

```powershell
dsh plugin --profile desktop add "github:awecsfgvs/dsh-win-topmost#v1.0.0"
```

在 DSH 里也可以：

```
plugin_manager install_bundle target="github:awecsfgvs/dsh-win-topmost#v1.0.0"
```

装完 **完全退出 DSH**（托盘图标右键 → 退出；只关窗口只是隐藏到托盘），再打开一次——bundle 在启动时组装。

## 配置

`cordis.patch.yml` 里那一行的 `config`，或 `%USERPROFILE%\.dsh\win-topmost\config.json`（后者优先）：

| 键 | 默认 | 说明 |
|---|---|---|
| `enabled` | `true` | 设为 `false` 等同未安装 |
| `intervalSec` | `15` | 检查间隔（秒），最小 2 |
| `forceRaise` | `false` | 每次检查都强制提到最上层；如果**别的置顶工具窗**还能盖住 DSH，就打开它 |
| `exeName` | `DSH NEXT.exe` | 目标窗口的可执行文件名 |

## 排障

日志：`%USERPROFILE%\.dsh\win-topmost\guard.log`

```
[2026-12-06T20:44:42] guard start interval=15s forceRaise=0 exe=DSH NEXT.exe
[2026-12-06T20:44:57] pin hwnd=67196 via=process iconic=False ok=True topmost=True
```

- `via=process` 是正常路径；`via=scan` 表示那一刻 `MainWindowHandle` 为 0，走了窗口枚举兜底。
- `pin` 行里 `topmost=False` 表示这次没设上。
- `another guard already holds the lock, exiting` 在插件重载时正常出现。

手动查当前状态：

```powershell
Add-Type 'using System;using System.Runtime.InteropServices;public class Q{[DllImport("user32.dll")]public static extern int GetWindowLong(IntPtr h,int i);}'
$p = Get-Process 'DSH NEXT' | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
[bool]([Q]::GetWindowLong($p.MainWindowHandle, -20) -band 0x8)   # True = 已置顶
```

## 范围与限制

- 只在 Windows 上有意义；其它平台插件记一条 `skipped: not win32` 后什么都不做。
- 只钉**一个**窗口：目标进程里面积最大的那个。Dialog、DevTools、辅助窗口不碰。
- 置顶是 z-order 属性，不是"永远可见"：全屏独占的 3D 游戏、UWP 全屏应用仍然会盖住它，这是 Windows 的规则。
- 没有设置界面——改配置后重启插件或 DSH 生效。

## 卸载

```
dsh plugin --profile desktop remove dsh-win-topmost
```

守护随插件被杀，窗口恢复正常层级；`app.asar` 自始至终没被碰过。

## 许可

MIT。