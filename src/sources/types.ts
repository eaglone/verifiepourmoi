import type { TransactionalDatabase } from '../db/tx.js';

/** Erreur attendue d'un connecteur : `code` est stocké dans l'historique, il ne contient jamais de secret ni d'URL. */
export class SyncError extends Error {
  constructor(readonly code: string) {
    super(code);
    this.name = 'SyncError';
  }
}

export interface SourceDefinition {
  name: string;
  sourceType: 'manual' | 'public_feed' | 'partner' | 'community';
  license: string;
  provenance: string;
  licenseValidated: boolean;
  redistributionAllowed: boolean;
  enabled: boolean;
  refreshIntervalHours: number;
}

export interface SourceState {
  name: string;
  etag: string | null;
  contentHash: string | null;
  lastSyncAt: Date | null;
}

export interface SyncContext {
  db: TransactionalDatabase;
  now: Date;
  fetchImpl: typeof fetch;
  source: SourceState;
}

export interface ConnectorResult {
  outcome: 'success' | 'unchanged';
  rowsRead: number;
  rowsRejected: number;
  rowsWritten: number;
  etag?: string | null;
  contentHash?: string | null;
  /** Motifs de rejet (comptes) pour le journal ; jamais de données ligne à ligne. */
  rejectedReasons?: Record<string, number>;
}

export interface SourceConnector {
  readonly definition: SourceDefinition;
  run(context: SyncContext): Promise<ConnectorResult>;
}
