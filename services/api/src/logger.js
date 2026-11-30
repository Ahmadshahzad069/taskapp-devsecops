'use strict';

/**
 * Minimal structured (JSON) logger. One JSON object per line is easy to
 * query with CloudWatch Logs Insights, e.g.:
 *   fields @timestamp, status, path, durationMs | filter status >= 500
 */
function log(level, message, fields = {}) {
  const entry = {
    time: new Date().toISOString(),
    level,
    service: 'api',
    message,
    ...fields,
  };
  const line = JSON.stringify(entry);
  if (level === 'error') {
    process.stderr.write(`${line}\n`);
  } else {
    process.stdout.write(`${line}\n`);
  }
}

const logger = {
  info: (message, fields) => log('info', message, fields),
  warn: (message, fields) => log('warn', message, fields),
  error: (message, fields) => log('error', message, fields),
};

function requestLogger(req, res, next) {
  const start = process.hrtime.bigint();
  res.on('finish', () => {
    // ALB health checks are very frequent; keep them out of the logs.
    if (req.path === '/api/health') return;
    const durationMs = Number(process.hrtime.bigint() - start) / 1e6;
    logger.info('request', {
      method: req.method,
      path: req.path,
      status: res.statusCode,
      durationMs: Math.round(durationMs * 100) / 100,
    });
  });
  next();
}

module.exports = { logger, requestLogger };
