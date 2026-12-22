import { createHash } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { makePool } from './pool.js';

export interface Migration {
  name: string;
  sql: string;
}

interface Queryable {
  query(sql: string, values?: unknown[]): Promise<{ rows: Record<string, unknown>[] }>;
}

export async function applyMigrations(db: Queryable, migrations: Migration[]): Promise<void> {
  await db.query('BEGIN');
  try {
    await db.query('CREATE TABLE IF NOT EXISTS schema_migrations (name TEXT PRIMARY KEY, checksum TEXT NOT NULL, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())');
    for (const migration of migrations) {
      const checksum = createHash('sha256').update(migration.sql).digest('hex');
      const previous = await db.query('SELECT checksum FROM schema_migrations WHERE name = $1', [migration.name]);
      if (previous.rows.length > 0) {
        if (previous.rows[0]?.checksum !== checksum) throw new Error(`Migration changed: ${migration.name}`);
        continue;
      }
      await db.query(migration.sql);
      await db.query('INSERT INTO schema_migrations (name, checksum) VALUES ($1, $2)', [migration.name, checksum]);
    }
    await db.query('COMMIT');
  } catch (error) {
    await db.query('ROLLBACK');
    throw error;
  }
}

function readMigrations(): Migration[] {
  const directory = fileURLToPath(new URL('./migrations/', import.meta.url));
  return readdirSync(directory)
    .filter((name) => /^[0-9]{3}_[a-z0-9_]+[.]sql$/.test(name))
    .sort()
    .map((name) => ({ name, sql: readFileSync(`${directory}${name}`, 'utf8') }));
}

async function main(): Promise<void> {
  const pool = makePool(1);
  const client = await pool.connect();
  try {
    await applyMigrations(client, readMigrations());
  } finally {
    client.release();
    await pool.end();
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  await main();
}
