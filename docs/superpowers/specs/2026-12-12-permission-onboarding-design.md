# 首次启动权限引导（分步向导）设计

日期：2026-12-12
状态：已确认方案，待实现

## 意图

App 的核心功能依赖两种系统权限，但当前的首次启动页 [onboarding_page.dart](../../../lib/features/onboarding_page.dart)
只把使用情况访问当作硬门槛：通知权限只有一个按钮，用户不点就永远不弹（Android 13+ 的
`POST_NOTIFICATIONS` 是运行时权限，不请求即等于关闭）；电池优化点完也没有状态回显；
三个权限平铺在一屏里，没有先后。

目标是让第一次打开 App 的人按顺序、带着理由完成必要授权，并且之后权限被系统撤销时
App 能发现并提醒。

## 目标

- 首次启动按步骤引导：知情同意 → 使用情况访问 → 通知 → 后台运行 → 完成
- 每个权限步骤显示当前真实状态，从系统页面返回后自动刷新
- 只有使用情况访问是硬门槛；通知、电池优化可以「稍后」
- 权限在之后被撤销时，首页有提醒入口，设置页有权限清单
- 设备管理器不在首次启动时询问，仍在第一次发起专注时引导

## 非目标

- 不请求无障碍服务、定位、通讯录等本项目不使用的权限
- 不做「一键授权」，Android 不允许
- 不改服务端

## 约束

- 使用情况访问（`PACKAGE_USAGE_STATS`）是特殊权限，只能跳系统设置手动开启，没有运行时对话框
- 通知（`POST_NOTIFICATIONS`，Android 13+）是运行时权限，必须在 Activity 里请求
- 电池优化豁免（`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`）弹一次系统对话框；部分国产 ROM 会把它
  替换成自己的设置页，且 `isIgnoringBatteryOptimizations` 可能长期返回 false，所以这一步不能作为门槛
- 设备管理器激活是一屏带警示的系统页面，首次启动出现会让人不安

## 方案

采用**分步向导**，替换现有的单页引导。

考虑过并放弃：

- 保持单页、只补自动请求通知：改动小，但用户仍要自己决定顺序，电池优化和通知容易被跳过
- 不阻塞、只做首页提醒：通知这种"不提示就永远没有"的权限会被长期忽略

分步向导的每一步只做一件事，并且能在同一处说清"为什么需要它"，与这个 App 的知情同意基调一致。

## 交互

```
[1] 欢迎
    会共享：在线 / 当前 App / 今日排行 / 解锁、亮屏、电量
    不会共享：其他 App 的聊天内容、截图、键盘、位置
                                              [ 继续 ]

[2] 使用情况访问（必须）
    说明 → [ 去开启 ] → 系统设置返回后自动变为「已开启」
    未开启时 [ 继续 ] 不可用

[3] 通知提醒（强烈建议）
    [ 立即开启 ] 弹系统权限框；被拒或已永久拒绝时显示 [ 打开系统通知设置 ]
    [ 稍后 ] 始终可用

[4] 后台运行（建议）
    [ 关闭电池优化 ] 弹系统对话框
    说明：如果这里始终显示未开启，去系统省电策略里设为「无限制」
    [ 稍后 ] 始终可用

[5] 完成
    ✓ 使用情况访问     ✓ 通知     ○ 后台运行
    [ 开始配对 ]
```

行为细节：

- 进入某一步、以及 App 从后台回到前台时，重新读取真实权限状态
- 如果某一步刚才是用户去系统页面开启的，回来后该步显示已开启，约 300ms 后自动进入下一步
- 通知权限的系统对话框返回后同样刷新；拒绝则停留，可点「稍后」
- 「上一步」放在 AppBar 返回键，第 1 步返回键无效
- 第 5 步的「开始配对」在使用情况访问未开启时不可用

## 状态与数据

Kotlin 侧 `getStatus` 增加：

| 字段 | 来源 |
|---|---|
| `notifications_enabled` | `NotificationManagerCompat.areNotificationsEnabled()` |
| `battery_unrestricted` | `PowerManager.isIgnoringBatteryOptimizations(packageName)` |
| `onboarding_done` | 新增 `Prefs.onboardingDone` |

新增桥接方法：

- `areNotificationsEnabled()` — 供引导页和设置页实时查询
- `isBatteryUnrestricted()` — 同上
- `completeOnboarding()` — 写入 `onboardingDone = true`

路由（[root_page.dart](../../../lib/features/root_page.dart)）：

```dart
if (status['onboarding_done'] != true) return OnboardingPage(startAt: 1);
if (status['has_usage_access'] != true) return OnboardingPage(startAt: 2);
```

即首次启动从头走，之后使用情况访问被撤销时直接回到第 2 步。

## 提醒入口

- 首页状态页顶部：通知关闭时显示一条黄色提示条，点击进入设置页的权限卡片
- 设置页新增「权限」卡片，三行状态 + 点击跳到对应系统页面：
  使用情况访问、通知、电池优化

## 改动范围

| 文件 | 改动 |
|---|---|
| `android/.../AccompanyBridge.kt` | status 增加两个字段；新增三个方法；通知请求保持不变 |
| `android/.../Prefs.kt` | 增加 `onboardingDone` |
| `lib/core/native_bridge.dart` | 新增三个方法 |
| `lib/features/onboarding_page.dart` | 重写为分步向导 |
| `lib/features/root_page.dart` | 路由条件改为 `onboarding_done` + 使用情况访问 |
| `lib/features/home_page.dart` | 读取通知状态，传给状态页/设置页 |
| `lib/features/status_tab.dart` | 顶部提示条 |
| `lib/features/settings_tab.dart` | 权限卡片 |

## 验收

1. 全新安装首次打开：按 1→5 步走完，通知在权限框里允许后第 3 步变绿
2. 第 2 步不授权无法继续；第 3、4 步点「稍后」可继续
3. 完成引导后杀掉进程重开：直接进入配对页，不再出现欢迎页
4. 在系统设置里撤销使用情况访问后重开 App：回到第 2 步
5. 关闭通知后回到 App：首页出现提示条；设置页权限卡片显示未开启
6. 首次启动全程不出现设备管理器页面