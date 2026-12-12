# 首次启动权限引导 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把首次启动的单页引导改成分步权限向导，并在权限被撤销后能发现和提醒。

**Architecture:** 原生层暴露三个权限状态（使用情况访问、通知、电池优化）和一个「引导已完成」标记；Flutter 侧用一个 5 步向导替代现有 onboarding 页，路由按 `onboarding_done` 和 `has_usage_access` 决定进入哪一步；首页和设置页复用同一组状态做提醒。

**Tech Stack:** Flutter 3.50 / Dart 3.14、Kotlin、`MethodChannel("accompany/control")`、`flutter_test`。

**Spec:** `docs/superpowers/specs/2026-12-12-permission-onboarding-design.md`

## Global Constraints

- Flutter 侧只使用 SDK 自带的 `package:flutter/material.dart`，不引入 `material_ui` 或任何新依赖。
- Android `minSdk = 26`、`targetSdk = 36`；`POST_NOTIFICATIONS` 只在 Android 13+ 请求。
- 只有「使用情况访问」阻塞流程；通知和电池优化两步都必须能「稍后」跳过。
- 首次启动不得出现设备管理器页面。
- 所有界面文案用中文，与现有页面语气一致。
- Kotlin 编译命令统一为：在 `android/` 下执行
  `.\gradlew.bat assembleDebug --project-cache-dir=..\.gradle-build --init-script mirrors.init.gradle.kts --console=plain`
  （项目缓存目录用于避开 VS Code Java 扩展持有的 Gradle 锁）。
- Flutter 命令统一用 `D:\flutter\bin\flutter.bat`。

## Review Focus

- 权限在系统设置里被撤销后回到 App：首页和设置页必须立刻反映，不能沿用打开前的缓存值。
- Android 12 及以下没有运行时通知权限：原生方法必须直接返回 true，不能卡在「未开启」。
- 通知被永久拒绝（连续两次拒绝）：`requestPermissions` 不再弹框，界面必须给出跳转系统设置的入口。
- 部分国产 ROM 的 `isIgnoringBatteryOptimizations` 始终返回 false：第 5 步和完成引导不得因此被阻塞。
- 引导走完后杀进程重开：直接进配对页；只有使用情况访问被撤销时才回到第 2 步。

---

### Task 1: 原生权限状态与通知结果回调

**Files:**
- Modify: `android/app/src/main/kotlin/com/accompany/app/Prefs.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/AccompanyBridge.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/MainActivity.kt`

**Interfaces:**
- Produces（MethodChannel `accompany/control`）:
  - `getStatus` 返回值新增 `notifications_enabled: Boolean`、`battery_unrestricted: Boolean`、`onboarding_done: Boolean`
  - `areNotificationsEnabled()` → `Boolean`
  - `isBatteryUnrestricted()` → `Boolean`
  - `completeOnboarding()` → `Boolean`
  - `requestNotificationPermission()` → `Boolean`（等待系统对话框结果后返回）
- Produces（Kotlin 内部）: `AccompanyBridge.onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean`

- [ ] **Step 1: 在 `Prefs.kt` 增加引导完成标记**

在 `focusStrictActive` 之后加入：

```kotlin
    /** 首次启动权限引导是否走完。 */
    var onboardingDone: Boolean
        get() = prefs.getBoolean(KEY_ONBOARDING_DONE, false)
        set(value) = prefs.edit().putBoolean(KEY_ONBOARDING_DONE, value).apply()
```

在 companion object 中加键：

```kotlin
        private const val KEY_ONBOARDING_DONE = "onboarding_done"
```

- [ ] **Step 2: 在 `AccompanyBridge.kt` 增加 import 和权限查询方法**

在 import 区加入：

```kotlin
import android.os.PowerManager
import androidx.core.app.NotificationManagerCompat
```

在 `status()` 之前加入：

```kotlin
    private fun areNotificationsEnabled(): Boolean =
        NotificationManagerCompat.from(activity).areNotificationsEnabled()

    private fun isBatteryUnrestricted(): Boolean {
        val pm = activity.getSystemService(PowerManager::class.java)
        return pm.isIgnoringBatteryOptimizations(activity.packageName)
    }
```

- [ ] **Step 3: 扩展 `status()`**

在 `"has_usage_access"` 一行附近加入：

```kotlin
            "notifications_enabled" to areNotificationsEnabled(),
            "battery_unrestricted" to isBatteryUnrestricted(),
            "onboarding_done" to prefs.onboardingDone,
```

