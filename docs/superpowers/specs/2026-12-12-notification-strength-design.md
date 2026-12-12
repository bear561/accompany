# 消息提醒与在线感知强化设计

日期：2026-12-12
状态：待确认

## 意图

「陪伴」是两个人之间唯一的连接界面，消息和在线状态是它最核心的两件事。现在的通知太弱：
消息通知会被下一条覆盖、点了不进聊天页；上线/离线通知点了没反应；App 内没有未读角标，
聊天页也看不到对方在不在线。结果是双方都容易错过对方的动静。

目标是把这两件事做到接近微信/QQ 的强度：**消息一定会响、会震动、会弹横幅、会留角标，
点开直达聊天；对方上线/离线一眼可见，重连后立刻知道。**

## 目标

- 聊天通知：高重要性渠道 + 系统提示音 + 震动 + 悬浮横幅；多条消息聚合成一条，
  显示「N 条新消息」和最近几条内容；点击直达聊天页；打开聊天页后自动清除。
- App 内未读：底部「聊天」标签显示未读数量角标；聊天页顶部显示对方在线状态；
  所有页面顶栏有一个在线/息屏/离线小圆点。
- 在线感知：对方上线时后台响铃+震动；离线只做静默提示；App 在前台时改为页内提示。
- 断线补偿：重连后补拉断线期间的消息，按消息 ID 去重后补一条「N 条新消息」通知。
- 重连即刻状态：WebSocket 握手时直接带上对方当前在线状态，不再等下一次轮询或心跳。
- 通知自检：设置页能看到聊天/上线通知渠道的实际重要性，能发测试通知、能直接跳到渠道设置。

## 非目标

- 不做服务端已读回执、不做「对方已读」状态。
- 不做「正在输入」。
- 不引入 FCM、极光等第三方推送；仍然只走自己的服务器和常驻 WebSocket。
- 不做全屏来电式提醒、不做未读期间无限重复响铃。
- 不改共享/隐私模型，不逐 App 推送「她打开了抖音」。
- 不做服务端未读状态；未读只存在本机，重装 App 后从 0 开始。

## 反目标

- 不为提醒而绕过勿扰模式（DND）。
- 不在聊天页正打开时还弹系统通知。
- 不在锁屏直接暴露消息正文。
- 不让上线/离线通知因为网络抖动反复刷屏。

## 现状与问题

| 位置 | 现状 | 问题 |
|---|---|---|
| `NotificationHelper.notifyMessage` | 所有消息共用 `ID_CHAT` | 后一条覆盖前一条，没有条数，没有未读感 |
| 消息通知点击 | 只打开 `MainActivity` | 首页默认停在「状态」，不进聊天 |
| `notifyPartnerEvent` | 没有 `contentIntent` | 点了没反应 |
| 通知渠道 | 只有 `IMPORTANCE_HIGH` | 没有显式提示音/震动/横幅策略，部分 ROM 只给静默通知 |
| `handlePartnerPresence` | 只提醒一次，要求 60 秒内 | 重连、新装、错过事件时不补；App 在前台也发系统通知 |
| App 内 | 没有未读角标、聊天页没有在线状态 | 用户看着 App 也不知道对方发了消息/在不在线 |
| WebSocket `hello` | 只带 `partner.id` | 重连后不知道对方当前在线状态，最多等 30 秒 |
| 消息接口 | 只有 `before` 分页 | 断线期间的消息无法补通知 |

## 方案选择

考虑过三种做法：

- **A. 只改原生通知层**：快，但重连后状态最多延迟 30 秒，断线期间消息不会补通知。
- **B. 通知 + App 内未读 + 服务端小改**（选中）：在 A 的基础上，握手带上对方状态，
  消息接口增加 `after` 增量拉取，重连后补通知。
- **C. 再加持续强打扰**：未读期间重复响铃/震动或全屏。微信/QQ 并不这么做，
  需要额外权限、耗电、容易烦，明确不做。

选 B。服务端只加两个小能力，不引入新表、不引入第三方。

## 具体行为

### 通知渠道

新建三个渠道，并删除旧渠道：

| 渠道 ID | 名称 | 重要性 | 声音/震动 | 角标 | 锁屏 |
|---|---|---|---|---|---|
| `chat_v2` | 聊天消息 | HIGH | 系统通知音 + 震动（0,250,150,250） | 开 | PRIVATE |
| `presence_online_v2` | 伴侣上线 | HIGH | 系统通知音 + 震动（0,400） | 关 | PUBLIC |
| `presence_offline_v2` | 伴侣离线 | LOW | 无 | 关 | PUBLIC |
| `sharing` | 共享状态 | LOW | 无 | 关 | 保持现状 |

