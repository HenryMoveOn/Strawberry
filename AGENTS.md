# Strawberry — 圆形快捷菜单

一个独立的 SpringBoard 圆形快捷菜单 tweak：从屏幕边缘向内滑动，展开一圈应用图标，
滑到目标图标上松手即打开。圆盘始终贴在触发它的那条屏幕边上，横竖屏都用窗口 scene
自己的 bounds 计算，所以横屏不会偏移。

## 构建

`apelin-project.json` 的 `external.script` 指向 `apelin/build.sh`，`apelin_project_build`
运行它并打包出唯一一个 .deb。脚本里的编译参数：

- `-arch` 由 `$APELIN_BOOTSTRAP` 决定：roothide 只有 `arm64e`，rootless 是 `arm64` + `arm64e` 再 `lipo`。
- `-mios-version-min=16.0`、`-fobjc-arc`、`-fvisibility=hidden`、`-Werror=unguarded-availability-new`。
- 头文件搜索 `Support`（`substrate.h`）与 `Sources`；链接 `-LSupport/lib/<bootstrap> -lsubstrate`
  以及 Foundation、UIKit、QuartzCore、CoreGraphics。
- 每个产物都 `ldid -S` 签名。
- 宏：`APELIN_PACKAGE_ID`、`APELIN_BUILD_ID`、`APELIN_VERSION` 在脚本里用 `-D` 传入，
  代码只在日志和偏好域里用它们。
- 设置面板是同一个脚本里的第二个产物：`Prefs/Sources/*.m` 加上 `Sources/QLRApps.m`、
  `Sources/QLRSettings.m` 一起按 arch 编成 `-bundle`，**不带** `-fvisibility=hidden`
  （Preferences 按类名在导出符号里找控制器），链接 `Support/Preferences.framework` 里的
  `.tbd`（`-F Support -framework Preferences`）。它复用 tweak 自己的应用列表和偏好读取代码，
  两边不会各有各的实现。
- 打包：dylib 与过滤器 `Support/Strawberry.plist` 进
  ``$APELIN_PREFIX/Library/MobileSubstrate/DynamicLibraries/``；
  `Strawberry.bundle`（可执行文件 + 由 `Prefs/Info.plist` 用 `@VERSION@` 替换出的 Info.plist +
  `Root.plist` + `icon*.png`）进 ``$APELIN_PREFIX/Library/PreferenceBundles/``；
  入口 `Prefs/Strawberry.plist` 进 ``$APELIN_PREFIX/Library/PreferenceLoader/Preferences/``。
  `DEBIAN/control` 由脚本写（Depends 含 `preferenceloader`），最后
  `dpkg-deb -b --root-owner-group` 输出到 `$APELIN_PACKAGE_DIR`。

包信息（package id、版本、描述）写在 `apelin/build.sh` 里，不在 `apelin-project.json` 里：
这是 workspace，Apelin 不读后者的 `package` 成员。改包 id 时同时改脚本里的
`PACKAGE_ID` 与 `Support/Strawberry.plist` 无关（过滤器只认 bundle id）。

## 代码结构

- `Sources/Tweak.m`：构造函数打印 `ApelinLoaded <build id>`（`apelin_package_confirm_loaded`
  靠它确认加载），hook `SpringBoard -applicationDidFinishLaunching:` 后启动宿主。
