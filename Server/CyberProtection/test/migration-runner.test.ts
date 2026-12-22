import assert from 'node:assert/strict';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { applyMigrations } from '../src/db/migrate.js';

test('migrations are repeatable and reject changed SQL', async () => {
  const db = new PGlite();
  try {
    await applyMigrations(db, [{ name: '001_init.sql', sql: 'CREATE TABLE probe (id INTEGER PRIMARY KEY)' }]);
    await applyMigrations(db, [{ name: '001_init.sql', sql: 'CREATE TABLE probe (id INTEGER PRIMARY KEY)' }]);
    const versions = await db.query('SELECT name FROM schema_migrations');
    assert.equal(versions.rows.length, 1);
    await assert.rejects(applyMigrations(db, [{ name: '001_init.sql', sql: 'CREATE TABLE probe (id BIGINT PRIMARY KEY)' }]));
  } finally {
    await db.close();
  }
});