- 旧渠道 `chat`、`partner_events` 在创建新渠道后删除。
- 渠道重要性只能在首次创建时设定，用户之后手动调低无法由 App 恢复；
  因此必须用新 ID，并且设置页要显示实际重要性（见「通知自检」）。
- `createChannels` 在 `SharingService.onCreate` 和 `MainActivity.onCreate` 都调用，
  保证服务没起时测试通知也有渠道。

### 聊天通知

- 使用 `NotificationCompat.MessagingStyle`，一条会话一条通知。
- 标题：对方名字；正文：最新一条消息；副标题：`N 条新消息`；`setNumber(N)`；
  `setWhen(最新消息时间)`。
- 展开后显示最近 3 条消息。
- 每条新消息都重新响铃/震动；同一条通知更新时不使用 `setOnlyAlertOnce`。
- 点击：`MainActivity`，`Intent` 额外带 `tab=chat`，直达聊天页。
- 锁屏：`VISIBILITY_PRIVATE`，public version 只显示「TA 发来 N 条消息」，不显示正文。
- 通知 ID 继续用 `1003`；打开聊天页或标记已读时取消。
- 通知常驻直到用户打开聊天页或手动划掉；划掉不等于已读，未读角标仍保留。

### 上线 / 离线通知

- 对方从离线变为在线：`presence_online_v2`，响铃+震动+横幅，标题「X 上线了」。
- 对方从在线变为离线：延迟 15 秒再发 `presence_offline_v2` 静默通知；
  15 秒内又上线则取消，避免地铁/切网导致的通知抖动。
- 两种通知都带 `contentIntent`，点击打开「状态」标签。
- **App 在前台时不发系统通知**，改为页内圆点更新 + 一条短暂的「X 上线了」横幅；
  离线只更新圆点，不弹横幅。
- 首次连接、冷启动、重连时通过 `hello` 里的对方状态做「种子」，不触发「上线了」通知。

### 前台 / 聊天页规则

| 场景 | 系统通知 | App 内 |
|---|---|---|
| App 后台，收到消息 | 聊天通知，响铃+震动+横幅 | — |
| App 前台，不在聊天页 | 聊天通知（微信行为） | 未读角标；仅当系统通知被关闭/降级时额外显示页内横幅 |
| App 前台，正在聊天页 | 不发 | 消息直接进列表，自动已读 |
| App 后台，对方上线 | 上线通知，响铃+震动 | — |
| App 前台，对方上线 | 不发 | 顶栏圆点 + 「X 上线了」横幅 |

「正在聊天页」由 Flutter 主动告诉原生：进入聊天标签且 App 在前台时 `setChatVisible(true)`，
离开标签或 App 退到后台时 `setChatVisible(false)`。`MainActivity.onPause` 也会把原生侧的
可见标志清零，作为兜底。

## App 内

### 底部未读角标

- 「聊天」标签使用 Material 3 `Badge.count`，显示未读数；超过 99 显示 `99+`。
- 数据源是原生层持久化的未读数，通过 `getUnread` 和 `message` 事件里的 `unread` 字段同步。
- 进入聊天页立即清零。

### 聊天页在线状态

聊天页顶部加一条细状态栏：

```
● 小鹿 在线 · 刚刚          （绿色）
● 小鹿 息屏 · 12 秒前       （琥珀色）
○ 小鹿 离线 · 3 分钟前在线   （灰色）
○ 对方已暂停共享             （橙色）
```

- 在线 = WebSocket 连着且屏幕亮；息屏 = 连着但屏幕关；离线 = 连接断开。
- 离线时显示服务端 `partner.last_seen_at` 的「最后在线」时间。
- 数据从 `HomePage` 已有的 `_me` / `_today` 透传给 `ChatTab`，随 5 秒轮询更新。

### 顶栏在线圆点

- 顶栏标题「陪伴」右侧一个 8px 圆点，颜色规则同上；未配对时不显示。
- `Tooltip` 显示具体状态；点击圆点跳到「状态」标签。
- 这样即使用户停留在「使用」或「设置」页，也能一眼看到对方在不在线。

### 页内提醒

- 对方上线且 App 在前台：顶部短暂显示「小鹿 上线了」，6 秒自动消失，点「看看」跳状态页。
- 收到消息且 App 在前台、不在聊天页：如果系统通知被关闭或聊天渠道重要性低于 HIGH，
  显示「小鹿：消息内容」的顶部横幅，点「查看」进聊天页；否则只靠系统通知 + 角标，避免双重打扰。
