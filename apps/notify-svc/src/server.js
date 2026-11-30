'use strict';

const { createServer, log } = require('./app');

const port = Number(process.env.PORT || 3000);
const server = createServer();

server.listen(port, '0.0.0.0', () => log('info', 'listening', { port }));

// ECS sends SIGTERM, waits stopTimeout, then SIGKILL. Stop accepting new
// connections and let in-flight requests finish.
function shutdown(signal) {
  log('info', 'shutting down', { signal });
  server.close(() => process.exit(0));
  server.closeIdleConnections();
  setTimeout(() => process.exit(1), 20_000).unref();
}
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
