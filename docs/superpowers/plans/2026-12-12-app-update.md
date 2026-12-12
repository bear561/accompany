# 客户端内更新 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** App 从自己的服务器检查、下载并安装新版本，不需要手动传 APK。

**Architecture:** 服务端新增两个公开路由（版本清单 + APK 流）；Android 原生负责下载、校验和调起安装器；Flutter 负责检查节流、对话框和进度展示。发布由脚本生成清单。

**Tech Stack:** Node 24 + Fastify、Kotlin/OkHttp、Flutter 3.50、`flutter_test`。

**Spec:** `docs/superpowers/specs/2026-12-12-app-update-design.md`

## Global Constraints

- 不新增任何第三方依赖（服务端不用静态文件插件，Android 复用 OkHttp，Flutter 只用 `http`）。
- 不依赖 GitHub；APK 由自己的服务器托管。
- 覆盖安装必须同签名：固定 release keystore，`android/key.properties` 和 keystore 都不进 git。
- 系统安装器必须由用户确认，不做静默安装。
- 所有用户可见文案用中文。
- 提交信息不写 Claude 署名。
- Flutter 命令：`D:\flutter\bin\flutter.bat`；构建 Kotlin 用
  `android\gradlew.bat assembleDebug --project-cache-dir=..\.gradle-build --init-script mirrors.init.gradle.kts --console=plain`。

## Review Focus

- 服务器没有 `version.json`、ABI 不匹配或文件缺失时：接口返回 404，App 静默跳过，不弹错误框。
- `sha256` 不匹配：删除缓存文件、报错、绝不调起安装器。
- 「安装未知应用」被关闭：下载完成后不能直接安装，要引导到系统设置。
- 24 小时节流只在检查成功后记录时间；手动检查不受节流影响。
- 下载过程中断网或取消：进度框要能关闭并提示，不能卡死；`update_failed` 必须只关闭一次。

---

### Task 1: 服务端版本清单与 APK 下载

**Files:**
- Create: `server/src/releases.ts`
- Modify: `server/src/routes.ts`（在 `registerRoutes` 内新增两个路由，import `./releases.ts`）
- Create: `server/scripts/update-test.mjs`
- Modify: `.gitignore`（`server/releases/`）

**Interfaces:**
- Produces:
  - `loadManifest(): Promise<ReleaseManifest | null>`
  - `pickApk(manifest, abi): { abi: string; entry: ApkEntry } | null`
  - `apkPath(file): string | null`（只接受纯文件名、存在于 `RELEASES_DIR` 的 `.apk`）
  - `GET /v1/version?abi=<abi>` → `{version_code, version_name, notes, published_at, apk:{abi,url,size,sha256}}` 或 404
  - `GET /releases/:file` → APK 流或 404

- [ ] **Step 1: 写 `releases.ts`**

```ts
import { createReadStream, existsSync, statSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { basename, resolve } from 'node:path';

export type ApkEntry = { file: string; size: number; sha256: string };
export type ReleaseManifest = {
  version_code: number;
  version_name: string;
  notes?: string;
  published_at?: number;
  apks: Record<string, ApkEntry>;
};

export const RELEASES_DIR = resolve(process.env.RELEASES_DIR ?? './releases');

export async function loadManifest(): Promise<ReleaseManifest | null> {
  try {
    const raw = await readFile(resolve(RELEASES_DIR, 'version.json'), 'utf8');
    const parsed = JSON.parse(raw) as ReleaseManifest;
    if (!Number.isInteger(parsed.version_code)) return null;
    if (!parsed.version_name || !parsed.apks) return null;
    return parsed;
  } catch {
    return null;
  }
}

export function pickApk(manifest: ReleaseManifest, abi: string) {
  const entry = manifest.apks[abi];
  return entry ? { abi, entry } : null;
}

export function apkPath(file: string): string | null {
  if (file !== basename(file) || !file.endsWith('.apk')) return null;
  const full = resolve(RELEASES_DIR, file);
  return existsSync(full) && statSync(full).isFile() ? full : null;
}

export function apkStream(file: string) {
  return createReadStream(file);
}
```