- 横幅与聊天气泡使用同一套消息事件，不新增轮询。

## 未读与补发

### 本地状态

未读完全在本机维护，存在 `Prefs`：

| 字段 | 含义 |
|---|---|
| `last_read_at` | 最后已读消息的 `created_at`（服务端时间）；`-1` 表示尚未初始化 |
| `last_seen_at` | 本机见过的最后一条消息的 `created_at` |
| `unread_count` | 当前未读数（用于角标和通知） |
| `recent_messages` | 最近 3 条对方消息的 JSON（`id`、`text`、`created_at`） |

规则：

- 只统计 `sender_device_id != 本机 device_id` 的消息。
- 聊天页可见时收到消息：立即把 `last_read_at` 推进到该消息时间，未读保持 0，不通知。
- 聊天页不可见时收到消息：`unread_count += 1`，更新 `recent_messages`，更新通知。
- 打开聊天页：Flutter 把当前已加载消息的最大 `created_at` 传给原生 `markChatRead(until)`；
  原生取 `max(last_read_at, until)`，未读清零，取消通知。
- 解除配对：清空以上字段并取消聊天/上线通知。

**首次初始化（含升级）：** `last_read_at` 默认 `-1`。服务第一次收到 `hello` 时，
如果仍是 `-1`，直接把它设为 `hello.server_ts`，不补拉、不通知。
这样升级/重装后不会把旧版本里已经读过的历史消息当成「99 条新消息」。
升级前已存在、但升级后才到达的消息，以首次握手时间为界，算作新消息。
新建配对也走同一条路径：配对前的历史（如果有）不会被当成未读。

### 重连补发

1. WebSocket 连上后，如果 `last_read_at < 0`，先按「首次初始化」种子，不做补拉。
2. 否则原生调用 `GET /v1/messages?after=<last_read_at>&limit=100`，10 秒内最多一次，
   避免网络抖动时反复请求。
3. 服务端返回的是 `after` 之后**最新的** 100 条（先按时间倒序取窗口，再升序返回），
   不是最旧的 100 条。这样通知里的「最近 3 条」始终是最新内容，新消息不会因为窗口被旧消息占满而漏掉。
4. 过滤出对方发的、`created_at > last_read_at` 的消息，按 ID 去重，按时间升序。
5. 如果聊天页可见：推进 `last_read_at` 到最大时间，未读清零，不通知。
6. 如果聊天页不可见且有新消息：未读数设为过滤后的条数（上限 99，显示 `99+`），
   用最近 3 条更新通知；如果未读数和最新消息 ID 都没变，不重复响铃。
7. 进程重启时如果本地还有未读数，先静默恢复一条通知；随后重连补拉，有新消息才响铃。

不做分页：未读超过 100 时只按 100 计，最旧的未读不逐条补。聊天页本身也只加载最近 100 条，
两者口径一致。

服务端若还是旧版本、不认识 `after`，会返回最近 100 条；客户端仍然按
`created_at > last_read_at` 过滤，所以不会把已读消息当成新消息，部署顺序不受限制。

## 服务端改动

### WebSocket `hello`

`server/src/hub.ts` 在握手时增加对方当前状态：

```json
{
  "device_id": "…",
  "pair_id": "…",
  "partner": { "id": "…", "name": "小鹿", "sharing_enabled": true },
  "partner_presence": {
    "online": 1, "screen_on": 1, "foreground_label": "微信",
    "battery": 80, "charging": false, "updated_at": 1765500000000
  },
  "server_ts": 1765500000000
}
```

- 对方不存在或暂停共享时 `partner_presence` 为 `null`。
- 客户端只把它当作初始状态种子，不据此发「上线了」通知。
- 老客户端会忽略新字段，兼容。

### 消息增量接口

`GET /v1/messages?after=<毫秒时间戳>&limit=<1..200>`

- 返回 `created_at > after` 的消息中**最新的** `limit` 条，按 `created_at` 升序，默认 100。
  实现上先按 `created_at DESC LIMIT ?` 取窗口，再反转成升序；不能直接用
  `ORDER BY created_at ASC LIMIT ?`，否则返回的是最旧的 100 条。
- 响应仍为 `{ "messages": [...], "self_device_id": "…" }`。
- 不带 `after` 时保持现有行为（最近 N 条，升序返回）。
- `after` 不是有限数字时返回 `400 { "error": "invalid_after" }`。
- 不需要数据库迁移；`messages` 已有 `created_at` 索引使用现有查询即可。

## 原生桥接口

新增方法（`AccompanyBridge`）：

