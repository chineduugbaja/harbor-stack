'use strict';

const http = require('node:http');
const { randomUUID } = require('node:crypto');

const SERVICE = 'notify-svc';

function log(level, msg, fields = {}) {
  // One JSON object per line -> CloudWatch Logs (awslogs driver) and Logs Insights.
  process.stdout.write(
    `${JSON.stringify({ time: new Date().toISOString(), level, service: SERVICE, msg, ...fields })}\n`,
  );
}

function sendJson(res, status, body) {
  const payload = JSON.stringify(body);
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': Buffer.byteLength(payload),
    'x-content-type-options': 'nosniff',
    'cache-control': 'no-store',
  });
  res.end(payload);
}

// The ALB forwards /notify and /notify/* unchanged; the target-group health
// check calls /health on the task directly.
const routes = {
  '/health': () => [200, { status: 'ok', service: SERVICE }],
  '/notify/health': () => [200, { status: 'ok', service: SERVICE }],
  '/notify': () => [202, { status: 'accepted', service: SERVICE }],
};

function handler(req, res) {
  const started = process.hrtime.bigint();
  const requestId = req.headers['x-amzn-trace-id'] || randomUUID();
  const { pathname } = new URL(req.url, 'http://localhost');

  // Log exactly one line per request, after the response is sent.
  res.on('finish', () => {
    log('info', 'request', {
      method: req.method,
      path: pathname,
      status: res.statusCode,
      duration_ms: Number(process.hrtime.bigint() - started) / 1e6,
      request_id: requestId,
      user_agent: req.headers['user-agent'],
    });
  });

  const route = routes[pathname];
  if (!route) return sendJson(res, 404, { error: 'not found' });
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    res.setHeader('allow', 'GET, HEAD');
    return sendJson(res, 405, { error: 'method not allowed' });
  }
  const [status, body] = route(req);
  return sendJson(res, status, body);
}

function createServer() {
  const server = http.createServer(handler);
  // Keep idle connections open longer than the ALB idle timeout (60s) so the
  // ALB never reuses a socket the app has already closed (avoids sporadic 502s).
  server.keepAliveTimeout = 65_000;
  server.headersTimeout = 66_000;
  return server;
}

module.exports = { createServer, log };
