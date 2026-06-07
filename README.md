# DeskPet

DeskPet 是一个基于 **Swift + AppKit + MVVM** 的 macOS 桌面宠物应用。  
当前版本聚焦单宠物桌面悬浮、素材切换、交互动作、音频反馈和控制面板管理。

## 技术栈

- Swift (macOS AppKit)
- MVVM
- AVFoundation（音视频播放）
- JSON 持久化（用户配置）

## 最简专业架构（当前建议）

```text
deskpet/
├── App/                         # 应用入口与全局状态
│   ├── main.swift
│   ├── AppDelegate.swift
│   └── AppState.swift
│
├── Core/                        # 核心基础能力（不含业务）
│   ├── Window/
│   │   ├── FloatingPetPanel.swift
│   │   └── FloatingPetWindowController.swift
│   └── Media/
│       └── PetAssetResolver.swift
│
├── UI/                          # 视图层（AppKit）
│   ├── FloatingPet/
│   │   ├── AppKitFloatingPetView.swift
│   │   └── FloatingPetViewModel.swift
│   └── Panels/
│       ├── ControlPanelWindowController.swift
│       └── AppKitControlPanelView.swift
│
├── Storage/                     # 数据模型与持久化
│   ├── Models/
│   │   ├── PetConfig.swift
│   │   └── PetAction.swift
│   └── Persistence/
│       ├── JSONConfigStore.swift
│       └── DeskPetDirectories.swift
│
├── Shared/
│   └── Extensions/
│       └── UTType+DeskPet.swift
│
├── Resources/                   # 业务资源（声音等）
│   └── Sounds/
│
└── Assets.xcassets/             # 应用图标唯一入口（AppIcon.appiconset）
```

## 数据流（MVVM）

1. `AppDelegate` 启动应用并创建 `AppState`
2. `AppState` 负责配置读写、资源导入、业务更新
3. `FloatingPetViewModel` 接收配置并驱动桌宠状态
4. `AppKitFloatingPetView` / `AppKitControlPanelView` 通过 ViewModel 或 AppState 触发更新
5. 更新后写入 `config.json`，并实时反馈到桌宠窗口

## 配置与本地数据

运行时目录（Application Support）：

`~/Library/Application Support/DeskPet/`

- `Configs/config.json`：用户配置
- `Pets/Local/`：上传的宠物素材
- `Sounds/`：上传的交互音频
- `Cache/`, `Temp/`：运行缓存

### 沙盒模式下的目录

提交 Mac App Store 的版本必须开启 App Sandbox。开启沙盒后，用户数据不再写入普通的 Application Support，而是写入 App 自己的容器目录：

`~/Library/Containers/com.wxyapp.deskpet/Data/Library/Application Support/DeskPet/`

可以这样理解：

- 非沙盒模式：更像开发机调试环境，App 能访问更多本机资源。
- 沙盒模式：更像 App Store 用户环境，App 只能稳定访问自己的容器目录，以及用户通过文件选择器授权的文件。
- 后续核心功能测试应以沙盒模式为准，因为 App Store 用户实际运行的就是沙盒环境。

默认 7 个橘猫素材已放入 `Resources/DefaultPets/默认`。首次启动时，如果沙盒中的 `Pets/Local/默认` 为空，App 会自动把这些内置素材复制过去，所以苹果审核和新用户首次打开也能看到“默认”分组下的素材。

## 沙盒模式与 mov 转换流程

控制面板中的“上传 mov 并抠除背景”在产品上仍然是同一个功能：

```text
选择 mov
→ App 读取视频
→ 抽帧
→ 抠除背景
→ 生成可播放的动画素材
→ 用户点击“添加到素材列表”
```

但开启沙盒后，底层可使用的工具不同。

### 为什么非沙盒能生成 webp

之前非沙盒测试时，`mov → webp` 能成功，是因为开发机上存在 Homebrew 安装的 WebP 工具，例如：

```text
/opt/homebrew/bin/img2webp
/usr/local/bin/img2webp
```