- [ ] **Step 4: 新增三个 MethodChannel 分支，并让通知请求返回结果**

在 `when (call.method)` 中加入：

```kotlin
                    "areNotificationsEnabled" -> result.success(areNotificationsEnabled())
                    "isBatteryUnrestricted" -> result.success(isBatteryUnrestricted())
                    "completeOnboarding" -> {
                        Prefs(activity).onboardingDone = true
                        result.success(true)
                    }
```

把现有的:

```kotlin
                    "requestNotificationPermission" -> {
                        requestNotificationPermission()
                        result.success(true)
                    }
```

替换为:

```kotlin
                    "requestNotificationPermission" -> requestNotificationPermission(result)
```

把现有的 `private fun requestNotificationPermission() { ... }` 整个替换为：

```kotlin
    private var pendingNotificationResult: MethodChannel.Result? = null

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        pendingNotificationResult = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQ_NOTIFICATION,
        )
    }

    /** 由 MainActivity 转交，返回 true 表示这次结果已消费。 */
    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQ_NOTIFICATION) return false
        val pending = pendingNotificationResult ?: return false
        pendingNotificationResult = null
        pending.success(
            grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED,
        )
        return true
    }
```

在 `companion object` 中加入：

```kotlin
        private const val REQ_NOTIFICATION = 1001
```

- [ ] **Step 5: 在 `MainActivity.kt` 转交权限结果**

把 `configureFlutterEngine` 改成：

```kotlin
    private var bridge: AccompanyBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val b = AccompanyBridge(this)
        b.attach(flutterEngine)
        bridge = b
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        bridge?.onRequestPermissionsResult(requestCode, grantResults)
    }
```

- [ ] **Step 6: 编译验证**

Run（在 `android/` 下）:

```powershell
.\gradlew.bat assembleDebug --project-cache-dir=..\.gradle-build --init-script mirrors.init.gradle.kts --console=plain
```

Expected: `BUILD SUCCESSFUL`

- [ ] **Step 7: 提交**

```bash
git add android/app/src/main/kotlin/com/accompany/app/Prefs.kt android/app/src/main/kotlin/com/accompany/app/AccompanyBridge.kt android/app/src/main/kotlin/com/accompany/app/MainActivity.kt
git commit -m "feat(android): expose permission status and notification result

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 2: 分步权限向导

**Files:**
- Modify: `lib/core/native_bridge.dart`
- Rewrite: `lib/features/onboarding_page.dart`
- Test: `test/onboarding_page_test.dart`

**Interfaces:**
- Consumes: Task 1 的四个 MethodChannel 方法。
- Produces:
  - `NativeBridge.areNotificationsEnabled() → Future<bool>`
  - `NativeBridge.isBatteryUnrestricted() → Future<bool>`
  - `NativeBridge.requestNotificationPermission() → Future<bool>`（返回值从 `void` 改为 `bool`）
  - `NativeBridge.completeOnboarding() → Future<void>`
  - `OnboardingPage({Key? key, required VoidCallback onDone, int startAt = 1})`

**向导结构（所有步骤共用）：**

```
Scaffold(appBar: AppBar(title: '设置权限', leading: 第 N 步 > startAt 时显示返回箭头))
  PopScope(canPop: _step <= widget.startAt)
  body: 当前步骤内容 + 底部按钮
```

步骤编号与内容：

| step | 标题 | 主按钮 | 次按钮 | 前进条件 |
|---|---|---|---|---|
| 1 | 只属于你们俩的陪伴 | 继续 | — | 无条件 |
| 2 | 使用情况访问 | `已开启` 时「继续」，否则「去开启使用情况访问」 | — | `_usage == true` |
| 3 | 通知提醒 | `已开启` 时「继续」，否则「立即开启」 | 稍后 | 无条件 |
| 4 | 后台运行 | `已开启` 时「继续」，否则「关闭电池优化」 | 稍后 | 无条件 |
| 5 | 权限检查 | 开始配对 | — | `_usage == true` |

步骤 2/3/4 在权限未开时，主按钮下方显示状态文案「未开启」；已开时显示「已开启」。
第 3 步用户点了「立即开启」但被拒绝后，额外显示 `TextButton('打开系统通知设置')`，调用
`NativeBridge.openNotificationSettings()`。

- [ ] **Step 1: 写失败测试**

创建 `test/onboarding_page_test.dart`：

```dart
import 'package:accompany/features/onboarding_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('accompany/control');

