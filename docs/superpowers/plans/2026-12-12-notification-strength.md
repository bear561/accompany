# 消息提醒与在线感知强化 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把聊天消息和伴侣上线/离线做到接近微信/QQ 的提醒强度：响铃、震动、横幅、聚合计数、未读角标、点击直达、断线补发，并在 App 内随时可见对方在线状态。

**Architecture:** 原生层负责通知渠道、消息聚合、未读持久化和 WebSocket 断线补拉；服务端只增加两个小能力（`hello` 带对方 presence、`/v1/messages` 支持 `after` 增量）；Flutter 负责未读角标、聊天页在线状态、顶栏圆点、页内横幅和通知自检。两端通过现有的 MethodChannel / EventChannel 通信。

**Tech Stack:** Flutter 3.50+ / Dart 3.14、Android Kotlin（minSdk 26）、Node 24+ Fastify + ws + SQLite。

**Spec:** [docs/superpowers/specs/2026-12-12-notification-strength-design.md](../specs/2026-12-12-notification-strength-design.md)

## Global Constraints

- Android minSdk 26，Kotlin/Java 17；不要引入新的第三方推送或通知库。
- 通知渠道 ID 固定为 `chat_v2`、`presence_online_v2`、`presence_offline_v2`；旧 `chat`、`partner_events` 删除。
- `last_read_at` 默认 `-1` 表示未初始化；首次 `hello` 用 `server_ts` 静默种子，绝不把历史消息当未读。
- 增量拉取返回 `created_at > after` 的**最新** `limit` 条（默认 100），按时间升序；不做分页。
- 未读只存在本机；不新增服务端已读表。
- 通知文案固定用中文；对方名字缺失时用 `TA`。
- 锁屏不显示消息正文，只显示「N 条新消息」。
- 不改共享/隐私模型，不做 FCM、全屏提醒、已读回执、正在输入。
- 服务端现有测试 `e2e.mjs`、`chat-test.mjs`、`focus-test.mjs` 必须继续通过。

## Review Focus

- **升级/重启后首次连接**：`last_read_at` 为 `-1`、服务端已有历史消息时，不能弹出「99 条新消息」；预期静默种子、不通知。测试落在 Task 5 的升级手工验收。
- **未读超过 100 条**：`after` 必须返回最新窗口而不是最旧窗口，否则新消息永远进不了通知；预期通知显示最新 3 条、计数显示 `99+`。测试落在 Task 2 的服务端用例。
- **聊天页正打开时收到消息**：不能弹系统通知、不能留下未读；预期消息直接进列表并自动已读。测试落在 Task 4 和 Task 8 的手工验收。
- **切网/地铁导致快速离线又上线**：离线通知必须延迟 15 秒且可取消，预期不出现「离线了」后又「上线了」的抖动。测试落在 Task 6 的手工验收。
- **通知权限被关闭/聊天渠道被调成静音**：预期仍有未读角标和页内横幅，设置页能诊断并跳到渠道设置。测试落在 Task 9 的 widget 测试和手工验收。

---

### Task 1: 服务端 `hello` 携带对方 presence

**Files:**
- Modify: `server/src/hub.ts`
- Test: `server/scripts/e2e.mjs`

**Interfaces:**
- Consumes: `getPartner(device)`、`getPresence(deviceId)`（均在 `server/src/db.ts`）。
- Produces: WebSocket `hello` 载荷新增
  `partner: { id: string; name: string; sharing_enabled: boolean } | null` 和
  `partner_presence: PresenceRow | null`。旧字段 `device_id`、`pair_id`、`server_ts` 不变。

- [ ] **Step 1: 在 `e2e.mjs` 写失败测试**

在「B presence reaches A over websocket」步骤之后追加两个 `step`：

```js
await step('reconnect carries partner presence in hello', async () => {
  wsA.close();
  wsA = await connect(a.token);
  attachInbox(wsA);
  openSockets.push(wsA);
  const hello = await waitFor(wsA, 'hello');
  assert.equal(hello.partner.name, 'Phone B');
  assert.equal(hello.partner.sharing_enabled, true);
  assert.equal(hello.partner_presence.online, 1);
  assert.equal(hello.partner_presence.foreground_label, '微信');
});

await step('paused partner shows null presence in hello', async () => {
  wsB.close();
  wsB = await connect(b.token);
  attachInbox(wsB);
  openSockets.push(wsB);
  const hello = await waitFor(wsB, 'hello');
  assert.equal(hello.partner_presence, null);
});
```

第二个 `step` 要放在「pausing sharing hides data from the partner」之后；此时 A 已暂停共享，B 重连拿到的 `partner_presence` 应为 `null`。

- [ ] **Step 2: 运行测试确认失败**

先在一个终端启动服务端：

```bash
cd server
npm run dev
```

另开终端运行：

```bash
cd server
node scripts/e2e.mjs
```

Expected: FAIL，`hello.partner` 为 `undefined` 或 `partner_presence` 缺失。

- [ ] **Step 3: 在 `hub.ts` 的 `onConnection` 中实现**

把 `getPartner(device)` 的结果缓存为局部变量 `partner`，并用它构造 `hello`：

```ts
const partner = getPartner(device);
const partnerPresence =
  partner && partner.sharing_enabled === 1 ? getPresence(partner.id) ?? null : null;

send(ws, 'hello', {
  device_id: device.id,
  pair_id: device.pair_id,
  partner: partner
    ? { id: partner.id, name: partner.name, sharing_enabled: partner.sharing_enabled === 1 }
    : null,
  partner_presence: partnerPresence,
  server_ts: Date.now(),
});
```

