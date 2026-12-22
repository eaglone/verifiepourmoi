/** Créneaux fixes du worker : 00h00, 06h00, 12h00 et 18h00, heure de Paris (heure d'été et d'hiver comprises). */
export const SCHEDULE_TIMEZONE = 'Europe/Paris';
export const SCHEDULE_HOURS = [0, 6, 12, 18] as const;

const formatter = new Intl.DateTimeFormat('en-GB', {
  timeZone: SCHEDULE_TIMEZONE, hourCycle: 'h23',
  year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit',
});

function wallClock(ms: number) {
  const parts: Record<string, number> = {};
  for (const part of formatter.formatToParts(new Date(ms))) if (part.type !== 'literal') parts[part.type] = Number(part.value);
  return { year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0, hour: parts.hour ?? 0, minute: parts.minute ?? 0, second: parts.second ?? 0 };
}

/** Décalage de Paris par rapport à UTC à cet instant, en millisecondes (3 600 000 l'hiver, 7 200 000 l'été). */
function offsetMs(ms: number): number {
  const w = wallClock(ms);
  return Date.UTC(w.year, w.month - 1, w.day, w.hour, w.minute, w.second) - Math.floor(ms / 1000) * 1000;
}

/** Instant UTC correspondant à l'heure murale de Paris. Sans ambiguïté pour 0, 6, 12 et 18 h (le changement d'heure a lieu à 2 h-3 h). */
function parisWallToUtc(year: number, month: number, day: number, hour: number): number {
  const naive = Date.UTC(year, month - 1, day, hour, 0, 0);
  const first = naive - offsetMs(naive);
  return naive - offsetMs(first);
}

/** Créneaux autour de `now` (de la veille à J+2), triés. */
export function slotsAround(now: Date): number[] {
  const today = wallClock(now.getTime());
  const slots: number[] = [];
  for (let dayOffset = -1; dayOffset <= 2; dayOffset++) {
    const day = new Date(Date.UTC(today.year, today.month - 1, today.day + dayOffset));
    for (const hour of SCHEDULE_HOURS) {
      slots.push(parisWallToUtc(day.getUTCFullYear(), day.getUTCMonth() + 1, day.getUTCDate(), hour));
    }
  }
  return slots.sort((a, b) => a - b);
}

/** Prochain créneau strictement après `now`. */
export function nextRun(now: Date): Date {
  const next = slotsAround(now).find(slot => slot > now.getTime());
  if (next === undefined) throw new Error('no_next_slot');
  return new Date(next);
}

/** Dernier créneau échu (à `now` inclus). */
export function previousRun(now: Date): Date {
  const previous = slotsAround(now).filter(slot => slot <= now.getTime()).pop();
  if (previous === undefined) throw new Error('no_previous_slot');
  return new Date(previous);
}
