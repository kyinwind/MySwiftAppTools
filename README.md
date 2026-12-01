# MySwiftAppTools

MichaelDevStudio 的 Swift/macOS 公共工具包，用来沉淀多个 App 中重复使用的工具类、基础 UI 组件和业务无关的通用能力。

这个包目前面向 macOS App，最低平台为 macOS 14，使用 Swift 6。

版本变动记录见 [CHANGELOG.md](CHANGELOG.md)。

## 安装

在 Xcode 中添加 Swift Package：

```text
File > Add Package Dependencies...
```

开发联调时可以使用本地路径：

```text
/Users/yangxuehui/Documents/dev/MySwiftAppTools
```

正式项目建议使用 GitHub 仓库 + tag 版本，例如：

```text
Up to Next Major Version: 0.2.0
```

使用时在 App 代码中导入：

```swift
import MySwiftAppTools
```

## 推荐初始化

建议在 App 启动阶段集中配置有全局状态、共享存储或长期监听任务的工具。下面的模板覆盖包内所有适合集中初始化的能力：用得到的保留，用不到的删掉即可。

```swift
import SwiftUI
import MySwiftAppTools

enum AppProductID {
    static let proYearly = "com.yourcompany.yourapp.pro.yearly"
    static let proLifetime = "com.yourcompany.yourapp.pro.lifetime"
    static let all = [proYearly, proLifetime]
    static let proEntitlements: Set<String> = [proYearly, proLifetime]
}

enum AppProFeature: String {
    case batchExport
    case privacyOCR
}

@main
struct YourApp: App {
    @State private var storeManager = StoreManager.shared
    @State private var themeManager = ThemeManager.shared

    init() {
        let appGroupID = "group.com.yourcompany.yourapp"

        // 1. UserDefaults：主 App 与扩展需要共享配置时使用同一个 App Group。
        DefaultsTools.configure(appGroupID: appGroupID)

        // 2. 目录权限书签：有 Finder/Share/Widget 扩展时也配置同一个 App Group。
        DirectoryManager.configure(appGroupID: appGroupID)

        // 3. Keychain：为不显式传 service 的读写设置 App 级默认 service。
        KeychainTools.configure(defaultService: "YourApp")

        // 4. 日志：统一 OSLog subsystem，并可按构建或用户设置控制开关。
        Log.configure(subsystem: "com.yourcompany.yourapp")

        // 5. StoreKit：年度订阅与永久买断中的任一有效权益都授予 Pro。
        StoreManager.shared.configure(
            productIDs: AppProductID.all,
            proEntitlementProductIDs: AppProductID.proEntitlements
        )

        // 6. Pro Gate：配置免费额度、购买页入口及首次权益加载保护。
        ProGatekeeper.shared.configure(
            freeLimits: [
                AppProFeature.batchExport: 0,
                AppProFeature.privacyOCR: 10
            ],
            keyPrefix: "YourApp.ProGatekeeper",
            hasPurchasedPro: {
                StoreManager.shared.hasPurchasedPro
            },
            presentPurchase: {
                // 打开购买页、设置页或订阅弹窗。
            },
            prepareAccess: {
                if !StoreManager.shared.hasLoadedEntitlements {
                    await StoreManager.shared.checkAllPurchasedProducts()
                }
            }
        )

        // 7. Toast：全局显示数量、宽度、边距和点击复制行为。
        ToastManager.shared.configure(
            maxVisibleToasts: 5,
            toastWidth: 420,
            topPadding: 50,
            bottomPadding: 50,
            copyOnTap: true
        )

        // 7.1 消息历史（可选，**默认关闭**）：必须显式传 isHistoryEnabled: true 才会记录。
        //     不调用、或调用了但不传这个开关，都不会写入任何历史。
        ToastManager.shared.configureToastHistory(
            maxCount: 500,
            isHistoryEnabled: true
        )
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .overlay(ToastView())
                // 8. ThemeManager：使用包内 Legacy Theme 组件时注入环境。
                .environment(themeManager)
                .environment(storeManager)
        }
    }
}
```

常见取舍：

- 不需要 App Group：可以不调用 `DefaultsTools.configure(...)`；默认使用 `UserDefaults.standard`。如需在运行时恢复 standard，可传入 `nil`。
- 没有扩展共享目录权限的需求：可以不调用 `DirectoryManager.configure(...)`，默认使用 `UserDefaults.standard`。
- 没有内购：删除 `StoreManager`、`ProGatekeeper` 和对应的 environment 注入。
- 有内购但没有免费额度：仍可使用 `ProGatekeeper`，未出现在 `freeLimits` 中的功能默认是 Pro-only。
- 不使用 Toast：可以不配置 `ToastManager`，也不需要挂 `ToastView()`。
- 不使用包内 Legacy Theme 组件：不需要创建和注入 `ThemeManager`。新项目可直接采用自己的设计系统。
- 需要 App 内语言切换：建议使用 SwiftHelpCenter 提供的 `SHCAppLanguageManager` / `SHCLocalization`，MySwiftAppTools 不再维护运行时语言偏好。

