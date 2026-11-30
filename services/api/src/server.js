'use strict';

const { Pool } = require('pg');
const { loadConfig } = require('./config');
const { createApp } = require('./app');
const { createPgRepository } = require('./repository/pg');
const { logger } = require('./logger');

async function initWithRetry(repo, attempts = 10, delayMs = 3000) {
  for (let i = 1; i <= attempts; i += 1) {
    try {
      await repo.init();
      return;
    } catch (err) {
      logger.warn('database not ready, retrying', { attempt: i, error: err.message });
      if (i === attempts) throw err;
      await new Promise((resolve) => setTimeout(resolve, delayMs));
    }
  }
}

async function main() {
  const config = loadConfig();
  const pool = new Pool(config.db);
  pool.on('error', (err) => logger.error('idle database client error', { error: err.message }));

  const repo = createPgRepository(pool);
  await initWithRetry(repo);

  const app = createApp({ repo, version: config.version });
  const server = app.listen(config.port, () => {
    logger.info('api listening', { port: config.port, version: config.version });
  });

  // Graceful shutdown: the ALB deregistration delay plus SIGTERM from
  // Docker gives in-flight requests time to complete during rollouts.
  const shutdown = (signal) => {
    logger.info('shutting down', { signal });
    server.close(async () => {
      await repo.close();
      process.exit(0);
    });
    setTimeout(() => process.exit(1), 10000).unref();
  };
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));
}

main().catch((err) => {
  logger.error('fatal startup error', { error: err.message });
  process.exit(1);
});
