'use strict';

// Used by the Docker HEALTHCHECK: the distroless runtime image has no shell or curl.
const http = require('node:http');

const req = http.get(
  { host: '127.0.0.1', port: Number(process.env.PORT || 3000), path: '/health', timeout: 2000 },
  (res) => process.exit(res.statusCode === 200 ? 0 : 1),
);
req.on('error', () => process.exit(1));
req.on('timeout', () => {
  req.destroy();
  process.exit(1);
});