同时把文件顶部的 import 改成包含 `getPresence`。

- [ ] **Step 4: 运行测试确认通过**

Run: `cd server && node scripts/e2e.mjs`
Expected: 所有步骤 PASS，最后输出 `steps passed`。

- [ ] **Step 5: 提交**

```bash
git add server/src/hub.ts server/scripts/e2e.mjs
git commit -m "feat(server): include partner presence in hello"
```

---

### Task 2: 服务端消息增量接口 `after`

**Files:**
- Modify: `server/src/db.ts`
- Modify: `server/src/routes.ts`
- Test: `server/scripts/chat-test.mjs`

**Interfaces:**
- Produces: `listMessagesAfter(pairId: string, after: number, limit?: number): MessageRow[]`
- Produces: `GET /v1/messages?after=<ms>&limit=<1..200>` →
  `200 { messages: MessageRow[], self_device_id: string }`；`after` 非有限数字 →
  `400 { error: "invalid_after" }`。

- [ ] **Step 1: 在 `chat-test.mjs` 写失败测试**

在 `ok history ordered + self id` 之后、`empty text rejected` 之前追加：

```js
// 再发两条，验证 after 返回最新窗口
await new Promise((r) => setTimeout(r, 20));
await api('/v1/messages', { method: 'POST', token: b.token, body: { text: '在忙吗' } });
await new Promise((r) => setTimeout(r, 20));
await api('/v1/messages', { method: 'POST', token: a.token, body: { text: '刚看到' } });

const base = hist.messages[0].created_at;
const inc = await api(`/v1/messages?after=${base}&limit=2`, { token: a.token });
assert.equal(inc.messages.length, 2);
assert.equal(inc.messages[0].text, '在忙吗');
assert.equal(inc.messages[1].text, '刚看到');
assert.equal(inc.self_device_id, a.device_id);

const bad = await fetch(`${BASE}/v1/messages?after=abc`, {
  headers: { Authorization: `Bearer ${a.token}` },
});
assert.equal(bad.status, 400);
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd server && node scripts/chat-test.mjs`
Expected: FAIL，`inc.messages.length` 为 4（旧接口忽略 `after` 返回全部）或 `invalid_after` 断言失败。

- [ ] **Step 3: 实现 `listMessagesAfter` 与路由**

在 `server/src/db.ts` 的 `listMessages` 旁边新增：

```ts
export function listMessagesAfter(pairId: string, after: number, limit = 100): MessageRow[] {
  return db.prepare(`
    SELECT * FROM (
      SELECT * FROM messages
      WHERE pair_id = ? AND created_at > ?
      ORDER BY created_at DESC
      LIMIT ?
    ) ORDER BY created_at ASC
  `).all(pairId, after, limit) as unknown as MessageRow[];
}
```

在 `server/src/routes.ts` 的 `GET /v1/messages` 中，解析 `after` 并优先处理：

```ts
const query = req.query as { limit?: string; before?: string; after?: string };
const limit = Math.min(Math.max(Number(query.limit ?? 100) || 100, 1), 200);

if (query.after !== undefined) {
  const after = Number(query.after);
  if (!Number.isFinite(after)) return reply.code(400).send({ error: 'invalid_after' });
  const rows = listMessagesAfter(device.pair_id, after, limit);
  return { messages: rows, self_device_id: device.id };
}
```

保留原来的 `before` / 默认分支不变；并把 `listMessagesAfter` 加进顶部 import。

- [ ] **Step 4: 运行测试确认通过**

Run: `cd server && node scripts/chat-test.mjs`
Expected: 所有 `ok`，最后输出 `chat test passed`。

- [ ] **Step 5: 提交**

```bash
git add server/src/db.ts server/src/routes.ts server/scripts/chat-test.mjs
git commit -m "feat(server): add messages after cursor"
```

---

### Task 3: 原生通知渠道与通知构建器

**Files:**
- Modify: `android/app/src/main/kotlin/com/accompany/app/NotificationHelper.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/MainActivity.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/AccompanyBridge.kt`
- Modify: `android/app/src/main/AndroidManifest.xml`

**Interfaces:**
- Produces constants: `CHANNEL_CHAT = "chat_v2"`、`CHANNEL_PRESENCE_ONLINE = "presence_online_v2"`、
  `CHANNEL_PRESENCE_OFFLINE = "presence_offline_v2"`。
- Produces `data class ChatLine(val text: String, val at: Long)`。
- Produces `fun notifyMessages(context: Context, name: String?, lines: List<ChatLine>, count: Int, openIntent: PendingIntent, silent: Boolean = false)`。
- Produces `fun notifyPartnerEvent(context: Context, online: Boolean, name: String?, openIntent: PendingIntent)`。
- Produces `fun cancelChat(context: Context)`、`fun cancelPartnerEvents(context: Context)`。
- Produces `fun channelStatus(context: Context): Map<String, Any?>`。
- Produces `fun notifyTest(context: Context, openIntent: PendingIntent)`。
- Produces `fun chatIntent(context: Context): PendingIntent`、`fun statusIntent(context: Context): PendingIntent`。
- Produces bridge methods: `getNotificationStatus()`、`openChannelSettings(channelId: String)`、
  `testNotification()`。
- Consumes: `MainActivity.EXTRA_TAB = "tab"`（本任务在同一文件里定义）。

- [ ] **Step 1: 加震动权限并创建渠道**

在 `AndroidManifest.xml` 的权限区加：

```xml
<uses-permission android:name="android.permission.VIBRATE" />
```

