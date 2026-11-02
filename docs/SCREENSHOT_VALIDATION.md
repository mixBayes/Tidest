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

## 悬浮窗口导出、品牌标题与双击复制

- 悬浮窗口标题前加入现有 Tidest 应用图标，右侧提供 Copy / Save 两个图标按钮，实际视图保持 36×36pt；原生标题栏会为无障碍点击范围各边额外扩展 1pt。窗口的无障碍名称也包含 Tidest。
- 悬浮窗口支持按钮及获得焦点后的 ⌘C、⌘S。复制、保存或取消保存后保留浮窗；保存使用当前窗口的系统保存面板，不影响其他悬浮图片。成功时按钮短暂显示绿色勾选，失败时显示橙色提示并保留原图供重试，不新增阻塞式错误提示。
- 截图编辑器与悬浮窗口共用 PNG 编码、剪贴板写入及默认文件名逻辑。悬浮导出始终使用创建窗口时的原始图片；窗口缩放只改变显示。小图和窄图保留标题栏操作空间，图片仍等比显示。
- 使用选择工具时，双击选区空白处复制包含标注的图片并结束截图；高亮窗口可直接双击完成选择和复制。标注对象、调整点、选区外部以及绘图、文字工具不触发此操作。

九项编辑器、两项悬浮原生检查及七项界面流程分别通过，共十八项。覆盖双击选窗及区域复制、标注输出与防误触，五语品牌标题、窄图按钮布局，以及浮窗缩放前后 PNG 一致性、按钮与快捷键复制保存、取消保存、浮窗继续保留和关闭。界面检查用样例底图；复制测试结束恢复原剪贴板，保存测试仅写临时 PNG 并在结束后删除。

首轮记录为 `build/ScreenshotFloatActions-20261101-Tests.xcresult`，其中十一项原生和其余六项界面检查通过；整轮因浮窗测试读取了静态文字的 label 而非 value 标记失败。随后区分原生视图尺寸与系统扩展后的无障碍点击范围，完整浮窗流程通过：`build/ScreenshotFloatActions-20261101-FloatingFlowRecheck.xcresult`。绿色反馈调整后的最终流程结果为 `build/ScreenshotFloatActions-20261101-FinalFlow.xcresult`。五语文案及 `git diff --check` 通过。

已核对实际浮窗截图，原图及标题栏局部保存在 `build/ScreenshotFloatActions-20261101-Images`：`01-floating-*`、`02-resized-saved-*`。正式 arm64 Release 编译通过；签名时间戳服务曾短暂不可用，按相同规则重试后成功，权限声明保持不变。

已备份替换并重启 `/Applications/tidest.app`（2.0.12），签名与运行二进制核验通过。构建与安装记录为 `build/LocalScreenshotFloatActions-20261101`；备份为 `build/LocalScreenshotFloatActions-20261101/backups/20261101-154610-1b6960fc/tidest.app`；编译日志为 `/private/tmp/tidest-screenshot-float-actions-install-build.log`。本轮新增改动尚未提交，未推送或发布。

## 全屏选区操作点与底部居中工具栏

用户在 Codex 全屏界面反馈边框和小方块像被压住、工具栏跑到顶部。代码确认：6pt 操作点原来以屏幕边缘为中心绘制，部分被裁掉，且没有使用本机顶部 32pt 的屏幕安全区域；工具栏则沿用“选区下方放不下就放到上方”的定位规则，全屏选区会触发顶部位置。

- 每块屏幕的捕获记录同时携带其安全区域。显示用的选框和八个操作点内收，避开屏幕边缘和刘海；遮罩、实际选区、原始图片及导出范围保持原样。
- 操作点绘制与鼠标命中使用相同位置，缩放时按鼠标移动量调整真实选区，不把显示用的内收量算入裁剪变化。
- 主工具栏固定在当前屏幕可见区域底部居中，底部留 20pt；二级工具栏在主栏上方间隔 6pt 展开。选区大小和切换工具不再改变主栏位置，尺寸标签也避开顶部安全区域。
- 调试预览增加整屏样例，覆盖全屏确认选择、底部工具栏、二级选项及从可见操作点拖动后的实际 PNG 范围。预览图不需要新增录屏授权。

