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

## 图标与资源规范（重点）

### 应用图标（必须）

- **只使用** `Assets.xcassets/AppIcon.appiconset`
- Target `ASSETCATALOG_COMPILER_APPICON_NAME` 固定为 `AppIcon`
- 不使用普通目录中的图片作为 App 图标入口

### 业务素材（建议）

- 业务图片/视频/音频放 `Resources/` 或运行时 App Support 目录
- 避免与 `Assets.xcassets` 职责混用

## 当前需要保持的工程约束

- `AppState` 是唯一业务写入口（避免分散写配置）
- `PetConfiguration` / `PetAction` 等模型保持 `Codable`
- UI 层不直接读写文件系统
- 新增功能优先延续现有 `App -> UI -> Storage` 分层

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