以下工具不需要启动初始化，按功能使用即可：

- `FileTools`、`DateTools`、本地化辅助函数：静态无状态工具。
- `AudioPlayer.shared`、`AutoLaunchManager.shared`：单例已自带默认行为。
- `PermissionManager.shared`：按需请求权限；其目录书签存储由上面的 `DirectoryManager` 配置。
- `MultiSourceDownloader`、`ComponentsFlowManager`：根据具体任务或页面创建实例。
- `MemoryCache`、`ComputationCache`、`FileResourceCache`：按业务创建并复用实例，不需要全局配置。
- `HourglassView` 及其他 SwiftUI 组件：直接在 View 层使用。

## 工具清单

### 存储与配置

#### `DefaultsTools`

`UserDefaults` 统一读写工具，支持 App Group。

常用能力：

- `DefaultsTools.configure(appGroupID:)`
- `DefaultsTools.shared`
- `set/value/remove/exists`
- `bool/int/double/float/string`
- `data/date/url`
- `stringArray/array/dictionary`
- `setCodable/codable`
- `DefaultsTools.Key(rawValue:)`
- 直接使用 string key 的便捷方法

示例：

```swift
DefaultsTools.configure(appGroupID: "group.com.yourcompany.yourapp")

let key = DefaultsTools.Key(rawValue: "launchCount")
let count = DefaultsTools.shared.int(key) ?? 0
DefaultsTools.shared.set(count + 1, for: key)
```

恢复使用 App 自身的 standard 配置：

```swift
DefaultsTools.configure(appGroupID: nil)
```

更多类型：

```swift
DefaultsTools.shared.set(Date(), for: "lastOpenDate")
let lastOpenDate = DefaultsTools.shared.date("lastOpenDate")

DefaultsTools.shared.set(URL(fileURLWithPath: "/tmp"), for: "lastFolder")
let lastFolder = DefaultsTools.shared.url("lastFolder")

DefaultsTools.shared.set(["png", "jpg"], for: "recentExtensions")
let recentExtensions = DefaultsTools.shared.stringArray("recentExtensions")

DefaultsTools.shared.set(["count": 3], for: "stats")
let stats = DefaultsTools.shared.dictionary("stats", as: Int.self)

struct UserPreference: Codable {
    var name: String
}

DefaultsTools.shared.setCodable(UserPreference(name: "Default"), for: "preference")
let preference = DefaultsTools.shared.codable(UserPreference.self, for: "preference")
```

#### 本地化辅助函数

MySwiftAppTools 保留轻量本地化辅助函数，用于标准 Bundle 查表：

```swift
L("menu_new_file")
"menu_new_file".toNSLocalizedString
packageL(MySwiftAppToolsL10n.confirmOK)
"Toast.confirmOK".toPackageNSLocalizedString
```

这些入口会分别从 App 的 `Bundle.main` 或 MySwiftAppTools 的 `Bundle.module` 查表。

如果需要“跟随系统 / 简体中文 / English”这类 App 内语言切换，分两层处理：

- **App 自己的文案**：用 SwiftHelpCenter 中的 `SHCAppLanguageManager`、`SHCLocalization` 和 `.SHCAppLanguage(...)`。
- **包内文案**（`packageL(...)` 渲染出来的界面，如消息历史窗口）：**用了 SHC 就什么都不用写** —— 见下。

**嵌入形态：零桥接。** `ToastHistoryView` 会读 SwiftUI 环境的 `Locale`，而 `SwiftHelpCenter` 的 `.SHCAppLanguage(...)` 正是靠注入它 + `.id(...)` 重建子树来刷新的。所以只要 App 用了那个 modifier，包内界面就自动跟随，**不需要任何额外代码**。

```swift
// App 侧只需要这一行（SHC 的），包内界面自动跟随
ZStack { MainView() }
    .SHCAppLanguage(languageManager)
```

只有想**显式控制**时才用本包的 API：

```swift
// 命令式切换
PackageLanguageManager.shared.setLanguage(.english)   // .system / .zhHans / .english
PackageLanguageManager.shared.setResourceName("en")   // 直接对接外部语言系统（如 SHC 的 selection.resourceName）
PackageLanguageManager.shared.setResourceName(nil)    // 回到跟随系统

// 子树级显式注入：语言值一变，这棵子树里的包内界面就跟着变
RootView()
    .packageLanguageRefresh(resourceName: SHCAppLanguageManager.shared.selection.resourceName)
```

**独立窗口形态**（`ToastHistoryWindowController`）不在 App 的视图树里，拿不到 App 注入的 `Locale`，所以需要上面任一种方式显式告知语言；窗口内部已自带观察与重建。

不调用这些 API 时，包内文案跟随系统语言，行为与 0.1.69 及以前完全一致。

注意事项：

