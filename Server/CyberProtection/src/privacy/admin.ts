import type { Database } from '../app.js';

/** Outils d'exploitation (CLI uniquement, aucune route HTTP). */
export async function listOpenRequests(db: Database) {
  return (await db.query(
    `SELECT id, request_type, status, received_at, due_at, indicator_type, indicator FROM privacy_requests
     WHERE closed_at IS NULL ORDER BY due_at ASC`)).rows;
}

export async function closeRequest(db: Database, id: string, status: 'completed' | 'refused'): Promise<boolean> {
  const result = await db.query(
    `UPDATE privacy_requests SET status = $2, closed_at = now() WHERE id = $1 AND closed_at IS NULL RETURNING id`, [id, status]);
  return result.rows.length === 1;
}

/**
 * Exécute un effacement ou une contestation portant sur un indicateur : supprime les signalements correspondants
 * et retire l'indicateur des listes publiées (statut « rejected », effacé définitivement après le délai de grâce).
 */
export async function eraseIndicator(db: Database, type: 'domain' | 'phone', indicator: string) {
  const reports = await db.query('DELETE FROM community_reports WHERE report_type = $1 AND normalized_indicator = $2 RETURNING id', [type, indicator]);
  const listed = type === 'domain'
    ? await db.query(`UPDATE threat_domains SET status = 'rejected' WHERE domain = $1 AND status <> 'rejected' RETURNING id`, [indicator])
    : await db.query(`UPDATE threat_phone_numbers SET verification_status = 'rejected' WHERE phone_number = $1 AND verification_status <> 'rejected' RETURNING id`, [indicator]);
  return { reportsDeleted: reports.rows.length, listingsRejected: listed.rows.length };
}
