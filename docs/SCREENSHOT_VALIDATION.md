# 截图功能验证

日期：2026-11-01。默认快捷键：Option + A。

## 已完成

- 屏幕定格、区域框选、窗口高亮与单击选择、选区移动和八方向缩放。
- 矩形、椭圆、箭头、画笔、文字、马赛克，颜色和粗细，标注选择、移动、删除，撤销和重做。
- 原像素裁剪与标注合成、PNG 剪贴板、选择位置保存、独立浮动贴图。
- 截图菜单与独立设置页，快捷键持久化、恢复默认、与其他功能的冲突检查。
- 截图快捷键不依赖辅助功能权限，截图期间暂停其他窗口操作快捷键。
- 五种语言的界面和系统屏幕录制权限说明。

## 自动验证结果

- Xcode 27.2 / macOS arm64 Debug 构建及测试构建通过；Apple Development 签名核验通过。
- 38 项相关单元测试通过：截图坐标与混合缩放、2×裁剪分辨率及方向、标注导出、马赛克实际像素变化、撤销重做、快捷键、设置持久化及权限。
- 5 项界面测试通过：框选/箭头/文字/撤销重做后复制 PNG，窗口选择后 Esc 取消且不改变剪贴板，取消保存后继续编辑并贴图/关闭，向选择的位置实际写入 PNG，快捷键冲突/自定义/恢复默认。
- 五语截图文案完整性、重复键及占位符检查通过；原有布局文案检查和 `git diff --check` 通过。

界面测试使用 `--ui-preview-screenshot` 的样例画面，不捕获真实屏幕。保存测试只写入临时目录，结束后删除测试文件；复制测试结束后恢复原剪贴板内容。快捷键测试使用空闲功能键，避免与正在运行的已安装版快捷键冲突。

真实屏幕捕获集成测试检测到开发测试版未获得屏幕录制权限，因此跳过，未请求授权。真实屏幕捕获、多显示器实机交互和原应用焦点恢复仍需使用已授权的构建验收；多屏坐标和不同缩放已由单元测试覆盖。

## 本地输出

- 测试版：`build/Screenshot-20261101/Build/Products/Debug/tidest.app`
- 单元测试：`build/Screenshot-20261101-UnitTests.xcresult`
- 框选、标注、复制和取消：`build/Screenshot-20261101-UITests.xcresult`（初轮包含两项随后修正的失败，见后两次复测）
- 保存取消及贴图：`build/Screenshot-20261101-UIRecheck.xcresult`
- 保存文件及快捷键最终复测：`build/Screenshot-20261101-SaveAndShortcutFinal.xcresult`

开发验证阶段未替换安装版。随后按用户要求，已编译 arm64 Release 2.0.12，使用与旧安装版一致的 Developer ID 签名规则和权限声明，备份并替换 `/Applications/tidest.app`，完成重启。新安装版签名校验通过，运行进程与本轮编译的二进制一致；截图实测交由用户进行，未额外运行测试。

本机安装构建位于 `build/LocalScreenshotInstall-20261101`；旧版备份为 `build/LocalScreenshotInstall-20261101/backups/20261101-142035-bc84e7c7/tidest.app`。安装核验记录为同目录的 `install-state.json`，编译日志为 `/private/tmp/tidest-screenshot-install-build.log`。未提交、推送或发布。

## 实测反馈修复：遮罩、配色与工具栏

- 上一轮采用悬停仅显示边框的规则；用户随后明确要求候选窗口内部也应高亮，最终规则见下一节。
- 选框、手柄描边、工具选中态和完成按钮采用与组合布局一致的科技绿。
- 工具栏改为两排，图标按钮与可见外框均为 40×40，图标 18 号，间距 8；保存、贴图和完成显示文字，绿色选中背景明确当前工具。
- 8 项截图文档测试、3 项新增编辑器回归测试及 4 项截图界面测试通过。新增测试覆盖全屏窗口悬停仍保持暗色、确定选择后恢复亮度、绿色边框渲染，以及五语工具栏按钮尺寸、间距和屏幕内布局。最终外框调整后再次运行 3 项新增回归及标注复制界面测试，全部通过，并检查了渲染截图。
- 修复版 arm64 Release 已编译，按原有 Developer ID 签名规则和权限声明签署，替换并重启 `/Applications/tidest.app`。签名校验和运行二进制一致性核验通过。

本轮构建与安装记录：`build/LocalScreenshotVisualFix-20261101`；替换前备份：`build/LocalScreenshotVisualFix-20261101/backups/20261101-143153-79cf959e/tidest.app`；最终回归结果：`build/ScreenshotVisualFix-20261101-FinalTests.xcresult`；构建日志：`/private/tmp/tidest-screenshot-visual-fix-install-build.log`。版本号仍为 2.0.12，未提交、推送或发布。