- App 自己的业务文案仍放在 App 自己的 `Localizable.strings` 中，并通过 `defaultBundle: .main` 查表。
- MySwiftAppTools 自带 UI 文案使用 `packageL(...)` 或 `.toPackageNSLocalizedString`，从 `Bundle.module` 查表。取语言的优先级为：**环境键 > 环境 `Locale` > `PackageLanguageManager` 全局值 > 系统** —— 环境 `Locale` 排在全局值之前，是为了不让过期的全局值把界面钉死在旧语言上。
- 资源名匹配**大小写不敏感**（外部语言系统常给小写 `zh-hans`，而本包目录是 `zh-Hans.lproj`）。
- 如果主 App 与 FinderSync / Share Extension 需要共享语言选择，请在 SwiftHelpCenter 中用 App Group 配置语言管理器。

#### `KeychainTools`

Keychain 通用封装。工具包不内置业务 account，调用 App 自己定义。

示例：

```swift
enum AppKeychainAccount: String {
    case openAIApiKey = "openai.apiKey"
    case azureApiKey = "AZURE_SPEECH_KEY"
}

KeychainTools.configure(defaultService: "YourApp")
KeychainTools.save("sk-xxx", account: AppKeychainAccount.openAIApiKey)
let key = KeychainTools.load(account: AppKeychainAccount.openAIApiKey)
```

### 缓存与性能优化

#### 公共缓存组件（CacheKit）

用于重复计算、资源加载、文件读取和解析结果的进程内复用。三个类型可以独立使用，上层复用下层存储，不需要重复缓存同一份数据。无需全局初始化，不依赖 SwiftUI，不增加第三方依赖。

| 类型 | 适用场景 | 调用方式 |
|---|---|---|
| `MemoryCache<Key, Value>` | 同步派生值、资源字典、轻量计算 | 同步，NSLock 保护状态 |
| `ComputationCache<Key, Value>` | 耗时计算、异步资源加载 | actor，合并同 Key 的在途任务 |
| `FileResourceCache<Value>` | 文件数据、JSON 等解码结果 | 异步，按文件 URL + revision 隔离 |

Key 需符合 `Hashable & Sendable`，Value 需符合 `Sendable`。按业务创建并长期复用缓存实例，不要在 SwiftUI 的 `body` 中反复创建实例。

**1. 同步缓存：MemoryCache**

```swift
import MySwiftAppTools

let cache = MemoryCache<String, Int>(policy: MemoryCachePolicy(countLimit: 256))
let text = "Hello world"

let count = cache.value(for: text) {
    text.split(separator: " ").count
}
// 同一 key 命中后不会再次执行加载闭包。
let again = cache.value(for: text) {
    text.split(separator: " ").count
}

cache.insert(2, for: text)
cache.removeValue(for: text)
cache.removeAll()
```

加载闭包在锁外执行，同步并发 miss 可能重复计算；如果必须合并并发请求，请使用 ComputationCache。同步冷加载仍占用调用线程，不宜在主线程读取大文件或进行重计算。

**2. 异步计算缓存：ComputationCache**

```swift
let calculations = ComputationCache<String, Int>(policy: .init(
    countLimit: 128,
    timeToLive: .seconds(600),
    recordsStatistics: true
))

func calculate(_ input: String) async throws -> Int {
    try await calculations.value(for: "v1:\(input)", priority: .utility) {
        input.utf8.reduce(0) { $0 + Int($1) }
    }
}

// 在异步上下文调用
let result = try await calculate("example")
let statistics = await calculations.statistics
await calculations.removeAll(cancelInFlight: true)
```

同 Key 的并发 miss 共享首个请求的 loader、cost 和 priority。失败不缓存；loader 由 detached Task 执行，不继承调用者 actor 或 Task-local 值。单个等待者取消不会取消共享任务，也不会立即唤醒等待者；不同 Key 的并发数量由调用方控制。不要在 loader 中递归等待同一缓存的同一 Key。

**3. 文件资源缓存：FileResourceCache**

```swift
import Foundation

let files = FileResourceCache<Data>(policy: .init(
    countLimit: 32,
    totalCostLimit: 64 * 1024 * 1024
))

func read(_ url: URL, revision: String) async throws -> Data {
    try await files.data(at: url, revision: revision)
}

struct Document: Decodable, Sendable {
    let title: String
}

let documents = FileResourceCache<Document>()

func readDocument(_ url: URL, revision: String) async throws -> Document {
    try await documents.value(at: url, revision: revision) { source in
        let data = try Data(contentsOf: source)
        return try JSONDecoder().decode(Document.self, from: data)
    }
}
```

`FileResourceKey` 使用标准化文件 URL 与调用方提供的 revision。文件内容或解码参数变化时必须更换 revision 或显式失效；命中时不会自动检查文件修改时间。不可变打包资源可使用固定版本。沙盒权限、安全作用域 URL 的访问和撤销授权后的清理由调用方负责。

**统一策略：MemoryCachePolicy**

