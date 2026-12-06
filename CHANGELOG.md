# Changelog

## 1.0.0 — 2026-12-06

首个版本。

- 主窗口置顶：Win32 `SetWindowPos(HWND_TOPMOST)` + `SWP_NOACTIVATE`，不抢焦点、不改布局
- 巡检自愈：默认每 15 秒检查一次 `WS_EX_TOPMOST`，被系统或其它程序重置后自动补回
- 双路定位：优先取进程 `MainWindowHandle`，退回 `EnumWindows` 按 exe 名扫描取最大面积窗口
- 单实例：`Global\dsh-win-topmost-guard` 具名互斥，插件热重载不会堆守护进程
- 生命周期跟随宿主：插件停用即杀守护；目标窗口消失 5 分钟后守护自退
- 不触碰 `app.asar`，不依赖原生模块，DSH 升级后照旧可用