也就是说，当时的实际流程是：

```text
App 抽帧和抠图
→ 调用本机 img2webp
→ 生成 animated webp
```

这在开发机上可以跑，但不适合作为 App Store 的正式能力，因为普通用户和苹果审核机器不一定安装了这些工具，沙盒环境也不能依赖外部命令行工具。

### 为什么沙盒下流程会变

沙盒没有改变业务逻辑，它改变的是权限边界。

同一段代码在非沙盒下可能访问到本机外部工具；在沙盒下访问不到，于是原本隐藏的外部依赖会暴露出来。

因此 App Store 版本不能依赖：

- Homebrew
- ffmpeg
- img2webp
- 用户电脑已有的命令行工具
- 开发机本地路径

App Store 版本应该只依赖：

- App 自己打包进去的资源
- App 自己容器目录里的文件
- 用户通过文件选择器授权的文件
- Apple 系统 API

### 当前沙盒版本的处理方式

当前策略是优先保证 App Store 用户可用：

```text
优先尝试系统 WebP 写入能力
→ 如果系统不支持 animated WebP 写入
→ 自动退到系统 GIF 动画
```

所以在沙盒模式下，转换后的素材可能是 `gif`，这是为了避免依赖本机 `img2webp` 工具链。

产品层面的结论：

- 非沙盒能转 webp，不代表 App Store 用户也能转 webp。
- App Store 用户一定按沙盒模式运行。
- 后续上传、转换、默认素材、用户数据目录，都要优先按沙盒模式验证。
- 如果产品必须坚持输出 animated webp，需要把 WebP 编码能力内置到 App 内，例如集成 `libwebp`，不能依赖 Homebrew。

## 图标与资源规范（重点）

### 应用图标（必须）

- **只使用** `Assets.xcassets/AppIcon.appiconset`
- Target `ASSETCATALOG_COMPILER_APPICON_NAME` 固定为 `AppIcon`
- 不使用普通目录中的图片作为 App 图标入口

### 业务素材（建议）

- 业务图片/视频/音频放 `Resources/` 或运行时 App Support 目录
- 避免与 `Assets.xcassets` 职责混用

## 最近苹果审核反馈修复记录

最近一轮围绕 Mac App Store 审核反馈和沙盒环境做了集中优化，重点包括：

- **App 菜单与 Dock 形态**：应用以普通 Dock App 运行，补齐系统菜单结构，包括 `DeskPet / 文件 / 编辑 / 显示 / 窗口 / 帮助`；文件菜单可直达素材管理、交互设置、闲置消息、外观设置；帮助菜单可跳转在线文档。
- **沙盒与资源访问**：开启 App Sandbox，并统一运行时目录到 App 容器；用户上传素材、音频、配置写入容器目录，内置声音和默认素材从 Bundle 读取，避免依赖开发机路径。
- **深色模式审核问题**：当前版本强制浅色外观，修复深色模式下输入框、文本和按钮不可见的问题，后续如需深色模式可再做完整主题适配。
- **素材管理流程**：优化 mov 上传、转换、预览、添加到宠物分组的流程；转换完成后保留预览和添加按钮，添加完成后回到等待上传状态；素材列表支持两列展示和短文件名显示。
- **交互设置体验**：用户上传的声音和素材可出现在交互下拉列表；新增交互后自动滚动到新模块；回应文案、反馈消息、动作设置等表单布局做了对齐和视觉细节优化。
- **闲置消息分组**：闲置消息按宠物分组保存和展示，猫咪、狗狗等不同宠物可拥有各自的随机消息；切换闲置消息分组只刷新文本列表，不触发素材或桌宠视频切换。
- **桌宠浮窗交互**：统一沙盒/非沙盒下按钮样式，设置、退出、交互按钮使用白色圆角和阴影；从非激活浮窗点击设置可稳定打开控制面板。
- **性能与内存**：优化 GIF/WebP 动画帧缓存和预热策略，避免长期运行时内存持续上涨；释放不再使用的播放器和动画帧缓存。