三个类型共用同一个策略类型，因为它们的存储层都落在进程内存里。类型名特意带上 `MemoryCache` 前缀：写 `CachePolicy` 会和第三方库（HTTP 缓存策略之类）的同名类型冲突，调用方得写全限定名才能消歧。


| 参数 | 默认值 | 说明 |
|---|---|---|
| `countLimit` | `128`（FileResourceCache 默认 64） | 最大条目数，0 表示不存储 |
| `totalCostLimit` | `nil` | 可选总成本上限，单位由调用方决定 |
| `timeToLive` | `nil` | 自写入起的有效期，nil 不自动过期，0 不存储 |
| `recordsStatistics` | `false` | 是否统计查询命中、未命中、写入、淘汰、过期 |

默认采用 FIFO 淘汰（不是 LRU）；TTL 使用单调时钟惰性清理，无后台定时器。三个类型都可调用 `purgeExpired()` 主动清理。未访问的过期条目仍可能计入 count 和 totalCost。普通值默认 cost 为 1，`FileResourceCache<Data>.data(at:revision:)` 按字节计费；其他值可传 cost 闭包，不代表精确内存测量。

**统计与失效**

```swift
let cache = MemoryCache<String, Data>(policy: .init(
    countLimit: 64,
    totalCostLimit: 32 * 1024 * 1024,
    recordsStatistics: true
))
cache.insert(Data([1, 2, 3]), for: "sample", cost: 3)
_ = cache.value(for: "sample")
let stats = cache.statistics
print(stats?.hits ?? 0)
print(stats?.hitRate ?? 0)
cache.removeAll(resetStatistics: true)
```

`CacheStatistics` 提供 hits、misses、insertions、evictions、expirations、hitRate；未启用时 statistics 为 nil，没有查询时 hitRate 为 nil。异步合并请求仍按各次查询统计 miss，不等同实际 loader 执行次数。异步组件的统计和失效操作需 await。

手动写入、删除、清空可以阻止已失效的在途结果重新写入当前缓存，但已发起的请求仍可能收到旧值。业务需要严格新鲜性时，应使用版本化 Key，并在应用结果前核对版本。

**适用边界：** 仅缓存可重建的派生数据，不是事实来源。退出进程后缓存消失；不自动落盘、监控文件变化、共享跨进程状态或验证权限。统计默认关闭，无自动日志。不要把缓存当作购买权益、权限或数据库的权威数据源。

完整设计及示例见 [公共缓存组件设计和使用指南](docs/20261201-Cache设计和使用指南.md)。

### 日志与调试

#### `Log`

基于 `OSLog` 的轻量日志工具。

常用能力：

- `Log.configure(subsystem:isEnabled:)`
- `Log.debug/info/warn/error`
- `Log.log(category, level, message)`

示例：

```swift
Log.configure(subsystem: "com.yourcompany.yourapp", isEnabled: true)
Log.info("App started")
Log.log("Export", .error, "Export failed")
```

### 文件与网络

#### `MultiSourceDownloader`

多源备源下载工具，适用于模型文件的国内/国外镜像切换下载场景。

**核心能力：**

- 多 URL 备源：一个失败自动切换下一个
- 并发可访问性探测：启动时优先 HEAD，失败后用 `Range: bytes=0-0` 兜底
- 自动源选择：优先选择支持 Range 且响应更快的源
- 断点续传：支持 Range 请求，失败后重试从中断处继续
- 安全跨源策略：默认不在不同镜像之间复用临时文件，避免拼接出损坏文件
- 哈希校验：支持 SHA256、SHA1、MD5，下载完成后校验完整性
- 速度统计：实时计算下载速度和预估剩余时间
- 原子性替换：校验通过后才替换目标文件

**相关类型：**

```swift
MultiSourceDownloader
MultiSourceDownloader.Progress      // 进度信息
MultiSourceDownloader.Configuration // 下载配置
MultiSourceDownloader.HashAlgorithm // SHA256 / SHA1 / MD5
MultiSourceDownloader.DownloadError // 错误类型
```

**基本用法：**

```swift
let urls = [
    URL(string: "https://www.modelscope.cn/models/...")!,
    URL(string: "https://github.com/...")!
]

let destinationURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Models")
    .appendingPathComponent("kokoro-v1.onnx")

let downloader = MultiSourceDownloader(
    urls: urls,
    destinationURL: destinationURL,
    hashAlgorithm: .sha256,
    expectedHash: "abc123def456...",
    configuration: .init(
        maxRetryCount: 3,
        requestTimeout: 30,
        probeTimeout: 6,
        allowsCrossSourceResume: false
    )
)

try await downloader.startDownload { progress in
    DispatchQueue.main.async {
        self.progressBar.value = progress.fractionCompleted
        self.speedLabel.stringValue = progress.formattedSpeed
        self.remainingLabel.stringValue = progress.formattedRemainingTime
    }
}
```

**Configuration 字段：**

