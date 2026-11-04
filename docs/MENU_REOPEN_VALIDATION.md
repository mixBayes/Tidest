# 重新打开应用后误开设置

## 已确认的触发顺序

2026-11-04 用户只从菜单打开了操作统计，关闭后设置出现在前面。`AppWindows` 正式版日志记录了完整顺序：

- 12:23:46，`app.reopen reportedVisibleWindows=false` 后出现 `settings.request source=application-reopen-no-visible-windows`。
- 12:25:18，菜单发送 `showStatistics`，操作统计显示；此前创建的设置窗口一直可见。
- 12:25:40，操作统计关闭，原设置窗口获得焦点。期间没有设置菜单的选择记录。

根因是 `applicationShouldHandleReopen` 把没有普通窗口的重新打开请求直接映射成了打开设置。首次修复只检查已有可见窗口，遗漏了窗口尚未打开时的这条默认分支。

## 修复

删除重新打开入口中的默认 `presentSettings` 调用。权限正常时记录 `reason=menu-bar-standby` 并返回 `false`，让应用保持菜单栏待命。明确选择设置仍走原设置菜单动作；缺少权限时保留原权限引导。

Debug 的后台菜单预览提供无窗口且权限已满足的测试状态。宿主单元测试跳过真实快捷键注册，避免与本机安装版争用快捷键而触发无关的设置错误入口。正式构建不包含这项测试隔离。

## 回归验证

16 项原生检查及 3 项界面检查通过：

- 无窗口重新打开后不创建设置；随后通过菜单打开并关闭操作统计，仍没有设置窗口。
- 明确选择设置仍能打开设置，必要的权限引导仍可显示。
- 截图浮窗存在但系统可见窗口标志为 `false` 时，也不额外打开设置。
- 界面测试通过 `NSWorkspace.openApplication` 向运行中的测试实例发送真实系统重新打开请求，核对进程相同，并禁用运行实例替换，避免系统改为向本机安装版发送事件。
- 现有左右键菜单、面板开关与截图悬浮窗检查通过。

本机测试产物：

- `/private/tmp/tidest-menu-reopen-baseline-20261104.xcresult`：旧代码的新增回归测试失败，复现误开设置。
- `/private/tmp/tidest-menu-reopen-verified-20261104.xcresult`：16 项原生及原有 2 项界面检查通过；系统事件测试发现 Launch Services 默认选择了安装版，进程断言将其拦下。
- `/private/tmp/tidest-menu-reopen-system-event-20261104.xcresult`：禁用实例替换后，真实系统事件回归通过。
- `/private/tmp/tidest-menu-reopen-system-event-trace-20261104.json`：同一测试进程先记录菜单栏待命，再记录操作统计打开与关闭；唯一的设置请求发生在最后明确选择设置之后。

## 本机安装核验

双架构 Release 构建通过，使用现安装版相同证书、签名规则和权限声明签署，备份后替换并重启 `/Applications/tidest.app`。安装记录在 `build/MenuReopenFix-20261104/install-state.json`，原版备份路径也记录在其中。

安装版诊断标记为 `20261104.1`。实际进程收到无窗口重新打开事件后记录了 `reason=menu-bar-standby`，窗口列表仅含菜单栏窗口，没有设置请求。日志导出保存在 `/private/tmp/tidest-menu-reopen-installed-events-20261104.json`。

本次仅更新本机安装版，未发布新版本。
