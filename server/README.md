# accompany server

情侣陪伴 App 的服务端：配对、在线状态广播、用量批量同步。单进程，SQLite，无外部依赖。

## 运行

要求 **Node 24+**（使用内置 `node:sqlite` 与原生 TypeScript 执行，无需构建步骤）。

```bash
cd server
npm install
npm run dev        # node --watch src/index.ts
```

默认监听 `0.0.0.0:8787`，数据库写入 `server/data/accompany.db`。

环境变量：

| 变量 | 默认 | 说明 |
|---|---|---|
| `PORT` | `8787` | 监听端口 |
| `HOST` | `0.0.0.0` | 监听地址；生产建议 `127.0.0.1`，由 Caddy 反代 |
| `DB_PATH` | `./data/accompany.db` | SQLite 文件路径 |
| `LOG_LEVEL` | `info` | pino 日志级别 |

## 测试

服务启动后：

```bash
node scripts/e2e.mjs
```

覆盖：配对码、双向可见、WebSocket 在线状态、用量同步、重复上传幂等、暂停共享、解绑撤销 Token。

## API

所有需要鉴权的接口使用 `Authorization: Bearer <device-token>`。

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/health` | 健康检查 |
| POST | `/v1/pair/create` | 创建配对，返回 6 位码（10 分钟有效）+ 本机 Token |
| POST | `/v1/pair/join` | 用配对码加入，返回本机 Token |
| GET | `/v1/me` | 本机信息 + 对方状态快照 |
| POST | `/v1/sharing` | `{enabled: boolean}` 暂停/恢复共享 |
| POST | `/v1/sync` | 批量上传 presence / usage_daily / sessions / daily_stats |
| GET | `/v1/partner/today?day=YYYY-MM-DD` | 对方当天排行与统计 |
| GET | `/v1/partner/sessions?limit=50` | 对方最近使用记录 |
| DELETE | `/v1/pair` | 解绑：撤销双方 Token、清空数据、通知双方 |

WebSocket：`/ws?token=<device-token>`

- 服务端 → 客户端：`hello`、`presence`、`sharing`、`paired`、`unpaired`
- 客户端 → 服务端：`presence`、`ping`
- 信封：`{v:1, type, ts, payload}`
- 心跳 25 秒；75 秒无消息判定离线；断线 10 秒宽限，避免重连抖动

## 幂等与一致性

- Token 只存 SHA-256 哈希。
- `usage_daily` 上传的是当天**绝对值**，服务端 `MAX()` 合并，重试不会重复计数。
- `sessions` 由手机生成 UUID，`INSERT OR IGNORE`。
- 日期由手机本地时区计算，跨时区不受影响。
- `daily_stats` 的计数同样取 `MAX()`。

## 部署（香港轻量云）

```bash
# 1. 安装 Node 24
curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash -
sudo apt install -y nodejs

# 2. 放置代码
# 把 server/ 里的 src、package.json、package-lock.json 传到 /opt/accompany/server/
# 发布过的 APK 和 version.json 传到 /opt/accompany/server/releases/
sudo mkdir -p /opt/accompany/server
cd /opt/accompany/server && sudo npm ci --omit=dev

# 3. systemd（见 deploy/accompany-server.service）
sudo cp deploy/accompany-server.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now accompany-server
curl http://127.0.0.1:8787/health

# 4. TLS 反代（见 deploy/Caddyfile，先把示例域名换成自己的）
sudo caddy reload --config /etc/caddy/Caddyfile
```

数据库默认在 `/opt/accompany/server/data/accompany.db`。备份（cron）：

```bash
sqlite3 /opt/accompany/server/data/accompany.db ".backup '/opt/accompany/backup-$(date +%F).db'"
```

> 香港节点域名无需 ICP 备案；TLS 用 Caddy 自动申请 Let's Encrypt 证书。
> WebSocket 由 Caddy 自动转发，无需额外配置。