# Strawberry — 圆形快捷菜单

一个独立的 SpringBoard 圆形快捷菜单 tweak：从屏幕边缘向内滑动，展开一圈应用图标，
滑到目标图标上松手即打开。圆盘展开在屏幕正中（手指的起点在哪条边都行），几何全部取窗口
scene 自己的 bounds，横竖屏都不会偏。

## 构建

`apelin-project.json` 的 `external.script` 指向 `apelin/build.sh`，`apelin_project_build`
运行它并打包出唯一一个 .deb。脚本里的编译参数：

- `-arch` 由 `$APELIN_BOOTSTRAP` 决定：roothide 只有 `arm64e`，rootless 是 `arm64` + `arm64e` 再 `lipo`。
- `-mios-version-min=16.0`、`-fobjc-arc`、`-fvisibility=hidden`、`-Werror=unguarded-availability-new`。
- 头文件搜索 `Support`（`substrate.h`）与 `Sources`；链接 `-LSupport/lib/<bootstrap> -lsubstrate`
  以及 Foundation、UIKit、QuartzCore、CoreGraphics、AudioToolbox（振动那一下）。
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
  落位规则：菜单窗口始终是 **scene 的竖屏矩形**（430×932）且不加自己的 transform；横屏时
  窗口报给显示空间的映射自带四分之一转，`placeContainerForDisplay:` 把它的逆变换交给容器，
  圆环中心因此仍落在窗口正中（`ring 215,466`），横竖屏都不裁不偏。给窗口自身加 transform，
  或者把它改成 932×430 的显示形状，实测会把整圈推到左下角——那是 1.2.1 修掉的 bug，别再
  回头。这块曾经靠 `radial.host` 的常驻 DIAG 日志（`menu placed …`）和 `com.moveon.radial.diag`
  偏好域快照排查，1.2.2 起已全部删除，发布包里不带诊断代码；要再查就临时加，查完删干净。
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
  **触发边缘有三态（1.3.4）**：偏好域 `side` 是 `left`/`right`/`both`，`QLRSettings.side` 读成
  `QLRTriggerSide`。`both`（面板上的「左右都行」）时左右两条边各有一条感应区，`triggerZoneRectsInBounds:`
  一次给出这一条或两条，判定（`edgeEligibleAtPoint:`）和绘制（`updateZoneOverlayForScene:` 的
  `zoneViews` 数组）都只认它，所以两边永远一致。一条拖动属于哪条边由 `startSideIsLeftAtPoint:`
  在 Began 时定下：单边就按 `side`，`both` 时比较起手点与屏幕中线，结果存进 `dragFromLeft`；
  往里的位移（`dragByDelta:` 的 `rawInward`、门外日志）都按这条边算，不再读 `leftSide`
  （那个属性已删）。`edgeEligibleAtPoint:` 遍历这些带子，按 `CGRectGetMinX(zone) < midX`
  认出左带还是右带，再各自向外放宽 `QLRTriggerSlack`。
  屏幕中部的拖动一律返回 NO，这样应用的滚动、翻页照常。scene 没有
  `systemGestureManager` 或 manager 不认 `addGestureRecognizer:withType:` 时会打日志放弃。
  两个坑：pan 的 `translationInView:` 在 Began 时约为 0，手指前 ~10pt 被识别阈值吃掉，
  所以真实按下点用 `location - translation` 反推，展开进度再加回
  `QLRPanTravelAllowance`（10pt）；`changed` 期间用「当前点 - 按下点」算位移。
  展开量是位移除以 `pullOutDistance`（设置面板的「划出距离」）：拖够这么远就完全展开，
  调大就要拖得更久，短促的误碰不会展开成菜单。
  `showTriggerZone` 打开时宿主在屏幕上画一条淡色的感应区，方便对准；横屏另有
  `showLandscapeTriggerZone`（「横屏时显示感应区」），因为横屏那条带子通常要一边调一边看。
  松手后 `openBundleID:index:`
  先看 `pullOverEnabled`：开了就问 PullOver X 托管，它不应（或没装）就照常全屏打开。
  **启动提示（1.5.1）**：偏好键 `showLaunchToast`（默认开）对每一种选中都显示——环上应用、圆盘
  正中的应用、系统功能（控制中心、通知中心、蓝牙、Wi-Fi、Siri、剪贴板、搜索台）和自定义 URL。`showLaunchToastForBundleID:`
  在菜单窗口的显示坐标容器上叠一张约 2 秒的深色毛玻璃圆角卡片，图标 + 一行状态 + 名称，轻微弹入
  后淡出；图标走 `QLRIconForBundleID`（应用图标 / 动作蓝色磁贴 / URL 粉紫磁贴），名称走
  `QLRAppForStoredEntry`，状态行对系统功能写「已选择」、其余写「正在打开」。`openBundleID:index:`
  一开始就调用它，所以在搜索台、系统动作和 URL 三条分支提前返回之前已经弹出。复用常驻菜单窗，
  不拦截触摸，也不依赖目标应用的启动回调。关闭开关后不显示。
  **横竖屏只认显示坐标**（这是横屏一直不工作的根因）：SpringBoard 自己的 scene 永远不转，
  设备横过来时 `scene.coordinateSpace.bounds` 仍是 430×932，只有
  `[UIScreen mainScreen].coordinateSpace.bounds` 变成 932×430。所以感应区、拖动位移、
  菜单几何、菜单窗口的 frame 全部按显示空间算（`QLRDisplayBounds()`）：
  `triggerZoneRectInBounds:QLRDisplayBounds()` 里的「左/右」就是用户看到的左右，横屏时
  自然落在两条短边上；唯一要换算的是手势给的点，经 `displayPointFromViewPoint:inView:`
  （`convertPoint:toView:nil` 再 `convertPoint:toCoordinateSpace:`）从 SpringBoard 的竖屏
  界面搬进显示空间。`touchStart`、`latestPoint`、`dragByDelta:` 的位移、
  `finishMenuAtPoint:` 的落点、`indexForPoint:` 全在显示空间。
  菜单窗口的 frame 是屏幕坐标，所以 `layoutContainerForScene:` 用 `QLRDisplayBounds()` 布局，
  `beginMenuAtPoint:` 的 `QLRMakeLayout` 同样用这个尺寸并记下 `menuBoundsSize`：菜单开着时设备
  转了，尺寸不等就收起菜单，而不是留一圈按另一个方向算的图标。
  `refreshStrip` 每 tick 都会重新布局窗口，转屏后 1 秒内自愈。