在 `NotificationHelper.createChannels` 中创建三个新渠道，参数严格按设计：

- `chat_v2`：`IMPORTANCE_HIGH`，`setSound(RingtoneManager.getDefaultUri(TYPE_NOTIFICATION), AudioAttributes USAGE_NOTIFICATION)`，`enableVibration(true)`，`vibrationPattern = longArrayOf(0, 250, 150, 250)`，`setShowBadge(true)`，`lockscreenVisibility = Notification.VISIBILITY_PRIVATE`。
- `presence_online_v2`：`IMPORTANCE_HIGH`，系统通知音，震动 `longArrayOf(0, 400)`，`setShowBadge(false)`，`VISIBILITY_PUBLIC`。
- `presence_offline_v2`：`IMPORTANCE_LOW`，无声音/震动，`setShowBadge(false)`，`VISIBILITY_PUBLIC`。
- 最后 `deleteNotificationChannel("chat")`、`deleteNotificationChannel("partner_events")`。
- 保留原有 `sharing` 渠道、`notifySharing`、`notifyFocus`、`cancelFocus` 不变。

在 `MainActivity.onCreate` 的 `super.onCreate(savedInstanceState)` 之后加
`NotificationHelper.createChannels(this)`。

- [ ] **Step 2: 实现聊天通知**

`notifyMessages` 使用 `NotificationCompat.MessagingStyle(Person.Builder().setName(who).build())`：

- `who = name?.takeIf { it.isNotBlank() } ?: "TA"`。
- `lines.takeLast(3)` 逐条 `addMessage(text, at, person)`。
- 标题 `who`；正文最新一条；`setSubText` 为 `N 条新消息`（`N >= 99` 时用 `99+`）。
- `setNumber(count)`、`setWhen(latest.at)`、`setShowWhen(true)`。
- `setContentIntent(openIntent)`、`setAutoCancel(true)`、`setCategory(CATEGORY_MESSAGE)`、
  `setPriority(PRIORITY_MAX)`、`setDefaults(DEFAULT_ALL)`、`setColor(0xFFE96A8B.toInt())`、
  `setBadgeIconType(BADGE_ICON_SMALL)`、`setVisibility(VISIBILITY_PRIVATE)`。
- `setPublicVersion`：同一渠道，标题 `who`，正文 `N 条新消息`，不显示消息正文。
- `silent = true` 时 `setSilent(true)` + `setOnlyAlertOnce(true)`。
- 用 `NotificationManager.notify(ID_CHAT, ...)`。

- [ ] **Step 3: 实现在线/离线通知与辅助方法**

- `notifyPartnerEvent`：在线用 `presence_online_v2` + `ID_PRESENCE_ONLINE = 1005`，
  标题 `$who 上线了`，正文 `现在可以看看 TA 在用什么`；
  离线用 `presence_offline_v2` + `ID_PRESENCE_OFFLINE = 1006`，标题 `$who 离线了`，
  正文 `等 TA 回来`，`setSilent(true)`。两者都 `setContentIntent(openIntent)`、
  `setAutoCancel(true)`、`setOnlyAlertOnce(true)`、`setCategory(CATEGORY_EVENT)`。
- `cancelChat` / `cancelPartnerEvents` 调 `NotificationManager.cancel`。
- `channelStatus` 返回
  `{ enabled, chat, presence_online, presence_offline }`；每个渠道是
  `{ id, name, importance }`，不存在时为 `null`。
- `notifyTest` 调 `notifyMessages(context, "测试消息", listOf(ChatLine("这是一条测试通知，看到它说明通知正常", System.currentTimeMillis())), 1, openIntent)`。
- `chatIntent` 用 request code 21，`statusIntent` 用 22，
  `Intent(context, MainActivity::class.java).putExtra(MainActivity.EXTRA_TAB, "chat" / "status").addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)`，
  flags 为 `FLAG_UPDATE_CURRENT or FLAG_IMMUTABLE`。
- 在 `AccompanyBridge` 加三个方法：
  - `"getNotificationStatus"` → `result.success(NotificationHelper.channelStatus(activity))`。
  - `"openChannelSettings"` → 用 `Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS` +
    `EXTRA_APP_PACKAGE` + `EXTRA_CHANNEL_ID` 打开渠道设置；渠道 ID 为空或系统不支持时
    回退到现有的 `openNotificationSettings()`。
  - `"testNotification"` → 先 `NotificationHelper.createChannels(activity)`，再
    `NotificationHelper.notifyTest(activity, NotificationHelper.chatIntent(activity))`。

- [ ] **Step 4: 编译验证**

Run: `flutter build apk --debug`
Expected: BUILD SUCCESSFUL，无 Kotlin 编译错误。

- [ ] **Step 5: 提交**

```bash
git add android/app/src/main/AndroidManifest.xml \
  android/app/src/main/kotlin/com/accompany/app/NotificationHelper.kt \
  android/app/src/main/kotlin/com/accompany/app/MainActivity.kt \
  android/app/src/main/kotlin/com/accompany/app/AccompanyBridge.kt
git commit -m "feat(android): add high-priority chat and presence notifications"
```

---

### Task 4: 原生未读状态、`hello` 种子与实时消息

**Files:**
- Modify: `android/app/src/main/kotlin/com/accompany/app/Prefs.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/SharingService.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/MainActivity.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/AccompanyBridge.kt`

**Interfaces:**
- Produces in `Prefs`: `var lastReadAt: Long`（默认 `-1`）、`var lastSeenAt: Long`、
  `var unreadCount: Int`、`var recentMessagesJson: String?`、`var partnerName: String?`、
  `fun clearChatState()`。
