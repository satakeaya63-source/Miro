# 放映室 ReelLog · Cloudflare Workers + R2 零知识加密同步服务

无需账号与登录，支持多用户隔离的极简云同步后端。服务端**永不接触明文放映密钥（Sync Code）与明文数据**，仅以本地计算的 `SHA-256` 前 32 位 `user_hash` 作为 R2 目录前缀，存储 Gzip + AES-256-GCM 密文增量包及 `.enc` 加密 WebP 剧照截图。

## 接口一览

| Method | Path | 说明 |
| --- | --- | --- |
| `GET` | `/health` | 健康检查 |
| `GET` | `/api/sync/:user_hash/version` | 读取 `meta.json` 返回最新 `version`（冷启动校验） |
| `GET` | `/api/sync/:user_hash/pull?since=N` | 拉取版本号 `> N` 的加密增量数据包列表 |
| `POST` | `/api/sync/:user_hash/push` | 接收 Gzip + AES 加密增量包，写入 R2 并递增 `version` |
| `PUT` | `/api/sync/:user_hash/media/:note_id` | 上传加密 `.enc` WebP 截图（硬性限制 ≤ 500 KB） |
| `GET` | `/api/sync/:user_hash/media/:note_id` | 按需读取加密 `.enc` 截图密文 |

## 一键部署到 Cloudflare

```bash
cd server/cf-worker
npm install
npx wrangler login
npx wrangler r2 bucket create reellog-sync
npx wrangler deploy
```

部署完成后将生成的 `https://reellog-sync-worker.<your-subdomain>.workers.dev`（或绑定的自定义域名）填入 App「暗房设置 → 云同步」即可。

## 更新通道（不使用 R2）

`npx wrangler deploy --config wrangler.update.toml` 部署到 `https://update.692718.xyz`。这个配置只提供 Android 更新；云同步需要单独启用 R2，并使用上面的 `wrangler.toml` 配置。不要把令牌或签名材料写进仓库。

## 本地运行自动化测试

```bash
node --test server/cf-worker/worker.test.mjs
```