- `Sources/QLRMenuView.m`：中心按钮、图标环、6 种入场动画，除「从起手处飞出」外一切由 `progress` 驱动。
  图标是预渲染好的 `UIImage`，`progress` 变化只改 transform 与 alpha，不重绘图标。
  **「从起手处飞出」是逐个序列，不是齐飞**：它有自己的 `CADisplayLink`（`_flightLink`），
  `progress` 第一次变大时（`startFlightSequence`）开始计时，每个图标有自己的起飞时刻和
  飞行时长——第 i 个在 `i × gap` 时出发、飞 `QLRFlyDuration`（0.20s），落点用过冲缓动，
  所以最后一个落定比第一个晚一个 gap × (N-1)。`gap` 是 `MIN(0.025, 0.37/(N-1))`，
  N 多时整段错峰封顶 0.37s，免得 60 个图标要几秒。1.3.1 起这三个数是 1.3.0（0.30 / 0.038 / 0.55）
  全部除以 1.5 的结果，整段因此正好快 50%（17 个图标：0.85s → 0.57s）。`_itemFlight[i]` 只喂那一个图标的
  位置、缩放、旋转和 alpha；再与 `progress` 取小（`MIN(_itemFlight[i], progress*1.25)`），
  所以收起时不管飞到哪一步都一起回到起手处的扇面上。全部落定后 `_flightDone` 置位并停掉
  这个 link，日志 `edge fly: N icons, first down at Xms, all down at Xms` 一行收尾
  （实测 17 个是 327ms / 858ms，gap 约 34ms）。其余 5 种动画仍然只靠 `progress`。
  **动画速度（1.3.3）**：设置面板「外观 ▸ 动画速度」写 `animationSpeedPercent`（10–300，默认 100），
  `QLRSettings.animationSpeed` 读成倍数并夹到 0.1–3.0。三处按它缩放：宿主的展开跟随时间常数
  `QLRRevealFollowTau / 速度`（stepDrag 的缓动）、收起时长 `QLRCloseDuration / 速度`
  （`animateProgressTo:` 的调用点）、这里飞出序列的 `QLRFlyDuration`、gap 与整段错峰
  （`flySpeed`，`flightGapForCount:` 与 `stepFlight:` 里除）。脉冲、缩放、旋转都由 `progress`
  喂，progress 变快它们自然跟着快，不需要单独缩放。改完立刻生效：宿主收到偏好通知就 `reload`。
  **没有底盘**：菜单不画任何灰色圆盘或毛玻璃材质，屏幕上只有图标、中心按钮和几道光环。
  中心按钮的半径由 `QLRLayout` 给（约为图标直径），外面套一圈淡描边 `_centerRing`
  （粗细按图标大小取，画在中心图标外沿，不挡图标）；`isPointInCenter:` 的点按范围再放宽 6%，
  中心因此好按。中心优先：`indexForPoint:` 在落点属于中心时直接返回 -1，
  挨着中心的图标既抢不走中心，中心也抢不走图标。
  展开时打两圈脉冲：`_pulsesOn` 只在 `progress` 变大时置位，收起时立即隐藏（免得反向闪回来），
  两圈按 0.09s 错开、缩放 0.85→3.0、alpha 走正弦半波先亮后灭。
  图标的入场旋转复用动画参数里的 `spin`（乘 `1 - eased`）与缩放一起进 transform，过冲时自己回正。
- `Sources/QLRLayout.m`：纯几何，可用半径取 `min(width, height)/2 - 2`，圆心在 bounds 正中。
  几何只认传进来的 bounds，不用屏幕尺寸或安全区，横屏因此不会偏。中心半径
  `MAX(40, iconSize * 1.24)`（默认图标 36 时 44.6，直径约两个图标，原来是 0.62 倍），
  第一圈取 `MAX(iconSize * 1.75, 中心半径 + iconSize/2 + 1.5 × 图标间距)`——中心变大，
  图标就自动外移，永远不压在中心上；放不下时图标与间距一起按比例缩小（下限 22pt），
  最多 6 圈。`work/qlrlayouttest.m`（`work/` 不入库）编 `QLRLayout.m` 后离屏打印各种条目数
  下的圆环数、半径和「中心边缘到第一个图标的间隙」，改几何前后各跑一次。