- Produces `object ChatVisibility { @Volatile var visible: Boolean }`（`MainActivity.kt`）。
- Produces `SharingService.markChatRead(context: Context, until: Long)`（companion）。
- Produces bridge methods: `setChatVisible(visible: Boolean)`、`markChatRead(until: Int)`、
  `getUnread(): Int`；`getStatus` 增加 `unread_count`。
- Produces `message` 事件载荷新增 `unread: Int`。

- [ ] **Step 1: 扩展 `Prefs`**

新增字段和 `clearChatState()`，键名：
`last_read_at`、`last_seen_at`、`unread_count`、`recent_messages`、`partner_name`。
`lastReadAt` 默认 `-1`，其余默认 `0` / `null` / `0`。
在 `savePairing()` 和 `clearPairing()` 里调用 `clearChatState()`。

- [ ] **Step 2: 增加聊天可见标志**

在 `MainActivity.kt` 顶部加：

```kotlin
object ChatVisibility {
    @Volatile var visible: Boolean = false
}
```

`MainActivity.onPause()` 里置 `ChatVisibility.visible = false`。

- [ ] **Step 3: 实现在线状态种子与实时消息**

在 `SharingService`：

- `onMessage` 改成按类型分发：`hello` → `handleHello(payload)`；`message` →
  `handlePartnerMessage(payload)`；`presence` / `focus` / `unpaired` 保持原逻辑；
  其余类型仍 `AppEvents.emit`。
- `handleHello(payload)`：
  - `payload.optJSONObject("partner")?.optString("name")` 非空时写 `prefs.partnerName`。
  - `partner_presence` 非空时把 `prefs.lastPartnerOnline` 设为 `online == 1`，不发通知。
  - 如果 `prefs.lastReadAt < 0`，设 `prefs.lastReadAt = payload.optLong("server_ts", System.currentTimeMillis())`。
- `handlePartnerMessage(payload)`：
  - 取 `text`、`name`、`sender_device_id`、`created_at`、`id`；`name` 缺失时用
    `prefs.partnerName`，再缺失用 `TA`，并写回 `prefs.partnerName`。
  - `sender_device_id == prefs.deviceId` 时只发事件，不计未读。
  - 更新 `prefs.lastSeenAt = maxOf(lastSeenAt, created_at)`。
  - `ChatVisibility.visible` 为 true：`lastReadAt = maxOf(lastReadAt, created_at)`、
    `unreadCount = 0`、`recentMessagesJson = null`、`NotificationHelper.cancelChat(this)`。
  - 否则：把消息追加到 `recentMessagesJson`（最多 3 条），`unreadCount = minOf(unreadCount + 1, 99)`，
    调 `NotificationHelper.notifyMessages(this, name, lines, unreadCount, NotificationHelper.chatIntent(this))`。
  - 最后 `AppEvents.emit("message", payload.toMap() + ("unread" to prefs.unreadCount))`。
- 在 `SharingService` 里加两个私有辅助函数：
  `readRecentMessages(): List<JSONObject>`（解析 `recentMessagesJson`，异常时返回空列表）和
  `writeRecentMessages(lines: List<JSONObject>)`（最多保留 3 条，写回 `recentMessagesJson`）。

- [ ] **Step 4: 加桥接方法与 `markChatRead`**

`SyncClient` 不需要改（补拉在 Task 5）。

在 `AccompanyBridge`：

- `"setChatVisible"`：读 `visible`，写 `ChatVisibility.visible`。
- `"markChatRead"`：读 `until`，调 `SharingService.markChatRead(activity, until)`。
- `"getUnread"`：返回 `Prefs(activity).unreadCount`。
- `status()` 的 map 加 `"unread_count" to prefs.unreadCount`。
- `clearPairing` 分支额外调 `NotificationHelper.cancelChat(activity)`、
  `NotificationHelper.cancelPartnerEvents(activity)`、`ChatVisibility.visible = false`。

`SharingService.companion object` 加：

```kotlin
fun markChatRead(context: Context, until: Long) {
    val prefs = Prefs(context)
    if (until > 0) prefs.lastReadAt = maxOf(prefs.lastReadAt, until)
    prefs.unreadCount = 0
    prefs.recentMessagesJson = null
    NotificationHelper.cancelChat(context)
}
```

服务端推送 `unpaired` 的分支也要清 `prefs.clearChatState()`、取消两个通知、
`ChatVisibility.visible = false`。

- [ ] **Step 5: 编译验证**

Run: `flutter build apk --debug`
Expected: BUILD SUCCESSFUL。

- [ ] **Step 6: 提交**

```bash
git add android/app/src/main/kotlin/com/accompany/app/Prefs.kt \
  android/app/src/main/kotlin/com/accompany/app/SharingService.kt \
  android/app/src/main/kotlin/com/accompany/app/MainActivity.kt \
  android/app/src/main/kotlin/com/accompany/app/AccompanyBridge.kt
git commit -m "feat(android): track unread messages and seed read cursor"
```

---

### Task 5: 原生断线补发与通知恢复

**Files:**
- Modify: `android/app/src/main/kotlin/com/accompany/app/SyncClient.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/SharingService.kt`

**Interfaces:**
- Produces `fun SyncClient.fetchMessages(after: Long, limit: Int = 100, callback: (List<JSONObject>) -> Unit)`。
- Consumes: `lastReadAt`、`unreadCount`、`recentMessagesJson`、`partnerName`（Task 4）。
- Consumes: `NotificationHelper.notifyMessages(..., silent = true)`（Task 3）。

