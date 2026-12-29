import Database from '../../config/database';
import { NotificationService } from '../../services/NotificationService';
import { ShowAlertService } from '../../services/ShowAlertService';

const describeIntegration = process.env.RUN_INTEGRATION_TESTS === 'true' ? describe : describe.skip;

describeIntegration('show alerts on PostgreSQL', () => {
  const db = Database.getInstance();
  const tag = `sal${Date.now().toString(36)}`;
  const insert = async (sql: string, params: unknown[]): Promise<string> =>
    (await db.query(`${sql} RETURNING id`, params)).rows[0].id;
  const addUser = (name: string) =>
    insert('INSERT INTO users (email, password_hash, username) VALUES ($1, $2, $3)', [
      `${tag}${name}@example.com`,
      'x',
      `${tag}${name}`,
    ]);
  const addVenue = (name: string, lat: number, lon: number, timezone: string) =>
    insert('INSERT INTO venues (name, latitude, longitude, timezone) VALUES ($1, $2, $3, $4)', [
      `${tag} ${name}`,
      lat,
      lon,
      timezone,
    ]);
  const addEvent = async (venue: string, band: string, days: number, zone: string) => {
    const id = await insert(
      `INSERT INTO events (venue_id, event_date) VALUES ($1, (NOW() AT TIME ZONE $3)::date + $2::int)`,
      [venue, days, zone]
    );
    await db.query('INSERT INTO event_lineup (event_id, band_id) VALUES ($1, $2)', [id, band]);
    return id;
  };
  const alertsFor = async (
    user: string
  ): Promise<{ event_id: string; type: string; title: string; message: string }[]> =>
    (
      await db.query(
        'SELECT event_id, type, title, message FROM notifications WHERE user_id = $1 ORDER BY created_at',
        [user]
      )
    ).rows;
  // Fixed-offset zones where it is now afternoon and early morning, whenever this runs
  const zoneAt = (hour: number) => {
    let offset = (((hour - new Date().getUTCHours()) % 24) + 24) % 24;
    if (offset > 12) offset -= 24;
    return `Etc/GMT${offset > 0 ? '-' : '+'}${Math.abs(offset)}`;
  };

  afterAll(async () => {
    await db.query('DELETE FROM users WHERE username LIKE $1', [`${tag}%`]);
    await db.query(
      'DELETE FROM events WHERE venue_id IN (SELECT id FROM venues WHERE name LIKE $1)',
      [`${tag}%`]
    );
    await db.query('DELETE FROM bands WHERE name LIKE $1', [`${tag}%`]);
    await db.query('DELETE FROM venues WHERE name LIKE $1', [`${tag}%`]);
  });

  it('reminds people once, on the day, in the morning at the venue', async () => {
    const user = await addUser('going');
    const band = await insert('INSERT INTO bands (name) VALUES ($1)', [`${tag} Band`]);
    const [day, night] = [zoneAt(14), zoneAt(4)];
    const open = await addVenue('Open', 40, -74, day);
    const early = await addVenue('Early', 40, -74, night);
    const today = await addEvent(open, band, 0, day);
    const others = [
      await addEvent(open, band, 1, day),
      await addEvent(early, band, 0, night),
      await addEvent(open, band, 0, day),
    ];
    await db.query('UPDATE events SET is_cancelled = true WHERE id = $1', [others[2]]);
    for (const event of [today, ...others]) {
      await db.query(
        `INSERT INTO event_rsvps (user_id, event_id, created_at) VALUES ($1, $2, NOW() - INTERVAL '1 day')`,
        [user, event]
      );
    }

    const service = new ShowAlertService();
    await Promise.all([service.sendReminders(), new ShowAlertService().sendReminders()]);
    await service.sendReminders();
    expect(await alertsFor(user)).toEqual([
      {
        event_id: today,
        type: 'show_reminder',
        title: `Tonight: ${tag} Band`,
        message: `${tag} Band is playing ${tag} Open today.`,
      },
    ]);
  });

  it('alerts for wishlisted bands near places the person goes', async () => {
    const user = await addUser('fan');
    const muted = await addUser('muted');
    const loved = await insert('INSERT INTO bands (name) VALUES ($1)', [`${tag} Loved`]);
    const other = await insert('INSERT INTO bands (name) VALUES ($1)', [`${tag} Other`]);
    const home = await addVenue('Home', 40.7, -74, 'UTC');
    const near = await addVenue('Near', 40.9, -74.2, 'UTC');
    const far = await addVenue('Far', 34, -118, 'UTC');
    for (const id of [user, muted]) {
      await db.query(
        'INSERT INTO checkins (user_id, venue_id, band_id, rating) VALUES ($1, $2, $3, 4)',
        [id, home, other]
      );
      await db.query(
        'INSERT INTO user_wishlist (user_id, band_id, notify_when_nearby) VALUES ($1, $2, $3)',
        [id, loved, id === user]
      );
    }
    const nearby: string[] = [];
    for (const days of [10, 11, 12, 13]) nearby.push(await addEvent(near, loved, days, 'UTC'));
    await addEvent(far, loved, 9, 'UTC');
    await addEvent(near, other, 9, 'UTC');

    const service = new ShowAlertService();
    await service.sendWishlistAlerts();
    const first = await alertsFor(user);
    expect(first.map((row) => row.event_id)).toHaveLength(3);
    expect(new Set(first.map((row) => row.event_id))).toEqual(new Set(nearby.slice(0, 3)));
    expect(first[0].title).toBe(`${tag} Loved is playing near you`);
    await service.sendWishlistAlerts();
    await service.sendWishlistAlerts();
    expect(await alertsFor(user)).toHaveLength(4);
    expect(await alertsFor(muted)).toEqual([]);
  });

  it('tries again after a failed notification', async () => {
    const user = await addUser('retry');
    const zone = zoneAt(14);
    const band = await insert('INSERT INTO bands (name) VALUES ($1)', [`${tag} Again`]);
    const event = await addEvent(await addVenue('Again', 40, -74, zone), band, 0, zone);
    await db.query(
      `INSERT INTO event_rsvps (user_id, event_id, created_at) VALUES ($1, $2, NOW() - INTERVAL '1 day')`,
      [user, event]
    );
    const broken = { createNotification: jest.fn().mockRejectedValue(new Error('down')) };
    await new ShowAlertService(broken as unknown as NotificationService).sendReminders();
    expect(await alertsFor(user)).toEqual([]);
    await new ShowAlertService().sendReminders();
    expect(await alertsFor(user)).toHaveLength(1);
  });
});
