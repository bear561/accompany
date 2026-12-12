# 客户端内更新设计

日期：2026-12-12
状态：待确认

## 意图

现在每次发版都要把 APK 传到手机、手动点安装。希望 App 自己从你们自己的服务器发现新版本，
在应用内下载并调起系统安装器，只需要点「更新」和「安装」两次。

## 目标

- 服务端提供版本清单和 APK 下载，不引入新的第三方依赖
- App 冷启动后 24 小时内自动检查一次；设置页可以随时手动检查
- 发现新版本：显示版本号、更新说明、包大小 → 下载（显示进度）→ 调起系统安装器
- 下载后校验 SHA-256，不匹配就删除并报错
- 安装前检查「安装未知应用」权限，没有则引导去系统设置
- 固定 release 签名，保证后续版本能覆盖安装

## 非目标

- 不做静默安装（Android 系统不允许）
- 不做增量更新、灰度、强制更新
- 不依赖 GitHub Releases，也不依赖 Play 商店

## 约束与代价

- 系统安装器必须由用户确认，App 只能把安装界面调起来。
- 国产 ROM（MIUI/HyperOS）默认禁止安装未知来源，第一次更新会多一步授权。
- 覆盖安装要求新旧包签名一致。当前 release 用的是 debug 签名，改成固定 keystore 后，
  手机上已有的包必须**卸载重装一次**；之后所有版本都用同一个 keystore，不再需要卸载。
- keystore 和密码不进 git，需要自己备份；丢了就只能卸载重装。
- 服务端没有静态文件插件，用 `node:fs` 流式返回 APK。

## 服务端

### 版本清单

`server/releases/version.json` 由发布脚本生成，整个 `server/releases/` 加入 `.gitignore`：

```json
{
  "version_code": 2,
  "version_name": "1.0.1",
  "notes": "支持应用内更新",
  "published_at": 1765500000000,
  "apks": {
    "arm64-v8a": {
      "file": "app-arm64-v8a-release.apk",
      "version_code": 2002,
      "size": 17500000,
      "sha256": "…"
    }
  }
}
```

### 接口

`GET /v1/version?abi=arm64-v8a`（无需 Token）

Flutter 的 `--split-per-abi` 会把 APK 的 versionCode 编码成
`ABI 序号 * 1000 + 构建号`（arm64-v8a 是 2002、armeabi-v7a 是 1002、x86_64 是 4002）。
客户端比较的是安装包里真实的 versionCode，所以清单按 ABI 保存 `version_code`，接口返回对应值。

```json
200 {
  "version_code": 2002,
  "version_name": "1.0.1",
  "notes": "支持应用内更新",
  "published_at": 1765500000000,
  "apk": {
    "abi": "arm64-v8a",
    "url": "/releases/app-arm64-v8a.apk",
    "size": 17500000,
    "sha256": "…"
  }
}
404 { "error": "no_release" }
```

- 没有 `version.json`、ABI 不匹配、JSON 损坏，都返回 404 `no_release`
- `url` 是相对路径，客户端用同一个服务器地址拼出完整地址

`GET /releases/:file`（无需 Token）

- 只允许清单里出现过的文件名，其他一律 404，避免路径穿越
- 响应头 `Content-Type: application/vnd.android.package-archive` 和 `Content-Length`
- 用流返回，不把 17MB 读进内存

`RELEASES_DIR` 环境变量可覆盖默认目录（默认 `./releases`，相对服务端工作目录）。

### 发布脚本

`scripts/publish-apk.ps1`：

1. `flutter build apk --release --split-per-abi --build-number <code> --build-name <version>`
2. 计算每个 APK 的大小和 SHA-256
3. 复制到 `server/releases/`
4. 生成 `server/releases/version.json`
5. 打印部署命令（scp 到服务器）

## 签名

- `android/keystore/accompany-release.jks`（gitignore）
- `android/key.properties`（gitignore）：`storeFile`、`storePassword`、`keyAlias`、`keyPassword`
- `app/build.gradle.kts` 读 key.properties 生成 release signingConfig；文件不存在时回退到 debug 签名，
  保证别人 clone 下来仍能构建
- 生成一次即可，之后每次发版都用它

## Android 原生

### 版本与设备信息

- `getAppVersion()` → `{code: Int, name: String}`，通过 `PackageManager.getPackageInfo` 读取
- `getDeviceAbi()` → `Build.SUPPORTED_ABIS.firstOrNull()`
- `getLastUpdateCheckAt()` / `setLastUpdateCheckAt(ms)`：存在 `Prefs`，用于 24 小时节流

### 下载与安装

新增 `UpdateDownloader.kt`，不依赖新库（复用 OkHttp）：

```kotlin
object UpdateDownloader {
    fun start(context: Context, url: String, sha256: String, fileName: String)
}
```

