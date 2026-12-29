/**
 * events.event_date is the calendar date at the venue, not in UTC. These SQL
 * fragments compare it with the venue's own clock (venue_local_now(), migration
 * 066). The CURRENT_DATE bounds keep the event_date index usable: a venue's
 * date is never more than one day either side of the UTC date.
 *
 * Aliases are code constants, never request input.
 */
function venueNow(venue: string): string {
  return `venue_local_now(${venue}.timezone, ${venue}.longitude)`;
}

/** The event is today or later at the venue. */
export function upcomingEventSQL(event = 'e', venue = 'v'): string {
  return `(${event}.event_date > CURRENT_DATE
    OR (${event}.event_date >= CURRENT_DATE - 1
        AND ${event}.event_date >= ${venueNow(venue)}::date))`;
}

/** The event is on today at the venue, or was last night until 6am. */
export function currentEventSQL(event = 'e', venue = 'v'): string {
  return `(${event}.event_date BETWEEN CURRENT_DATE - 2 AND CURRENT_DATE + 1
    AND ${event}.event_date IN (
      ${venueNow(venue)}::date,
      (${venueNow(venue)} - INTERVAL '6 hours')::date
    ))`;
}

/** The show has not finished yet, going by the venue's clock. */
export function notFinishedEventSQL(event = 'e', venue = 'v'): string {
  return `${venueNow(venue)} < COALESCE(
      ${event}.event_date + ${event}.end_time + INTERVAL '1 hour'
        + CASE WHEN ${event}.end_time <= COALESCE(${event}.start_time, ${event}.doors_time, TIME '12:00')
            THEN INTERVAL '1 day' ELSE INTERVAL '0' END,
      ${event}.event_date + ${event}.start_time + INTERVAL '6 hours',
      ${event}.event_date + INTERVAL '1 day 6 hours'
    )`;
}

/** Date (YYYY-MM-DD) and minutes past midnight on the venue's clock. */
export function venueClock(
  timezone: string | null | undefined,
  longitude: number | null | undefined,
  now: Date = new Date()
): { date: string; minutes: number } {
  if (timezone) {
    try {
      const parts = Object.fromEntries(
        new Intl.DateTimeFormat('en-CA', {
          timeZone: timezone,
          hourCycle: 'h23',
          year: 'numeric',
          month: '2-digit',
          day: '2-digit',
          hour: '2-digit',
          minute: '2-digit',
        })
          .formatToParts(now)
          .map((part) => [part.type, part.value])
      );
      return {
        date: `${parts.year}-${parts.month}-${parts.day}`,
        minutes: Number(parts.hour) * 60 + Number(parts.minute),
      };
    } catch {
      // Unknown zone name: fall through to the longitude estimate.
    }
  }
  const offsetHours =
    typeof longitude === 'number' && Number.isFinite(longitude) ? Math.round(longitude / 15) : 0;
  const shifted = new Date(now.getTime() + offsetHours * 3_600_000);
  return {
    date: shifted.toISOString().substring(0, 10),
    minutes: shifted.getUTCHours() * 60 + shifted.getUTCMinutes(),
  };
}
