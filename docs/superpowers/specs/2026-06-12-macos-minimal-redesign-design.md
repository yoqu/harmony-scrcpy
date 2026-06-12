# macOS 桌面端极简化重设计 — Design Spec

日期:2026-06-12
范围:`mac/Sources/HarmonyMirror`(SwiftUI 界面层)+ `AppModel` 状态层。不改动 HarmonyKit 引擎、设备端 HAP、视频/输入协议。

## 目标

1. 窗口锁定手机屏幕比例,画面全出血,彻底消除左右黑边。
2. 控制集中到底部悬浮栏:设备信息居中、功能按钮靠右、连接模式状态 icon 靠左。
3. 启动/停止合并为单个互斥按钮;删除刷新按钮(改为后台自动轮询设备)。
4. 连接模式仅以状态 icon 呈现,点击后才弹出选择菜单。
5. 兜底完整:未安装 HAP 时提供引导面板与一键安装;hdc 缺失、无设备、断线等场景均有明确指引。

## 1. 窗口与画面

- `WindowGroup` 改用 `.windowStyle(.hiddenTitleBar)`,内容区只有镜像画面(全出血 ZStack);红绿灯按钮悬浮于画面左上角(`titlebarAppearsTransparent` + `fullSizeContentView`)。
- 新增 `WindowAspectLock`(NSViewRepresentable 取到 NSWindow),设置 `NSWindow.contentAspectRatio`:
  - 未连接:默认比例 9:19.5。
  - 连接后读到 `deviceSize` 立即更新比例,并就地等比调整窗口尺寸(保持当前宽度,按新比例算高度,限制在屏幕可见范围内)。
- 用户可任意缩放窗口,系统级保证比例不变 → 无黑边。`windowResizability` 不再用 `.contentSize`。

## 2. 悬浮控制栏

- 形态:半透明毛玻璃圆角条,悬浮于画面底部内侧(距底边 ~12pt)。
- 显隐规则:
  - `idle / stopped / connecting / reconnecting`:常驻显示。
  - `streaming`:自动隐藏;鼠标进入窗口底部 ~100pt 热区时淡入,鼠标离开热区且无交互 2s 后淡出(弹窗/菜单打开期间不隐藏)。
- 布局(左→中→右):
  - **左:连接模式状态 icon**。⚡=实时,📷(camera 图标)=截图;Auto 模式显示当前实际生效路径的 icon 并叠加小 "A" 角标。点击弹出 popover 选择 Auto / Real-time / Screenshot;切换后若已连接则自动按新模式重连。
  - **中:设备信息居中**。设备名 + 分辨率(如 `P60 Pro · 1260×2720`);未选设备时显示"未发现设备"。
  - **右:单个启动/停止按钮 + ⋯ 功能菜单**。
    - 启动/停止互斥单按钮:`idle/stopped` → ▶(无设备时禁用);`connecting/reconnecting` → ⏹(可中断);`streaming` → ⏹;`isBusy` 时显示 spinner 并禁用。
    - ⋯ 菜单项:**切换设备**(子菜单,实时设备列表,勾选当前;选择后自动切换连接)、分隔线、Back / Home / Power(未连接时禁用)、分隔线、"安装设备端应用…"(打开引导面板)。
- 控制栏位于镜像 NSView 之上,点击不穿透到设备输入。

## 3. 设备发现(删除刷新按钮)

- `AppModel` 启动后台轮询 Task:每 2.5s 执行 `hdc list targets`(仅列表,不逐台 describe;新出现的 serial 才 describe 一次并缓存)。
- 插入设备:列表即时更新;若当前无选中设备则自动选中第一台。
- 拔出设备:从列表移除;若是当前串流设备 → 干净断开,回到占位页并提示"设备已断开"。
- hdc 不存在时不轮询。

## 4. 占位页(未连接状态的画面区)

按优先级显示:

1. **hdc 缺失**:图标 + 标题"未找到 hdc 工具链" + 安装指引(安装 DevEco Studio 或 Command Line Tools,可配置 `HM_HDC` 路径)+ "重新检测"动作。
2. **无设备**:"请用 USB 连接 HarmonyOS 设备并开启 USB 调试",带轮询中的微动效;设备出现后自动消失。
3. **有设备未连接**:设备名 + 大号 ▶ 按钮(与底栏启动按钮等价)。