late Map<String, dynamic> _values;

void _mockBridge() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
    switch (call.method) {
      case 'hasUsageAccess':
        return _values['usage'] ?? false;
      case 'areNotificationsEnabled':
        return _values['notifications'] ?? false;
      case 'isBatteryUnrestricted':
        return _values['battery'] ?? false;
      case 'requestNotificationPermission':
        final granted = _values['grantOnRequest'] ?? true;
        if (granted) _values['notifications'] = true;
        return granted;
      case 'completeOnboarding':
        _values['onboardingDone'] = true;
        return true;
      default:
        return null;
    }
  });
}

Future<void> _pump(WidgetTester tester, int startAt, VoidCallback onDone) async {
  await tester.pumpWidget(MaterialApp(
    home: OnboardingPage(startAt: startAt, onDone: onDone),
  ));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  testWidgets('第 2 步在使用情况访问开启前不能前进', (tester) async {
    _values = {'usage': false};
    _mockBridge();
    await _pump(tester, 2, () {});

    expect(find.text('去开启使用情况访问'), findsOneWidget);
    expect(find.text('继续'), findsNothing);

    _values['usage'] = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text('继续'), findsOneWidget);
  });

  testWidgets('第 3、4 步可以稍后跳过', (tester) async {
    _values = {'usage': true, 'notifications': false, 'battery': false};
    _mockBridge();
    await _pump(tester, 3, () {});

    expect(find.text('立即开启'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();

    expect(find.text('关闭电池优化'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();

    expect(find.text('开始配对'), findsOneWidget);
  });

  testWidgets('通知被拒绝后提供系统设置入口', (tester) async {
    _values = {'usage': true, 'notifications': false, 'grantOnRequest': false};
    _mockBridge();
    await _pump(tester, 3, () {});

    await tester.tap(find.text('立即开启'));
    await tester.pumpAndSettle();

    expect(find.text('打开系统通知设置'), findsOneWidget);
  });

  testWidgets('第 5 步在通知和电池未开时仍可完成', (tester) async {
    _values = {'usage': true, 'notifications': false, 'battery': false};
    _mockBridge();
    var done = false;
    await _pump(tester, 5, () => done = true);

    await tester.tap(find.text('开始配对'));
    await tester.pumpAndSettle();

    expect(done, isTrue);
    expect(_values['onboardingDone'], isTrue);
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

Run:

```powershell
& D:\flutter\bin\flutter.bat test test\onboarding_page_test.dart
```

Expected: 编译失败，提示 `OnboardingPage` 没有 `startAt` 参数。

- [ ] **Step 3: 扩展 `NativeBridge`**

在 `native_bridge.dart` 中加入：

```dart
  static Future<bool> areNotificationsEnabled() async =>
      await _control.invokeMethod<bool>('areNotificationsEnabled') ?? false;

  static Future<bool> isBatteryUnrestricted() async =>
      await _control.invokeMethod<bool>('isBatteryUnrestricted') ?? false;

  static Future<void> completeOnboarding() =>
      _control.invokeMethod('completeOnboarding');
```

把已有的 `requestNotificationPermission` 改为返回 `Future<bool>`：

```dart
  static Future<bool> requestNotificationPermission() async =>
      await _control.invokeMethod<bool>('requestNotificationPermission') ?? false;
```

- [ ] **Step 4: 重写 `onboarding_page.dart` 为 5 步向导**

实现要点（保持现有 `SectionCard`、`StatusPill` 的用法）：

```dart
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onDone, this.startAt = 1});

  final VoidCallback onDone;
  final int startAt; // 1..5，使用情况访问被撤销时从 2 开始
  ...
}

class _OnboardingPageState extends State<OnboardingPage>
    with WidgetsBindingObserver {
  late int _step;
  bool _usage = false;
  bool _notifications = false;
  bool _battery = false;
  bool _loading = true;
  bool _notificationsDenied = false;
  int? _pendingStep;
  Timer? _advanceTimer;

  @override
  void initState() {
    super.initState();
    _step = widget.startAt;
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    _advanceTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh(allowAutoAdvance: true);
  }
```

`_refresh({bool allowAutoAdvance = false})` 用 `Future.wait` 并行调用三个查询，写入状态；
若 `allowAutoAdvance && _pendingStep == _step && _granted(_step)`，则清空 `_pendingStep` 并在
300ms 后 `_next()`（定时器存进 `_advanceTimer` 并在 dispose 取消）。

`_granted(int step)`：`2 → _usage`，`3 → _notifications`，`4 → _battery`，其余 `true`。

按钮行为：

- 步骤 2 未开启时主按钮 `NativeBridge.openUsageAccess()`，并设 `_pendingStep = 2`
- 步骤 3 未开启时主按钮 `await NativeBridge.requestNotificationPermission()`，设 `_pendingStep = 3`；
  返回 `false` 时 `setState(() => _notificationsDenied = true)`，界面据此显示
  `TextButton('打开系统通知设置')`；然后 `_refresh(allowAutoAdvance: true)`
- 步骤 4 未开启时主按钮 `NativeBridge.openBatterySettings()`，并设 `_pendingStep = 4`
- 步骤 5 `开始配对`：`await NativeBridge.completeOnboarding(); widget.onDone();`

`_next()` 先 `_pendingStep = null`，`_step < 5` 时自增。返回箭头调用 `_step--`。

页面底部放 5 个小圆点指示当前步骤。第 1 步保留原有的「会共享 / 不会共享」列表；第 5 步列出
三项状态：`使用情况访问`、`通知提醒`、`后台运行`，已开启显示 `已开启`，否则 `未开启`。

- [ ] **Step 5: 运行测试确认通过**

Run:

```powershell
& D:\flutter\bin\flutter.bat test test\onboarding_page_test.dart
```

Expected: `All tests passed!`

- [ ] **Step 6: 静态检查**

Run:

```powershell
& D:\flutter\bin\flutter.bat analyze
```

Expected: `No issues found!`

- [ ] **Step 7: 提交**

```bash
git add lib/core/native_bridge.dart lib/features/onboarding_page.dart test/onboarding_page_test.dart
git commit -m "feat(app): add step-by-step permission wizard

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 3: 路由按引导标记与权限状态进入

**Files:**
- Modify: `lib/features/root_page.dart:90-97`
- Test: `test/root_page_test.dart`

**Interfaces:**
- Consumes: `OnboardingPage.startAt`、`status` 中的 `onboarding_done` / `has_usage_access`。

- [ ] **Step 1: 写失败测试**

创建 `test/root_page_test.dart`：

```dart
import 'package:accompany/features/onboarding_page.dart';
import 'package:accompany/features/root_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('accompany/control');

void main() {
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  testWidgets('完成引导但使用情况访问被撤销时回到第 2 步', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'getStatus':
          return <String, dynamic>{
            'onboarding_done': true,
            'has_usage_access': false,
            'paired': false,
            'service_running': false,
            'sharing_enabled': true,
            'focus_allowed': false,
            'strict_focus_allowed': false,
            'focus_admin_active': false,
            'server_url': 'http://127.0.0.1:8787',
            'device_name': 'test',
            'device_id': null,
            'pair_id': null,
            'token': null,
            'today': <String, dynamic>{},
          };
        case 'hasUsageAccess':
          return false;
        case 'areNotificationsEnabled':
          return false;
        case 'isBatteryUnrestricted':
          return false;
        default:
          return null;
      }
    });

    await tester.pumpWidget(const MaterialApp(home: RootPage()));
    await tester.pumpAndSettle();

    expect(find.byType(OnboardingPage), findsOneWidget);
    expect(find.text('去开启使用情况访问'), findsOneWidget);
  });

  testWidgets('没走完引导时显示第 1 步', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'getStatus':
          return <String, dynamic>{
            'onboarding_done': false,
            'has_usage_access': true,
            'paired': false,
            'service_running': false,
            'sharing_enabled': true,
            'focus_allowed': false,
            'strict_focus_allowed': false,
            'focus_admin_active': false,
            'server_url': 'http://127.0.0.1:8787',
            'device_name': 'test',
            'device_id': null,
            'pair_id': null,
            'token': null,
            'today': <String, dynamic>{},
          };
        case 'hasUsageAccess':
          return true;
        case 'areNotificationsEnabled':
          return true;
        case 'isBatteryUnrestricted':
          return true;
        default:
          return null;
      }
    });

    await tester.pumpWidget(const MaterialApp(home: RootPage()));
    await tester.pumpAndSettle();

    expect(find.text('只属于你们俩的陪伴'), findsOneWidget);
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

Run:

```powershell
& D:\flutter\bin\flutter.bat test test\root_page_test.dart
```

Expected: 第二个测试失败（当前没有 `onboarding_done` 路由，显示的是配对页）。

- [ ] **Step 3: 改路由**

把 `root_page.dart` 中的：

```dart
    if (status['has_usage_access'] != true) {
      return OnboardingPage(onDone: _load);
    }
```

替换为：

```dart
    if (status['onboarding_done'] != true) {
      return OnboardingPage(onDone: _load);
    }
    // 引导走完后权限被撤销：直接回到使用情况访问这一步。
    if (status['has_usage_access'] != true) {
      return OnboardingPage(startAt: 2, onDone: _load);
    }
```

- [ ] **Step 4: 运行测试确认通过**

Run:

```powershell
& D:\flutter\bin\flutter.bat test test\root_page_test.dart
```

Expected: `All tests passed!`

- [ ] **Step 5: 提交**

```bash
git add lib/features/root_page.dart test/root_page_test.dart
git commit -m "feat(app): route back to permissions when usage access is revoked

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 4: 首页提醒与设置页权限卡片

**Files:**
- Modify: `lib/features/home_page.dart`
- Modify: `lib/features/status_tab.dart`
- Modify: `lib/features/settings_tab.dart`
- Test: `test/permission_reminder_test.dart`

**Interfaces:**
- Consumes: Task 2 的 `areNotificationsEnabled` / `isBatteryUnrestricted` / `hasUsageAccess`。
- Produces:
  - `StatusTab({..., bool notificationsEnabled = true, VoidCallback? onFixPermissions})`
  - `SettingsTab({..., required bool usageAccess, required bool notificationsEnabled, required bool batteryUnrestricted})`

- [ ] **Step 1: 写失败测试**

创建 `test/permission_reminder_test.dart`：

```dart
import 'package:accompany/features/settings_tab.dart';
import 'package:accompany/features/status_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('通知关闭时状态页显示提醒条', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: StatusTab(
          me: null,
          today: null,
          notificationsEnabled: false,
          onFixPermissions: _noop,
        ),
      ),
    ));
    await tester.pump();

    expect(find.textContaining('通知权限未开启'), findsOneWidget);
  });

  testWidgets('设置页权限卡片显示未开启状态', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsTab(
          status: const {},
          sharing: true,
          onSharingChanged: (_) {},
          onUnpair: () async {},
          focus: null,
          focusAllowed: false,
          adminActive: false,
          focusBusy: false,
          strictFocusAllowed: false,
          strictModeChoice: false,
          onFocusAllowedChanged: (_) {},
          onStrictFocusAllowedChanged: (_) {},
          onStrictModeChanged: (_) {},
          onActivateAdmin: () async {},
          onStartFocus: (_, __) async {},
          onEndFocus: () async {},
          usageAccess: true,
          notificationsEnabled: false,
          batteryUnrestricted: true,
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('通知提醒'), findsOneWidget);
    expect(find.text('未开启'), findsOneWidget);
  });
}

