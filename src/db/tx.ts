import type { Database } from '../app.js';

/** Base de données pouvant ouvrir une transaction : `pg.Pool` (connect) ou PGlite (transaction, tests). */
export interface TransactionalDatabase extends Database {
  connect?: () => Promise<{ query: Database['query']; release: () => void }>;
  transaction?: <T>(callback: (tx: Database) => Promise<T>) => Promise<T>;
}

/** Tout-ou-rien : en cas d'erreur, aucune écriture n'est conservée (la dernière base valide reste intacte). */
export async function withTransaction<T>(db: TransactionalDatabase, work: (tx: Database) => Promise<T>): Promise<T> {
  if (typeof db.transaction === 'function') return db.transaction(work);
  if (typeof db.connect === 'function') {
    const client = await db.connect();
    try {
      await client.query('BEGIN');
      const result = await work(client);
      await client.query('COMMIT');
      return result;
    } catch (error) {
      try { await client.query('ROLLBACK'); } catch { /* la connexion est déjà perdue */ }
      throw error;
    } finally {
      client.release();
    }
  }
  throw new Error('transaction_unsupported');
}