## 分发渠道与打包 Scheme

DeskPet 后续同时支持 Mac App Store 和官网 DMG 分发。为了避免兑换码等官网商业化逻辑误进入苹果审核包，工程采用 **两个 Target + 两个 Scheme**：

| Scheme | Target | Bundle ID | 编译条件 | 用途 |
| --- | --- | --- | --- | --- |
| `DeskPet-AppStore` | `deskpet` | `com.wxyapp.deskpet` | `APP_STORE` | 上传 App Store / Apple 订阅 |
| `DeskPet-DirectDMG` | `DeskPet-DirectDMG` | `com.wxyapp.deskpet.direct` | `DIRECT_DMG` | 官网 DMG / Developer ID 分发 / 兑换码 |

打包时在 Xcode 顶部先选择对应 Scheme：

```text
DeskPet-AppStore
→ Archive
→ Distribute App
→ App Store Connect
```

```text
DeskPet-DirectDMG
→ Archive
→ Distribute App
→ Developer ID 或 Custom
→ notarize 后制作 DMG
```

原则：

- App Store 包只保留苹果审核安全逻辑，不打包兑换码资源。
- Direct DMG 包可以包含官网兑换码、license、本地或服务端授权逻辑。
- UI 层不直接判断渠道，只调用统一的授权能力接口；渠道差异由对应 Target 的编译条件隔离。
- `DeskPet-DirectDMG` Target 带有构建保护脚本：Bundle ID 必须是 `com.wxyapp.deskpet.direct`，并且检测到 App Store 分发环境变量时会直接失败，避免误把 DMG 包送审。

## 当前需要保持的工程约束

- `AppState` 是唯一业务写入口（避免分散写配置）
- `PetConfiguration` / `PetAction` 等模型保持 `Codable`
- UI 层不直接读写文件系统
- 新增功能优先延续现有 `App -> UI -> Storage` 分层

## 官网 DMG 版本更新检查

仅 `DeskPet-DirectDMG` 会读取 `Info.plist` 中的 `DeskPetUpdateManifestURL` 并请求远程更新清单；当远程版本高于本机 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` 时，`设置/信息` 标签显示红点，并在版本号下方显示绿色升级按钮。

`DeskPet-AppStore` 不接入该 R2/官网更新检查，App Store 版本更新遵循 Mac App Store 自身规则；设置页只显示本机软件版本号。

打包官网 DMG 前，在 `DeskPet-DirectDMG` Target 的 Build Settings 中设置：

```text
DESKPET_UPDATE_MANIFEST_URL = https://你的域名/deskpet/update.json
```

远程 JSON 支持平铺格式：

```json
{
  "version": "1.0",
  "build": 32,
  "download_url": "https://你的域名/DeskPet.dmg",
  "release_notes": "更新说明"
}
```

也支持使用 `dmg` 渠道字段：

```json
{
  "dmg": {
    "version": "1.0",
    "build": 32,
    "download_url": "https://你的域名/DeskPet.dmg"
  }
}
```

覆盖安装不会清除用户新增宠物、素材、声音或交互设置；这些数据保存在 App 容器的 Application Support 目录中，版本号显示则始终从当前运行的 App Bundle 自动读取。

## 建议清理项（不影响运行）

- 删除或重命名易混淆目录（例如普通 `assets`）
- 清理未使用资源（如旧 `.icns` 若未被引用）
- 删除空目录（`Features/`, `Support/` 等）或后续真正落模块时再创建

## 快速启动

1. 使用 Xcode 打开 `deskpet.xcodeproj`
2. 选择 `deskpet` target，运行
3. 控制面板中管理素材、交互动作、闲置消息和外观设置

---

如需扩展多宠物系统，建议下一阶段引入：
- `Features/PetLibrary`（宠物分组与切换）
- `Engine/InteractionEngine`（交互规则与状态机）
- `Storage/Repositories`（配置与资源访问抽象）