- `Sources/QLRApps.m`：经运行时调用 LaunchServices 列应用、取图标、打开应用；图标与列表有缓存，
  `QLRWarmAppCache()` 在后台预热。列表包含**系统应用**（备忘录、计算器、Safari……）：
  `QLRProxyIsTileWorthy()` 只按 `-[LSApplicationProxy appTags]` 里有没有 `hidden` 判断，
  带这个标签的是各种 ViewService／内部服务（`AuthKitUIService`、`InCallService`、
  `ScreenshotServicesService`……），桌面上没有图标，从菜单打开也没有意义；
  只有 `com.apple.springboard`、`com.apple.webapp`（网页书签的空壳）与本 tweak 自己被额外挡掉。
  不要按 `applicationType` 或 `com.apple.` 前缀筛（旧版正是这样，系统应用全被挡掉了），
  也不要用 `isHidden`（这版 LaunchServices 没有这个选择器）或 bundle 路径
  （设置、Safari、相机这些不可删的仍在 `/Applications`，可删的系统应用在容器里，分不开）。
  名字用 `localizedName`，但 `QLRDisplayName()` 会给少数中英文名差得远的系统应用补上中文名
  （目前只有 `com.apple.shortcuts` → `Shortcuts（快捷指令）`）：设备语言是 en-CN，
  LaunchServices 只答 `Shortcuts`，选择页的搜索框按名字匹配，中文用户搜「快捷指令」以前什么都搜不到。
  英文名留在前面，列表仍按英文名排序。要再加名字就往 `QLRDisplayName()` 的 `aliases` 里添一条。
  图标在这里一次就「烘」成 64pt 的大图标位图
  （不少应用只装了 29/58pt 的小图标，直接放大只能每帧都过一遍缩放和模糊，
  展开时会明显掉帧）；`QLRDisplayIconForBundleID` 是那个绘制入口。
  打开应用有两步：`QLROpenBundleID` 只问 `LSApplicationWorkspace`（异步，立刻返回，
  可以在别的线程调），它答 NO 时 `QLRHost` 才回到主线程调 `QLROpenBundleIDFromSpringBoard`
  （最后兜底走 `launchApplicationWithIdentifier:suspended:`，只许在主线程用）。
  这个文件也编进设置包，供应用选择页列出同一批应用。
  **列表按 30 秒缓存**（`QLRFreshAppList()`/`QLRStoreAppList()`，锁是 `QLRCacheLock()`）。
  一次 `allInstalledApplications` 在设备上约 190–250ms（实测 337 个 bundle），而一页会问它好几次：
  首页两个应用行、选择页的「已选择」「系统功能」「已安装的应用」三段、勾一下重建一次，旧版还有
  `QLRAppWithBundleID` 对每个已选项各查一次全表（9 个已选就是 9 次 ≈ 1.7s，这正是点
  「环上的应用」卡一秒的原因）。现在 `QLRInstalledApps()` 命中缓存只花 0–1ms（实测
  `icli probe work/pickertest.js`：首次 182ms，之后 1ms、0ms），`QLRAppWithBundleID` 走同一份缓存的
  bundle id 字典。刚装的应用最多晚 30 秒出现，进程重启或缓存过期即可见。
  `QLRPreloadInstalledApps()` 在后台把列表填好，首页（`QLRRootListController`）的
  `viewDidLoad`/`viewWillAppear` 各调一次，所以点进选择页时列表已经在内存里。
- `Sources/QLRApps.m` 的 Wi-Fi 开关（菜单里的「Wi-Fi 开关」，1.3.2 修好）：iOS 17 的
  `SBWiFiManager` **没有** `-isWiFiEnabled`，只剩 `-isPowered` 和 `-wiFiEnabled`；1.3.1 及以前
  读的是那个不存在的选择器，读失败就当成「未知」，于是每次点都只发「打开」，Wi-Fi 本来就开着时
  看起来毫无反应。现在 `QLRWiFiPowerState()` 先读 `isPowered`、再读 `wiFiEnabled`，读不到才问
  MobileWiFi 的 `WiFiManagerClientGetPower`；`QLRWiFiSetPower()` 依次试
  `setWiFiEnabled:` → `setPowered:` → `WiFiManagerClientSetPower`（dlopen
  `/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi`，不链私有库）→
  `CWFInterface -setPower:error:`（dlopen CoreWiFi），**每一步都回读无线状态**（每 120ms 一次、
  最多 10 次），确认状态真的变了才停，返回 `via`（哪条路生效）和 `confirmed`。整条链放在串行队列
  `com.moveon.radial.wifi`（utility），因为回读要 sleep，不能占 SpringBoard 主线程；`QLRPerformAction`
  只负责把它丢过去，立刻返回 YES。实测（临时自测跑 `QLRPerformAction(@"action:wifi")` 两次）：
  `setWiFiEnabled:` 一步就确认，开→关→开，`restored: yes`。
- Siri（1.8.0）：动作表加了 `action:siri`（名字「Siri」，蓝磁贴 `mic.fill`），在设置页的「系统功能」
  段里。`QLRActivateSiri()` 走私有框架 `SiriActivation`（`QLRClassNamed` 按名字加载，不链私有库）：
  `+[SiriActivationService service]` 然后
  `-activationRequestFromSimpleActivation:0`（签名 `v@:q`，只能在 SpringBoard 进程里调——在别的进程
  取 service 会拉 SpringBoardUI 并被它的断言打崩）。真机验证过：调用后前台变成 `com.apple.siri`。
  和其余动作一样由宿主在主线程、菜单收起后经 `QLRPerformAction` 执行。
