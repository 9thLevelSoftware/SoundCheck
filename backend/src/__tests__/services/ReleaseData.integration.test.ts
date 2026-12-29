import { afterAll, beforeAll, describe, expect, it } from '@jest/globals';
import Database from '../../config/database';
import { BlockService } from '../../services/BlockService';
import { DataExportService } from '../../services/DataExportService';
import { DataRetentionService } from '../../services/DataRetentionService';
import { FeedService } from '../../services/FeedService';
import { upcomingEventSQL } from '../../utils/eventDates';

const describeIntegration = process.env.RUN_INTEGRATION_TESTS === 'true' ? describe : describe.skip;

/** Behaviour that only shows up against the real schema. */
describeIntegration('release data behaviour on PostgreSQL', () => {
  const db = Database.getInstance();
  const tag = `rel${Date.now().toString(36)}`;
  const users: string[] = [];
  let venueId: string;
  let bandId: string;
  let eventId: string;
  let checkinId: string;

  const addUser = async (name: string) => {
    const { rows } = await db.query(
      `INSERT INTO users (email, password_hash, username, first_name, last_name)
       VALUES ($1, 'x', $2, 'Rel', 'Test') RETURNING id`,
      [`${tag}${name}@example.com`, `${tag}${name}`]
    );
    users.push(rows[0].id);
    return rows[0].id as string;
  };

  beforeAll(async () => {
    const [author] = [await addUser('a'), await addUser('b')];
    const venue = await db.query(
      `INSERT INTO venues (name, city, venue_type, timezone)
       VALUES ($1, 'Los Angeles', 'club', 'America/Los_Angeles') RETURNING id`,
      [`${tag} venue`]
    );
    venueId = venue.rows[0].id;
    const band = await db.query(
      `INSERT INTO bands (name, genre) VALUES ($1, 'Punk, Ska') RETURNING id, genres`,
      [`${tag} band`]
    );
    bandId = band.rows[0].id;
    expect(band.rows[0].genres).toEqual(['Punk', 'Ska']);
    const event = await db.query(
      `INSERT INTO events (venue_id, event_date, event_name)
       VALUES ($1, venue_local_now('America/Los_Angeles', NULL)::date, $2)
       RETURNING id, event_date, source`,
      [venueId, `${tag} event`]
    );
    eventId = event.rows[0].id;
    expect(event.rows[0].source).toBe('user_created');
    const checkin = await db.query(
      `INSERT INTO checkins (user_id, event_id, venue_id, band_id, event_date, rating, review_text,
         image_urls, checkin_latitude, checkin_longitude)
       VALUES ($1, $2, $3, $4, $5, 0, 'loud', ARRAY['https://cdn.example.com/p.jpg'], 34, -118)
       RETURNING id`,
      [author, eventId, venueId, bandId, event.rows[0].event_date]
    );
    checkinId = checkin.rows[0].id;
    await db.query('INSERT INTO user_followers (follower_id, following_id) VALUES ($1, $2)', [
      users[1],
      users[0],
    ]);
  });

  afterAll(async () => {
    await db.query('DELETE FROM checkins WHERE id = $1', [checkinId]);
    await db.query('DELETE FROM events WHERE id = $1', [eventId]);
    await db.query('DELETE FROM bands WHERE id = $1', [bandId]);
    await db.query('DELETE FROM venues WHERE id = $1', [venueId]);
    await db.query('DELETE FROM users WHERE id = ANY($1)', [users]);
  });

  it('reads DATE columns as plain calendar dates', async () => {
    const { rows } = await db.query("SELECT DATE '2026-03-08' AS d");
    expect(rows[0].d).toBe('2026-03-08');
  });

  it('counts tonight at the venue as upcoming even when UTC has moved on', async () => {
    const { rows } = await db.query(
      `SELECT 1 FROM events e JOIN venues v ON v.id = e.venue_id
       WHERE e.id = $1 AND ${upcomingEventSQL()}`,
      [eventId]
    );
    expect(rows).toHaveLength(1);
  });

  it('falls back to longitude, then UTC, for an unknown timezone', async () => {
    const { rows } = await db.query(
      `SELECT venue_local_now('Not/AZone', -120) = (NOW() AT TIME ZONE 'UTC') - INTERVAL '8 hours' AS lon,
              venue_local_now(NULL, NULL) = (NOW() AT TIME ZONE 'UTC') AS utc,
              wilson_lower_bound(9, 3) <= 1 AS wilson`
    );
    expect(rows[0]).toEqual({ lon: true, utc: true, wilson: true });
  });

  it('drops an author from the feed as soon as the viewer blocks them', async () => {
    const feed = new FeedService();
    const seen = async () =>
      (await feed.getGlobalFeed(users[1], undefined, 50)).items.some((i) => i.id === checkinId);
    expect(await seen()).toBe(true);
    await new BlockService().blockUser(users[1], users[0]);
    expect(await seen()).toBe(false);
    await new BlockService().unblockUser(users[1], users[0]);
    expect(await seen()).toBe(true);
  });

  it('exports a check-in with its date, review and photos', async () => {
    const [checkin] = (await new DataExportService().exportUserData(users[0])).checkins;
    expect(JSON.stringify(checkin)).toContain('https://cdn.example.com/p.jpg');
    expect(JSON.stringify(checkin)).toContain('loud');
    expect(JSON.stringify(checkin)).toMatch(/"\d{4}-\d{2}-\d{2}"/);
  });

  it('clears photos, words and location when the account is deleted', async () => {
    const retention = new DataRetentionService();
    await retention.requestAccountDeletion(users[0]);
    await retention.executeAccountDeletion(users[0]);
    const { rows } = await db.query(
      `SELECT image_urls, review_text, checkin_latitude, checkin_longitude
       FROM checkins WHERE id = $1`,
      [checkinId]
    );
    expect(rows[0]).toEqual({
      image_urls: null,
      review_text: null,
      checkin_latitude: null,
      checkin_longitude: null,
    });
  });
});
