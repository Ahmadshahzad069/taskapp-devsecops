'use strict';

const fs = require('node:fs');

/**
 * Builds runtime configuration from environment variables.
 * Secrets (DB password) are injected at runtime by the host:
 *  - locally by Docker Compose (.env / defaults)
 *  - on AWS by the instance user-data, which reads the RDS-managed
 *    secret from AWS Secrets Manager. Nothing is hard-coded here.
 */
function loadConfig(env = process.env) {
  const sslEnabled = env.DB_SSL === 'true';
  let ssl = false;
  if (sslEnabled) {
    ssl = { rejectUnauthorized: true };
    if (env.DB_SSL_CA_FILE) {
      ssl.ca = fs.readFileSync(env.DB_SSL_CA_FILE, 'utf8');
    }
  }

  return {
    port: Number.parseInt(env.PORT || '3000', 10),
    version: env.APP_VERSION || 'dev',
    db: {
      host: env.DB_HOST || 'localhost',
      port: Number.parseInt(env.DB_PORT || '5432', 10),
      database: env.DB_NAME || 'taskapp',
      user: env.DB_USER || 'taskapp',
      password: env.DB_PASSWORD,
      ssl,
      max: Number.parseInt(env.DB_POOL_MAX || '10', 10),
      connectionTimeoutMillis: 5000,
      idleTimeoutMillis: 30000,
    },
  };
}

module.exports = { loadConfig };