- 「剪贴板」（1.8.1）：动作表加了 `action:kayoko`（名字「剪贴板」，蓝磁贴 `doc.on.clipboard`），
  它唤起 Kayoko（`github.com/mlgm66/Kayoko`）的剪贴板面板。Kayoko 不是 App、没有 URL scheme，
  也从不 hook `openURL`，唯一的外部入口是它在 `Core/KayokoCore.m` 里监听的 Darwin 通知
  `com.mlgm.kayoko.core.show`（旧版 `dev.traurige.kayoko.core.show`、
  `codes.aurora.kayoko.core.show` 同样认，`…core.hide` 收起）。`QLRShowClipboardPanel()`
  就只发这一条通知；Kayoko 自己的开关关着、设备锁屏或面板宿主还没建好时它会直接忽略，
  所以这一项**只在装了 Kayoko 时出现**：`QLRKayokoInstalled()` 先看 `KayokoCoreRuntime` 类
  （SpringBoard 里 tweak 已注入），设置进程里看 dylib 是否存在——路径由运行时 `dlsym` 到的
  roothide `jbroot()` 拼，rootless 退到 `/var/jb/…`，绝不写死 install root。
- 「搜索台」（1.4.3）：`QLRActionTable()` 多了一条 `action:search`（名字「搜索台」，符号
  `magnifyingglass`），所以它自动出现在设置页「菜单里的应用」选择页的「系统功能」段里，像别的系统功能
  一样能加进菜单（圆环、中心都行）。它不是系统动作：`QLRPerformAction` 见到它直接返回 NO，
  `QLRHost -openBundleID:index:` 用 `QLRIsSearchActionBundleID()` 认出它后收起菜单，再在主线程用
  `QLRSearchPanel` 打开搜索面板。`Sources/QLRSearchPanel.{h,m}` 是一个独立窗口
  （`QLRSearchWindow`，`canBecomeKeyWindow` 返回 YES，层级在 StatusBar 之上）——菜单窗口故意不收
  触摸、也永不当 key，输入框在那里拿不到键盘，所以必须另开一个能当 key 的窗口。面板里是
  `UISearchTextField`（placeholder「搜索应用」）加一张列出全部已装应用的 table（图标走
  `QLRDisplayIconForBundleID`），边打边按名字或 bundle id 过滤；点一行先关面板再走
  `openBundleID:index:-1` 打开应用，点面板外的暗区或按 return 选第一条即关。窗口仍是 scene 的竖屏
  矩形，卡片装在按显示空间取逆变换的 container 里——和菜单同一套几何，`Sources/QLRDisplaySpace.{h,m}`
  已把 `QLRDisplayBounds()`／`QLRViewToScreenTransform()`／`QLRDisplayToViewTransform()` 抽出来给宿主和
  面板共用（宿主里原来那几份 static 已删）。转屏时 `refreshStrip` 发现面板的 `displaySize` 变了就
  收起面板；面板开着时宿主的边缘手势在 `gestureRecognizerShouldBegin:` 一律返回 NO。
- 环上应用排序（1.4.4）：`Prefs/Sources/QLRItemsOrderController.{h,m}` 是首页「调整圆环顺序」那行打开的页。
  它是一个普通的 `UITableViewController`（自己的 `init` 里调
  `initWithStyle:UITableViewStyleInsetGrouped`，因为基类推页写死 `[[page alloc] init]`），进页即
  `setEditing:YES` 常驻编辑态；每行是 `items` 里一个条目的图标加名字（`QLRAppForStoredEntry` +
  `QLRDisplayIconForBundleID`，系统功能条目一样画）。`editingStyleForRowAtIndexPath:` 一律返回 None，
  所以只有右侧的拖动把手，没有删除按钮；`tableView:moveRowAtIndexPath:toIndexPath:` 就地重排后立刻
  `QLRDomainSetValue(@"items", …)`，宿主收到变更通知就 reload，松手即生效。右上「按名字」把当前条目
  按名字重排并保存，条目少于 2 个时禁用。一个都没选时只显示一行灰色「还没有选应用」：空选择时圆环
  本来就是全部应用按名字排，没有顺序可调。这张表不删条目，去掉应用仍回「环上的应用」取消勾选。
- `Sources/QLRPullOver.m`：可选地把菜单里选中的应用交给 PullOver X 分屏（
  `https://github.com/HenryMoveOn/PullOver`），让它在小窗里起来、前台的应用留在原处。
  不链任何 PullOver 库，也不硬编码类名以外的路径：`NSClassFromString(@"POXExternalAPI")`
  取到类、确认它认 `openApplication:completion:`，用 `dispatch_once` 缓存，经 `objc_msgSend`
  发包。`QLRPullOverAvailable()` 不在就直接放弃；`QLRPullOverOpenBundleID` 的 completion
  只在 PullOver 真给了「已托管」时才 YES，其余（不可用、不支持、忙、失败、超时）一律让
  宿主照常全屏打开，所以点了绝不会没反应。日志 category `radial.pullover`。
- `Sources/QLRFrameRate.m`：SpringBoard 里 ProMotion 只在 Info.plist 带
  `CADisableMinimumFrameDurationOnPhone` 时才会超过 60 Hz，而 SpringBoard 自己的 plist 不带。
  这里给 SpringBoard 的 bundle 代答这个键（不写盘：系统卷是只读的），让 `preferredFrameRateRange`
  真能到 120 Hz。`QLRFrameRatePlistAsks()` 是代答次数，0 说明 CoreAnimation 另走一路，
  展开就还是 60 Hz。
