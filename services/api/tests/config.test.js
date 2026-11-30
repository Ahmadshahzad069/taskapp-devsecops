'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { loadConfig } = require('../src/config');

describe('loadConfig', () => {
  test('uses safe defaults', () => {
    const config = loadConfig({});
    expect(config.port).toBe(3000);
    expect(config.version).toBe('dev');
    expect(config.db).toMatchObject({ host: 'localhost', port: 5432, ssl: false });
  });

  test('reads values from the environment', () => {
    const config = loadConfig({
      PORT: '4000',
      APP_VERSION: 'v1.0.7',
      DB_HOST: 'db.internal',
      DB_USER: 'app',
      DB_PASSWORD: 'from-secrets-manager',
    });
    expect(config.port).toBe(4000);
    expect(config.version).toBe('v1.0.7');
    expect(config.db).toMatchObject({ host: 'db.internal', user: 'app' });
  });

  test('enables verified TLS with a CA bundle', () => {
    const caFile = path.join(os.tmpdir(), `ca-${process.pid}.pem`);
    fs.writeFileSync(caFile, 'FAKE-CA');
    const config = loadConfig({ DB_SSL: 'true', DB_SSL_CA_FILE: caFile });
    expect(config.db.ssl).toEqual({ rejectUnauthorized: true, ca: 'FAKE-CA' });
    fs.unlinkSync(caFile);
  });

  test('enables verified TLS without a custom CA', () => {
    expect(loadConfig({ DB_SSL: 'true' }).db.ssl).toEqual({ rejectUnauthorized: true });
  });
});
