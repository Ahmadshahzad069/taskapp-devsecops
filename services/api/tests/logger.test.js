'use strict';

const { EventEmitter } = require('node:events');
const { logger, requestLogger } = require('../src/logger');

describe('logger', () => {
  let out;
  let err;

  beforeEach(() => {
    out = jest.spyOn(process.stdout, 'write').mockImplementation(() => true);
    err = jest.spyOn(process.stderr, 'write').mockImplementation(() => true);
  });

  afterEach(() => {
    jest.restoreAllMocks();
  });

  test('writes one JSON line per entry', () => {
    logger.info('hello', { a: 1 });
    const entry = JSON.parse(out.mock.calls[0][0]);
    expect(entry).toMatchObject({ level: 'info', service: 'api', message: 'hello', a: 1 });
  });

  test('errors go to stderr', () => {
    logger.error('boom');
    expect(err).toHaveBeenCalled();
    expect(out).not.toHaveBeenCalled();
  });

  test('warn goes to stdout', () => {
    logger.warn('careful');
    expect(JSON.parse(out.mock.calls[0][0]).level).toBe('warn');
  });

  test('requestLogger logs method, path, status and duration', () => {
    const res = new EventEmitter();
    res.statusCode = 201;
    const next = jest.fn();
    requestLogger({ method: 'POST', path: '/api/tasks' }, res, next);
    res.emit('finish');
    expect(next).toHaveBeenCalled();
    const entry = JSON.parse(out.mock.calls[0][0]);
    expect(entry).toMatchObject({ method: 'POST', path: '/api/tasks', status: 201 });
    expect(typeof entry.durationMs).toBe('number');
  });

  test('requestLogger skips health checks', () => {
    const res = new EventEmitter();
    requestLogger({ method: 'GET', path: '/api/health' }, res, () => {});
    res.emit('finish');
    expect(out).not.toHaveBeenCalled();
  });
});