- `Sources/QLRHost.m`：系统手势接管边缘滑动、全屏菜单窗口（不接收触摸，只负责显示）、
  手势驱动展开进度、松手时选中图标并打开应用、每 1 秒把窗口重新挂到当前窗口 scene
  （respring 或转屏后自愈）。
  **开应用不在主线程**：松手后 `openBundleID:index:` 把打开动作丢进串行队列
  `com.moveon.radial.launch`。以前在主线程同步调
  `-[LSApplicationWorkspace launchApplicationWithIdentifier:suspended:]`，它等得久的时候
  整个 SpringBoard 的主线程被占住，表现就是松手后系统卡死十几秒（连电源键都没反应）。
  关键点：SpringBoard 自己的窗口只在它是前台时才收得到触摸，所以**不能用窗口**去感应贴边
  滑动——实测 `hitTest` 会被调用，但 `touchesBegan` 永远不来。正确做法是用
  `-[UIWindowScene systemGestureManager]` 取到 `SBMainDisplaySystemGestureManager`，再
  `addGestureRecognizer:withType:` 挂一个 `UIPanGestureRecognizer`（type 随便给
  `com.moveon.radial.edge`），并让它当自己的 delegate：只有起点落在「感应区」内才
  `gestureRecognizerShouldBegin:` 返回 YES。感应区是一块贴在所选那条边上的矩形：
  离边的深度 `triggerWidth`、高度 `triggerHeight`、中心位置 `triggerPosition`
  （0 贴顶/贴左，1 贴底/贴右，0.5 居中），横屏用 `landscapeTrigger*` 那三个键，
  都经 `QLRSettings` 夹到范围内。老的 `triggerTopInset`/`triggerBottomInset` 已经不用了。
  屏幕中部的拖动一律返回 NO，这样应用的滚动、翻页照常。scene 没有
  `systemGestureManager` 或 manager 不认 `addGestureRecognizer:withType:` 时会打日志放弃。
  两个坑：pan 的 `translationInView:` 在 Began 时约为 0，手指前 ~10pt 被识别阈值吃掉，
  所以真实按下点用 `location - translation` 反推，展开进度再加回
  `QLRPanTravelAllowance`（10pt）；`changed` 期间用「当前点 - 按下点」算位移。
- `Sources/QLRMenuView.m`：圆盘、中心按钮、图标环、5 种入场动画，一切由 `progress` 驱动。
  图标是预渲染好的 `UIImage`，`progress` 变化只改 transform 与 alpha，不重绘图标。
- `Sources/QLRLayout.m`：纯几何，圆盘半径取 `min(width, height)/2`，圆心距边一个半径。
  横屏不贴边的问题就是在这里避免的：永远用传入的 bounds，不用屏幕尺寸或安全区。
- `Sources/QLRApps.m`：经运行时调用 LaunchServices 列应用、取图标、打开应用；图标与列表有缓存，
  `QLRWarmAppCache()` 在后台预热。图标在这里一次就「烘」成 64pt 的大图标位图
  （不少应用只装了 29/58pt 的小图标，直接放大只能每帧都过一遍缩放和模糊，
  展开时会明显掉帧）；`QLRDisplayIconForBundleID` 是那个绘制入口。
  打开应用有两步：`QLROpenBundleID` 只问 `LSApplicationWorkspace`（异步，立刻返回，
  可以在别的线程调），它答 NO 时 `QLRHost` 才回到主线程调 `QLROpenBundleIDFromSpringBoard`
  （最后兜底走 `launchApplicationWithIdentifier:suspended:`，只许在主线程用）。
  这个文件也编进设置包，供应用选择页列出同一批应用。
- `Sources/QLRSettings.m`：偏好域 `com.moveon.radial`，Darwin 通知
  `com.moveon.radial/changed` 通知 SpringBoard 重新读取。
- `Prefs/Sources/QLRRootListController.m`：设置面板首页。**行不是从 Root.plist 读的**，而是在
  `buildSpecifiers` 里造：开关行直接写偏好域，值行把当前选项写进标题（`图标大小：标准`）并
  push 对应的选项页，两个应用行（环上的应用 / 圆盘正中）在标题里写已选数量或应用名。所以
  面板上不出现任何原始数字。四个滑块行（感应区宽度、感应区高度，竖屏与横屏各一对）是唯一的
  例外：拖动本身要看得见数字，所以它们用 `PSSliderCell` 并带单位说明；每个滑块自己存 `qlrKey`，
  由 `readNumber:`/`setNumber:` 读写偏好域并发 `com.moveon.radial/changed`，页把
  `defaults`/`key`/`min`/`max`/`default` 也设好，框架自己那条写路径落进同一个域，不会两边不一致。
  `viewWillAppear` 会重建一次行，从选项页返回时标题就跟着变了。
  `Prefs/Resources/Root.plist` 只剩标题和一个空 `items`，因为 Preferences 会按这个名字向
  bundle 要行；首页自己造 specifier，不读它。
