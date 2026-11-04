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

## 页签与窗口尺寸调整（2026-11-04）

- 移除页签旁重复的「操作统计」，改为浅灰底、明亮选中项的紧凑切换条；深色外观单独调整选中背景。
- Tidest 操作页宽 480，高度按内容计算；全局使用页切换到 720 × 720，仍可手动调整大小。
- 窗口宽高以 0.25 秒缓入缓出，保持顶部和水平中心；页面与选中项以 0.18 秒过渡。遵循系统「减少动态效果」设置。
- 最终 Debug、Release 构建通过。5 项统计窗口原生测试通过，覆盖页面高度回报、紧凑尺寸、窗口复用与关闭重开、顶部与水平中心、动画中间尺寸及中途反向切换。
- 通过本地示例预览核对浅色中文页签、双向展开与收拢、深色日文及英文文字和选中状态。过程中发现间接高度传递未回报，已改用系统直接尺寸回调，并补充真实页面高度回报的回归测试。
- 新增界面测试检查两页尺寸及返回后的内容完整性；本机 Xcode 界面测试卡在启动测试进程，未进入用例，停止后改用电脑控制工具验收。
- 最终测试报告：`build/StatisticsPanelRefresh-Verified.xcresult`；Release 产物：`build/StatisticsPanelRefresh/Build/Products/Release/tidest.app`。未替换已安装版本，未推送或发布。

### 本机安装

随后按用户要求，构建包含 arm64 与 x86_64 的通用 Release，沿用已安装版的 Developer ID 身份和签名规则，对应用及 Sparkle 辅助程序签名，备份替换并重启 `/Applications/tidest.app`。版本仍为 2.0.13（1）。签名验证、安装文件与构建的指纹比对通过，并确认只有一个安装版进程运行；本机效果交由用户查看。

- 安装记录：`build/StatisticsPanelInstall-20261104/20261104-122258-769542c5/install-state.json`。
- 旧版备份：`build/StatisticsPanelInstall-20261104/20261104-122258-769542c5/backups/tidest.app`。
- 编译日志：`/private/tmp/tidest-statistics-panel-universal.log`。未推送或发布。