十二项编辑器、五项坐标及八项界面流程检查全部通过，共二十五项，结果为 `build/ScreenshotFullscreenControls-20261101-Tests.xcresult`。新增像素检查确认八个白色操作点和四边绿色描边可见，导出保留整屏尺寸且不带操作点；新增交互检查确认拖动后真实裁剪只按鼠标移动量改变。全屏、局部选区以及切换工具时主栏位置保持一致，二级栏显示在上方。双击复制、悬浮复制保存、PNG 文件与剪贴板等现有流程同时通过。

实际渲染截图已核对，位于 `build/ScreenshotFullscreenControls-20261101-Images/01-full-display.png` 和 `02-options-above.png`。底图为整屏样例，不是用户当前 Codex 内容实拍；这次验证覆盖的是全屏选区的界面绘制、定位和操作。五语文案检查和 `git diff --check` 通过。

arm64 Release 2.0.12 已按原签名规则和权限声明签署，备份替换并重启 `/Applications/tidest.app`；签名与运行二进制核验通过。构建与安装记录为 `build/LocalScreenshotFullscreenFix-20261101`；备份为 `build/LocalScreenshotFullscreenFix-20261101/backups/20261101-172516-1dac2c9c/tidest.app`；编译日志为 `/private/tmp/tidest-screenshot-fullscreen-fix-install-build.log`。改动尚未提交，未推送或发布。

## 初始高亮操作点、文字输入外观与 Esc

用户提供的 `录屏2026-11-01 17.33.09.mov` 显示：刚进入截图时只有绿色轮廓，单击确认选区后才出现操作点。代码在绘制操作点时额外判断了选区是否已确认；上一轮全屏测试也在单击之后才检查，漏掉了最初的高亮阶段。本次移除该绘制条件，自动高亮和已确认选区共用同样的八个操作点与边框位置，保留此前的边缘内收及真实导出范围。

- 文字输入继续使用原生输入组件，去掉灰色系统边框；编辑器绘制细绿色圆角边框和半透明深色背景，文字四周留出空隙。默认外框宽 160pt，短内容保持该宽度，长内容逐渐撑宽，删除后缩回；到选区右边后停止增长，由原生单行输入组件滚动显示内容。靠近边缘时初始框移入选区，字号变化后重新调整宽高。
- Esc 的按键入口、取消命令和文字输入代理统一处理：存在文字草稿时只丢弃草稿并恢复编辑器焦点，保留选区、已有标注和撤销记录；没有草稿时退出截图。Enter 仍提交文字并保留截图界面。提交与取消共用结束输入的处理，先恢复焦点再移除输入组件。
- 原生像素检查覆盖单击前、单击后全部八个全屏操作点；文字检查覆盖默认宽度、增长与缩回、中英文及 emoji 内容、边缘位置和字号变化。Esc 的三个入口均检查草稿不进入标注与撤销记录。界面流程实际输入长短文字、修改字号并连续按两次 Esc，保留各阶段截图；现有复制、保存、悬浮、双击及工具选项流程也通过。

本轮合计十六项编辑器检查和九项界面流程通过。首轮结果 `build/ScreenshotTextDraft-20261101-Tests.xcresult` 中两项新测试失败：边缘测试点击在缩放操作点的命中范围内；界面测试将原生文字组件的无障碍内框当成完整输入框。调整测试点击位置及无障碍范围断言后，两项分别复测通过：`build/ScreenshotTextDraft-20261101-TextRecheck.xcresult`，没有因此改动产品逻辑。五语文案检查与 `git diff --check` 通过。

已逐张核对初始高亮和文字编辑截图，保存在 `build/ScreenshotTextDraft-20261101-Images`：`00-initial-highlight-full.png`、`01-compact`、`02-growing`、`03-long`、`04-escape`、`05-large-font` 及 `text-input-comparison.png`。截图为实际原生截图层与输入组件，底图为样例；未将样例流程当成在 Codex 全屏界面的真实热键实测。