- [ ] **Step 1: 在 `SyncClient` 实现增量拉取**

`GET {serverUrl}/v1/messages?after=<after>&limit=<limit>`，带
`Authorization: Bearer <token>`；解析响应里的 `messages` 数组，回调 `List<JSONObject>`。
网络失败或 JSON 异常回调空列表；回调统一走 `main.post`。

- [ ] **Step 2: 在 `SharingService` 实现补拉**

- `handleHello` 完成种子后调用 `catchUpMessages()`。
- `catchUpMessages()`：`lastReadAt < 0` 直接返回；`catchUpInFlight` 防重入；
  `now - lastCatchUpAt < 10_000` 返回；置标志后调 `sync.fetchMessages(prefs.lastReadAt)`，
  回调 `handler.post { catchUpInFlight = false; applyCatchUp(it) }`。
- `applyCatchUp(messages)`：
  - 过滤 `sender_device_id != prefs.deviceId` 且 `created_at > prefs.lastReadAt`，
    按 `id` 去重，按 `created_at` 升序。
  - 空列表：如果 `unreadCount == 0`，`cancelChat`；返回。
  - 更新 `lastSeenAt = maxOf(lastSeenAt, maxCreatedAt)`。
  - `ChatVisibility.visible`：`lastReadAt = maxOf(lastReadAt, maxCreatedAt)`、
    `unreadCount = 0`、`recentMessagesJson = null`、`cancelChat`；返回。
  - 否则：`unreadCount = minOf(过滤后条数, 99)`；用最后 3 条写 `recentMessagesJson`；
    生成签名 `"${unreadCount}:${最新消息 id}"`；只有签名变化时才调
    `notifyMessages`（响铃），并更新内存里的 `lastNotifiedChatSignature`。
- `onCreate` 末尾调 `restoreChatNotification()`：`unreadCount > 0` 且聊天不可见时，
  用 `recentMessagesJson` 以 `silent = true` 恢复一条通知，并设置签名。

- [ ] **Step 3: 编译验证**

Run: `flutter build apk --debug`
Expected: BUILD SUCCESSFUL。

- [ ] **Step 4: 手工验证补发**

1. 两台手机配对（或手机 + `node scripts/fake-partner.mjs <配对码>`）。
2. 手机开启飞行模式，fake partner 连发 2 条消息；恢复网络。
3. Expected: 手机收到一条「2 条新消息」通知，展开是这两条，不重复响。
4. 重启手机；Expected: 未读通知静默恢复；有新消息才响铃。
5. 模拟升级：在旧版本里已经聊过一段历史、有新版本覆盖安装后首次打开；
   Expected: 不出现「99 条新消息」的历史通知。若没有旧版本，可临时把
   `last_read_at` 设为 `-1` 并保留 `recent_messages` 来验证同一分支。

- [ ] **Step 5: 提交**

```bash
git add android/app/src/main/kotlin/com/accompany/app/SyncClient.kt \
  android/app/src/main/kotlin/com/accompany/app/SharingService.kt
git commit -m "feat(android): backfill missed messages on reconnect"
```

---

### Task 6: 原生上线/离线通知与通知深链

**Files:**
- Modify: `android/app/src/main/kotlin/com/accompany/app/SharingService.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/MainActivity.kt`
- Modify: `android/app/src/main/kotlin/com/accompany/app/AccompanyBridge.kt`

**Interfaces:**
- Consumes: `NotificationHelper.notifyPartnerEvent`、`statusIntent`、`chatIntent`（Task 3）。
- Produces: `partner_online` 事件 `{ name: String }`。
- Produces: `navigate` 事件 `{ tab: "chat" | "status" }`。
- Produces bridge method `consumePendingTab(): String?`。
- Produces `object PendingNavigation` in `MainActivity.kt`。

- [ ] **Step 1: 实现在线/离线通知**

在 `handlePartnerPresence`：

- 保留现有的 `sharing_enabled`、60 秒新鲜度、`lastPartnerOnline` 去重。
- 变为在线：
  - 取消待发的离线通知。
  - `AppVisibility.foreground` 为 true：只 `AppEvents.emit("partner_online", mapOf("name" to name))`。
  - 否则 `NotificationHelper.notifyPartnerEvent(this, true, name, NotificationHelper.statusIntent(this))`。
- 变为离线：
  - `AppVisibility.foreground` 为 true：不通知。
  - 否则用 `handler.postDelayed` 延迟 15 秒发离线通知；执行时如果 App 已在前台则跳过；
    `prefs.lastPartnerOnline` 在延迟期间又变回在线则取消。
    `onDestroy` 里 `handler.removeCallbacks` 清掉待发任务。

- [ ] **Step 2: 实现通知深链**

在 `MainActivity.kt` 加：

```kotlin
object PendingNavigation {
    @Volatile private var tab: String? = null
    fun set(value: String?) { tab = value }
    fun consume(): String? { val value = tab; tab = null; return value }
}
```

`MainActivity`：

- `companion object { const val EXTRA_TAB = "tab" }`。
- `onCreate` 在 `super.onCreate` 后调 `handleNavigation(intent)`。
- `override fun onNewIntent(intent: Intent)`：`super.onNewIntent(intent)`、`setIntent(intent)`、
  `handleNavigation(intent)`。
- `handleNavigation(intent)`：读 `EXTRA_TAB`；`PendingNavigation.set(tab)`；
  如果 `AppEvents.sink != null`，再 `AppEvents.emit("navigate", mapOf("tab" to tab))`。

