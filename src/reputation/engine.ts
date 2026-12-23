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
  /** Fiabilité de la source, 0–100 (défaut 50). Pondère le poids du signal. */
  reliability?: number;
  /** Sources qui se recopient partagent un groupe : un seul signal par groupe est retenu (pas de double comptage). */
  upstreamGroup?: string;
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
  /** Confiance dans l'évaluation (0–100), distincte du score de risque. */
  confidence: number;
  /** Sources indépendantes (groupes de filiation distincts ; la communauté compte pour une). */
  independentSources: number;
  /** Indice (non preuve) d'usurpation d'identité du numéro, d'après les signalements de victimes. */
  spoofingSuspected: boolean;
  lastSeenAt: Date | null;
  expiresAt: Date | null;
}

const DAY = 86_400_000;

/** Gravité par catégorie : un faux conseiller bancaire pèse plus qu'un démarchage abusif. 1 = poids plein. */
export const categorySeverity: Record<string, number> = {
  fake_bank_advisor: 1, phishing: 1, fraudulent_sms: 1, fake_parcel: 1, government_impersonation: 1, investment_scam: 1,
  fake_tech_support: 1, identity_theft: 1, other_suspicious: 0.8, automated_call: 0.7, commercial_solicitation: 0.6, silent_call: 0.6,
};
const severityOf = (category: string) => categorySeverity[category] ?? 0.8;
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
  const base = { spoofingRisk: true as const, confidence: 0, independentSources: 0, spoofingSuspected: false };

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
    const weight = Math.pow(0.5, ageDays / REPORT_HALF_LIFE_DAYS) * severityOf(report.category);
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

  // Une seule contribution par groupe de filiation (la plus forte) : des sources qui se recopient ne comptent qu'une fois.
  const byGroup = new Map<string, ExternalSignal>();
  let anonymous = 0;
  for (const s of input.external.filter(x => x.usable && x.expiresAt.getTime() > nowMs)) {
    const key = s.upstreamGroup ?? `own:${anonymous++}`;
    const effective = (x: ExternalSignal) => x.confidence * (x.reliability ?? 50) / 50;
    const current = byGroup.get(key);
    if (!current || effective(s) > effective(current)) byGroup.set(key, s);
  }
  // La fiabilité pondère la confiance de la source (50 = poids neutre, 100 = plein, plafonnée à 100).
  const usableExternal = [...byGroup.values()].map(s => ({ ...s, confidence: Math.min(100, Math.round(s.confidence * (s.reliability ?? 50) / 50)) }));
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
  const independentSources = usableExternal.length + (independent.length > 0 ? 1 : 0);
  const spoofingSuspected = independent.some(r => r.category === 'identity_theft');
  // Confiance : volume de signalements indépendants, pluralité de sources, concordance, fraîcheur, décision humaine ;
  // minorée par une contestation ouverte, une campagne suspectée ou une quarantaine. Jamais confondue avec le score.
  const recency = lastSeenAt ? Math.pow(0.5, Math.max(0, nowMs - lastSeenAt.getTime()) / DAY / 60) : 0;
  let confidenceRaw = Math.min(40, 12 * independent.length)
    + Math.min(25, 15 * Math.max(0, independentSources - 1))
    + (independentSources >= 1 && independent.length + usableExternal.length >= 2 ? Math.round(20 * coherence) : 0)
    + (input.moderatorVerified ? 20 : 0);
  confidenceRaw *= 0.5 + 0.5 * recency;
  if (input.hasOpenDispute) confidenceRaw *= 0.5;
  if (input.campaignSuspected || input.quarantined) confidenceRaw *= 0.6;
  const confidence = clamp(confidenceRaw);
  const common = { ...base, confidence, independentSources, spoofingSuspected, dominantCategory, independentReports: independent.length, lastSeenAt, expiresAt };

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
