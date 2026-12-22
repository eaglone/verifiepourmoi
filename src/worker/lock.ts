/** Verrou d'exclusion : empêche deux synchronisations simultanées, y compris entre deux conteneurs. */
export interface LockProvider {
  /** Renvoie une fonction de libération, ou null si une autre synchronisation tient déjà le verrou. */
  tryAcquire(): Promise<(() => Promise<void>) | null>;
}

export const SYNC_LOCK_KEY = 7_302_026_001;

interface PoolLike {
  connect(): Promise<{ query(sql: string, values?: unknown[]): Promise<{ rows: Record<string, unknown>[] }>; release(): void }>;
}

/**
 * Verrou consultatif PostgreSQL attaché à une connexion dédiée : si le processus meurt, la connexion se ferme
 * et PostgreSQL libère le verrou, il ne reste donc jamais bloqué.
 */
export function pgAdvisoryLock(pool: PoolLike, key = SYNC_LOCK_KEY): LockProvider {
  return {
    async tryAcquire() {
      const client = await pool.connect();
      try {
        const result = await client.query('SELECT pg_try_advisory_lock($1) AS acquired', [key]);
        if (result.rows[0]?.acquired !== true) { client.release(); return null; }
      } catch (error) {
        client.release();
        throw error;
      }
      return async () => {
        try { await client.query('SELECT pg_advisory_unlock($1)', [key]); } finally { client.release(); }
      };
    },
  };
}