`AccompanyBridge` 加 `"consumePendingTab" -> result.success(PendingNavigation.consume())`。

- [ ] **Step 3: 编译验证**

Run: `flutter build apk --debug`
Expected: BUILD SUCCESSFUL。

- [ ] **Step 4: 手工验证**

1. 关闭 App，用 fake partner 连接后再退出；Expected: 手机收到「上线了」响铃+震动；
   30 秒内重新连接，不应收到「离线了」。
2. 让 fake partner 离线超过 15 秒；Expected: 收到静默的「离线了」。
3. App 在前台时重复；Expected: 不弹系统通知，页内稍后由 Flutter 显示横幅。
4. 点「上线了」通知；Expected: 打开 App 并停在「状态」标签。
5. 点聊天通知；Expected: 打开 App 并停在「聊天」标签（聊天通知在 Task 4 已能发）。

- [ ] **Step 5: 提交**

```bash
git add android/app/src/main/kotlin/com/accompany/app/SharingService.kt \
  android/app/src/main/kotlin/com/accompany/app/MainActivity.kt \
  android/app/src/main/kotlin/com/accompany/app/AccompanyBridge.kt
git commit -m "feat(android): notify partner presence and deep link notifications"
```

---

### Task 7: Flutter 在线状态文案与聊天页头部

**Files:**
- Create: `lib/core/presence.dart`
- Modify: `lib/features/chat_tab.dart`
- Test: `test/presence_text_test.dart`

**Interfaces:**
- Produces `String presenceText({required bool sharing, required bool online, required bool screenOn, int? lastSeenAt})`。
- `ChatTab` 新增可选参数：
  `bool active = true`、`Map<String, dynamic>? presence`、`bool partnerSharing = true`、
  `int? partnerLastSeenAt`、`ValueChanged<int>? onRead`。

- [ ] **Step 1: 写失败测试**

`test/presence_text_test.dart`：

```dart
import 'package:accompany/core/presence.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('presenceText 覆盖共享、在线、息屏、离线', () {
    expect(presenceText(sharing: false, online: true, screenOn: true), '对方已暂停共享');
    expect(presenceText(sharing: true, online: true, screenOn: true), '在线');
    expect(presenceText(sharing: true, online: true, screenOn: false), '息屏');
    expect(presenceText(sharing: true, online: false, screenOn: false), '离线');
    final recent = DateTime.now().millisecondsSinceEpoch - 3 * 60 * 1000;
    expect(
      presenceText(sharing: true, online: false, screenOn: false, lastSeenAt: recent),
      '离线 · 3 分钟前在线',
    );
  });
}
```

- [ ] **Step 2: 运行确认失败**

Run: `flutter test test/presence_text_test.dart`
Expected: FAIL，找不到 `presenceText`。

- [ ] **Step 3: 实现 `presenceText`**

`lib/core/presence.dart`：

```dart
import 'format.dart';

String presenceText({
  required bool sharing,
  required bool online,
  required bool screenOn,
  int? lastSeenAt,
}) {
  if (!sharing) return '对方已暂停共享';
  if (!online) {
    if (lastSeenAt != null && lastSeenAt > 0) {
      return '离线 · ${timeAgo(lastSeenAt)}在线';
    }
    return '离线';
  }
  return screenOn ? '在线' : '息屏';
}
```

- [ ] **Step 4: 在聊天页顶部显示状态**

在 `ChatTab` 的 `build` 最外层 `Column` 顶部加一条细状态栏，使用 `presenceText`：

- 圆点颜色：共享关闭 `Colors.orange.shade700`；在线且亮屏 `Colors.green.shade600`；
  在线息屏 `Colors.amber.shade700`；离线 `scheme.outline`。
- 文本：`presenceText(...)`，后面可加 `· ${timeAgo(updatedAt)}更新`；离线时用
  `widget.partnerLastSeenAt`。
- 只占一行、字号 12、背景透明或轻色，不要挤压消息列表。

同时加已读上报：

- `didUpdateWidget` 里 `widget.active && !oldWidget.active` 时调 `_markReadIfActive()`。
- `_load` 成功后、`_onIncoming` 添加消息后调 `_markReadIfActive()`。
- `_markReadIfActive()`：`if (!widget.active) return;` 取 `_messages` 里最大的
  `created_at`，大于 0 时 `widget.onRead?.call(maxAt)`。

- [ ] **Step 5: 运行测试与构建**

Run: `flutter test test/presence_text_test.dart`
Expected: PASS。
Run: `flutter build apk --debug`
Expected: BUILD SUCCESSFUL。

- [ ] **Step 6: 提交**

```bash
git add lib/core/presence.dart lib/features/chat_tab.dart test/presence_text_test.dart
git commit -m "feat(app): show partner presence in chat and report read cursor"
```

---

### Task 8: Flutter 桥接、未读角标、顶栏圆点与页内横幅

**Files:**
- Modify: `lib/core/native_bridge.dart`
- Modify: `lib/features/home_page.dart`

**Interfaces:**
- Produces `NativeBridge.setChatVisible(bool)`、`NativeBridge.markChatRead({required int until})`、
  `NativeBridge.unreadCount() -> Future<int>`、`NativeBridge.notificationStatus() -> Future<Map<String, dynamic>>`、
  `NativeBridge.openChannelSettings(String)`、`NativeBridge.sendTestNotification()`、
  `NativeBridge.consumePendingTab() -> Future<String?>`。
- Consumes `ChatTab` 新增参数（Task 7）、`message` 事件的 `unread` 字段（Task 4）、
  `partner_online` / `navigate` 事件（Task 6）。