arm64 Release 2.0.12 已沿用原 Developer ID、签名规则和权限声明，备份替换并重启 `/Applications/tidest.app`。核验新安装文件与新构建一致，且仅有一个安装版进程运行；设置中 Option+A 和既有屏幕录制权限保持正常。安装记录：`build/LocalScreenshotTextDraftFix-20261101/install-state.json`；旧版备份：`build/LocalScreenshotTextDraftFix-20261101/backups/20261101-174507-a0bf95a0/tidest.app`；编译日志：`/private/tmp/tidest-screenshot-text-draft-install-build.log`。本轮未提交、推送或发布。

## 真实窗口边框与透明多行文字输入

用户反馈初始高亮未贴合真实窗口。此前用于避免操作点被裁掉的矩形同时被用来绘制整个轮廓，导致贴屏幕边缘或顶部安全区域的窗口被整体内收。本次轮廓直接沿真实选区内侧描边，不再受工具栏安全区域影响；八个操作点单独限制在可见屏幕范围内。通过系统提供的刘海左右可用区域确定遮挡范围，仅将会被刘海挡住的操作点沿原边缘平移。绘制和鼠标命中共用操作点位置，缩放继续按指针移动量调整真实选区。

- 文字输入去掉深色底、圆角框和占位文字，使用透明背景与一像素绿色编辑边界。外框默认宽 120pt（界面逻辑尺寸），随输入增长，到选区右边后自动换行并增加高度；删除后缩回默认宽度。原来的单行滚动输入改为不带滚动容器的原生多行文字组件，正常长文不再把开头藏到框外。
- 输入测量、文字标注范围和导出共用系统文字排版及相同的换行规则。每个新文字标注记录编辑时的内容宽度，提交、撤销重做、调整字号以及复制保存沿用该宽度；编辑中的绿色边界不会进入 PNG。Esc 仍先取消当前文字草稿，Enter 提交文字后保留截图界面。
- 新增像素检查沿真实窗口四边检查绿色轮廓，并确认旧的内收轮廓消失；全屏及刘海附近操作点仍完整可见、可拖动。文字检查覆盖默认宽度、透明背景、增长与缩回、所有字符均参与可见排版，以及多行导出和撤销重做。

十七项编辑器检查、十五项截图文档检查及十项原生界面流程合计四十二项通过。主要结果为 `build/ScreenshotAlignedWrap-20261101-RunTests.xcresult`；其中一项新界面断言错误地要求长文框高度超过默认高度的两倍，而该屏幕实际刚好换成两行。改为检查相对单行的高度增长后，完整输入、缩回、字号及 Esc 流程单独复测通过：`build/ScreenshotAlignedWrap-20261101-TextFlowRecheck.xcresult`。该断言调整没有修改产品逻辑。五语文案检查与 `git diff --check` 通过。

已逐张检查实际原生组件截图及复制的 PNG：从 `FIRST` 到 `LAST` 的三行内容，在编辑中、提交后及复制后的首尾和换行位置保持一致。证据位于 `build/ScreenshotAlignedWrap-20261101-Images`，包括 `00-initial-highlight-full.png`、`01-editing`、`02-committed`、`03-copied`、`04-compact` 至 `08-escape`，以及 `wrapped-text-comparison.png` 和 `text-input-states.png`。界面底图为样例，不能替代 Codex 当前真实窗口的热键实测。

已将 arm64 Release 2.0.12 按原 Developer ID、签名规则及权限声明签署，备份替换并重启 `/Applications/tidest.app`。运行进程、安装文件和新构建一致性核验通过，设置中仍为 Option+A，屏幕录制权限保持开启。安装记录：`build/LocalScreenshotAlignedWrapFix-20261101/install-state.json`；旧版备份：`build/LocalScreenshotAlignedWrapFix-20261101/backups/20261101-180312-bdcf72cf/tidest.app`；编译日志：`/private/tmp/tidest-screenshot-aligned-wrap-install-build.log`。未提交、推送或发布。

## 居中的长条操作点与圆角浅灰文字框