- `Prefs/Sources/QLRChoiceController.m`：所有值行的选项页（触发边缘、感应区位置、
  图标大小、图标间距、展开动画）。每行两行字：选项名 + 一句说明。**表格由这个控制器自己画**：
  `QLRChoiceCell` 只是 `UITableViewCell`，另外实现空的 `reloadFromSpecifier:`
  与 `setSpecifier:`（框架刷新时会对屏幕上的 cell 发这两条消息，不认就会崩——「展开动画」
  那个闪退就是这么来的）；`reloadSpecifiers` 改成只 `reloadData`，不再走框架那套找自己
  cell 类的刷新。`PSListController` 的公开头文件里没有它当 table 数据源/代理的方法，也
  不暴露 tableView，所以 `QLRChoiceController.m` 里用分类声明 `tableView:heightForRowAtIndexPath:`、
  `tableView:cellForRowAtIndexPath:`、`tableView:didSelectRowAtIndexPath:` 再 `[super …]` 转给框架，
  表格本身按视图层次找（`qlr_tableView`），不用某个可能改了名的属性。
- `Prefs/Sources/QLRChoices.m`：选项表与偏好域的读写（`QLRDomainValue` / `QLRDomainSetValue`，
  后者写值并立刻发 `com.moveon.radial/changed`）、当前值、当前选项的标题、每页的说明文字。
  默认值和 `Sources/QLRSettings.m` 里的兜底值必须一致。
- `Prefs/Sources/QLRAppPickerController.m`：应用选择页，`QLRItemsPickerController`
  多选写 `items`（勾选顺序就是菜单里的顺序），`QLRCenterPickerController` 单选写
  `centerBundleID`；两者都自己 `CFPreferencesSetAppValue` + 发 Darwin 通知。

## 已知取舍

- 感应区（默认：右边缘、深 28pt、高 640pt、居中）归 tweak 所有：起点落在这一块里的拖动会被
  系统手势抢走，应用自己在那一块的手势收不到。屏幕中部的触摸照常交给应用。
- 设置面板在 设置 ▸ 圆形快捷菜单：开关（启用、横屏、振动）；「从哪条边划出来」里是触发边缘
  （左/右）、感应区宽度、感应区高度、感应区位置（贴顶/居中/贴底）；「横屏的感应区」里是同样的
  宽度、高度、位置，横屏单独一套；「外观」里是图标大小、图标间距、展开动画；「菜单里的应用」
  里是环上的应用与圆盘正中；最后一行恢复默认。值行只显示中文选项名，只有四个滑块显示数字。
  偏好域键：`enabled`、`side`、`landscapeEnabled`、`hapticsEnabled`、`iconSize`、
  `ringGap`、`animationStyle`、`centerBundleID`、`items`、`triggerWidth`、`triggerHeight`、
  `triggerPosition`、`landscapeTriggerWidth`、`landscapeTriggerHeight`、
  `landscapeTriggerPosition`。没设过 `items` 时把按名字排序的全部用户应用都放上去，
  上限 `QLRMenuMaxItems`（68，原版的上限）——环数自动增加到最多 6 圈，图标按需缩小到 22pt 为止，
  68 个在 iPhone 16 Pro 上约 4 圈、图标缩到 30pt 出头。选项页勾满 68 个再勾会挤掉最早的那个。
- 应用选择页每次进页面现查应用列表，没有搜索框；装的应用特别多时会比较长。

## 验证