- [ ] **Step 1: 扩展 `NativeBridge`**

按 Interfaces 加 7 个方法，`notificationStatus` 用
`invokeMethod<Map<dynamic, dynamic>>` 后转 `Map<String, dynamic>`。

- [ ] **Step 2: `HomePage` 维护未读与通知状态**

- 字段：`int _unread = 0`、`Map<String, dynamic> _notificationStatus = const {}`、
  `String? _bannerText`、`String? _bannerTarget`、`Timer? _bannerTimer`。
- `initState`：`_unread` 从 `widget.status['unread_count']` 初始化；
  `NativeBridge.setChatVisible(false)`；`_consumePendingTab()`。
- `dispose`：取消失效 timer，`NativeBridge.setChatVisible(false)`。
- `_refresh` 里追加 `unreadCount()` 和 `notificationStatus()`，写回状态。
- `didChangeAppLifecycleState`：resumed 时 `_refresh()`，若 `_index == 1` 调
  `setChatVisible(true)`；paused/inactive 调 `setChatVisible(false)`。

- [ ] **Step 3: 处理事件与横幅**

- `message`：把 payload 放进 `_messageBus`；`_unread = payload['unread'] ?? _unread`；
  如果 App 在 resumed、`_index != 1` 且 `_chatNotificationsWeak`，显示
  「${payload['name'] ?? 'TA'}：${payload['text']}」横幅，目标 `chat`。
- `partner_online`：显示「${payload['name'] ?? 'TA'} 上线了」横幅，目标 `status`。
- `navigate`：`_selectTab(payload['tab'] == 'chat' ? 1 : 0)`。
- `presence` / `sharing` / `paired` / `focus` / `connection`：保留 2 秒节流的 `_refresh()`。
- 横幅 6 秒后自动消失；`_bannerTarget == 'chat'` 时点「查看」进聊天，
  否则点「看看」进状态页。

- [ ] **Step 4: 标签切换、角标与顶栏圆点**

- 新增 `_selectTab(int value)`：`setState(_index = value)`；
  `value == 1` 时 `setChatVisible(true)`、`_unread = 0`；否则 `setChatVisible(false)`。
  所有 `onDestinationSelected` 改调它。
- `ChatTab` 传 `active: _index == 1`、`presence: _today?['presence']`、
  `partnerSharing: _me?['partner']?['sharing_enabled'] == true`、
  `partnerLastSeenAt: _me?['partner']?['last_seen_at']`、
  `onRead: _markChatRead`。
- `_markChatRead(int until)`：`if (_index != 1) return;`
  `NativeBridge.markChatRead(until: until)`；`setState(_unread = 0)`。
- 底部「聊天」destination 的图标包一层
  `Badge(label: Text(_unread >= 99 ? '99+' : '$_unread'), isLabelVisible: _unread > 0, child: Icon(...))`，
  selectedIcon 同样处理；`destinations` 不能再是 `const`。
- AppBar 标题改为可点击的 Row：`Text('陪伴')` + 8px 圆点。
  颜色规则：共享关闭橙色、在线亮屏绿色、在线息屏琥珀、离线灰色；未配对不显示圆点。
  点击圆点 `_selectTab(0)`；`Tooltip` 用 `presenceText`。
- `Column` 结构：顶部横幅（有内容时）+ `Expanded(RefreshIndicator(IndexedStack(...)))`。

- [ ] **Step 5: 补拉/深链的前端入口**

- `_consumePendingTab()`：`final tab = await NativeBridge.consumePendingTab();`
  非空时 `_selectTab(tab == 'chat' ? 1 : 0)`。
- `_handleNavigate` 里也调一次 `consumePendingTab()` 清掉静态值。

- [ ] **Step 6: 构建与测试**

Run: `flutter analyze`
Expected: 无 error。
Run: `flutter test`
Expected: 现有测试 + 新增测试全部通过。
Run: `flutter build apk --debug`
Expected: BUILD SUCCESSFUL。

- [ ] **Step 7: 手工验证**

1. App 后台时发消息：通知响铃/震动，角标出现在「聊天」。
2. 点通知进聊天：角标清零、通知消失。
3. 打开聊天页再发消息：无系统通知，消息直接出现。
4. 停留其它标签：未读数随消息增加。
5. 对方上线：前台时顶栏圆点变绿并出现「上线了」横幅；后台时收到响铃通知。

- [ ] **Step 8: 提交**

```bash
git add lib/core/native_bridge.dart lib/features/home_page.dart
git commit -m "feat(app): add unread badge, presence dot and in-app banner"
```

---

### Task 9: 设置页通知自检与状态页提醒

**Files:**
- Modify: `lib/features/settings_tab.dart`
- Modify: `lib/features/status_tab.dart`
- Modify: `lib/features/home_page.dart`
- Test: `test/permission_reminder_test.dart`

**Interfaces:**
- `SettingsTab` 新增可选参数：
  `Map<String, dynamic> notificationStatus = const {}`、
  `VoidCallback? onTestNotification`、
  `ValueChanged<String>? onOpenChannelSettings`。
- `StatusTab` 新增可选参数：
  `bool chatNotificationsWeak = false`、`VoidCallback? onFixChatNotifications`。
- 辅助函数 `String importanceLabel(dynamic channel)` 放在 `settings_tab.dart` 内。

- [ ] **Step 1: 写失败 widget 测试**

在 `test/permission_reminder_test.dart` 追加：