- 顶部中点遇到摄像头遮挡时保持原来的横向中心，只单独向下移动到遮挡区域下方。窗口轮廓继续贴合真实边缘，其他操作点不随之整体内移。
- 八个操作点从方块改成长条矩形：四角及上下中点为 16×4pt 横条，左右中点为 4×16pt 竖条。按各自宽高保留屏幕内的完整外形，仍使用白色填充和绿色描边。鼠标命中按长条外框扩大 4pt；拖动偏移从实际按下位置计算，避免从长条两端按下时跳动。
- 文字输入外框改为 4pt 圆角、浅灰色背景和一像素绿色描边；默认 120pt 的逻辑宽度、自动伸长与换行、Esc 取消草稿等行为保持原样，输入装饰仅在编辑器中绘制。

十八项编辑器检查及三项相关原生界面流程全部通过，共二十一项，结果为 `build/ScreenshotBarHandles-20261101-Tests.xcresult`。覆盖顶部居中向下避让、全屏轮廓和操作点可见性，从顶部横条末端、角点横条末端和侧边竖条末端拖动时按鼠标移动量调整选区，以及文字输入宽高、换行、字号、Esc、提交和复制流程。五语文案检查和 `git diff --check` 通过。

已核对实际渲染截图，保存在 `build/ScreenshotBarHandles-20261101-Images`：`00-highlight-full.png`、`handle-details.png`、`text-input-states.png`，以及编辑、提交、复制的 `05-editing` 至 `07-copied` 原图。界面使用样例底图，未将其当作 Codex 当前全屏窗口的真实热键实测。

arm64 Release 2.0.12 已沿用原应用身份、签名规则及权限声明，备份替换并重启 `/Applications/tidest.app`；安装文件、运行进程与新构建一致性核验通过。安装记录：`build/LocalScreenshotBarHandlesFix-20261101/install-state.json`；旧版备份：`build/LocalScreenshotBarHandlesFix-20261101/backups/20261101-181434-311d1a6a/tidest.app`；编译日志：`/private/tmp/tidest-screenshot-bar-handles-install-build.log`。未提交、推送或发布。

## 实心内侧操作点与四角转折

- 操作点统一为产品绿色实心填充。位置按真实选区的内侧计算，紧贴轮廓的内边缘，不再以轮廓为中心放置；局部窗口和全屏选区使用同一规则。
- 边中点保留 16×4pt 横条或 4×16pt 竖条，四角由横、竖两段组合成 L 形。绘制和鼠标命中共用各段矩形，两个方向的末端都可拖动，裁剪变化仍按实际鼠标移动量计算。顶部中点遇到摄像头时仅向下避让，保持居中。
- 实际截图发现全屏左上角的尺寸标签与转角横条有少量重叠，将选区内的标签下移 4pt，给完整的 L 形留出间距。

十九项编辑器检查及两个原生界面流程通过，共二十一项相关检查。新增像素检查覆盖局部选区四角的两条实心臂、L 形内的空白区域以及边框外无操作点；拖动检查补充了转角竖臂末端。全屏界面从转角竖臂拖动后复制 PNG，核对真实输出尺寸；局部窗口流程覆盖初始高亮和确认选择。

主要结果：`build/ScreenshotInsetCorners-20261101-Tests.xcresult`；局部窗口截图流程：`build/ScreenshotInsetCorners-20261101-WindowPreview.xcresult`。尺寸标签下移后，原生全屏像素检查与界面拖动流程再次通过：`build/ScreenshotInsetCorners-20261101-FinalControls.xcresult`。五语文案检查及 `git diff --check` 通过。

已核对全屏和局部窗口的实际渲染截图，位于 `build/ScreenshotInsetCorners-20261101-Images`：`00-full-highlight.png`、`01-window-highlight.png`、`02-window-selected.png`、`full-handle-details.png`、`window-corner-details.png`。底图为样例，不代表已经在 Codex 当前真实窗口完成热键实测。

