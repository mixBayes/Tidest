# 操作统计合并验证

日期：2026-11-04

本次移除 AI 分析，将全局使用统计并入「操作统计」。

## 已通过

- Debug、Release 构建通过。
- 统计及相关入口的 111 项原生回归全部通过，覆盖采集、历史保存、旧版历史与设置兼容、暂停、排除应用、半小时图表、窗口调整计数、快捷键计数、单一菜单入口、无权限打开及关闭重开。
- 旧版历史兼容测试直接读取 version 1 JSON 文件，并检查原设置中的开启、暂停与排除应用；重新保存、重启后统计保持一致。
- 五种语言的统计、布局与截图文案检查通过；统计检查覆盖 121 个文案键，已删除模型配置、回顾和建议的旧文案。
- `git diff --check` 通过。应用源代码只保留用于读取旧统计的 `intelligentAnalysis.preferences.v1` 与 `IntelligentAnalysis/history-v1.json` 名称，没有 AI 请求、模型配置、密钥访问或建议入口。

## 验证限制

- 界面测试已更新为合并后的入口，涵盖页签切换、删除全局历史后保留 Tidest 次数、默认关闭和暂停、五种语言、日期切换、趋势图及菜单。
- 本机两次界面测试均未进入测试用例：首次 Xcode 报 `Timed out while enabling automation mode`；使用已有开发签名重试时，测试进程在连接前挂起。电脑控制工具读取该进程也超时，未取得人工界面验收结果。
- 首次全量原生回归运行 438 项，3 项因缺少屏幕录制权限跳过。一个旧统计窗口高度断言已随新窗口更新并在后续回归通过；截图编辑的 `testLongHandleEndsResizeWithoutJumpingAndNotchMidpointStaysCentered` 仍有 2 处尺寸断言失败。相关截图模型、编辑器和测试文件与本任务开始时一致，本次没有修改。
- 未替换已安装应用，未推送或发布。

## 验证产物

- `build/StatisticsMerge-Native.xcresult`：首次全量原生回归。
- `build/StatisticsMerge-Verified.xcresult`：111 项原生测试通过；界面测试连接失败。
- `build/StatisticsMerge/Build/Products/Release/tidest.app`：本次 Release 构建。