void _noop() {}
```

- [ ] **Step 2: 运行测试确认失败**

Run:

```powershell
& D:\flutter\bin\flutter.bat test test\permission_reminder_test.dart
```

Expected: 编译失败，`StatusTab` 没有 `notificationsEnabled`、`SettingsTab` 没有权限参数。

- [ ] **Step 3: 给 `StatusTab` 加提醒条**

构造函数改为：

```dart
  const StatusTab({
    super.key,
    required this.me,
    required this.today,
    this.error,
    this.notificationsEnabled = true,
    this.onFixPermissions,
  });

  final bool notificationsEnabled;
  final VoidCallback? onFixPermissions;
```

在 `ListView` 的 `children` 最前面（`error` 提示之后）加入：

```dart
        if (!notificationsEnabled)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.notifications_off_outlined, size: 16, color: Colors.amber.shade900),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('通知权限未开启，收不到上线和消息提醒', style: TextStyle(fontSize: 12.5)),
                ),
                TextButton(onPressed: onFixPermissions, child: const Text('去开启')),
              ],
            ),
          ),
```

- [ ] **Step 4: 给 `SettingsTab` 加权限卡片**

构造函数新增三个必填参数并保存为字段：

```dart
  required this.usageAccess,
  required this.notificationsEnabled,
  required this.batteryUnrestricted,