- 后台线程下载到 `cacheDir/updates/<fileName>`
- 每 200ms 通过现有 EventChannel 发一次 `update_progress`：`{received, total}`
- 完成后校验 SHA-256；不匹配删除文件并发送 `update_failed {reason: "checksum"}`
- 校验通过发送 `update_ready`，随后调用系统安装器
- 网络/IO 异常发送 `update_failed {reason: "network" | "io"}`

安装：

- `FileProvider` authority `${applicationId}.updates`，`res/xml/update_paths.xml` 暴露 `cache-path updates/`
- `Intent.ACTION_VIEW` + MIME `application/vnd.android.package-archive` + `FLAG_GRANT_READ_URI_PERMISSION`
- manifest 增加 `REQUEST_INSTALL_PACKAGES` 权限和 provider
- `canInstallPackages()`：`packageManager.canRequestPackageInstalls()`
- `openInstallSettings()`：`Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES`
- 没有安装权限时不调用安装器，发送 `update_failed {reason: "install_permission"}`

### 桥接方法

| 方法 | 返回 |
|---|---|
| `getAppVersion` | `{code, name}` |
| `getDeviceAbi` | `String` |
| `canInstallPackages` | `Boolean` |
| `openInstallSettings` | `Boolean` |
| `downloadUpdate(url, sha256, fileName)` | `Boolean`（立即返回，进度走事件） |
| `getLastUpdateCheckAt` | `Long` |
| `setLastUpdateCheckAt(ms)` | `Boolean` |

事件：`update_progress`、`update_ready`、`update_failed`，沿用现有 `AppEvents`。

## Flutter

### 检查流程

`HomePage` 初始化时调用 `_maybeCheckUpdate()`：

1. 距上次检查不足 24 小时就跳过（手动检查不受限制）
2. 取 ABI 和当前版本
3. `GET /v1/version?abi=...`，成功后记录检查时间
4. `version_code > 当前版本` 才提示；手动检查且已是最新时提示「已是最新版本」

发现新版本弹对话框：版本号、更新说明、包大小、`稍后` / `更新`。

- 点「更新」先检查 `canInstallPackages()`；没有权限则弹说明，按钮跳系统设置
- 有权限则关闭对话框，显示进度对话框（线性进度条 + 百分比），监听事件
  - `update_ready`：关闭进度框，提示「下载完成，请按系统提示安装」
  - `update_failed`：关闭进度框，按 reason 提示；`install_permission` 时给出「去设置」按钮

### 设置页

新增一行「检查更新」，副标题显示当前版本；点击触发手动检查。
放在权限卡片之后。

### 纯逻辑

`lib/core/update_info.dart`：

```dart
class UpdateInfo {
  final int versionCode;
  final String versionName;
  final String notes;
  final String abi;
  final String url;
  final int size;
  final String sha256;

  factory UpdateInfo.fromJson(Map<String, dynamic> json, String serverUrl);
  static bool isNewer(int latestCode, int currentCode);
}
```

`UpdateInfo.fromJson` 负责把相对 `url` 拼成完整地址、容错缺字段；`isNewer` 是纯函数，方便测试。

## 改动范围

| 文件 | 改动 |
|---|---|
| `server/src/routes.ts` | 新增两个公开路由 |
| `server/src/releases.ts`（新） | 读取清单、按 ABI 选择、文件名白名单、流式发送 |
| `server/scripts/update-test.mjs`（新） | 临时目录起服务，验证 200 / 404 / 文件流 |
| `android/app/build.gradle.kts`、`android/key.properties` | release 签名配置 |
| `android/.../UpdateDownloader.kt`（新） | 下载、校验、调起安装 |
| `android/.../AccompanyBridge.kt`、`Prefs.kt` | 新方法与检查时间 |
| `android/app/src/main/AndroidManifest.xml`、`res/xml/update_paths.xml` | 安装权限与 FileProvider |
| `lib/core/api_client.dart` | `latestVersion(abi)` |
| `lib/core/native_bridge.dart` | 新方法与事件模型 |
| `lib/core/update_info.dart`（新） | 版本解析与比较 |
| `lib/features/home_page.dart` | 自动检查、对话框、进度 |
| `lib/features/settings_tab.dart` | 「检查更新」入口 |
| `scripts/publish-apk.ps1`（新） | 构建、写清单、部署提示 |
| `README.md` | 发布与更新说明 |

## 验收

1. 服务器没有 `version.json` 时，`/v1/version` 返回 404，App 静默跳过
2. 清单版本高于当前版本时，冷启动 24 小时内提示一次；点「稍后」后当天不再弹
3. 「更新」能下载并在通知栏/进度框显示百分比，完成后自动调起系统安装器
4. 篡改 `sha256` 后下载完成时应删除文件并提示校验失败，不调起安装器
5. 关闭「安装未知应用」权限时提示并跳转系统设置
6. 同签名新版本能覆盖安装，数据保留
7. 手动「检查更新」在已是最新时提示「已是最新版本」