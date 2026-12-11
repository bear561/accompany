import Fastify from 'fastify';
import { attachWebSocket } from './hub.ts';
import { registerRoutes } from './routes.ts';
import { db } from './db.ts';

const app = Fastify({
  logger: { level: process.env.LOG_LEVEL ?? 'info' },
  bodyLimit: 1024 * 1024,
});

// 个人自用服务：记录异常但尽量不退出，避免一次 WS 异常把整个服务带崩。
process.on('unhandledRejection', (reason) => {
  app.log.error({ err: reason }, 'unhandled rejection');
});
process.on('uncaughtException', (err) => {
  app.log.error({ err }, 'uncaught exception');
});

// 进程重启后，把上次遗留的"在线"状态清掉；客户端重连后会重新置为在线。
db.prepare('UPDATE presence SET online = 0 WHERE online = 1 AND updated_at < ?')
  .run(Date.now() - 75_000);

await registerRoutes(app);
attachWebSocket(app.server);

const port = Number(process.env.PORT ?? 8787);
const host = process.env.HOST ?? '0.0.0.0';

await app.listen({ port, host });
app.log.info(`accompany server listening on http://${host}:${port}`);
app.log.info(`websocket endpoint: ws://${host}:${port}/ws?token=<device-token>`);

for (const signal of ['SIGINT', 'SIGTERM'] as const) {
  process.on(signal, async () => {
    app.log.info(`received ${signal}, shutting down`);
    try { await app.close(); } catch { /* already closing */ }
    try { db.close(); } catch { /* already closed */ }
    process.exit(0);
  });
}