- `Sources/QLRSettings.m`：偏好域 `com.moveon.radial`，Darwin 通知
  `com.moveon.radial/changed` 通知 SpringBoard 重新读取；`showLaunchToast` 默认 YES，控制选中任意
  菜单项（应用、圆盘正中、系统功能、URL）后是否弹出短暂提示。
- `Prefs/Sources/QLRRootListController.m`：设置面板首页。**行不是从 Root.plist 读的**，而是在
  `buildSpecifiers` 里造：开关行直接写偏好域，值行把当前选项写进标题（`图标大小：标准`）并
  push 对应的选项页，三个应用行（环上的应用 / 调整圆环顺序 / 圆盘正中）在标题里写已选数量或应用名。所以
  面板上不出现任何原始数字。五个数字行（感应区宽度、感应区高度，竖屏与横屏各一对，加上
  「划出距离」）是唯一的例外：拖动本身要看得见数字，所以它们由页面自己画（见下一条）；
  每个行自己存 `qlrKey`，
  由 `readNumber:`/`setNumber:` 读写偏好域并发 `com.moveon.radial/changed`。
  `viewWillAppear` 会重建一次行，从选项页返回时标题就跟着变了。
  `Prefs/Resources/Root.plist` 只剩标题和一个空 `items`，因为 Preferences 会按这个名字向
  bundle 要行；首页自己造 specifier，不读它。
- `Prefs/Sources/QLRSliderValueCell.h/.m`：数字行本身的视图——左边标题、右边一条 `UISlider`，
  行尾是当前数值（等宽数字、可点）。**点数字弹出输入框**（`UIAlertController` + 数字键盘），
  输入只有数字、范围外的值被夹回 `low..high`、整点存储，提交后与拖动走同一个 `changed` 块，
  写回偏好域并发通知，所以滑块、数字、tweak 读到的永远是同一个值。行高 44，与框架自己的
  滑块行一致；`presentAlert:` 从 `nextResponder` 里找最近的 controller 再取最上层 presented
  来弹（表格 cell 自己不在响应链顶端）。
  首页的 `typedSliderRow:` 给行挂 `qlrKey`/`qlrFallback`/范围/单位，`cellForRow:inTable:`
  返回这个 cell，`heightForRow:` 答 44——框架不再画这一行（`cell:PSSliderCell` 只是声明它是个
  数字行），所以框架那条 `defaults`/`min`/`max` 写路径不参与。
- `Prefs/Sources/QLRTableController.m`：所有页的基类（`PSListController` 子类）。每页只造一个
  扁平的 specifier 数组，基类按 `PSGroupCell` 自己切段：`numberOfSectionsInTableView:`、
  `tableView:numberOfRowsInSection:`、行号映射、高度、cell、点击，以及「点行 → push 详情页」。
  **整张表都由这个基类自己画，一条也不问框架**（1.4.0「环上的应用」多点几次显示错乱的根因）：
  - 段数、行数、行号一律自己答。交给框架，它答的是它自己那份旧页面（页面重建过行以后就落后
    一段），表格就会为一段页面里已不存在的行来要高度或 cell，框架按旧行号去索引新的
    specifier 数组，就是 `-[__NSArrayM objectAtIndex:]` 越界闪退——搜索把 134 行缩成 1 段时必犯。
  - 组标题与脚注也自己画（`QLRSectionView` + `titleForSection:`/`noteForSection:`，文字取自
    本页自己的 group specifier）。框架的 `titleForHeaderInSection:` 读的是它那份旧页面，重建后
    标题会落到别的段上，group 行干脆被当成普通行画出来。
  - 普通行（开关、按钮、跳转、纯文字）都由 `plainCellForRow:inTable:` 按 `cellType` 造普通
    `UITableViewCell`（`QLRRowCell`）。框架刷新时会对屏幕上的 cell 发 `setSpecifier:`、
    `reloadFromSpecifier:`、`setValue:` 等消息，`QLRRowCell` 一律空实现，内容不被它改。
  - 开关行由基类自己接：`switchCellForRow:` 造带 `UISwitch` accessoryView 的 cell，值问
    `valueForSwitchRow:`，翻动交 `setValue:forSwitchRow:`。基类这两个方法读写行的
    `qlrKey`（缺省用 `qlrFallback`），页面可以覆盖成自己的选择表（应用选择页就是这么做的）。
  - `reloadSpecifiers` 只 `reloadData`，永远不走 `[super …]`。框架那套按它自己的模型重画，
    页面的行一重建两边就不同步。
  - **表头对齐也要自己答**（1.6.0 修）：框架的 `tableView:titleAlignmentForHeaderInSection:`
    从它自己那份「按 plist 分组」的段记录里取，页面自建行时那份记录是空的，索引 0 就
    `__NSArrayM` 越界闪退（1.6.0 的快捷方式页一推入就崩）。基类把表头、表尾两个对齐方法
    都实现成返回 0：这两页的标题和脚注本来就由 `QLRSectionView` 自己画，框架那套表头用不到。
  `rowAtIndexPath:` 对越界或落在下一段 group 行上的行号返回 -1，基类对 -1 不再问框架，
  高度给 44（`QLRRowHeight`，estimated 也答同一个数）、cell 给一个空 `QLRRowCell`。
  `buildSpecifiers` 是「重新显示这一页时要先填好的行」，`viewWillAppear` 走它而不是把
  `_specifiers` 置空，所以在框架刷新之前行就已经在了。
