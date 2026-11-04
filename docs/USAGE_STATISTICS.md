# 操作统计

菜单栏只提供一个「操作统计」入口，窗口内有两个页签：

- **Tidest 操作**：今日、累计和最近 7 天的快捷键按下次数；取消和失败也计入，每次按下只计一次。
- **全局使用**：最近 7 天逐日查看打开过的应用与窗口、最多同时打开数量、应用停留时间、切换次数、实际窗口调整、半小时趋势、应用明细、电脑状态和统计摘要。

全局统计默认关闭，开启、暂停、继续均可在页面操作。右上角「全局统计设置」可修改记录开关、排除应用和删除统计历史；主设置窗口移除原「智能分析」页签。

## 数据与历史

`GlobalUsageCollector` 负责本机观察，`GlobalUsageStore` 负责汇总和保存。两者独立于 Tidest 快捷键次数的 `UsageStatisticsStore`。全局统计继续读取原有 `intelligentAnalysis.preferences.v1` 设置以及 `IntelligentAnalysis/history-v1.json`，避免变更入口后丢失已有记录。

分时记录保留 30 天，日汇总保留 90 天；保留原有暂停、排除应用、跨午夜分段、锁屏与休眠口径。删除全局统计只清除全局历史，保留 Tidest 快捷键次数。排除应用会删除它已有的记录，恢复后只记录新活动。读取或写入失败以页面提示呈现，继续允许查看当前统计。

## 已移除的功能

AI 请求、模型配置、密钥读取、连接测试、自动及手动回顾、布局建议、建议反馈和请求日志已从应用代码删除。统计摘要直接由当前记录计算，包含主要应用占比、切换最频繁的半小时及应用切换明细，不生成回顾或布局建议。旧模型设置与旧报告不会再被应用读取。

## 开发预览

- `--ui-preview-statistics`：打开操作统计。
- `--ui-preview-statistics-sample`：使用 Tidest 操作次数示例。
- `--ui-preview-global-usage`：默认选中全局使用页签。
- `--ui-preview-global-usage-sample`：使用全局统计示例。
- `--ui-preview-language=<语言代码>`：查看五种语言。

文案检查：`python3 scripts/check-usage-localizations.py`。
