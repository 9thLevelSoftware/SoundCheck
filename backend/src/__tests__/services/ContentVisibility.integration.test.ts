import Database from '../../config/database';
import { BlockService } from '../../services/BlockService';
import { FeedService } from '../../services/FeedService';
import { CheckinToastService } from '../../services/checkin/CheckinToastService';

const describeIntegration = process.env.RUN_INTEGRATION_TESTS === 'true' ? describe : describe.skip;

describeIntegration('whose content a viewer can see on PostgreSQL', () => {
  const db = Database.getInstance();
  const tag = `vis${Date.now().toString(36)}`;
  const ids: Record<string, string> = {};

  beforeAll(async () => {
    const insert = async (sql: string, params: unknown[]) =>
      (await db.query(`${sql} RETURNING id`, params)).rows[0].id as string;
    for (const name of ['viewer', 'author', 'blocked', 'gone']) {
      ids[name] = await insert(
        'INSERT INTO users (email, password_hash, username) VALUES ($1, $2, $3)',
        [`${tag}${name}@example.com`, 'x', `${tag}${name}`]
      );
    }
    ids.venue = await insert('INSERT INTO venues (name) VALUES ($1)', [`${tag} venue`]);
    ids.band = await insert('INSERT INTO bands (name) VALUES ($1)', [`${tag} band`]);
    for (const name of ['author', 'gone']) {
      ids[`${name}Checkin`] = await insert(
        'INSERT INTO checkins (user_id, venue_id, band_id, rating) VALUES ($1, $2, $3, 4)',
        [ids[name], ids.venue, ids.band]
      );
    }
    for (const name of ['viewer', 'blocked', 'gone']) {
      await insert(
        'INSERT INTO checkin_comments (checkin_id, user_id, content) VALUES ($1, $2, $3)',
        [ids.authorCheckin, ids[name], name]
      );
      await insert('INSERT INTO toasts (checkin_id, user_id) VALUES ($1, $2)', [
        ids.authorCheckin,
        ids[name],
      ]);
    }
    await db.query('UPDATE users SET is_active = false WHERE id = $1', [ids.gone]);
    await new BlockService().blockUser(ids.viewer, ids.blocked);
  });

  afterAll(async () => {
    await db.query('DELETE FROM users WHERE username LIKE $1', [`${tag}%`]);
    await db.query('DELETE FROM bands WHERE name LIKE $1', [`${tag}%`]);
    await db.query('DELETE FROM venues WHERE name LIKE $1', [`${tag}%`]);
  });

  it('leaves deactivated accounts out of the feed', async () => {
    const feed = await new FeedService().getGlobalFeed(ids.viewer, undefined, 50);
    const shown = feed.items.map((item) => item.id);
    expect(shown).toContain(ids.authorCheckin);
    expect(shown).not.toContain(ids.goneCheckin);
  });

  it('leaves blocked and deactivated accounts out of comments and toasts', async () => {
    const service = new CheckinToastService();
    const comments = await service.getComments(ids.authorCheckin, ids.viewer);
    expect(comments.map((comment) => comment.content)).toEqual(['viewer']);
    const toasts = await service.getToasts(ids.authorCheckin, ids.viewer);
    expect(toasts.map((toast) => toast.userId)).toEqual([ids.viewer]);
  });
});
