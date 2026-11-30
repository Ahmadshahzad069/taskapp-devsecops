'use strict';

const express = require('express');
const { validateNewTask, validateTaskUpdate, parseId } = require('./validation');
const { logger, requestLogger } = require('./logger');

/**
 * Creates the Express application. The repository is injected so the
 * same app can run against PostgreSQL (production) or memory (tests).
 */
function createApp({ repo, version = 'dev', silent = false }) {
  const app = express();
  const startedAt = Date.now();

  app.disable('x-powered-by');
  app.use(express.json({ limit: '10kb' }));
  if (!silent) app.use(requestLogger);

  app.use((req, res, next) => {
    res.set('X-Content-Type-Options', 'nosniff');
    res.set('Cache-Control', 'no-store');
    next();
  });

  // Liveness: used by the ALB target group health check. It must not
  // depend on the database, otherwise a DB blip would mark every
  // instance unhealthy and the ASG would start replacing them.
  app.get('/api/health', (req, res) => {
    res.json({
      status: 'ok',
      service: 'api',
      version,
      uptimeSeconds: Math.round((Date.now() - startedAt) / 1000),
    });
  });

  // Readiness: checks the database connection (used by the smoke test).
  app.get('/api/ready', async (req, res) => {
    try {
      await repo.ping();
      res.json({ status: 'ready', database: 'ok', version });
    } catch (err) {
      if (!silent) logger.error('readiness check failed', { error: err.message });
      res.status(503).json({ status: 'not_ready', database: 'unreachable', version });
    }
  });

  app.get('/api/tasks', async (req, res) => {
    res.json(await repo.list());
  });

  app.get('/api/tasks/:id', async (req, res) => {
    const task = await repo.get(parseId(req.params.id));
    if (!task) return res.status(404).json({ error: 'task not found' });
    return res.json(task);
  });

  app.post('/api/tasks', async (req, res) => {
    const task = await repo.create(validateNewTask(req.body));
    res.status(201).json(task);
  });

  app.patch('/api/tasks/:id', async (req, res) => {
    const id = parseId(req.params.id);
    const task = await repo.update(id, validateTaskUpdate(req.body));
    if (!task) return res.status(404).json({ error: 'task not found' });
    return res.json(task);
  });

  app.delete('/api/tasks/:id', async (req, res) => {
    const removed = await repo.remove(parseId(req.params.id));
    if (!removed) return res.status(404).json({ error: 'task not found' });
    return res.status(204).end();
  });

  app.use((req, res) => {
    res.status(404).json({ error: 'not found' });
  });

  // Express 5 forwards rejected promises from async handlers here.
  // eslint-disable-next-line no-unused-vars
  app.use((err, req, res, next) => {
    if (err.type === 'entity.parse.failed') {
      return res.status(400).json({ error: 'invalid JSON body' });
    }
    if (err.status && err.status < 500) {
      return res.status(err.status).json({ error: err.message });
    }
    if (!silent) logger.error('unhandled error', { error: err.message, path: req.path });
    return res.status(500).json({ error: 'internal server error' });
  });

  return app;
}

module.exports = { createApp };