- `Prefs/Sources/QLRChoiceController.m`：所有值行的选项页（触发边缘、感应区位置、
  图标大小、图标间距、展开动画）。每行两行字：选项名 + 一句说明，行高 58。它是
  `QLRTableController` 的子类：只实现 `cellForRow:inTable:` 画自己的行（右侧打勾），
  表格其余一切——段数、行数、高度、组标题与脚注、`reloadData`——都走基类。行里存的是普通
  `QLRChoiceCell`，它把框架刷新时会发的 `reloadFromSpecifier:`／`setSpecifier:` 空实现掉。
- `Prefs/Sources/QLRChoices.m`：选项表与偏好域的读写（`QLRDomainValue` / `QLRDomainSetValue`，
  后者写值并立刻发 `com.moveon.radial/changed`）、当前值、当前选项的标题、每页的说明文字。
  默认值和 `Sources/QLRSettings.m` 里的兜底值必须一致。
- `Prefs/Sources/QLRAppPickerController.m`：应用选择页，`QLRItemsPickerController`
  多选写 `items`（勾选顺序就是菜单里的顺序），`QLRCenterPickerController` 单选写
  `centerBundleID`；两者都自己 `CFPreferencesSetAppValue` + 发 Darwin 通知。
  已勾选的项固定排在最上面的「已选择」组里（上面是环上要按的次序），下面才是面板、系统功能、
  应用快捷方式、自定义 URL 与「已安装的应用」；勾一个就 `addObject` 到选择末尾、取消就从列表里回来。
  表格头是 `UISearchBar`（`tableView` 的 `tableHeaderView`），输入即筛：匹配不区分大小写与
  重音，名称和 bundle id 都算；有搜索词时整页换成一张扁平的结果表（「与『…』匹配的 N 项」），
  没匹配就只剩一行说明。清空搜索框回到完整列表。
  这一页不覆盖 `reloadSpecifiers`（基类只 `reloadData`，表全由基类画），只实现
  `valueForSwitchRow:`／`setValue:forSwitchRow:`：开关的开关状态就是「这个 bundle id 在不在
  当前选择里」，翻动就 `setApp:` 写偏好并发通知、再重建行——点中的项因此从下面的分组移到
  最上面的「已选择」里，行数与段头一次刷新对齐，不会错位。
- URL 条目（1.5.0）：同一页右上角的「添加 URL」弹两格输入框（名称可留空，留空就拿 URL 当
  名字；URL 必须带完整协议，`QLRValidatedURLString` 校验，http/https 还要求有 host），
  「添加」就新建一个独立条目并自动勾上，可以连着加多个。每个 URL 是偏好域 `urlItems` 里的
  一条 `{id: UUID, name, url}`，`items` 里对应 `url:<id>`（`QLRURLPrefix`），所以它和应用
  共用同一套选择、排序和 68 上限：满了再勾照样挤掉 `items` 里最早的一条，但 `urlItems` 里
  的记录留着，取消勾选后还能在「自定义 URL」组里选回来。这组排在「系统功能」之后，
  搜索也覆盖名字与 URL 本身。环上的图标由 `QLRURLIcon` 现画：粉→紫圆角磁贴加白色 SF Symbol，
  按 scheme 选 `globe`／`envelope.fill`／`phone.fill`／`link`（最小边 24pt），画一次进缓存。
  松手时 `QLRHost` 认出 `url:<id>` 就**跳过 PullOver**，回主线程 `QLROpenURLString` 交给系统
  `openURL:`；日志只打 `URL request opened|refused`，不打地址（URL 里可能有 token）。
  记录已删、`items` 里还剩 `url:<id>` 时，环上显示「已删除的 URL」占位，选它不打开任何东西。
- 面板 1–3（1.6.0，1.7.0 由「第二圈」改成居中卡片）：主环上可以放三个「面板」条目，松手不打开
  应用，而是在屏幕正中弹出这个面板的**卡片**（`Sources/QLRPanelView.{h,m}`，自己一个窗口）。
  宿主 `#pragma mark - Panels` 里 `presentPanelForEntry:` 先收掉主菜单，再把
  `appsForPanelEntry:` 读到的条目交给 `+[QLRPanelView presentInScene:entry:title:apps:]`。
  卡片是深色毛玻璃、圆角 28 的方片，标题「面板 N」下面一行小字「N 个条目 · 点空白处收起」；
  条目按屏幕宽度排 3–6 列（竖屏 4 列，横屏卡片宽到 560 时 6 列），每格 50pt 图标 + 名字
  （11.5pt、最多两行）。快捷方式在名字下再写一行所属 App——同一个 App 的快捷方式图标完全一样，
  名字加这个 App 名才分得清哪个是哪个；系统功能写「系统功能」、URL 写「链接」、面板写「面板」、
  App 自己不带这一行。条目多了卡片限高（屏幕高 − 96）后在卡里滚动，不再做第二圈。
  点一格 `panelView:didChooseEntry:index:` → 卡片淡出后 `openBundleID:index:`；点卡片外暗区
  `panelViewDidRequestDismiss:` 收起；视图自己先关窗再回调，宿主只清 `panelView`。
  卡片窗口照搜索台那套按显示空间建（scene 的竖屏矩形 + 容器的映射逆变换），横竖屏都居中；
  转屏时 `refreshStrip` 比较 `panelView.displaySize` 与当前显示，不同就收起。
  空面板弹一张「还没有条目」的提示卡（`showToastWithIcon:name:status:`，不受
  `showLaunchToast` 开关约束）。面板条目存在 `panel1Items`／`panel2Items`／`panel3Items`，
  环上对应 `panel:1`…`panel:3`（`QLRPanelPrefix`、`QLRPanelNumberForEntry`、`QLRPanels()`，
  图标是 `QLRPanelIcon` 画的蓝/绿/橙数字方块）。面板里的条目和主环同一种东西（应用、系统功能、
  快捷方式、URL），共用同一套选择页与 68 上限，但面板页不再列「面板」本身，避免套娃。
  偏好变更、关开关、横屏被禁用或转屏（尺寸不同）都会把开着的面板收起。
  老做法（1.6.0–1.6.1）是在菜单窗里再铺一圈 `QLRMenuView`，菜单窗要临时 `touchable`、
  根视图要临时收触摸才点得动；换成独立窗口后这些都删了，菜单窗始终不碰触摸。