| 字段 | 默认值 | 说明 |
|------|--------|------|
| `maxRetryCount` | `3` | 每个下载源的最大重试次数 |
| `requestTimeout` | `15` | 正式下载请求超时时间 |
| `probeTimeout` | `5` | 下载源可用性探测超时时间 |
| `allowsCrossSourceResume` | `false` | 是否允许不同源之间复用临时文件断点续传 |

`allowsCrossSourceResume` 默认关闭。即使两个 URL 文件名相同，也可能来自不同版本或不同压缩结果；跨源续传可能导致文件损坏。只有在你确认多个源内容完全一致，并且有 hash 校验兜底时，再考虑打开。

**简写方式（仅 SHA256）：**

```swift
let downloader = MultiSourceDownloader(
    urls: urls,
    destinationURL: destinationURL,
    expectedSHA256: "abc123def456..."
)
```

**Progress 字段：**

| 字段 | 类型 | 说明 |
|------|------|------|
| `fractionCompleted` | `Double` | 进度 0.0 - 1.0 |
| `downloadedBytes` | `Int64` | 已下载字节数 |
| `totalBytes` | `Int64` | 文件总大小 |
| `speed` | `Double` | 下载速度 (bytes/s) |
| `remainingSeconds` | `Double?` | 预估剩余秒数 |
| `formattedSpeed` | `String` | 格式化速度，如 "1.5 MB/s" |
| `formattedRemainingTime` | `String` | 格式化剩余时间，如 "1:30" |

**取消下载：**

```swift
let downloader = MultiSourceDownloader(...)
let task = Task {
    try await downloader.startDownload { ... }
}

Button("取消") {
    downloader.cancel()
}
```

**错误处理：**

```swift
do {
    try await downloader.startDownload { ... }
} catch MultiSourceDownloader.DownloadError.noValidUrls {
    ShowToastError("所有下载源都不可访问")
} catch MultiSourceDownloader.DownloadError.verificationFailed(let algo, let url, let expected, let actual) {
    ShowToastError("\(algo.displayName) 校验失败：\(url.lastPathComponent)")
} catch {
    ShowToastError("下载失败: \(error.localizedDescription)")
}
```

#### `FileTools`

文件系统工具，提供常见路径、文件判断、目录创建、复制、移动、删除、Finder 打开等能力。

常用能力：

- `documentsDirectory`
- `cachesDirectory`
- `applicationSupportDirectory`
- `temporaryDirectory`
- `exists/isDirectory/isWritable`
- `ensureDirectory/createFile/remove/copy/move`
- `openInFinder`
- `copyTextsToPasteboard`

示例：

```swift
let folder = FileTools.documentsPath("Exports")
try FileTools.ensureDirectory(folder)
FileTools.openInFinder(folder)
```

#### `DateTools`

日期格式化、日期差、月份计算、日期字符串转换等工具。

常用能力：

- `getStringByCurrentDate`
- `getDateTimeStringByCurrentDate`
- `getStringByDate`
- `getDateByString`
- `getDateDiff`
- `getDateAfterDays`
- `DateFormatter.zipName`

### 音频与提示

#### `AudioPlayer`

基于 `AVAudioPlayer` 的简单音频播放工具。

常用能力：

- `AudioPlayer.shared`
- `playAudio(forResource:ofType:rate:)`
- `play(url:rate:)`
- `loadAudio`
- `pause/stop`
- `playSystemSound`

示例：

```swift
AudioPlayer.shared.playSystemSound("Glass")
AudioPlayer.shared.play(url: audioURL)
```

#### `ToastManager` / `ToastView`

SwiftUI 全局 toast 提示工具。

使用方式：

```swift
ContentView()
    .overlay(ToastView())
```

然后在 MainActor 上调用：

```swift
ShowToast("普通提示")
ShowToastSuccess("保存成功")
ShowToastWarn("请先选择文件")
ShowToastError("操作失败")
ShowToast("处理中...", type: .loading)
ShowToastHide()
```

需要确认按钮：

```swift
ShowToast(
    "首次使用需要确认",
    customIcon: Image(systemName: "sparkles"),
    requireConfirm: true,
    onConfirm: {
        // 用户点击 OK 后执行
    }
)
```

#### 消息历史：`ToastHistoryStore` / `ToastHistoryView`

每条 toast 都会自动写入消息历史（通过 `DefaultsTools` 落盘），App 重启后仍在。默认排除 `loading` 类型。

浏览和管理界面：

```swift
// 1. 嵌入自己的页面或 Sheet
.sheet { ToastHistoryView() }

// 2. macOS 上弹出独立窗口
ToastHistoryWindowController.shared.show()
```

**背景**：界面自带系统语义背景（默认 `.system`），裸嵌进任何容器都不会漏底，浅色 / 深色自动适配。要跟随自家主题色，用 `.color(_)` 接管：

```swift
// 跟随自家主题
ToastHistoryView(background: .color(theme.pageBackground))

// 完全不要背景，由外层自己铺
ZStack {
    myBackdrop
    ToastHistoryView(background: .none)
}
```

