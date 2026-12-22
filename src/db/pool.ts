import { Pool } from 'pg';

/** Connexion interne au réseau Docker ; aucun mot de passe n'est écrit dans les journaux. */
export function makePool(max = 10, statementTimeoutMs = 2_000): Pool {
  const { PGHOST, PGPORT, PGUSER, PGPASSWORD, PGDATABASE } = process.env;
  if (!PGHOST || !PGUSER || !PGPASSWORD || !PGDATABASE) {
    throw new Error('PGHOST, PGUSER, PGPASSWORD and PGDATABASE are required');
  }
  const port = Number(PGPORT ?? 5432);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid PGPORT');
  return new Pool({ host: PGHOST, port, user: PGUSER, password: PGPASSWORD, database: PGDATABASE, max, connectionTimeoutMillis: 2_000, statement_timeout: statementTimeoutMs });
}