- 应用快捷方式（1.6.0，1.6.0 第二轮改为按 App 两步选择）：环上放的是**应用自己注册的**
  快捷方式，条目写成 `shortcut:<app bundle id>:<快捷方式 type>`（`QLRShortcutPrefix`、
  `QLRSplitShortcutEntry`／`QLRShortcutTypeForEntry`／`QLRShortcutBundleIDForEntry`）。
  选择页的「应用快捷方式」组只有一行链接「选择应用的快捷方式」，点进
  `QLRShortcutPickerController`（两态同一个类，`selectionKey` 由推它的页给，所以主环与面板共用）：
  第一页列有快捷方式的应用（`QLRShortcutApps()`），点一个进第二页列该应用的快捷方式
  （`QLRShortcutsForBundleID:`），点一下就是勾选/取消，写的是同一个偏好键，68 上限同一套。
  **开关行走基类的 `valueForSwitchRow:`／`setValue:forSwitchRow:`**：这两行的 specifier 带的是
  `qlrBundleID` 与 `setShortcut:forSpecifier:`，而基类只认 `qlrKey`，所以页面必须自己覆写这两个
  方法（转调 `shortcutSelected:`／`setShortcut:forSpecifier:`）——1.6.0 第一版没覆写，结果每行
  都显示成「已选上」、点它却什么都不写，面板的「已选择」自然一直是空的。**两步页都有搜索框**
  （`installSearchBar`，和选择页一样挂在 `tableHeaderView` 上，`searchQuery` 在 `rowsForApps`
  与 `rowsForApp` 里过滤名字和 bundle id／type），没匹配时给一行「没有匹配的…」。
  面板里已选的快捷方式照常出现在「已选择」组。
  **列表从哪来**：设置进程没有 SpringBoard 那种应用列表，也不能去问应用。所以 SpringBoard 侧的
  `QLRRefreshShortcutCache()` 读 `SBApplicationController.allApplications`，对每个应用取
  `staticApplicationShortcutItems`（iOS 17 在 `app.info` 上，先试 app 再试 info）与
  `dynamicApplicationShortcutItems`，按 `type` 去重、每应用最多 32 条，把
  `[{bundle, [{type, title}]}]` 写进偏好域 `shortcutCache`，然后发 Darwin 通知
  `…/shortcuts`。`QLRHost.start` 启动时收一次；设置页每次进两步页发 `…/shortcuts/refresh`，
  宿主收到就重收一次（缓存只在需要时才花那 190–250ms 的列表开销）。
  **执行**：`QLRActivateShortcutEntry` 在主线程向 `SBApplicationController` 要回该应用对象，
  重新取一遍快捷方式对象（不信缓存），按 `type` 选中，再调类方法
  `+activateShortcut:withBundleIdentifier:forIconView:`——iOS 26 起这个方法从 `SBIconView`
  搬到了 `SBHIconViewApplicationShortcutsContextMenuProvider`，两个都试（照 RemoteCompanion
  的 `RCQuickActions` 做法）。`QLRHost openBundleID:index:` 里原生快捷方式在 URL 分支**之前**
  单独一支，绝不再走 `QLRURLStringForEntry`。
  **图标**：`QLRShortcutIcon` 现在画应用自己的图标，右下角一枚青绿圆角标 + 白色闪电，一眼看出
  「这是某个应用的快捷方式」而不是那个应用本身。
  **旧条目兼容**：1.6.0 第一版那条 `shortcut:<id>`（无冒号）+ URL scheme 表仍在
  （`QLRLegacyShortcutTable()`／`QLRLegacyShortcutRecord()`），已选的老条目继续按 URL 打开，
  图标仍是青绿渐变磁贴 + 符号，但选择页不再列出它们——新加的一律走两步页。
  加新能力就改 `QLRRefreshShortcutCache()`，不要往表里加行。

## 已知取舍

- 感应区（默认：右边缘、深 28pt、高 640pt、居中）归 tweak 所有：起点落在这一块里的拖动会被
  系统手势抢走，应用自己在那一块的手势收不到。屏幕中部的触摸照常交给应用。触发边缘选「左右都行」
  时两条边各占一块，中间照样归应用。