```

在共享开关卡片之后、专注卡片之前插入 `_permissionCard(scheme)`：

```dart
  Widget _permissionCard(ColorScheme scheme) {
    return SectionCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          _permissionRow(
            icon: Icons.query_stats,
            title: '使用情况访问',
            ok: usageAccess,
            onTap: NativeBridge.openUsageAccess,
          ),
          Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
          _permissionRow(
            icon: Icons.notifications_none,
            title: '通知提醒',
            ok: notificationsEnabled,
            onTap: NativeBridge.openNotificationSettings,
          ),
          Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
          _permissionRow(
            icon: Icons.battery_saver_outlined,
            title: '后台运行',
            ok: batteryUnrestricted,
            onTap: NativeBridge.openBatterySettings,
          ),
        ],
      ),
    );
  }

  Widget _permissionRow({
    required IconData icon,
    required String title,
    required bool ok,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(ok ? '已开启' : '未开启',
              style: TextStyle(color: ok ? Colors.green : scheme.error, fontSize: 12.5)),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right, size: 20, color: scheme.outline),
        ],
      ),
      onTap: onTap,
    );
  }
```

（`scheme` 从 `Theme.of(context).colorScheme` 取。）

- [ ] **Step 5: 在 `HomePage` 读取并传递权限状态**

1. State 增加字段：

```dart
  bool _usageAccess = true;
  bool _notificationsEnabled = true;
  bool _batteryUnrestricted = true;