> 只有 `.none` 才会让**写在 `ToastHistoryView()` 实例外层**的 `.background(...)` 生效 —— 另外两种 case 画在更上层，会把外层背景盖住。要换色请走 `.color(_)`，不要用外层 `.background(...)`。

界面行为：

- 按「最新 → 最旧」排列，按 今天 / 昨天 / 日期 分组
- 一屏最多 20 条，点底部「更多」每次追加 20 条，到底显示「已显示全部」
- 每条显示类型图标、消息文本、发出时间，鼠标悬停可看精确时间
- 单条删除：悬停出现 ✕ 按钮，或右键菜单「删除这条」
- 清空全部：标题栏「清空全部」，带二次确认

配置。**消息历史默认关闭 —— 不显式开启就不会记录任何历史**（见下方说明）。
配置入口只有 `ToastManager.configureToastHistory` 一个：

```swift
// 开启记录。默认是关的，必须显式传：
ToastManager.shared.configureToastHistory(isHistoryEnabled: true)

ToastManager.shared.configureToastHistory(
    maxCount: 500,              // 最多保留条数，超出丢最旧
    isHistoryEnabled: true,     // 记录总开关，默认 false
    excludedTypes: [.loading],  // 默认不记录的类型
    maxMessageLength: 500,      // 单条最大字符数，超出截断
    maxTotalBytes: 512 * 1024,  // 总字节兜底，防止长消息撑大 UserDefaults
    deferredPersist: false      // 高频刷 toast 时可改为手动 flush()
)

// 全部参数都可选，省略即「保持当前值」，不会被重置：
ToastManager.shared.configureToastHistory(maxCount: 2000)
ToastManager.shared.configureToastHistory(isHistoryEnabled: false)  // 关闭记录
ToastManager.shared.configureToastHistory(excludedTypes: [])        // 清空排除列表，恢复记录 loading
```

> **为什么默认关闭**：toast 文本常含用户文件路径（「已处理 `/Users/xxx/…`」），写入 UserDefaults 是有副作用的持久化行为。这类功能不该由「调用方没写任何相关代码」被动触发，所以默认不记录，要用就显式打开。
>
> **为什么配置属性对外只读**：`ToastHistoryStore` 的所有实例共用同一个 UserDefaults key，多个实例各设一套策略会互相裁剪。所以策略变更只保留 `configureToastHistory` 这**一条**公开路径。

容量说明：三重上限（条数 / 单条长度 / 总字节）保证 UserDefaults 不会被撑大。实测典型消息（30 字）500 条约 103 KB。

其他接口（读取与增删仍走 `ToastManager.shared.toastHistory`，等价于 `ToastHistoryStore.shared`）：

- `.records`：全部历史（新 → 旧），`ToastRecord` 含 `message` / `type` / `position` / `createdAt`
- `.record(message:type:)`：只记历史、不弹提示
- `.delete(_:)` / `.delete(id:)`：删除单条
- `.clearAll()`：清空全部历史
- `.reload()`：重新读盘（App Group 场景下另一个 App 写入后需要调用）
- `.flush()`：`deferredPersist = true` 时手动落盘
- `ToastManager.shared.history`：`toastHistory` 的旧名，保留以兼容

注意：

- 历史数据存放在 `~/Library/Preferences/<bundleid>.plist`，是明文。toast 文本常含用户文件路径，**这正是历史默认关闭的原因**；开启后如需收窄，用 `excludedTypes` 排除不适用的类型。
- 历史**未开启**时，消息历史界面显示的是「消息历史未开启」，而不是「暂无消息」—— 两种空态刻意区分，免得使用者误以为是自己没产生过消息。
- 配置了 App Group 时，同 group 的多个 App 共享同一份历史，但已打开的界面不会自动刷新，需调用 `reload()`。

### macOS 系统能力

#### `AutoLaunchManager`

macOS 登录时自动启动管理工具，基于 `SMAppService.mainApp`。适用于 macOS 13+；本工具包最低支持 macOS 14，所以不再兼容旧的 `LSSharedFileList` API。

常用能力：

- `AutoLaunchManager.shared.isEnabled`
- `AutoLaunchManager.shared.enable()`
- `AutoLaunchManager.shared.disable()`
- `AutoLaunchManager.shared.setEnabled(_:)`
- `AutoLaunchManager.shared.toggle()`

在设置页里绑定开关：

```swift
struct SettingsView: View {
    @State private var launchAtLogin = false

    var body: some View {
        Toggle("登录时自动启动", isOn: $launchAtLogin)
            .onAppear {
                launchAtLogin = AutoLaunchManager.shared.isEnabled
            }
            .onChange(of: launchAtLogin) { _, newValue in
                let success = AutoLaunchManager.shared.setEnabled(newValue)
                if !success {
                    launchAtLogin = AutoLaunchManager.shared.isEnabled
                    ShowToastError("自动启动设置失败")
                }
            }
    }
}
```

也可以在按钮里直接切换：