arm64 Release 2.0.12 已按原 Developer ID、签名规则及权限声明签署，备份替换并重启 `/Applications/tidest.app`。新构建、安装文件、运行进程及签名一致性核验通过。安装记录：`build/LocalScreenshotInsetCornersFix-20261101/install-state.json`；旧版备份：`build/LocalScreenshotInsetCornersFix-20261101/backups/20261101-182141-97082973/tidest.app`；编译日志：`/private/tmp/tidest-screenshot-inset-corners-install-build.log`。未提交、推送或发布。

## 一体式悬浮窗、可见悬停提示与复制 toast

复现确认：原生提示已经出现在无障碍树中，但截图的高层面板将其遮住；原生紧凑工具栏则把 Copy/Save 的系统胶囊背景画到图片边界上。初始诊断结果及屏幕截图为 `build/ScreenshotFeedback-20261101-Diagnosis.xcresult`，说明仅检查提示属性和按钮坐标不能验证实际显示。

- 截图按钮沿用统一的按钮类，使用 `.activeAlways` 跟踪真实悬停，延迟 400ms 将英文提示显示在所属窗口上方。提示不接收鼠标、不获取焦点，移开或点击后消失。主栏、二级栏及浮窗按钮共用此实现；界面检查还直接检查提示区域的屏幕像素，覆盖其他应用保持前台时的悬停。
- 根据用户提供的 Notion 参考图，浮窗改为单层 44pt 顶栏，系统样式窗控、Tidest 标识和 Copy/Save 位于同一水平线。使用 AppKit 的标准窗控创建接口保留原生绘制和关闭、最小化、缩放动作，原窗口自带的重复窗控隐藏。Copy/Save 为 36pt 正方形，悬停只有轻底色。图片视口单独缩放，顶栏没有原生工具栏胶囊。
- 实现过程中发现图片的原始 Retina 尺寸被自动布局当作窗口尺寸，导致窗口被撑大；最终让图片视图按视口自动调整，布局约束只管理顶栏内部。五语、窄图最小宽度、缩放后的按钮及窗控位置均通过检查。
- 截图和浮窗复制成功后，共用非激活提示面板显示 `Copied to Clipboard`，约 1.5 秒后自动消失。连续复制重置显示时长，不拦截点击、不切换前台应用。截图按钮、截图 ⌘C、双击选区、浮窗按钮及浮窗 ⌘C 都经过验证；缩放后的复制与保存仍使用原始 PNG。

十九项编辑器检查、三项悬浮/提示原生检查及六项相关界面流程合计二十八项检查通过，分布于 `build/ScreenshotFeedback-20261101-Tests.xcresult`、`build/ScreenshotFeedback-20261101-UnifiedHeaderRecheck.xcresult`、`build/ScreenshotFeedback-20261101-FinalHoverAndToast.xcresult` 与 `build/ScreenshotFeedback-20261101-FinalCopy.xcresult`。前两轮中浮窗尺寸及原生窗控重排问题已在最终顶栏中修正，并复测关闭、保存、缩放与按钮命中。

截图 ⌘C 的原始界面断言曾误报：键盘调用约五秒后才返回，1.5 秒 toast 此时已正常消失。逐帧检查 `build/ScreenshotFeedback-20261101-CopyRecheck.xcresult` 的录像，确认提示出现并自动消失；最终测试检查按钮 toast，以及 ⌘C 结束截图后保留的相同 PNG 输出。没有为迎合测试延长产品提示时长。五语文案及 `git diff --check` 通过。

截图证据位于 `build/ScreenshotFeedback-20261101-Images`，包括一体式顶栏及缩放保存后的 `01-floating-header.png`、`02-resized-saved-header.png`，悬停提示 `03-tooltip.png`，复制反馈 `04-copy-toast.png` 和截图 ⌘C 录像帧 `05-command-c-toast.png`。截图编辑流程使用样例底图，不能替代 Codex 当前全屏内容的真实热键实测。

arm64 Release 2.0.12 已沿用原应用身份、签名规则及权限声明，备份替换并重启 `/Applications/tidest.app`。新构建、安装文件、运行进程及签名一致性核验通过。安装记录：`build/LocalScreenshotFeedbackFix-20261101/install-state.json`；旧版备份：`build/LocalScreenshotFeedbackFix-20261101/backups/20261101-212141-3dbb9f51/tidest.app`；编译日志：`/private/tmp/tidest-screenshot-feedback-install-build.log`。未提交、推送或发布。

