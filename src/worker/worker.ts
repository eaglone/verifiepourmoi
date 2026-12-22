import { nextRun, previousRun } from './scheduler.js';
import { runSync, type SyncDeps, type SyncReport, type SyncTrigger } from './sync.js';

export interface WorkerOptions extends Omit<SyncDeps, 'trigger' | 'now'> {
  clock?: () => Date;
}

/**
 * ThreatIntelligenceWorker : synchronise les sources autorisées à 00h, 06h, 12h et 18h (Europe/Paris).
 * Un créneau manqué (conteneur arrêté) est rattrapé au démarrage. Une exécution en échec n'arrête jamais la boucle.
 */
export class ThreatIntelligenceWorker {
  private timer: NodeJS.Timeout | null = null;
  private stopped = false;
  private readonly clock: () => Date;

  constructor(private readonly options: WorkerOptions) {
    this.clock = options.clock ?? (() => new Date());
  }

  async runOnce(trigger: SyncTrigger): Promise<SyncReport> {
    const { clock: _clock, ...deps } = this.options;
    return runSync({ ...deps, trigger, now: this.clock() });
  }

  /** Vrai si aucune exécution (même verrouillée) n'a eu lieu depuis le dernier créneau. */
  async missedLastSlot(): Promise<boolean> {
    const since = previousRun(this.clock()).toISOString();
    const rows = (await this.options.db.query(
      'SELECT 1 FROM source_sync_history WHERE source_name IS NULL AND started_at >= $1 LIMIT 1', [since])).rows;
    return rows.length === 0;
  }

  async start(): Promise<void> {
    const log = this.options.log ?? (() => undefined);
    try {
      if (await this.missedLastSlot()) await this.safeRun('scheduled');
    } catch { log({ event: 'catch_up_failed' }); }
    this.schedule();
  }

  stop(): void {
    this.stopped = true;
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
  }

  private schedule(): void {
    if (this.stopped) return;
    const now = this.clock();
    const target = nextRun(now);
    this.options.log?.({ event: 'next_run', at: target.toISOString() });
    this.timer = setTimeout(() => { void this.safeRun('scheduled').finally(() => this.schedule()); }, Math.max(1, target.getTime() - now.getTime()));
  }

  private async safeRun(trigger: SyncTrigger): Promise<void> {
    try {
      const report = await this.runOnce(trigger);
      this.options.log?.({ event: 'sync_report', report });
    } catch {
      this.options.log?.({ event: 'sync_crashed' });
    }
  }
}