`apelin_package_install` 安装后 `apelin_package_confirm_loaded`（SpringBoard）确认加载；
行为靠日志确认，subsystem 是包 id `com.moveon.radial`、category `radial.host`。
iOS 没有日志历史，`apelin_log_read` 只能听「从现在开始」，所以要一边抓一边操作：
`icli log syslog --subsystem com.moveon.radial --seconds N --human` 放到后台跑，再
`icli screen swipe --from-x … --from-y … --to-x … --to-y … --seconds … --steps …` 注入触摸。
一次成功的边缘手势会依次打 `edge drag at x,y`、`gesture began … eligible 1`、
`opening: inward …`、`menu N items, radius …, reveal …, center x,y`，抬手选中时打
`chose <bundle id> (index i, opened)`，没落在地标上则打 `released at … -> no target`。
可用的一条验证滑动：`424,400 → 339,465`（右边缘，落在第一个环第 4 个图标附近）。
`menu … built 8ms` 这个数字说明手势开始时组装菜单的耗时，展开卡顿要看真正的帧率，
眼睛看或录屏。

改设置后会打 `settings: enabled 1 side right portrait 28x640@0.50 landscape 28x640@0.50 icon 36`
（依次是竖屏感应区宽×高@位置、横屏那一套、图标大小），所以改 `triggerWidth` 再滑动可以验证
偏好是否被读到：宽度调大后起点更靠内也应该 `eligible 1`（例如宽度 60 时从 `380,400` 起手；
默认 28 时 `gestureRecognizerShouldBegin:` 返回 NO，连 `edge drag` 都不打）。
用 `icli prefs write com.moveon.radial triggerWidth 60 --type float --notify com.moveon.radial/changed`
改，测完写回 28。高度与位置同理：把 `triggerHeight` 调到 200、`triggerPosition` 到 0，
从 `424,150` 起手应该 `eligible 1`，从 `424,700` 起手应该什么都不打。

设置面板本身可以不开屏就冒烟测：`icli probe` 里读 `api('env.info').jbroot` 拼出
`/Library/PreferenceBundles/Strawberry.bundle`，`NSBundle load` 之后 `alloc/init` 一个
`QLRRootListController`，数 `specifiers` 里 `cellType == 0`（`PSGroupCell`）的个数，
再对每个 `tableView:numberOfRowsInSection:` / `tableView:cellForRowAtIndexPath:` 走一遍，
最后 `loadView` + `viewDidLoad` + `layoutIfNeeded`。行数之和必须等于非 group 的 specifier 数，
多出来的 section 必须 0 行；这套走完不抛异常才说明「行数与 specifier 不一致」那个闪退
（`-[__NSArrayM objectAtIndex:]`）没回来。这个方法测不出界面长什么样，界面还得请用户自己看。

设置面板的界面：`icli fs plist` 读安装后的 `Root.plist`、`Info.plist` 只能证明它们能解析；
`nm -gU` 查 `…/Library/PreferenceBundles/Strawberry.bundle/Strawberry` 是否导出
`_OBJC_CLASS_$_QLRRootListController` 等类名（不导出就是编译时误带了 `-fvisibility=hidden`）。
注意 nm 是交叉工具链里的，路径要按 bootstrap shell 的当前目录给（`cd … && nm -gU ./Strawberry`），
绝对路径 `/Library/…` 它看不到。真要看界面得让设置应用到前台：
Apelin 在前台时 `icli app launch com.apple.Preferences` 会报 `app did not become frontmost`
（RunningBoard 里有 `several_focal_apps`），`apelin_screen_interact` 的 `home` 也会因为落在
Apelin 上被拒——这两种情况都得请用户自己按 Home 再打开 设置 ▸ 圆形快捷菜单。
面板行的标题（如 `图标大小：标准`）和选项页两行字的说明就是「不再显示原始数字」的验收点：
从选项页选完返回，首页那行的标题要跟着变；点「展开动画」进去、选一项、返回，设置不能闪退
（闪退看 `apelin_crash_list` 里 Preferences 的新报告）。
