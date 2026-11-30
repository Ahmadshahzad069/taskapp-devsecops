'use strict';

/**
 * In-memory repository with the same interface as the PostgreSQL one.
 * Used by the unit tests so they run without a database.
 */
function createMemoryRepository() {
  let tasks = [];
  let nextId = 1;
  let healthy = true;

  return {
    async init() {},

    async ping() {
      if (!healthy) throw new Error('database unavailable');
    },

    async list() {
      return [...tasks].sort((a, b) => b.id - a.id);
    },

    async get(id) {
      return tasks.find((t) => t.id === id) || null;
    },

    async create({ title, status }) {
      const now = new Date().toISOString();
      const task = { id: nextId++, title, status, createdAt: now, updatedAt: now };
      tasks.push(task);
      return task;
    },

    async update(id, changes) {
      const task = tasks.find((t) => t.id === id);
      if (!task) return null;
      Object.assign(task, changes, { updatedAt: new Date().toISOString() });
      return task;
    },

    async remove(id) {
      const before = tasks.length;
      tasks = tasks.filter((t) => t.id !== id);
      return tasks.length < before;
    },

    async close() {},

    // test helper
    setHealthy(value) {
      healthy = value;
    },
  };
}

module.exports = { createMemoryRepository };