```dart
testWidgets('聊天渠道被降级时状态页提示', (tester) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: StatusTab(
        me: null,
        today: null,
        notificationsEnabled: true,
        chatNotificationsWeak: true,
        onFixChatNotifications: _noop,
      ),
    ),
  ));
  await tester.pump();
  expect(find.textContaining('聊天通知被系统设为静音'), findsOneWidget);
});

testWidgets('设置页显示聊天通知重要性', (tester) async {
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
        onStartFocus: (minutes, strict) async {},
        onEndFocus: () async {},
        usageAccess: true,
        notificationsEnabled: true,
        batteryUnrestricted: true,
        appVersion: '1.0.0',
        onCheckUpdate: () async {},
        notificationStatus: const {
          'enabled': true,
          'chat': {'id': 'chat_v2', 'importance': 2},
          'presence_online': {'id': 'presence_online_v2', 'importance': 4},
        },
        onTestNotification: _noop,
        onOpenChannelSettings: (_) {},
      ),
    ),
  ));
  await tester.pump();
  expect(find.text('已静音或关闭'), findsOneWidget);
});
```

- [ ] **Step 2: 运行确认失败**

Run: `flutter test test/permission_reminder_test.dart`
Expected: FAIL，`StatusTab` / `SettingsTab` 没有新参数或找不到文案。

- [ ] **Step 3: 实现状态页提示条**

在 `StatusTab` 现有「通知权限未开启」提示条之后，加一个条件：
`notificationsEnabled && chatNotificationsWeak` 时显示黄色提示条
「聊天通知被系统设为静音，可能收不到提醒」，按钮「去调整」调
`onFixChatNotifications`。

- [ ] **Step 4: 实现设置页「通知提醒」卡片**

在 `_permissionCard` 之后加 `_notificationCard(context)`：

- 「聊天消息」：`importanceLabel(notificationStatus['chat'])`；点按调
  `onOpenChannelSettings?.call('chat_v2')`。
- 「上线提醒」：`importanceLabel(notificationStatus['presence_online'])`；点按
  `onOpenChannelSettings?.call('presence_online_v2')`。
- 「发送测试通知」：调 `onTestNotification`。
- `importanceLabel` 规则：
  `>=4` → `强提醒（响铃+震动+横幅）`；`==3` → `普通提醒（可能没有横幅）`；
  `<=2` → `已静音或关闭`；`null` → `未知`。
- 卡片只在 `onTestNotification != null` 时显示，避免未接线的旧测试出现空行。

- [ ] **Step 5: `HomePage` 接线**

- `SettingsTab` 传 `notificationStatus: _notificationStatus`、
  `onTestNotification: () => NativeBridge.sendTestNotification()`、
  `onOpenChannelSettings: (id) => NativeBridge.openChannelSettings(id)`。
- `StatusTab` 传 `chatNotificationsWeak: _chatNotificationsWeak`、
  `onFixChatNotifications: () => NativeBridge.openChannelSettings('chat_v2')`。
- `_chatNotificationsWeak` 实现：
  `enabled == false` 为 true；否则取 `notificationStatus['chat']['importance']`，
  `< 4` 为 true；渠道缺失时 false。

- [ ] **Step 6: 运行测试与构建**

Run: `flutter test`
Expected: 全部 PASS。
Run: `flutter build apk --debug`
Expected: BUILD SUCCESSFUL。

- [ ] **Step 7: 手工验证**

1. 设置页显示聊天/上线通知的实际重要性。
2. 把聊天渠道调成静音后回到 App：状态页出现黄色提示，点按跳到该渠道设置。
3. 点「发送测试通知」：通知栏出现「测试消息」，响铃/震动，点按进聊天页。

- [ ] **Step 8: 提交**

```bash
git add lib/features/settings_tab.dart lib/features/status_tab.dart \
  lib/features/home_page.dart test/permission_reminder_test.dart
git commit -m "feat(app): add notification diagnostics and test notification"
```

---

### Task 10: 文档、版本号与整体验收

**Files:**
- Modify: `README.md`
- Modify: `pubspec.yaml`

- [ ] **Step 1: 更新 README**

把「通知」一节改成新行为：

- 聊天通知聚合、显示条数、响铃+震动+横幅、点按直达聊天。
- 未读角标、聊天页在线状态、顶栏圆点。
- 上线响铃+震动、离线静默、App 前台时不发系统通知。
- 断线重连会补发未读提醒。
- 常见问题里补充「通知被系统调成静音」的自检路径。

- [ ] **Step 2: 提升版本号**

`pubspec.yaml` 的 `version` 从 `1.0.5+6` 改为 `1.0.6+7`。

- [ ] **Step 3: 全量验证**

Run: `flutter analyze`
Expected: 无 error。
Run: `flutter test`
Expected: 全部 PASS。
Run: `flutter build apk --debug`
Expected: BUILD SUCCESSFUL。
Run: `cd server && node scripts/e2e.mjs && node scripts/chat-test.mjs && node scripts/focus-test.mjs`
Expected: 三个脚本全部通过。

- [ ] **Step 4: 两台手机按设计验收清单走一遍**

至少覆盖：后台消息、前台非聊天页、聊天页打开、断网补发、上线/离线、冷启动深链、
渠道静音、通知权限关闭、重启恢复未读、解除配对清理。

- [ ] **Step 5: 提交**

```bash
git add README.md pubspec.yaml
git commit -m "docs: describe notification strength behavior; bump version"
```

---

## 交付顺序建议

按 Task 1 → 10 顺序执行。Task 1、2 可以独立部署；Task 3–6 是原生层，
每步都能单独编译；Task 7–9 是 Flutter 层；Task 10 做整体验收和发版。