- [ ] **Step 2: 在 `routes.ts` 增加两个路由**

import：

```ts
import { apkPath, apkStream, loadManifest, pickApk } from './releases.ts';
```

在 `registerRoutes` 开头（`/health` 之后）加：

```ts
  app.get('/v1/version', async (req, reply) => {
    const abi = typeof req.query === 'object' && req.query && 'abi' in req.query
      ? String((req.query as { abi?: unknown }).abi ?? '')
      : '';
    const manifest = await loadManifest();
    const picked = manifest ? pickApk(manifest, abi) : null;
    if (!manifest || !picked) return reply.code(404).send({ error: 'no_release' });
    return {
      version_code: manifest.version_code,
      version_name: manifest.version_name,
      notes: manifest.notes ?? '',
      published_at: manifest.published_at ?? 0,
      apk: {
        abi: picked.abi,
        url: `/releases/${picked.entry.file}`,
        size: picked.entry.size,
        sha256: picked.entry.sha256,
      },
    };
  });

  app.get('/releases/:file', async (req, reply) => {
    const { file } = req.params as { file: string };
    const manifest = await loadManifest();
    const listed = manifest
      ? Object.values(manifest.apks).some((apk) => apk.file === file)
      : false;
    const full = listed ? apkPath(file) : null;
    if (!full) return reply.code(404).send({ error: 'not_found' });
    reply.header('Content-Type', 'application/vnd.android.package-archive');
    reply.header('Content-Length', statSync(full).size);
    return reply.send(apkStream(full));
  });
```

`statSync` 需要从 `node:fs` import（或把长度也放进 releases.ts，加一个 `apkSize(file)`）。二选一，保持编译通过。

- [ ] **Step 3: `.gitignore` 加一行**

```
server/releases/
```

- [ ] **Step 4: 写 `server/scripts/update-test.mjs`**

用临时目录起一个真实服务：

- `mkdtemp` 建临时目录，写一个假的 `app-arm64-v8a.apk`（内容随意）
- 写 `version.json`，`sha256` 用真实内容算出来
- `spawn(process.execPath, ['src/index.ts'], { env: { ...process.env, PORT, DB_PATH, RELEASES_DIR } })`
- 轮询 `/health` 直到就绪（最多 10 秒）
- 断言：
  1. `/v1/version?abi=arm64-v8a` 返回 200 且 `apk.url` 正确
  2. `/v1/version?abi=x86` 返回 404
  3. `/v1/version`（无 abi）返回 404
  4. `/releases/app-arm64-v8a.apk` 返回 200，`content-type` 是 APK，内容与写入一致
  5. `/releases/../version.json` 和 `/releases/not-listed.apk` 返回 404
- `finally` 里 `child.kill()` 并删除临时目录

- [ ] **Step 5: 运行测试**

```powershell
cd server
node scripts/update-test.mjs
```

Expected: 所有断言输出 `ok`，进程退出码 0。

- [ ] **Step 6: 提交**

```bash
git add server/src/releases.ts server/src/routes.ts server/scripts/update-test.mjs .gitignore
git commit -m "feat(server): serve version manifest and apk downloads"
```

---

### Task 2: 固定 release 签名

**Files:**
- Modify: `android/app/build.gradle.kts`
- Create（本机，不进 git）: `android/key.properties`、`android/keystore/accompany-release.jks`
- Modify: `.gitignore`

**Interfaces:**
- Produces: `flutter build apk --release` 用固定 keystore 签名；缺少 `key.properties` 时回退 debug 签名。

- [ ] **Step 1: 生成 keystore**

用 `D:\JDK21\bin\keytool.exe`：

