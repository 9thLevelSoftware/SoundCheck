/**
 * The band and venue lists: filters, sorting and paging as the app asks for them.
 */
import Database from '../../config/database';
import { BandService } from '../../services/BandService';
import { EventService } from '../../services/EventService';
import { VenueService } from '../../services/VenueService';

const describeIntegration = process.env.RUN_INTEGRATION_TESTS === 'true' ? describe : describe.skip;

describeIntegration('browse lists', () => {
  const db = Database.getInstance();
  const tag = `browse${Date.now()}`;
  const bands = new BandService();
  const venues = new VenueService();

  const names = (rows: { name: string }[]) => rows.map((row) => row.name.replace(`${tag} `, ''));

  beforeAll(async () => {
    for (const [name, genre, year, rating] of [
      ['A', 'Polka', 1990, 4],
      ['B', 'Zydeco', null, 5],
      ['C', 'Ska', 2010, 3],
      ['D', 'Polka', 2010, 3],
    ]) {
      await db.query(
        `INSERT INTO bands (name, genre, formed_year, average_rating) VALUES ($1, $2, $3, $4)`,
        [`${tag} ${name}`, genre, year, rating]
      );
    }
    for (const [name, type, capacity] of [
      ['Bar', 'bar', 100],
      ['Hall', 'concert_hall', 2000],
      ['Arena', 'arena', 20000],
      ['Unknown', 'club', null],
    ]) {
      await db.query(
        `INSERT INTO venues (name, city, country, venue_type, capacity)
         VALUES ($1, 'Testville', 'US', $2, $3)`,
        [`${tag} ${name}`, type, capacity]
      );
    }
  });

  afterAll(async () => {
    await db.query('DELETE FROM bands WHERE name LIKE $1', [`${tag} %`]);
    await db.query('DELETE FROM venues WHERE name LIKE $1', [`${tag} %`]);
  });

  it('sorts bands by the keys the app sends, unknown years last', async () => {
    const byRating = await bands.searchBands({ q: tag, sort: '-rating' });
    expect(names(byRating.bands).slice(0, 2)).toEqual(['B', 'A']);

    const newest = await bands.searchBands({ q: tag, sort: '-formedYear' });
    expect(names(newest.bands)[3]).toBe('B');

    const unknown = await bands.searchBands({ q: tag, sort: 'id; DROP TABLE bands' });
    expect(names(unknown.bands)).toEqual(['A', 'B', 'C', 'D']);
  });

  it('matches any of several genres', async () => {
    const result = await bands.searchBands({ q: tag, genre: 'polka,Ska' });
    expect(names(result.bands)).toEqual(['A', 'C', 'D']);
  });

  it('neither repeats nor skips equal rows from page to page', async () => {
    const seen: string[] = [];
    for (const page of [1, 2, 3, 4]) {
      const result = await bands.searchBands({ q: tag, sort: 'rating', page, limit: 1 });
      seen.push(...names(result.bands));
    }
    expect(seen.sort()).toEqual(['A', 'B', 'C', 'D']);
  });

  it('filters venues by several types and by capacity', async () => {
    const types = await venues.searchVenues({ q: tag, venueType: 'concert_hall,bar' });
    expect(names(types.venues)).toEqual(['Bar', 'Hall']);

    const sized = await venues.searchVenues({ q: tag, minCapacity: 500, maxCapacity: 5000 });
    expect(names(sized.venues)).toEqual(['Hall']);
  });

  it('lists the shows someone is going to, without past or cancelled ones', async () => {
    const user = await db.query(
      `INSERT INTO users (username, email, password_hash) VALUES ($1, $2, 'x') RETURNING id`,
      [tag, `${tag}@example.com`]
    );
    const userId = user.rows[0].id;
    try {
      for (const [name, days, cancelled] of [
        ['later', 9, false],
        ['sooner', 3, false],
        ['past', -5, false],
        ['cancelled', 4, true],
      ]) {
        await db.query(
          `WITH event AS (
             INSERT INTO events (venue_id, event_date, event_name, is_cancelled)
             SELECT id, CURRENT_DATE + $1::int, $2, $3 FROM venues WHERE name = $4
             RETURNING id
           )
           INSERT INTO event_rsvps (user_id, event_id) SELECT $5, id FROM event`,
          [days, name, cancelled, `${tag} Bar`, userId]
        );
      }
      const events = new EventService();
      const all = await events.getAttending(userId, 1, 20);
      expect(all.map((event) => event.eventName)).toEqual(['sooner', 'later']);
      const second = await events.getAttending(userId, 2, 1);
      expect(second.map((event) => event.eventName)).toEqual(['later']);
    } finally {
      await db.query('DELETE FROM users WHERE id = $1', [userId]);
    }
  });
});