| 方法 | 参数 | 返回 | 用途 |
|---|---|---|---|
| `setChatVisible` | `visible: bool` | `true` | 告诉原生聊天页是否正在前台显示 |
| `markChatRead` | `until: int` | `true` | 标记到某条消息已读，清零未读并取消通知 |
| `getUnread` | — | `int` | 读取持久化未读数 |
| `getNotificationStatus` | — | `{enabled, chat, presence_online, presence_offline}` | 渠道实际重要性 |
| `openChannelSettings` | `channelId: string` | `true` | 跳到该通知渠道的系统设置 |
| `testNotification` | — | `true` | 发一条测试聊天通知 |
| `consumePendingTab` | — | `"chat"` / `"status"` / `null` | 冷启动时读取通知带来的目标标签 |

新增事件（原生 → Flutter）：

| 事件 | 载荷 | 用途 |
|---|---|---|
| `message` | 原有字段 + `unread: int` | 聊天消息 + 未读数 |
| `partner_online` | `{name}` | 对方上线，用于前台页内横幅 |
| `navigate` | `{tab: "chat"}` | 通知点击时 App 已在前台，直接切标签 |

## 深链

- 聊天/上线通知的 `PendingIntent` 指向 `MainActivity`，额外带 `tab=chat` / `tab=status`。
- `MainActivity` 在 `onCreate` 和 `onNewIntent` 读取该字段：
  - Flutter 已挂载：发 `navigate` 事件。
  - Flutter 未挂载：存入 `PendingNavigation` 静态对象，`HomePage` 初始化时通过
    `consumePendingTab` 取走。
- `Intent` 加 `FLAG_ACTIVITY_SINGLE_TOP`，避免重复创建 Activity。
- 上线通知默认 `tab=status`；聊天通知 `tab=chat`。

## 设置页通知自检

在设置页「权限」卡片下方新增「通知提醒」区块：

- 系统通知：已开启 / 未开启 → 点按打开系统通知设置。
- 聊天消息：`强提醒（响铃+震动+横幅）` / `普通提醒` / `已静音或关闭`，
  显示 `chat_v2` 的实际重要性；点按直接打开该渠道设置。
- 上线提醒：同上，对应 `presence_online_v2`。
- 「发送测试通知」：发一条标题为「测试消息」的聊天通知，正文「这是一条测试通知，
  看到它说明通知正常」，点击同样直达聊天页。
- 如果 `chat_v2` 重要性低于 HIGH，在状态页顶部复用现有的黄色提示条：
  「聊天通知被系统设为静音，可能收不到提醒」，按钮直接打开渠道设置。

这套自检主要解决国产 ROM 上「通知权限显示开着、实际却不响」的情况。

## 持久化与清理

`Prefs` 新增：

```kotlin
var lastReadAt: Long        // 默认 -1，表示尚未初始化
var lastSeenAt: Long        // 默认 0
var unreadCount: Int        // 默认 0
var recentMessagesJson: String?  // 默认 null
```

- `clearPairing()` 同时清空以上字段。
- 服务端推送 `unpaired` 时也清空，并取消聊天/上线通知。
- 未读数、最近消息只在本地；换手机/重装后未读从 0 开始，这是有意的取舍。

## 文件改动清单

**Android / Kotlin**

- `NotificationHelper.kt`
  - 新渠道、旧渠道清理、聊天聚合通知、上线/离线通知、取消通知、测试通知、渠道状态。
- `SharingService.kt`
  - 处理 `hello` 种子；消息到达时的未读/通知/已读逻辑；重连补拉；离线通知 15 秒防抖；
    前台不弹上线系统通知；启动时静默恢复未读通知。
- `SyncClient.kt`
  - 新增 `fetchMessages(after, callback)`，在 `onOpen` 后触发补拉。
- `AccompanyBridge.kt`
  - 新增桥方法；`clearPairing` 时清理未读和通知。
- `MainActivity.kt`
  - 通知深链、`onPause` 清零聊天可见标志、冷启动暂存目标标签、创建通知渠道。
- `Prefs.kt`
  - 新增未读/已读/最近消息字段与清理。
- 新增 `PendingNavigation`（可放在 `MainActivity.kt` 内）和 `ChatVisibility` 静态标志。

**Flutter**

- `lib/core/native_bridge.dart`
  - 新桥方法。
- `lib/features/home_page.dart`
  - 未读数、底部角标、顶栏圆点、页内横幅、聊天可见性上报、通知状态、深链处理。
