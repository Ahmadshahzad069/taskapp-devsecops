'use strict';

const SCHEMA_SQL = `
CREATE TABLE IF NOT EXISTS tasks (
  id          SERIAL PRIMARY KEY,
  title       VARCHAR(200) NOT NULL,
  status      VARCHAR(20)  NOT NULL DEFAULT 'todo',
  created_at  TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
  updated_at  TIMESTAMPTZ  NOT NULL DEFAULT NOW()
)`;

const COLUMNS = 'id, title, status, created_at AS "createdAt", updated_at AS "updatedAt"';

/**
 * PostgreSQL-backed task repository. Every query is parameterised
 * ($1, $2, ...) so user input is never concatenated into SQL.
 */
function createPgRepository(pool) {
  return {
    async init() {
      await pool.query(SCHEMA_SQL);
    },

    async ping() {
      await pool.query('SELECT 1');
    },

    async list() {
      const { rows } = await pool.query(`SELECT ${COLUMNS} FROM tasks ORDER BY id DESC LIMIT 500`);
      return rows;
    },

    async get(id) {
      const { rows } = await pool.query(`SELECT ${COLUMNS} FROM tasks WHERE id = $1`, [id]);
      return rows[0] || null;
    },

    async create({ title, status }) {
      const { rows } = await pool.query(
        `INSERT INTO tasks (title, status) VALUES ($1, $2) RETURNING ${COLUMNS}`,
        [title, status],
      );
      return rows[0];
    },

    async update(id, { title, status }) {
      const { rows } = await pool.query(
        `UPDATE tasks
            SET title = COALESCE($2, title),
                status = COALESCE($3, status),
                updated_at = NOW()
          WHERE id = $1
      RETURNING ${COLUMNS}`,
        [id, title ?? null, status ?? null],
      );
      return rows[0] || null;
    },

    async remove(id) {
      const { rowCount } = await pool.query('DELETE FROM tasks WHERE id = $1', [id]);
      return rowCount > 0;
    },

    async close() {
      await pool.end();
    },
  };
}

module.exports = { createPgRepository, SCHEMA_SQL };