- 设置面板在 设置 ▸ 圆形快捷菜单：开关（启用、横屏、振动、选中菜单项时显示提示）；「从哪条边划出来」里是显示感应区
  （屏幕上淡淡画出那些带子）、触发边缘（左/右/左右都行）、感应区宽度、感应区高度、感应区位置
  （贴顶/居中/贴底）、划出距离（拖多远才展开）；「横屏的感应区」里是同样的宽度、高度、位置，
  横屏单独一套；「外观」里是图标大小、图标间距、展开动画、动画速度（10%–300%）；
  「菜单里的应用」里是环上的应用、
  圆盘正中与面板 1／2／3；「打开应用的方式」里是「用 PullOver 分屏打开」和「选中菜单项时显示提示」；最后一行恢复默认。值行只显示中文
  选项名；六个数字行显示数字，数字本身可点，点了可以直接键入数值。
  偏好域键：`enabled`、`side`、`landscapeEnabled`、`hapticsEnabled`、`showLaunchToast`、`iconSize`、
  `ringGap`、`animationStyle`、`animationSpeedPercent`、`centerBundleID`、`items`、`urlItems`、
  `panel1Items`、`panel2Items`、`panel3Items`、
  `triggerWidth`、`triggerHeight`、
  `triggerPosition`、`landscapeTriggerWidth`、`landscapeTriggerHeight`、
  `landscapeTriggerPosition`、`pullOutDistance`、`showTriggerZone`、`pullOverEnabled`。
  没设过 `items` 时把按名字排序的全部应用（系统应用在内）都放上去，
  上限 `QLRMenuMaxItems`（68，原版的上限）——环数自动增加到最多 6 圈，图标按需缩小到 22pt 为止，
  68 个在 iPhone 16 Pro 上约 4 圈、图标缩到 30pt 出头。选项页勾满 68 个再勾会挤掉最早的那个。
- 「边缘内滑返回」（感应区里轻滑一段就模拟左边缘滑动返回，带一个跟着拖动的箭头）是另一个项目
  的功能，1.4.2 已从本 tweak 整组删除：`backEnabled` 偏好、`Sources/QLRBack.{h,m}`、
  `Sources/QLRBackView.{h,m}`、`QLRHost` 里的返回判定与 `QLRHost` 的 `scenePointFromDisplayPoint:`
  都没了。别再往回加；这里的感应区拖动只属于圆形菜单，没划满「划出距离」就松手什么都不做。
- 「用 PullOver 分屏打开」默认关：PullOver X 不是所有人都有，装没装都照常能装这个 tweak。
  它开着但 PullOver 没装、没开或被占用时照常全屏打开，只有「已托管」才算分屏。
- 应用快捷方式只是一个 URL scheme：对应的应用没装、或那个 scheme 在这版应用里不再有效时，
  系统 `openURL:` 会失败，屏幕上看起来就是点了没反应（日志里是 `url invalid`，因为 `QLROpenURLString`
  拿不到可用的 URL 或系统拒绝）。这一层不做额外提示。
- 面板里的条目按勾选顺序排列，暂时没有像主环那样的「调整顺序」页。
- 应用选择页每次进页面现查应用列表；装了特别多应用时，第一次进页面要等都列出来（有搜索框，
  但搜索本身也在这份列表上筛，列表没读到之前搜不到东西）。

## 验证

`apelin_package_install` 安装后 `apelin_package_confirm_loaded`（SpringBoard）确认加载；
行为靠日志确认，subsystem 是包 id `com.moveon.radial`、category `radial.host`
（PullOver 那条支路是 `radial.pullover`）。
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
（`side` 可能是 `left`/`right`/`both`；依次是竖屏感应区宽×高@位置、横屏那一套、图标大小），所以改 `triggerWidth` 再滑动可以验证
偏好是否被读到：宽度调大后起点更靠内也应该 `eligible 1`（例如宽度 60 时从 `380,400` 起手；
默认 28 时 `gestureRecognizerShouldBegin:` 返回 NO，连 `edge drag` 都不打）。
用 `icli prefs write com.moveon.radial triggerWidth 60 --type float --notify com.moveon.radial/changed`
改，测完写回 28。高度与位置同理：把 `triggerHeight` 调到 200、`triggerPosition` 到 0，
从 `424,150` 起手应该 `eligible 1`，从 `424,700` 起手应该什么都不打。

设置面板本身可以不开屏就冒烟测：`icli probe` 里读 `api('env.info').jbroot` 拼出
`/Library/PreferenceBundles/Strawberry.bundle`，`NSBundle load` 之后 `alloc/init` 一个控制器，
`loadView` + `viewDidLoad` + `viewWillAppear:NO`，然后逐页走：`specifiers` 里数 group 与非 group，
对每个 `tableView:numberOfRowsInSection:` 求和，必须等于非 group 的 specifier 数；段数必须等于
group 数；多出来的段必须 0 行。三个页面都过一遍：`QLRRootListController`、
`QLRItemsPickerController`、`QLRCenterPickerController`。
选择页还要走搜索这条最窄的路径——`[vc searchBar:textDidChange:]` 写一个匹配很多的关键词、
一个匹配不到的关键词、再清空（1 段 → 3 段 → 1 段），每次都要用上面的算法重新数一遍；
再对一个未勾选的项 `setApp:forSpecifier:` 勾一下、取消，确认它移进「已选择」组、行数仍对得上；
最后拿几个已经不存在的行号（0/1/5/15/40 段 0）调一次
`tableView:heightForRowAtIndexPath:` 与 `tableView:cellForRowAtIndexPath:`，不许抛异常。
这套走完不抛异常才说明「行数与 specifier 不一致」那个闪退（`-[__NSArrayM objectAtIndex:]`）
没回来。**注意 `_specifiers` 是 `NSMutableArray`，`appSelected:` 返回的是 `NSNumber`**，
probe 里要比 `String(...) === 'false'`，`Number(x)` 之类的会永远当成真。
这个方法测不出界面长什么样，搜索框的键盘、置顶组的样子还得请用户自己在 设置 里看。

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