## 窗口高亮与工具栏截图优化

本轮先通过现有截图预览入口捕获应用实际渲染，再对比同一选区、同一标注状态的前后截图。底图为样例，工具栏为真实 AppKit 组件；未新增终端的屏幕录制权限。完整原图及局部对比保存在 `build/ScreenshotToolbarAudit-20261101-Images`。

1. 自动识别窗口：窗口内部恢复亮度，外围继续变暗；移出候选窗口还原遮罩，点击后固定选区。像素回归及 `01-window-hover.png` 确认该行为正常。
2. 选择窗口后的默认工具栏：`02-default-toolbar.png` 确认深色底板、40pt 点击区域、清晰白色文字和绿色完成按钮正常。原来的半透明灰底会被截图内容染色，密集灰色按钮底块已去除。
3. 标注与完成：`after-full.png` 确认选中工具为科技绿，颜色选中环可见。原来的按钮未启用 `imageHugsTitle`，图标位于按钮边缘、标题排在剩余空间；现作为一组居中，消除不合理的大间距。`before-full.png` 与 `after-full.png` 为同视口同状态原图，`comparison.png` 为上下对比，`after-toolbar.png` 为工具栏局部。

截图只能证明可见的层次、间距和对比度，不能证明完整辅助技术兼容性。3 项编辑器回归和 4 项截图界面测试全部通过；自动选窗截图复测也通过。五语文案完整性及 `git diff --check` 通过。

当前已安装并重启本轮 arm64 Release 2.0.12；签名规则、权限声明与旧版一致，签名及运行二进制核验通过。构建及安装记录：`build/LocalScreenshotToolbarPolish-20261101`；备份：`build/LocalScreenshotToolbarPolish-20261101/backups/20261101-144345-3befe205/tidest.app`；回归结果：`build/ScreenshotToolbarAudit-20261101-After.xcresult`；悬停截图：`build/ScreenshotToolbarAudit-20261101-Hover.xcresult`。未提交、推送或发布。

## 扁平纯图标主栏、条件二级栏与马赛克强度

- 主栏改为单排 44×30pt 横向按钮，只显示图标。文字工具使用固定 A，马赛克使用棋盘格；可见工具选项与悬停说明不显示中文，无障碍名称仍保留界面语言。
- 默认隐藏二级栏。矩形、椭圆、箭头和画笔显示颜色及三档线宽；文字显示颜色及 18/24/32pt 字号；马赛克只显示 12/24/36pt 三档色块强度。二级栏贴近对应工具，选回选择工具时收起。
- 选中已有标注时，加载并显示该标注的选项；修改样式可撤销。文字字号和马赛克色块大小已分别存储，不再与线宽混用。
- 马赛克默认色块由固定约 10pt 增为 24pt。预览与导出使用同一绘制逻辑，保持原始分辨率；测试确认强档丢失更多局部细节，遮罩范围外像素不变。
- 14 项截图文档测试、4 项编辑器测试、5 项截图界面测试均通过。二级栏布局和字号选中态调整后，4 项编辑器及逐工具截图界面测试再次通过，最终无布局约束冲突。五语文案检查及 `git diff --check` 通过。

实际组件的各工具状态截图保存在 `build/ScreenshotContextToolbar-20261101-Images`，底图为预览样例：`01-main.png`、`02-shape.png`、`03-text.png`、`04-mosaic.png`、`05-strong-mosaic.png`，同名 `-full.png` 保留未经裁切的完整原图。已逐张检查主栏、颜色线宽、字号与马赛克强度。

已编译、签名、备份替换并重启本机版；签名规则与权限声明和旧安装版一致，运行二进制核验通过。构建及安装记录：`build/LocalScreenshotContextToolbar-20261101`；备份：`build/LocalScreenshotContextToolbar-20261101/backups/20261101-145909-5fba51cb/tidest.app`；最终回归：`build/ScreenshotContextToolbar-20261101-FinalTests.xcresult`。版本仍为 2.0.12，未提交、推送或发布。

## 启动闪动与自动选窗边界

- 原先在定格画面准备好后先激活 Tidest，再显示截图层。现使用不激活应用的面板，进入截图保持原应用和当前桌面；退出时仅在后续系统对话框激活了 Tidest 的情况下恢复原应用。点击保存才请求激活，以便用户操作系统保存窗口。
- 截图前立即收起停靠栏，不再拍入其收起动画。第一帧绘制前按当前鼠标位置确定候选窗口，避免先整屏变暗、移动鼠标后才出现窗口高亮。
- 原先在异步查询可截图内容之前读取窗口边界。真实窗口诊断复现了查询期间窗口移动后，截图已更新而候选范围仍停在旧位置的问题。现逐屏在实际图像请求前读取边界和前后顺序，中间不再插入异步等待。
- 真实屏幕诊断使用与本机版相同的 Developer ID 应用身份和现有授权，未请求新的系统权限。原始像素尺寸、静止窗口边界，以及查询期间移动窗口后的边界均通过检查。静止和移动窗口均逐像素检查四边，容差为一个像素。
- 编辑器检查确认首次窗口高亮、点击选窗及从相同两角拖拽得到相同选区；非激活面板保持原前台应用和完整屏幕位置。主屏实测截图及样例界面截图位于 `build/ScreenshotFocus-20261101-Images`。