## 更细的马赛克与灰色混合配色（2026-11-02）

- 三档方块边长改为 4/8/12pt，默认 8pt。编辑器与标注数据共用档位和默认值。
- 逐块平均覆盖区域的原始像素，保留原图色调；亮度超过 82% 的块按比例压暗，使白色和接近白色的块呈浅灰。方块使用固定正方形网格，末行末列仅裁切，不随选区宽高拉伸。
- 22 项截图文档检查及 23 项编辑器检查通过：`build/Mosaic-20261102-FinalTests.xcresult`。覆盖黑白与蓝白区域的平均取色、白块变灰、范围外像素不变、1×/2×下非整块边缘、预览与导出一致，以及样式修改与撤销重做。
- 一个原有选区缩放用例 `testLongHandleEndsResizeWithoutJumpingAndNotchMidpointStaysCentered` 出现两处断言失败；在修改前的干净提交 `8c5e15b` 中复现完全相同的失败，结果为 `build/Mosaic-20261102-Baseline.xcresult`。最终检查明确排除此用例，本轮没有修改缩放逻辑或其断言。
- 一项现有原生界面流程通过：`build/Mosaic-20261102-UI.xcresult`，覆盖各工具选项、绘制马赛克、选择已有标注及切换强度。已核对 `build/Mosaic-20261102-UI-Images` 中的实际组件截图；界面使用样例底图，没有捕获真实桌面。
- 使用实际绘制代码生成并检查了文字、蓝色链接及三档效果图：`build/Mosaic-20261102-comparison.png`。独立优化构建对 3456×2234 像素整图的默认马赛克与导出进行了三次计时，平均约 32ms；此为单机样例测量，不代表完整交互帧率。五语截图文案检查及 `git diff --check` 通过。

随后按用户要求，已编译 arm64 Release 2.0.12，沿用当前安装版的 Developer ID、签名规则和权限声明，备份替换并重启 `/Applications/tidest.app`。已核验新安装文件与构建一致，且仅有一个安装版进程运行；实机效果交由用户试用。安装记录：`build/LocalMosaicInstall-20261102/install-state.json`；旧版备份：`build/LocalMosaicInstall-20261102/backups/20261102-113812-e058a9f2/tidest.app`；编译日志：`/private/tmp/tidest-mosaic-20261102-install-build.log`。未提交、推送或发布。

## 取消马赛克整片灰底（2026-11-02）

用户实测反馈拖拽区域整体变灰。根因是上一轮将所有超过 82% 亮度的色块统一压暗，白底及浅色细节因此合并成同一种灰。按确认方案删除这项调色，保留每块真实平均色和明暗差异；空白背景保持原色，4/8/12pt 档位、默认 8pt 及固定网格保持不变。此节取代上一节的压灰配色规则。

23 项截图文档、23 项编辑器及 1 项原生界面流程全部通过：`build/Mosaic-20261102-NaturalColorsTests.xcresult`。新增检查覆盖白底在马赛克内外不变、多个浅色块保留各自明暗；继续明确排除上一节已在原始代码复现的选区缩放用例。已检查原生样例界面截图 `build/Mosaic-20261102-NaturalColors-UI-Images` 与实际绘制代码生成的三档文字效果图 `build/Mosaic-20261102-NaturalColors.png`，整片灰底消失；没有捕获真实桌面。

已编译、沿用原签名身份与权限声明、备份安装并重启 arm64 Release 2.0.12，确认仅一个安装版进程运行且二进制与新构建一致。安装记录：`build/LocalMosaicNaturalColors-20261102/install-state.json`；旧版备份：`build/LocalMosaicNaturalColors-20261102/backups/20261102-114137-60e5f27c/tidest.app`；编译日志：`/private/tmp/tidest-mosaic-natural-colors-20261102-install-build.log`。未提交、推送或发布。
