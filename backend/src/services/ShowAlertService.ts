import Database from '../config/database';
import { notFinishedEventSQL, upcomingEventSQL } from '../utils/eventDates';
import logger from '../utils/logger';
import { NotificationService } from './NotificationService';

/** Same reach as the app's nearby and trending lists. */
const NEARBY_MILES = 80;
const WISHLIST_ALERTS_PER_RUN = 3;

type AlertKind = 'reminder' | 'wishlist';

interface AlertRow {
  user_id: string;
  event_id: string;
  show_name: string;
  venue_name: string;
  show_date: string;
}

/**
 * Tells people about shows: a reminder on the day of a show they said they are
 * going to, and an alert when a wishlisted band plays near them.
 */
export class ShowAlertService {
  private db = Database.getInstance();

  constructor(private notifications = new NotificationService()) {}

  /** Runs hourly. Sends from 9am on the day of the show, on the venue's clock. */
  async sendReminders(): Promise<number> {
    const rows = await this.claim(
      'reminder',
      `SELECT r.user_id, r.event_id
       FROM event_rsvps r
       JOIN users u ON u.id = r.user_id AND u.is_active = true
       JOIN events e ON e.id = r.event_id
       JOIN venues v ON v.id = e.venue_id
       WHERE e.event_date BETWEEN CURRENT_DATE - 1 AND CURRENT_DATE + 1
         AND e.event_date = venue_local_now(v.timezone, v.longitude)::date
         AND EXTRACT(HOUR FROM venue_local_now(v.timezone, v.longitude)) >= 9
         AND ${notFinishedEventSQL()}
         AND e.is_cancelled = false
         -- Nobody needs reminding of a show they picked a moment ago
         AND r.created_at < CURRENT_TIMESTAMP - INTERVAL '3 hours'`
    );
    return this.send('reminder', rows, (row) => ({
      title: `Tonight: ${row.show_name}`,
      message: `${row.show_name} is playing ${row.venue_name} today.`,
    }));
  }

  /**
   * Runs daily. "Near" means near a venue the person checked in at or planned
   * to visit in the last year, because the server keeps no user locations.
   */
  async sendWishlistAlerts(): Promise<number> {
    const rows = await this.claim(
      'wishlist',
      `WITH places AS (
         SELECT c.user_id, c.venue_id FROM checkins c
         WHERE c.created_at > CURRENT_TIMESTAMP - INTERVAL '1 year'
           AND c.user_id IN (SELECT user_id FROM user_wishlist)
         UNION
         SELECT r.user_id, e.venue_id FROM event_rsvps r JOIN events e ON e.id = r.event_id
         WHERE r.created_at > CURRENT_TIMESTAMP - INTERVAL '1 year'
           AND r.user_id IN (SELECT user_id FROM user_wishlist)
       ),
       matches AS (
         SELECT DISTINCT w.user_id, e.id AS event_id, e.event_date
         FROM user_wishlist w
         JOIN users u ON u.id = w.user_id AND u.is_active = true
         JOIN event_lineup el ON el.band_id = w.band_id
         JOIN events e ON e.id = el.event_id
         JOIN venues v ON v.id = e.venue_id
         JOIN places p ON p.user_id = w.user_id
         JOIN venues pv ON pv.id = p.venue_id
         WHERE w.notify_when_nearby = true
           AND ${upcomingEventSQL()}
           AND e.is_cancelled = false
           AND 3959 * acos(LEAST(GREATEST(
                 cos(radians(pv.latitude)) * cos(radians(v.latitude)) *
                 cos(radians(v.longitude) - radians(pv.longitude)) +
                 sin(radians(pv.latitude)) * sin(radians(v.latitude)), -1), 1)) <= ${NEARBY_MILES}
           AND NOT EXISTS (
             SELECT 1 FROM event_rsvps r WHERE r.user_id = w.user_id AND r.event_id = e.id)
           AND NOT EXISTS (
             SELECT 1 FROM show_alerts s
             WHERE s.user_id = w.user_id AND s.event_id = e.id AND s.kind = 'wishlist')
       )
       SELECT user_id, event_id FROM (
         SELECT m.*, ROW_NUMBER() OVER (
           PARTITION BY m.user_id ORDER BY m.event_date, m.event_id) AS place
         FROM matches m
       ) ranked
       WHERE place <= ${WISHLIST_ALERTS_PER_RUN}`,
      // Name the band they wishlisted, who may not be the headliner
      `SELECT b.name FROM event_lineup el
       JOIN user_wishlist w ON w.band_id = el.band_id AND w.user_id = a.user_id
       JOIN bands b ON b.id = el.band_id
       WHERE el.event_id = a.event_id ORDER BY el.set_order LIMIT 1`
    );
    return this.send('wishlist', rows, (row) => ({
      title: `${row.show_name} is playing near you`,
      message: `${row.venue_name}, ${row.show_date}`,
    }));
  }

  /** Record the alerts first, so two servers can never send the same one. */
  private async claim(kind: AlertKind, due: string, showName?: string): Promise<AlertRow[]> {
    const headliner = `SELECT b.name FROM event_lineup el JOIN bands b ON b.id = el.band_id
       WHERE el.event_id = a.event_id ORDER BY el.is_headliner DESC, el.set_order LIMIT 1`;
    const result = await this.db.query(
      `WITH due AS (${due}),
       a AS (
         INSERT INTO show_alerts (user_id, event_id, kind)
         SELECT user_id, event_id, $1 FROM due
         ON CONFLICT DO NOTHING
         RETURNING user_id, event_id
       )
       SELECT a.user_id, a.event_id, v.name AS venue_name,
              to_char(e.event_date, 'FMMon FMDD') AS show_date,
              COALESCE((${showName ?? headliner}), e.event_name, 'Your show') AS show_name
       FROM a
       JOIN events e ON e.id = a.event_id
       JOIN venues v ON v.id = e.venue_id`,
      [kind]
    );
    return result.rows;
  }

  private async send(
    kind: AlertKind,
    rows: AlertRow[],
    text: (row: AlertRow) => { title: string; message: string }
  ): Promise<number> {
    let sent = 0;
    for (const row of rows) {
      try {
        await this.notifications.createNotification({
          userId: row.user_id,
          type: 'show_reminder',
          eventId: row.event_id,
          ...text(row),
        });
        sent++;
      } catch (error) {
        logger.error('Could not send a show alert', {
          kind,
          eventId: row.event_id,
          error: error instanceof Error ? error.message : String(error),
        });
        // Give it back, so the next run tries again
        await this.db.query(
          'DELETE FROM show_alerts WHERE user_id = $1 AND event_id = $2 AND kind = $3',
          [row.user_id, row.event_id, kind]
        );
      }
    }
    logger.info('Show alerts sent', { kind, sent, failed: rows.length - sent });
    return sent;
  }
}