```swift
Button("切换自动启动") {
    if AutoLaunchManager.shared.toggle() {
        ShowToastSuccess("设置已更新")
    } else {
        ShowToastError("设置失败")
    }
}
```

注意：

- 这个能力需要在真实 macOS App bundle 中验证；Swift Package 测试 target 或命令行 demo 只能做编译验证。
- 用户也可以在系统设置的登录项里手动修改状态，所以设置页出现时建议重新读取 `AutoLaunchManager.shared.isEnabled`。

### 购买与 Pro 权限

#### `StoreManager`

StoreKit 购买与权益状态管理工具。产品 ID 由调用 App 配置，工具包不写死任何业务产品。

`0.1.65` 起，一个 Pro 权益可以由多个 StoreKit 产品共同授予，例如“年度订阅”和“永久买断”。只要其中任一产品存在有效权益，`hasPurchasedPro` 就为 `true`。

示例：

```swift
enum AppProductID {
    static let proYearly = "com.yourcompany.yourapp.pro.yearly"
    static let proLifetime = "com.yourcompany.yourapp.pro.lifetime"
    static let all = [proYearly, proLifetime]
    static let proEntitlements: Set<String> = [proYearly, proLifetime]
}

@State private var storeManager = StoreManager(
    productIDs: AppProductID.all,
    proEntitlementProductIDs: AppProductID.proEntitlements
)

ContentView()
    .environment(storeManager)
```

购买页中：

```swift
ForEach(storeManager.products) { product in
    Button(product.displayPrice) {
        Task {
            switch await storeManager.purchaseWithOutcome(product) {
            case .success:
                // 权益状态已经刷新
                break
            case .pending:
                // 等待家长批准或其他延迟处理
                break
            case .userCancelled:
                break
            case .failed(let message):
                // 显示购买失败信息
                print(message)
            }
        }
    }
}
```

判断 Pro：

```swift
if storeManager.hasPurchasedPro {
    // 解锁 Pro 功能
}
```

读取具体产品及权益：

```swift
let yearlyProduct = storeManager.product(for: AppProductID.proYearly)
let yearlyEntitlement = storeManager.entitlement(for: AppProductID.proYearly)

if storeManager.hasLoadedEntitlements {
    // 首次 StoreKit 权益快照已经加载完成
}

if let expirationDate = yearlyEntitlement?.expirationDate {
    // 展示当前服务期结束日期。是否自动续订应以 App Store 状态为准。
    print(expirationDate)
}
```

说明：

- `activeEntitlements` 是根据 `Transaction.currentEntitlements` 完整重建的当前有效权益快照，会排除已撤销和已过期交易。
- `purchasedProducts` 保留每个已配置产品的布尔状态，便于旧代码继续读取。
- `Transaction.updates` 和购买成功后都会重新计算完整权益，避免订阅到期后残留旧的 Pro 状态。
- 商品列表按传入的 `productIDs` 顺序排列，购买页可以通过配置顺序控制展示顺序。
- 旧的单产品 `StoreManager(productIDs:proProductID:)`、`configure(productIDs:proProductID:)` 和返回 `Bool` 的 `purchase` API 仍然兼容。

#### `ProGatekeeper`

通用 Pro 功能与免费额度控制工具。具体 feature 由调用 App 自己定义。

示例：

```swift
enum AppProFeature: String {
    case privacyOCR
    case privacyAIRepair
    case batchExport
}

ProGatekeeper.shared.configure(
    freeLimits: [
        AppProFeature.privacyOCR: 10,
        AppProFeature.privacyAIRepair: 5,
        AppProFeature.batchExport: 0
    ],
    keyPrefix: "YourApp.ProGatekeeper",
    hasPurchasedPro: {
        storeManager.hasPurchasedPro
    },
    presentPurchase: {
        // 打开购买页
    },
    prepareAccess: {
        // Finder Extension、Widget 等入口可能早于首次权益加载。
        if !storeManager.hasLoadedEntitlements {
            await storeManager.checkAllPurchasedProducts()
        }
    }
)

if await ProGatekeeper.shared.check(AppProFeature.privacyOCR) {
    // 执行功能
}
```

说明：

- `freeLimits` 中没有声明的 feature，会被视为 Pro-only。
- `prepareAccess` 会在每次权限判断前执行，适合在跨进程入口首次触发 Pro 功能时确保权益已经加载；不需要准备工作时可以省略。
- limit 为 `0` 表示免费用户完全不可用。
- Pro 用户直接放行，不消耗免费次数。

### 沙盒权限

#### `PermissionManager`

macOS 沙盒目录授权和 security-scoped bookmark 管理工具。

默认情况下，`DirectoryManager` 会把授权目录和 bookmark 保存到 `UserDefaults.standard`。如果 App 有 Finder Extension、Share Extension 等扩展，并且主 App 与扩展需要共享同一份目录授权数据，请在主 App 和扩展启动时都配置同一个 App Group：

```swift
@main
struct YourApp: App {
    init() {
        DirectoryManager.configure(appGroupID: "group.com.yourcompany.yourapp")
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
```

