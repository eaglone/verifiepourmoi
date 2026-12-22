export const phoneStatuses = ['unknown', 'reported', 'suspicious', 'verified_threat', 'disputed', 'expired'] as const;
export type PhoneStatus = (typeof phoneStatuses)[number];

/** Signalement utilisateur déjà filtré : ni rejeté ni écarté par la modération. */
export interface ReportSignal {
  installationHash: string;
  category: string;
  createdAt: Date;
}

/** Signal d'une source externe. `usable` n'est vrai que si la source est activée ET sa licence validée. */
export interface ExternalSignal {
  confidence: number;
  category: string | null;
  lastSeenAt: Date;
  expiresAt: Date;
  usable: boolean;
}

export interface ReputationInput {
  now: Date;
  reports: ReportSignal[];
  external: ExternalSignal[];
  /** Décision humaine : un modérateur a validé le numéro comme menace. */
  moderatorVerified: boolean;
  /** Numéro légitime connu (urgences, service public, titulaire ayant obtenu gain de cause). */
  isException: boolean;
  hasOpenDispute: boolean;
  /** Détection de campagne de faux signalements : gèle toute promotion automatique. */
  campaignSuspected: boolean;
  quarantined: boolean;
}

export interface ReputationResult {
  status: PhoneStatus;
  score: number;
  dominantCategory: string | null;
  independentReports: number;
  /** Toujours vrai : un numéro affiché peut être usurpé. */
  spoofingRisk: true;
  lastSeenAt: Date | null;
  expiresAt: Date | null;
}

const DAY = 86_400_000;
export const REPORT_HALF_LIFE_DAYS = 30;
export const REPORT_WINDOW_DAYS = 90;
export const AUTO_EXPIRY_DAYS = 90;
export const MODERATED_EXPIRY_DAYS = 180;

/** Seuils exportés pour que les tests et la documentation restent alignés avec le code. */
export const thresholds = {
  suspiciousIndependentReports: 3,
  suspiciousScore: 40,
  verifiedExternalConfidence: 80,
  verifiedIndependentReports: 3,
  moderatorBonus: 40,
} as const;

function clamp(value: number): number {
  return Math.max(0, Math.min(100, Math.round(value)));
}

/**
 * Calcule la réputation d'un numéro. Fonction pure : aucune E/S, horloge injectée.
 * Règles dures :
 *  - un seul signalement ne dépasse jamais `reported` ;
 *  - `verified_threat` exige une décision humaine, ou une source externe validée + plusieurs signalements indépendants ;
 *  - une exception, une contestation ouverte ou une expiration l'emportent sur tout score ;
 *  - une campagne suspectée ou une quarantaine plafonnent le statut à `reported` (sauf contestation, expiration, exception).
 */
export function computeReputation(input: ReputationInput): ReputationResult {
  const nowMs = input.now.getTime();
  const base = { spoofingRisk: true as const };

  if (input.isException) {
    return { ...base, status: 'unknown', score: 0, dominantCategory: null, independentReports: 0, lastSeenAt: null, expiresAt: null };
  }

  // Un signalement par installation : le plus récent de la fenêtre compte, les répétitions ne s'additionnent pas.
  const windowStart = nowMs - REPORT_WINDOW_DAYS * DAY;
  const latestByInstallation = new Map<string, ReportSignal>();
  for (const report of input.reports) {
    if (report.createdAt.getTime() < windowStart || report.createdAt.getTime() > nowMs) continue;
    const previous = latestByInstallation.get(report.installationHash);
    if (!previous || previous.createdAt < report.createdAt) latestByInstallation.set(report.installationHash, report);
  }
  const independent = [...latestByInstallation.values()];

  const categoryWeights = new Map<string, number>();
  let reportWeight = 0;
  for (const report of independent) {
    const ageDays = (nowMs - report.createdAt.getTime()) / DAY;
    const weight = Math.pow(0.5, ageDays / REPORT_HALF_LIFE_DAYS);
    reportWeight += weight;
    categoryWeights.set(report.category, (categoryWeights.get(report.category) ?? 0) + weight);
  }
  let dominantCategory: string | null = null;
  let dominantWeight = 0;
  for (const [category, weight] of [...categoryWeights.entries()].sort((a, b) => a[0].localeCompare(b[0]))) {
    if (weight > dominantWeight) { dominantCategory = category; dominantWeight = weight; }
  }
  const coherence = reportWeight > 0 ? dominantWeight / reportWeight : 0;
  const reportScore = Math.min(60, 20 * reportWeight * (0.5 + 0.5 * coherence));

  const usableExternal = input.external.filter(s => s.usable && s.expiresAt.getTime() > nowMs);
  const externalConfidence = usableExternal.reduce((max, s) => Math.max(max, s.confidence), 0);
  const externalScore = externalConfidence * 0.5;
  if (!dominantCategory) dominantCategory = usableExternal.find(s => s.category)?.category ?? null;

  const lastTimes = [
    ...independent.map(r => r.createdAt.getTime()),
    ...usableExternal.map(s => s.lastSeenAt.getTime()),
  ];
  const lastSeenAt = lastTimes.length > 0 ? new Date(Math.max(...lastTimes)) : input.moderatorVerified ? new Date(nowMs) : null;
  const expiryDays = input.moderatorVerified ? MODERATED_EXPIRY_DAYS : AUTO_EXPIRY_DAYS;
  const expiresAt = lastSeenAt ? new Date(lastSeenAt.getTime() + expiryDays * DAY) : null;

  const hasSignal = independent.length > 0 || usableExternal.length > 0 || input.moderatorVerified;
  let score = clamp(reportScore + externalScore + (input.moderatorVerified ? thresholds.moderatorBonus : 0));
  const common = { ...base, dominantCategory, independentReports: independent.length, lastSeenAt, expiresAt };

  if (input.hasOpenDispute) return { ...common, status: 'disputed', score };
  if (!hasSignal) return { ...common, status: 'unknown', score: 0 };
  if (expiresAt && expiresAt.getTime() <= nowMs) return { ...common, status: 'expired', score };

  const frozen = input.campaignSuspected || input.quarantined;
  let status: PhoneStatus = 'reported';
  if (!frozen || input.moderatorVerified) {
    const verifiedByEvidence = externalConfidence >= thresholds.verifiedExternalConfidence
      && independent.length >= thresholds.verifiedIndependentReports && !frozen;
    const suspicious = (independent.length >= thresholds.suspiciousIndependentReports && score >= thresholds.suspiciousScore)
      || (independent.length >= 2 && externalConfidence >= 60);
    if ((input.moderatorVerified && !input.quarantined) || verifiedByEvidence) {
      status = 'verified_threat';
      score = Math.max(score, 85);
    } else if (suspicious && !frozen) {
      status = 'suspicious';
    }
  }
  return { ...common, status, score };
}