## 5. HAP 引导面板(SetupGuideView,sheet)

入口:① ⋯ 菜单"安装设备端应用…";② Auto 模式降级截图时,底栏中部出现"⚡ 启用实时模式"轻提示,点击打开。

面板为分步检测清单,每步实时检测并给出动作:

1. hdc 工具链 — ✅/❌(❌ 给安装指引)。
2. 设备已连接 — ✅/❌。
3. 设备端 HAP(`com.harmonymirror.stream`)已安装 — ❌ 时检测签名条件:
   - 仓库内存在 DevEco 签名产物(`device/**/*-signed.hap`)或 `signing/signing.env` → 显示 **"一键安装"** 按钮,内部调用 `scripts/install_and_run.sh <serial>`,面板内实时滚动输出日志;成功后自动按实时模式重连。
   - 缺签名材料 → 展示图文教程:开启 DevEco 自动签名步骤、可复制命令(`bash scripts/install_and_run.sh`)、指向 `docs/SIGNING.md`;并说明"在此期间截图模式可正常使用"。
   - 仓库根定位:依次尝试 `HM_REPO_ROOT` 环境变量 → 从可执行文件路径向上查找含 `scripts/install_and_run.sh` 的目录;找不到则隐藏一键按钮,仅显示教程。
4. 安装完成后提示:"在手机上点击 Start Mirroring 并允许屏幕捕获",随后建议按 Home 将捕获应用退到后台。

## 6. 兜底完整性矩阵

| 场景 | 行为 |
|---|---|
| hdc 不存在 | 占位页指引(见 §4),不轮询、启动按钮禁用 |
| 无设备 | 占位页提示 + 持续轮询自动发现 |
| HAP 未装(Auto) | 自动降级截图 + 底栏"启用实时模式"入口 → 引导面板 |
| HAP 未装(Real-time) | 停止并直接打开引导面板 |
| 实时流 8s 未出帧(Auto) | 保留现有自动降级截图 |
| 串流中掉流 | 保留 1s 退避自动重连(现有逻辑) |
| 串流中设备拔出 | 轮询检测到消失 → 干净断开 → 占位页 + 提示 |
| 手机未授权捕获 | connecting 覆盖层文案:"在手机上点击 Start Mirroring 并允许捕获" |
| 端口转发失败 | Auto 降级截图(现有);Real-time 报错并提示重试 |

## 7. 代码结构

```
mac/Sources/HarmonyMirror/
  AppMain.swift            # hiddenTitleBar、窗口配置
  ContentView.swift        # 重写:全出血 ZStack(镜像/占位/覆盖层/悬浮栏/引导sheet)
  ControlBar.swift         # 新增:悬浮栏 + 模式 popover + ⋯ 菜单 + 显隐逻辑
  SetupGuideView.swift     # 新增:HAP 引导面板(检测步骤 + 一键安装 + 日志输出)
  WindowAspectLock.swift   # 新增:NSWindow contentAspectRatio 锁定与更新
  MirrorSurfaceView.swift  # 不变(渲染与输入)
  AppModel.swift           # 轮询任务、toggleConnection()、HAP/签名检测、引导状态
```

`AppModel` 新增:`startDevicePolling()`、`toggleConnection()`、`hapInstalled: Bool?`、`signingAvailable: Bool`、`installer`(运行脚本、流式日志)、`activePathIsRealtime`(供模式 icon 显示实际路径)。

## 8. 测试与验证

- HarmonyKit 现有单测不受影响(界面层无单测基建,Swift Package 的 GUI 部分以手动验证为主)。
- 可单测的纯逻辑抽出:模式 icon 决策(mode + 实际路径 → icon)、仓库根查找、启动/停止按钮状态机 → 放入 HarmonyKit 或独立可测函数,补充 XCTest。
- 手动验证清单:无黑边缩放、比例锁、单按钮状态流转、模式切换重连、拔插设备、未装 HAP 引导全流程、一键安装日志、截图兜底。

## 非目标

- 不改设备端 HAP、流协议、输入注入方式。
- 不做多窗口/多设备同屏。
- 不做录屏、截图保存等新功能。