真实截图的三项检查及五项界面测试结果：`build/ScreenshotFocus-20261101-Recheck.xcresult`。界面测试底图为样例，覆盖文字输入、撤销重做、原分辨率复制、保存、贴图和工具选项；它们不能替代用户对全屏应用、其他显示器及启动瞬间观感的实测。坐标换算五项、截图文档十四项及编辑器六项检查在 `build/ScreenshotFocus-20261101-FinalTests.xcresult` 中分别通过；该轮整体结果因随后修正的界面定位方式和移动窗口测试绘制时序而失败。

保存焦点诊断曾用后台代码调用按钮，无法代表用户点击：macOS 可以拒绝没有用户操作背景的应用激活请求。此断言已移除，保存改由真实点击、输入文件名并成功写入 PNG 的界面测试验证。最终编辑器六项及两项保存流程结果：`build/ScreenshotFocus-20261101-FinalEditorAndSave.xcresult`。

本轮共三十三项相关检查通过（其中保存流程在最终调整后复测）；五语文案和 `git diff --check` 通过。已编译 arm64 Release 2.0.12，沿用原签名规则和权限声明，备份替换并重启 `/Applications/tidest.app`；签名及运行二进制一致性核验通过。安装记录：`build/LocalScreenshotFocusFix-20261101/install-state.json`；备份：`build/LocalScreenshotFocusFix-20261101/backups/20261101-151318-535f5d2d/tidest.app`；编译日志：`/private/tmp/tidest-screenshot-focus-install-build.log`。未提交、推送或发布。

## 弹出动画、悬浮命名与正方形按钮

用户反馈启动仍有跳动后，逐帧检查上一轮 XCTest 启动录像：截图层首帧以稍小尺寸显示，随后放大到屏幕大小。代码没有覆盖 AppKit 默认的窗口弹出动画。现仅将截图层的 `animationBehavior` 设为 `.none`，关闭显示、隐藏时的系统动画，不增加延时或重拍逻辑。

- 主工具栏与条件二级栏的所有按钮统一为 36×36pt，图标 18pt、间距 6pt，上下留白各 8pt。AppKit 会给部分符号附加不同的光学排版边距；使用截图专用按钮清零这项边距后，尺寸约束、实际外框和点击区域保持一致。
- 截图功能的“贴图”统一改为“悬浮”，英文提示为 `Float`，图标改为悬浮小窗。同步五语名称、悬浮窗口标题与无障碍名称，以及中英文说明；代码内部标识保持稳定。
- 最终六项编辑器和五项界面流程检查通过，包含五语主栏、各工具二级栏的实际外框尺寸，悬浮命名与窗口关闭，以及文字、复制、保存、撤销重做。结果为 `build/ScreenshotSquareFloat-20261101-FinalTests.xcresult`；五语文案检查和 `git diff --check` 通过。

本轮保留了 XCTest 的启动录像，未申请新的系统录屏权限。将 3456px 宽录像按同一比例缩至 864px 后，追踪样例中固定色块的四边：修复前从首次出现到稳定时移动最多 4 个分析像素；修复后的 36 个完整预览帧四边坐标完全一致，未检测到黑帧。录像验证的是实际截图层的出现过程，底图为样例，不代表真实桌面的所有捕获场景或其他显示器已实测。

原始界面截图、工具栏局部、录像与逐帧记录保存在 `build/ScreenshotSquareFloat-20261101-Images`：`01-main`、`02-shape`、`03-text`、`04-mosaic` 有完整原图和局部版本；`startup-after.mp4`、`startup-*-analysis.json` 和 `startup-*-first/stable.png` 保留动画对比证据。已逐张检查主栏、颜色线宽、字号与马赛克二级栏。

已按原安装版的签名规则及权限声明签署 arm64 Release 2.0.12，备份替换并重启 `/Applications/tidest.app`，签名和运行二进制核验通过。构建与安装记录为 `build/LocalScreenshotSquareFloat-20261101`；备份为 `build/LocalScreenshotSquareFloat-20261101/backups/20261101-152346-593dba70/tidest.app`；编译日志为 `/private/tmp/tidest-screenshot-square-float-install-build.log`。本次仅在本地提交，不推送或发布。