```powershell
New-Item -ItemType Directory -Force d:\projects\accompany\android\keystore | Out-Null
& D:\JDK21\bin\keytool.exe -genkeypair -v `
  -keystore d:\projects\accompany\android\keystore\accompany-release.jks `
  -alias accompany -keyalg RSA -keysize 2048 -validity 10000 `
  -storepass <随机密码> -keypass <随机密码> `
  -dname "CN=accompany, OU=personal, O=accompany, C=CN"
```

密码用随机值，写进 `android/key.properties`，不要在终端回显：

```properties
storeFile=../keystore/accompany-release.jks
storePassword=<密码>
keyAlias=accompany
keyPassword=<密码>
```

- [ ] **Step 2: `.gitignore`**

```
android/key.properties
android/keystore/
```

- [ ] **Step 3: 改 `build.gradle.kts`**

文件顶部：

```kotlin
import java.util.Properties

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}
```

`android { }` 内：

```kotlin
    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
```

- [ ] **Step 4: 构建并确认签名**

```powershell
cd android
.\gradlew.bat assembleRelease --project-cache-dir=..\.gradle-build --init-script mirrors.init.gradle.kts --console=plain
```

Expected: `BUILD SUCCESSFUL`。之后用
`& "$env:LOCALAPPDATA\Android\Sdk\build-tools\<版本>\apksigner.bat" verify --print-certs build\app\outputs\flutter-apk\app-arm64-v8a-release.apk`
能看到 `CN=accompany`。

- [ ] **Step 5: 提交**

```bash
git add android/app/build.gradle.kts .gitignore
git commit -m "build(android): sign release builds with a fixed keystore"
```

---

### Task 3: 发布脚本

**Files:**
- Create: `scripts/publish-apk.ps1`

**Interfaces:**
- Produces: `scripts/publish-apk.ps1 -VersionCode <int> -VersionName <x.y.z> [-Notes <text>]`
  生成 `server/releases/version.json` 并复制三个 ABI 的 APK。

- [ ] **Step 1: 写脚本**

要点：

- `param([Parameter(Mandatory)] [int]$VersionCode, [Parameter(Mandatory)] [string]$VersionName, [string]$Notes = '')`
- 调用 `flutter build apk --release --split-per-abi --build-number $VersionCode --build-name $VersionName`
- 从 `build\app\outputs\flutter-apk\` 复制 `app-arm64-v8a-release.apk`、`app-armeabi-v7a-release.apk`、`app-x86_64-release.apk` 到 `server\releases\`
- 用 `Get-FileHash -Algorithm SHA256` 计算小写哈希
- 写 `server\releases\version.json`（`ConvertTo-Json -Depth 6`），结构如设计文档
- 输出 scp 命令：
  `scp -r server\releases\* <user>@<host>:/opt/accompany/server/releases/`
- 找不到 APK 时报错退出

- [ ] **Step 2: 试运行（不发布）**

```powershell
.\scripts\publish-apk.ps1 -VersionCode 2 -VersionName 1.0.1 -Notes "支持应用内更新"
```

Expected: `server\releases\` 下出现三个 APK 和 `version.json`；`version.json` 中 `version_code=2`，
每个 ABI 都有 `file/size/sha256`。

- [ ] **Step 3: 提交**

```bash
git add scripts/publish-apk.ps1
git commit -m "chore: add apk publish script"
```

---

### Task 4: Android 下载与安装

**Files:**
- Create: `android/app/src/main/kotlin/com/accompany/app/UpdateDownloader.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/AccompanyBridge.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/Prefs.kt`
- Modify: `android/app/src/main/AndroidManifest.xml`
- Create: `android/app/src/main/res/xml/update_paths.xml`

**Interfaces:**
- Produces（MethodChannel）:
  - `getAppVersion()` → `{code: Int, name: String}`
  - `getDeviceAbi()` → `String`
  - `canInstallPackages()` → `Boolean`
  - `openInstallSettings()` → `Boolean`
  - `downloadUpdate(url, sha256, fileName)` → `Boolean`
  - `getLastUpdateCheckAt()` → `Long`
  - `setLastUpdateCheckAt(ms)` → `Boolean`
- 事件：`update_progress {received,total}`、`update_ready {file,size}`、`update_failed {reason}`

- [ ] **Step 1: `Prefs.kt` 加检查时间**

```kotlin
var lastUpdateCheckAt: Long
    get() = prefs.getLong(KEY_UPDATE_CHECK_AT, 0L)
    set(value) = prefs.edit().putLong(KEY_UPDATE_CHECK_AT, value).apply()