- `lib/features/chat_tab.dart`
  - 顶部在线状态栏；`active` 与 `onRead` 回调；加载/收消息时上报已读。
  - 5 秒轮询在非聊天页也会跑，**只有 `active == true` 且 App 在前台时才调用
    `onRead` / `markChatRead`**，否则会把用户还没看到的未读悄悄清掉。
- `lib/features/settings_tab.dart`
  - 「通知提醒」自检区块。
- `lib/features/status_tab.dart`
  - 聊天渠道被降级时的黄色提示条（复用现有通知提示条样式）。

**服务端**

- `server/src/hub.ts`：`hello` 带 `partner_presence`。
- `server/src/routes.ts`：`/v1/messages` 支持 `after`。
- `server/src/db.ts`：`listMessagesAfter`。
- `server/scripts/chat-test.mjs`：增量拉取测试。
- `server/scripts/e2e.mjs`：`hello` 携带对方状态测试。
- `README.md`：实现完成后更新「通知」一节的行为说明。

## 兼容与部署

- 先升级服务端或先升级 App 都可以：
  - 新 App + 旧服务端：`after` 被忽略时客户端仍按 `last_read_at` 过滤；
    `hello` 没有 `partner_presence` 时只是失去「重连即知」。
  - 旧 App + 新服务端：忽略新增字段，行为不变。
- 通知渠道用新 ID，升级后首次启动会得到默认的高重要性；旧渠道被删除。
- 需要两台手机都升级到新版本才能获得完整的未读/补发体验。

## 测试计划

**服务端自动测试**

- `chat-test.mjs` 增加：
  - 发两条消息，`after=第一条时间` 只返回第二条。
  - 发三条消息，`after=第一条时间&limit=2` 返回第二、三条（最新的两条），而不是第一、二条。
  - 返回顺序为升序。
  - 响应仍带 `self_device_id`。
  - `after=abc` 返回 400。
- `e2e.mjs` 增加：
  - B 在线并上报 presence 后，A 重新连接，`hello.partner_presence` 反映 B 的状态。
  - B 暂停共享时，`hello.partner_presence` 为 `null`。

**Android 手工验收**

1. 两台手机配对，A 锁屏放一边；B 发消息。
   - A 应响铃、震动、弹出横幅，通知显示 B 的名字和「N 条新消息」。
   - 连续发 3 条，通知条数变为 3，展开能看到最近 3 条。
   - 点通知直接进入聊天页；进入后通知消失，未读角标清零。
2. A 停留在「使用」标签；B 发消息。
   - A 的「聊天」标签出现红色数字角标；系统通知照常。
3. A 打开聊天页；B 发消息。
   - A 不再收到系统通知，消息直接出现在列表。
4. B 切到飞行模式再恢复；期间发 2 条消息。
   - B 恢复网络后，A 收到一条「2 条新消息」通知，不重复、不丢。
5. B 锁屏/亮屏切换。
   - A 的顶栏圆点在绿/琥珀之间变化；离线时变灰。
6. B 从后台杀掉 App 再打开。
   - A 先看到「离线」，B 重新上线后收到「上线了」；若 App 在前台则只看到圆点和横幅。
7. 把聊天渠道手动调成「静音」。
   - 设置页显示「已静音」；状态页出现黄色提示；点按能跳到渠道设置。
8. 关闭通知权限。
   - 设置页显示未开启；App 在前台时消息仍有角标和页内横幅。
9. 重启手机。
   - 未读通知静默恢复；重连后有新消息才响铃。
10. 解除配对。
    - 双方通知被清除，未读字段清零。

## 实现方已定的取舍

- **首次初始化不把历史当未读**：`last_read_at` 默认 `-1`，首次 `hello` 用 `server_ts` 静默种子。
  这解决升级后 `MY_PACKAGE_REPLACED` 立即拉起服务、把旧消息误报成大量未读的问题。
- **增量窗口取最新 `limit` 条而不是最旧**：保证通知内容是最新的；超过 100 条不追求逐条补。
- **补拉节流**：连接建立后触发，10 秒内最多一次；同一未读数 + 最新消息 ID 不重复响铃。

## 留给实现者的细节

- 通知小图标沿用 `ic_stat_accompany`；聊天通知可加 `setColor(0xFFE96A8B)` 与主题一致。
- 页内横幅的具体高度、配色、进出动画由实现者按现有 Material 3 风格决定。
- 提示音优先用系统默认通知音；如果要内置音效，需要自己提供 `res/raw` 文件，
  并在渠道创建时设置。
- 页内横幅是否在「状态」标签也显示，可按实际观感微调；默认显示。
- 99 条以上未读显示 `99+`；服务端补拉上限 100，超过部分不追求精确计数。