'use strict';

const request = require('supertest');
const { createApp } = require('../src/app');
const { createMemoryRepository } = require('../src/repository/memory');

function setup() {
  const repo = createMemoryRepository();
  const app = createApp({ repo, version: 'v1.2.3', silent: true });
  return { repo, app };
}

describe('health endpoints', () => {
  test('GET /api/health returns ok and the version', async () => {
    const { app } = setup();
    const res = await request(app).get('/api/health');
    expect(res.status).toBe(200);
    expect(res.body).toMatchObject({ status: 'ok', service: 'api', version: 'v1.2.3' });
  });

  test('GET /api/ready returns 200 when the database is reachable', async () => {
    const { app } = setup();
    const res = await request(app).get('/api/ready');
    expect(res.status).toBe(200);
    expect(res.body.database).toBe('ok');
  });

  test('GET /api/ready returns 503 when the database is down', async () => {
    const { app, repo } = setup();
    repo.setHealthy(false);
    const res = await request(app).get('/api/ready');
    expect(res.status).toBe(503);
    expect(res.body.status).toBe('not_ready');
  });
});

describe('tasks CRUD', () => {
  test('creates, reads, updates and deletes a task', async () => {
    const { app } = setup();

    const created = await request(app).post('/api/tasks').send({ title: '  Write README  ' });
    expect(created.status).toBe(201);
    expect(created.body).toMatchObject({ id: 1, title: 'Write README', status: 'todo' });

    const list = await request(app).get('/api/tasks');
    expect(list.status).toBe(200);
    expect(list.body).toHaveLength(1);

    const one = await request(app).get('/api/tasks/1');
    expect(one.body.title).toBe('Write README');

    const updated = await request(app).patch('/api/tasks/1').send({ status: 'done' });
    expect(updated.status).toBe(200);
    expect(updated.body.status).toBe('done');

    const deleted = await request(app).delete('/api/tasks/1');
    expect(deleted.status).toBe(204);

    const missing = await request(app).get('/api/tasks/1');
    expect(missing.status).toBe(404);
  });

  test('lists newest tasks first', async () => {
    const { app } = setup();
    await request(app).post('/api/tasks').send({ title: 'first' });
    await request(app).post('/api/tasks').send({ title: 'second' });
    const res = await request(app).get('/api/tasks');
    expect(res.body.map((t) => t.title)).toEqual(['second', 'first']);
  });

  test.each([
    [{}, 'title must be a string'],
    [{ title: '' }, 'title must not be empty'],
    [{ title: 'x', status: 'unknown' }, 'status must be one of'],
  ])('rejects invalid body %j', async (body, message) => {
    const { app } = setup();
    const res = await request(app).post('/api/tasks').send(body);
    expect(res.status).toBe(400);
    expect(res.body.error).toContain(message);
  });

  test('rejects malformed JSON', async () => {
    const { app } = setup();
    const res = await request(app)
      .post('/api/tasks')
      .set('Content-Type', 'application/json')
      .send('{"title":');
    expect(res.status).toBe(400);
    expect(res.body.error).toBe('invalid JSON body');
  });

  test('returns 400 for a non-numeric id', async () => {
    const { app } = setup();
    const res = await request(app).get('/api/tasks/abc');
    expect(res.status).toBe(400);
  });

  test('returns 404 when updating or deleting a missing task', async () => {
    const { app } = setup();
    expect((await request(app).patch('/api/tasks/99').send({ status: 'done' })).status).toBe(404);
    expect((await request(app).delete('/api/tasks/99')).status).toBe(404);
  });

  test('returns 500 without leaking details when the repository throws', async () => {
    const { app, repo } = setup();
    repo.list = async () => {
      throw new Error('connection reset by peer');
    };
    const res = await request(app).get('/api/tasks');
    expect(res.status).toBe(500);
    expect(res.body).toEqual({ error: 'internal server error' });
  });

  test('unknown routes return 404 JSON', async () => {
    const { app } = setup();
    const res = await request(app).get('/api/nope');
    expect(res.status).toBe(404);
    expect(res.body.error).toBe('not found');
  });

  test('sets security headers and hides the framework', async () => {
    const { app } = setup();
    const res = await request(app).get('/api/health');
    expect(res.headers['x-powered-by']).toBeUndefined();
    expect(res.headers['x-content-type-options']).toBe('nosniff');
  });
});