```

`private const val KEY_UPDATE_CHECK_AT = "last_update_check_at"`

- [ ] **Step 2: 写 `UpdateDownloader.kt`**

实现设计文档中的下载器：

- 单例 `object`，`@Volatile private var downloading = false`，正在下载时直接返回
- OkHttp 同步下载到 `cacheDir/updates/<fileName>`，64KB buffer
- 每 200ms `AppEvents.emit("update_progress", mapOf("received" to received, "total" to total))`
- 完成后算 SHA-256，忽略大小写比较；不一致删除文件并 `emit("update_failed", mapOf("reason" to "checksum"))`
- `canInstall(context)` 用 `packageManager.canRequestPackageInstalls()`
- 没有安装权限：`emit("update_failed", mapOf("reason" to "install_permission"))`，不调起安装
- 有权限：`emit("update_ready", ...)`，然后 FileProvider + `ACTION_VIEW` 调起系统安装器
- 异常：`reason` 为 `"http"` / `"network"` / `"io"`

- [ ] **Step 3: Manifest 与 FileProvider**

```xml
<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />
```

在 `<application>` 内：

```xml
<provider
    android:name="androidx.core.content.FileProvider"
    android:authorities="${applicationId}.updates"
    android:exported="false"
    android:grantUriPermissions="true">
    <meta-data
        android:name="android.support.FILE_PROVIDER_PATHS"
        android:resource="@xml/update_paths" />
</provider>
```

`res/xml/update_paths.xml`：

```xml
<?xml version="1.0" encoding="utf-8"?>
<paths>
    <cache-path name="updates" path="updates/" />