```

2. `_HomePageState` 加 `with WidgetsBindingObserver`，`initState` 里
   `WidgetsBinding.instance.addObserver(this)`，`dispose` 里 `removeObserver`；
   新增：

```dart
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }
```

3. `_refresh()` 中与其他请求一起：

```dart
      final usageAccess = await NativeBridge.hasUsageAccess();
      final notificationsEnabled = await NativeBridge.areNotificationsEnabled();
      final batteryUnrestricted = await NativeBridge.isBatteryUnrestricted();
```

并在 `setState` 中赋值。

4. 传给子组件：

```dart
            StatusTab(
              me: _me,
              today: _today,
              error: _error,
              notificationsEnabled: _notificationsEnabled,
              onFixPermissions: () => setState(() => _index = 3),
            ),
```

以及 `SettingsTab` 的三个新参数 `usageAccess: _usageAccess`、`notificationsEnabled: _notificationsEnabled`、
`batteryUnrestricted: _batteryUnrestricted`。

- [ ] **Step 6: 运行全部测试与静态检查**

Run:

```powershell
& D:\flutter\bin\flutter.bat test
& D:\flutter\bin\flutter.bat analyze
```

Expected: `All tests passed!` 和 `No issues found!`

- [ ] **Step 7: 提交**

```bash
git add lib/features/home_page.dart lib/features/status_tab.dart lib/features/settings_tab.dart test/permission_reminder_test.dart
git commit -m "feat(app): surface permission status on home and settings

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 5: 真机验证

**Files:** 无代码改动。

- [ ] **Step 1: 构建并安装 debug 包**

```powershell
cd d:\projects\accompany\android
.\gradlew.bat assembleDebug --project-cache-dir=..\.gradle-build --init-script mirrors.init.gradle.kts --console=plain
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
& $adb install -r ..\build\app\outputs\apk\debug\app-debug.apk
```

- [ ] **Step 2: 首次启动走一遍向导**

在手机上依次确认：

1. 第 1 步显示「会共享 / 不会共享」，点「继续」
2. 第 2 步未开启时只有「去开启使用情况访问」，跳系统设置开启后返回，自动进入第 3 步
3. 第 3 步点「立即开启」弹出系统权限框，允许后自动进入第 4 步；再次进入时点「稍后」也能继续
4. 第 4 步可以「稍后」
5. 第 5 步三项状态与实际一致，点「开始配对」进入配对页
6. 全程没有出现设备管理器页面

- [ ] **Step 3: 验证撤销场景**

1. 系统设置里关闭「陪伴」的使用情况访问，重新打开 App：直接停在第 2 步
2. 开启使用情况访问、走完向导后，关闭通知再回到 App：首页出现黄色提醒条，设置页「通知提醒」显示未开启
3. 杀进程重开：直接进入配对页，不再出现欢迎页

- [ ] **Step 4: 记录**

把实际结果补进 `README.md` 的「已验证」段落（如果该段仍存在），或直接写进本次提交说明。