如果你已经自己创建了 `UserDefaults`，也可以直接传入：

```swift
let sharedDefaults = UserDefaults(suiteName: "group.com.yourcompany.yourapp")!
DirectoryManager.configure(userDefaults: sharedDefaults)
```

扩展里也要使用同一个 `groupID` 或同一个 suite。这样 `PermissionManager` 通过 `DirectoryManager` 保存的 bookmark 才能在主 App 和扩展之间共享。

相关类型：

- `PermissionPurpose`
- `PermissionUrlGroup`
- `PermissionManager`
- `DirectoryManager`
- `MyDirectory`
- `MyDirectoryType`

示例：

```swift
if let group = await PermissionManager.shared.ensureAccess(
    for: targetURL,
    purpose: .write
) {
    let accessURL = group.matchUrl
    if accessURL.startAccessingSecurityScopedResource() {
        defer { accessURL.stopAccessingSecurityScopedResource() }
        // 访问文件或目录
    }
}
```

### 组件流程联动

#### `ComponentsFlowManager`

用于管理一个页面中多个组件的联动关系，例如：

- 同组组件互斥
- 某组完成后解锁另一组
- 某个组件 busy 时禁用目标组件

相关类型：

- `ComponentsFlowManager`
- `ComponentState`
- `ComponentNode`
- `InteractionContext`
- `InteractionRule`
- `AnyInteractionRule`
- `GroupMutualExclusionRule`
- `GroupDependencyRule`
- `BusySourceDisablesTargetsRule`

示例：

```swift
enum ComponentID: String {
    case importFile
    case parse
    case export
}

enum GroupID: String {
    case input
    case output
}

let flow = ComponentsFlowManager<ComponentID, GroupID>(
    rules: [
        AnyInteractionRule(
            GroupDependencyRule(dependencies: [
                .output: [.input]
            ])
        )
    ]
)

flow.register(.importFile, groupID: .input)
flow.register(.export, groupID: .output)

let canExport = flow.isEnabled(.export)
```

### 用户沟通与 Legacy UI

#### HelpCenter / Feedback

帮助中心、反馈、公告、评分和 App 内语言切换能力已经迁移到 SwiftHelpCenter。

MySwiftAppTools 现在只保留业务无关的工具、存储、日志、下载、Keychain、Toast 和少量 Legacy UI。DesignSystem 已迁移到独立的 EasyDesignSystem 包。需要用户沟通相关能力时，请在 App 中直接引入 SwiftHelpCenter，并使用 `SHCHelpCenterManager`、`FeedbackManager`、`SHCAppLanguageManager` 等 `SHC` API。

#### `ThemeManager.swift`

历史项目中沉淀的 UI 辅助组件集合，包含：

- `ThemeManager`
- `Theme`
- `CustomGroupBoxStyle`
- `CustomButtonStyle`
- `PlaceholderTextEditor`
- `ReadOnlyTextView`
- `CustomTextView`
- `EscCloseModifier`
- `ToobarStatusLight`
- `MySettingsCard`
- `ActionBar`
- `ActionItem`
- `ActionShortcut`
- `ActionBarButtonDisplayStyle`
- `AppInfo`

示例：

```swift
ActionBar(items: [
    .save(shortcut: .commandS) {
        save()
    },
    .delete {
        delete()
    }
])
```

#### `HourglassView`

沙漏动画视图，可用于等待、处理中或计时场景。

示例：

```swift
HourglassView()
```

## 国际化

工具包自带基础国际化资源：

```text
Sources/MySwiftAppTools/Resources/en.lproj/Localizable.strings
Sources/MySwiftAppTools/Resources/zh-Hans.lproj/Localizable.strings
```

包内文案通过 `Bundle.module` 读取，不依赖调用 App 的 `Localizable.strings`。

外部调用常用入口：

```swift
L("Some.Key")
"Some.Key".toNSLocalizedString
```

App 自己的业务文案建议仍放在 App 自己的本地化文件中。

## 版本发布流程

建议每次给其他 App 使用前打 tag。

```bash
cd /Users/yangxuehui/Documents/dev/MySwiftAppTools
git status
git add .
git commit -m "Update reusable app tools"
git tag 0.2.0
git push origin main
git push origin 0.2.0
```

其他 App 更新包时：

```text
File > Packages > Update to Latest Package Versions
```

如果使用精确版本，需要在 Xcode 的 Package Dependencies 中手动改到新 tag。

## 维护原则

- 工具包不写死具体 App 的业务 ID、产品 ID、URL Scheme 或功能枚举。
- 具体业务信息通过 `configure(...)`、闭包或调用 App 自己定义的 enum 注入。
- 对外使用的类型、初始化器、方法必须是 `public`。
- 内部 helper、preview、demo 可以保持 `internal` 或 `private`。
- 修改工具包后，至少运行：

```bash
swift build
swift test
```

如果改了对外 API，建议再建一个外部 consumer 临时验证 `import MySwiftAppTools` 后能否正常调用。
