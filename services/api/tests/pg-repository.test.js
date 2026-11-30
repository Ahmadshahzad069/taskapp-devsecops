'use strict';

const { createPgRepository, SCHEMA_SQL } = require('../src/repository/pg');

function fakePool(result = { rows: [], rowCount: 0 }) {
  return {
    query: jest.fn().mockResolvedValue(result),
    end: jest.fn().mockResolvedValue(undefined),
  };
}

describe('PostgreSQL repository', () => {
  test('init creates the schema', async () => {
    const pool = fakePool();
    await createPgRepository(pool).init();
    expect(pool.query).toHaveBeenCalledWith(SCHEMA_SQL);
  });

  test('ping runs a trivial query', async () => {
    const pool = fakePool();
    await createPgRepository(pool).ping();
    expect(pool.query).toHaveBeenCalledWith('SELECT 1');
  });

  test('create uses parameterised SQL', async () => {
    const row = { id: 1, title: 't', status: 'todo' };
    const pool = fakePool({ rows: [row] });
    const created = await createPgRepository(pool).create({ title: 't', status: 'todo' });
    expect(created).toEqual(row);
    const [sql, params] = pool.query.mock.calls[0];
    expect(sql).toContain('VALUES ($1, $2)');
    expect(params).toEqual(['t', 'todo']);
  });

  test('get returns null when no row matches', async () => {
    const pool = fakePool({ rows: [] });
    expect(await createPgRepository(pool).get(5)).toBeNull();
    expect(pool.query.mock.calls[0][1]).toEqual([5]);
  });

  test('list returns all rows', async () => {
    const pool = fakePool({ rows: [{ id: 2 }, { id: 1 }] });
    expect(await createPgRepository(pool).list()).toHaveLength(2);
  });

  test('update passes nulls for fields that are not changing', async () => {
    const pool = fakePool({ rows: [{ id: 3, status: 'done' }] });
    const task = await createPgRepository(pool).update(3, { status: 'done' });
    expect(task.status).toBe('done');
    expect(pool.query.mock.calls[0][1]).toEqual([3, null, 'done']);
  });

  test('update returns null for a missing task', async () => {
    const pool = fakePool({ rows: [] });
    expect(await createPgRepository(pool).update(9, { title: 'x' })).toBeNull();
  });

  test('remove reports whether a row was deleted', async () => {
    expect(await createPgRepository(fakePool({ rowCount: 1 })).remove(1)).toBe(true);
    expect(await createPgRepository(fakePool({ rowCount: 0 })).remove(1)).toBe(false);
  });

  test('close ends the pool', async () => {
    const pool = fakePool();
    await createPgRepository(pool).close();
    expect(pool.end).toHaveBeenCalled();
  });
});