</paths>
```

- [ ] **Step 4: `AccompanyBridge.kt` 加分支**

```kotlin
"getAppVersion" -> result.success(appVersion())
"getDeviceAbi" -> result.success(
    if (Build.SUPPORTED_ABIS.isNotEmpty()) Build.SUPPORTED_ABIS[0] else "arm64-v8a"
)
"canInstallPackages" -> result.success(UpdateDownloader.canInstall(activity))
"openInstallSettings" -> {
    UpdateDownloader.openInstallSettings(activity)
    result.success(true)
}
"downloadUpdate" -> {
    val url = call.argument<String>("url")
    val sha256 = call.argument<String>("sha256") ?: ""
    val fileName = call.argument<String>("fileName") ?: "update.apk"
    if (url.isNullOrBlank()) {
        result.error("bad_args", "url required", null)
    } else {
        UpdateDownloader.start(activity, url, sha256, fileName)
        result.success(true)
    }
}
"getLastUpdateCheckAt" -> result.success(Prefs(activity).lastUpdateCheckAt)
"setLastUpdateCheckAt" -> {
    Prefs(activity).lastUpdateCheckAt = call.argument<Number>("ms")?.toLong() ?: 0L
    result.success(true)
}
```

`appVersion()` 用 `PackageManager.getPackageInfo`，API 28+ 用 `longVersionCode`。

- [ ] **Step 5: 编译**

```powershell
cd android
.\gradlew.bat assembleDebug --project-cache-dir=..\.gradle-build --init-script mirrors.init.gradle.kts --console=plain
```

Expected: `BUILD SUCCESSFUL`

- [ ] **Step 6: 提交**

```bash
git add android/app/src/main/kotlin/com/accompany/app/UpdateDownloader.kt android/app/src/main/kotlin/com/accompany/app/AccompanyBridge.kt android/app/src/main/kotlin/com/accompany/app/Prefs.kt android/app/src/main/AndroidManifest.xml android/app/src/main/res/xml/update_paths.xml
git commit -m "feat(android): download and install apk updates"
```

---

### Task 5: Flutter 核心：版本解析与 API

**Files:**
- Create: `lib/core/update_info.dart`
- Modify: `lib/core/api_client.dart`
- Modify: `lib/core/native_bridge.dart`
- Test: `test/update_info_test.dart`

**Interfaces:**
- Produces:
  - `UpdateInfo.fromJson(Map<String, dynamic> json, String serverUrl)`
  - `UpdateInfo.isNewer(int latestCode, int currentCode)`
  - `ApiClient.latestVersion(String abi) → Future<Map<String, dynamic>?>`
  - 其余 NativeBridge 方法（签名见设计文档）

- [ ] **Step 1: 写失败测试**

```dart
import 'package:accompany/core/update_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('相对 url 会拼上服务器地址', () {
    final info = UpdateInfo.fromJson({
      'version_code': 3,
      'version_name': '1.0.2',
      'notes': 'x',
      'apk': {
        'abi': 'arm64-v8a',
        'url': '/releases/a.apk',
        'size': 100,
        'sha256': 'abc',
      },
    }, 'http://10.0.0.2:8787/');
    expect(info.url, 'http://10.0.0.2:8787/releases/a.apk');
    expect(info.versionCode, 3);
    expect(info.size, 100);
  });

  test('缺少字段时不抛异常', () {
    final info = UpdateInfo.fromJson({'version_code': 1}, 'http://x');
    expect(info.versionName, '');
    expect(info.sha256, '');
  });

  test('版本比较', () {
    expect(UpdateInfo.isNewer(2, 1), isTrue);
    expect(UpdateInfo.isNewer(1, 1), isFalse);
    expect(UpdateInfo.isNewer(0, 1), isFalse);
  });
}
```

- [ ] **Step 2: 运行确认失败**

```powershell
& D:\flutter\bin\flutter.bat test test\update_info_test.dart
```

Expected: 编译失败（`update_info.dart` 不存在）。

- [ ] **Step 3: 实现 `update_info.dart`、`ApiClient.latestVersion`、NativeBridge 方法**

`latestVersion`：404 返回 `null`，其他状态交给 `_decode`。

NativeBridge 方法按设计文档签名；`downloadUpdate` 传 `url`、`sha256`、`fileName`。

- [ ] **Step 4: 运行测试**

```powershell
& D:\flutter\bin\flutter.bat test test\update_info_test.dart
```

Expected: `All tests passed!`

- [ ] **Step 5: 提交**

```bash
git add lib/core/update_info.dart lib/core/api_client.dart lib/core/native_bridge.dart test/update_info_test.dart
git commit -m "feat(app): add update info model and version endpoint client"
```

---

### Task 6: 更新 UI 与检查节流

**Files:**
- Modify: `lib/features/home_page.dart`
- Modify: `lib/features/settings_tab.dart`

**Interfaces:**
- Consumes: Task 5 的 `UpdateInfo`、`ApiClient.latestVersion`、NativeBridge 方法与事件。

- [ ] **Step 1: `HomePage` 自动检查**

- `initState` 里在 `_refresh()` 之后调用 `_maybeCheckUpdate()`
- `_refresh()` 里读取 `NativeBridge.appVersion()`，保存版本名
- `_maybeCheckUpdate({bool manual = false})`：
  - 非手动时，距 `lastUpdateCheckAt` 不足 24 小时直接返回
  - 成功拿到清单才 `setLastUpdateCheckAt(now)`
  - 无清单/版本不新：仅手动时提示「服务器上还没有发布版本」/「已是最新版本」
  - 有新版：弹 `AlertDialog`，标题 `发现新版本 <name>`，内容包含 notes 和包大小
  - 「更新」：`canInstallPackages()` 为 false 时弹说明 + 「去设置」；否则调用
    `downloadUpdate(url: info.url, sha256: info.sha256, fileName: 'app-${info.versionCode}.apk')`
    并显示进度对话框

- [ ] **Step 2: 进度对话框**

同文件内 `_UpdateProgressDialog`（StatefulWidget）：

- 订阅 `NativeBridge.events`，只处理 `update_progress` / `update_ready` / `update_failed`
- 进度条 `LinearProgressIndicator(value: received / total)`，total 为 0 时用不确定进度
- `update_ready` → `Navigator.pop('下载完成，请按系统提示安装')`
- `update_failed` → 按 reason 映射：`checksum`「文件校验失败」、`install_permission`
  「需要允许安装未知应用」、其他「下载失败」
- 用 `bool _closed` 防止重复 pop；`dispose` 取消订阅

`HomePage` 用 `await showDialog<String>(...)` 拿到结果后用 SnackBar 显示。

- [ ] **Step 3: 设置页入口**

`SettingsTab` 增加 `required String appVersion` 和 `required Future<void> Function() onCheckUpdate`。
在权限卡片下方新增一张卡片：

```
ListTile(
  leading: Icon(Icons.system_update),
  title: Text('检查更新'),
  subtitle: Text('当前版本 $appVersion'),
  trailing: Icon(Icons.chevron_right),
  onTap: onCheckUpdate,
)
```

`HomePage` 传 `appVersion: _appVersionName` 与 `onCheckUpdate: () => _maybeCheckUpdate(manual: true)`。

- [ ] **Step 4: 测试与静态检查**

```powershell
& D:\flutter\bin\flutter.bat test
& D:\flutter\bin\flutter.bat analyze
```

Expected: 全部通过，`No issues found!`

新增一个测试：`test/update_dialog_test.dart`，mock `accompany/control` 与事件通道，
验证收到 `update_progress` 后进度条存在（可以直接 pump `_UpdateProgressDialog`，若能公开为
`UpdateProgressDialog` 则测试更容易——公开它）。

- [ ] **Step 5: 提交**

```bash
git add lib/features/home_page.dart lib/features/settings_tab.dart test/update_dialog_test.dart
git commit -m "feat(app): check, download and prompt for app updates"
```

---

### Task 7: 文档与真机验证

**Files:**
- Modify: `README.md`

- [ ] **Step 1: README 增加「发布新版本」**

写清楚：

1. 改 `pubspec.yaml` 的 `version`
2. `.\scripts\publish-apk.ps1 -VersionCode N -VersionName x.y.z -Notes "…"`
3. `scp -r server\releases\* user@host:/opt/accompany/server/releases/`
4. 老用户下次打开 App 会收到更新提示
5. 首次从 debug 签名切到 release 签名，需要在手机上卸载重装一次

- [ ] **Step 2: 构建签名 release 并安装**

```powershell
cd android
.\gradlew.bat assembleRelease --project-cache-dir=..\.gradle-build --init-script mirrors.init.gradle.kts --console=plain
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
& $adb uninstall com.accompany.app
& $adb install -r ..\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk
```

- [ ] **Step 3: 真机验证更新流程**

1. 本地服务端 `server/releases/` 放一个版本号更高的清单
2. 手机上打开 App，确认弹出更新提示
3. 点「更新」看进度，完成后系统安装器出现
4. 把 `version.json` 的 `sha256` 改错，重复一次，确认提示校验失败且没有安装器
5. 关闭「安装未知应用」权限，确认提示并跳转设置

- [ ] **Step 4: 提交**

```bash
git add README.md
git commit -m "docs: describe how to publish an app update"
```