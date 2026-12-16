export const ROUTE_PREFIX = '/dsh-qingyu-bridge';

function sendJson(res, obj, status = 200) {
  const body = JSON.stringify(obj);
  res.statusCode = status;
  res.setHeader('content-type', 'application/json; charset=utf-8');
  res.setHeader('cache-control', 'no-store');
  res.end(body);
}

async function readJsonBody(req) {
  if (!req || req.method === 'GET' || req.method === 'HEAD') return {};
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > 2 * 1024 * 1024) throw new Error('请求体过大');
    chunks.push(chunk);
  }
  const raw = Buffer.concat(chunks).toString('utf8').trim();
  if (!raw) return {};
  const parsed = JSON.parse(raw);
  return parsed && typeof parsed === 'object' ? parsed : {};
}

/**
 * 挂载青屿桥接控制接口到 DSH 的 webServer：
 * - GET  /dsh-qingyu-bridge/state
 * - POST /dsh-qingyu-bridge/save
 * - POST /dsh-qingyu-bridge/test-send
 * - POST /dsh-qingyu-bridge/receive
 *
 * 管理接口走 DSH connection.requestRejection(req) 鉴权（仅明确返回 401/403 时拒绝，防止老宿主锁死设置页）。
 */
export function registerQingyuWebRoutes(ctx, adapter) {
  const webServer = ctx?.webServer ?? ctx?.get?.('webServer');
  if (!webServer || typeof webServer.register !== 'function') {
    adapter.log('宿主未提供 webServer 服务，跳过 /dsh-qingyu-bridge/* 控制路由注册');
    return;
  }

  const guardOwner = (handler) => async (req, res) => {
    try {
      const conn = ctx?.get?.('connection');
      const rejectCode =
        conn && typeof conn.requestRejection === 'function'
          ? conn.requestRejection(req)
          : undefined;
      if (rejectCode === 401 || rejectCode === 403) {
        adapter.log(`管理接口拒绝了一次非本机/未鉴权请求 (${rejectCode})`);
        sendJson(
          res,
          { ok: false, error: rejectCode === 401 ? 'authentication_required' : 'forbidden' },
          rejectCode,
        );
        return;
      }
    } catch {
      // fail-open，避免宿主版本差异导致设置页无法打开
    }
    return handler(req, res);
  };

  const register = (path, handler, { publicRoute = false } = {}) => {
    const wrapped = async (req, res) => {
      try {
        const fn = publicRoute ? handler : guardOwner(handler);
        await fn(req, res);
      } catch (err) {
        sendJson(res, { ok: false, error: err?.message ?? String(err) }, 500);
      }
    };
    const mount = () =>
      webServer.register({
        kind: 'exact',
        path,
        handler: wrapped,
      });

    if (typeof ctx.effect === 'function') {
      ctx.effect(mount);
    } else {
      mount();
    }
  };

  register(`${ROUTE_PREFIX}/state`, async (_req, res) => {
    const state = await adapter.getState();
    sendJson(res, state);
  });

  register(`${ROUTE_PREFIX}/save`, async (req, res) => {
    const body = await readJsonBody(req);
    const saved = adapter.saveConfig(body);
    const state = await adapter.getState();
    sendJson(res, { ok: true, config: saved, state });
  });

  register(`${ROUTE_PREFIX}/test-send`, async (req, res) => {
    const body = await readJsonBody(req);
    const result = await adapter.sendTestMessage(body.roomId);
    sendJson(res, { ...result, logs: adapter.logs.slice(-80) });
  });

  register(
    `${ROUTE_PREFIX}/receive`,
    async (req, res) => {
      const body = await readJsonBody(req);
      const result = await adapter.injectExternalMessage(body.roomId, body.text);
      sendJson(res, result);
    },
    { publicRoute: true },
  );
}
