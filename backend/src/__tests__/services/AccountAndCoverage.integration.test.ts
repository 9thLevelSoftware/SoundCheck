import express from 'express';
import request from 'supertest';
import Database from '../../config/database';
import accountRoutes from '../../routes/accountRoutes';
import { triggerManualSync } from '../../jobs/syncScheduler';
import { AppleTokenService } from '../../services/AppleTokenService';
import { BandMatcher } from '../../services/BandMatcher';
import { DataRetentionService } from '../../services/DataRetentionService';
import { EmailService } from '../../services/EmailService';
import { EventService } from '../../services/EventService';
import { SocialAuthService } from '../../services/SocialAuthService';
import { TicketmasterAdapter } from '../../services/TicketmasterAdapter';
import {
  EventCoverageService,
  resetCoverageMemory,
} from '../../services/eventsync/EventCoverageService';
import { EventSyncOrchestrator } from '../../services/eventsync/EventSyncOrchestrator';
import { SyncLogService } from '../../services/eventsync/SyncLogService';
import { AuthUtils } from '../../utils/auth';

jest.mock('../../jobs/syncScheduler', () => ({ triggerManualSync: jest.fn() }));

const describeIntegration = process.env.RUN_INTEGRATION_TESTS === 'true' ? describe : describe.skip;
const trigger = triggerManualSync as jest.Mock;

describeIntegration('account settings and event coverage on PostgreSQL', () => {
  const db = Database.getInstance();
  const tag = `acc${Date.now().toString(36)}`;
  const first = `Aa1!${tag}`;
  const second = `Bb2!${tag}`;
  const users: string[] = [];
  const regions: string[] = [];
  const app = express();
  app.use(express.json());
  app.use('/api/account', accountRoutes);
  app.use(
    // eslint-disable-next-line @typescript-eslint/no-unused-vars
    (err: any, _req: express.Request, res: express.Response, _next: express.NextFunction) => {
      res.status(err.statusCode ?? 500).json({ success: false, error: err.message });
    }
  );

  const addUser = async (name: string) => {
    const { rows } = await db.query(
      `INSERT INTO users (email, password_hash, username) VALUES ($1, $2, $3)
       RETURNING id, email, username`,
      [`${tag}${name}@example.com`, await AuthUtils.hashPassword(first), `${tag}${name}`]
    );
    users.push(rows[0].id);
    const { id, email, username } = rows[0];
    return {
      id,
      email,
      bearer: `Bearer ${AuthUtils.generateToken({ userId: id, email, username })}`,
    };
  };

  beforeEach(() => {
    trigger.mockReset();
    resetCoverageMemory();
  });

  afterAll(async () => {
    await db.query('DELETE FROM sync_regions WHERE id = ANY($1)', [regions]);
    await db.query(`DELETE FROM events WHERE external_id LIKE $1`, [`${tag}%`]);
    await db.query('DELETE FROM bands WHERE name LIKE $1', [`${tag}%`]);
    await db.query('DELETE FROM venues WHERE name LIKE $1', [`${tag}%`]);
    await db.query('DELETE FROM users WHERE id = ANY($1)', [users]);
  });

  it('changes a password, keeps this device and signs out the others', async () => {
    const user = await addUser('pw');
    const change = (currentPassword: string) =>
      request(app)
        .post('/api/account/password')
        .set('Authorization', user.bearer)
        .send({ currentPassword, newPassword: second });

    expect((await change('wrong')).status).toBe(400);
    // Tokens issued in the same second as the change stay valid by design.
    await new Promise((resolve) => setTimeout(resolve, 1100));
    const changed = await change(first);
    expect(changed.status).toBe(200);

    const get = (bearer: string) => request(app).get('/api/account').set('Authorization', bearer);
    expect((await get(user.bearer)).status).toBe(401);
    const account = await get(`Bearer ${changed.body.data.token}`);
    expect(account.status).toBe(200);
    expect(account.body.data).toMatchObject({ isAdmin: false, linkedProviders: [] });
  });

  it('moves an account to a new address only with the emailed code', async () => {
    const user = await addUser('mail');
    const taken = await addUser('taken');
    const configured = jest.spyOn(EmailService.prototype, 'isConfigured').mockReturnValue(true);
    const send = jest.spyOn(EmailService.prototype, 'sendEmailChangeCode').mockResolvedValue();
    const notice = jest.spyOn(EmailService.prototype, 'sendEmailChangedNotice').mockResolvedValue();
    const ask = (newEmail: string) =>
      request(app)
        .post('/api/account/email')
        .set('Authorization', user.bearer)
        .send({ newEmail, password: first });
    const confirm = (code: string) =>
      request(app)
        .post('/api/account/email/confirm')
        .set('Authorization', user.bearer)
        .send({ code });

    const other = await ask(taken.email);
    expect(send).not.toHaveBeenCalled();
    const fresh = await ask(`${tag}New@example.com`);
    expect(fresh.status).toBe(200);
    expect(fresh.body).toEqual(other.body);
    const [address, code] = send.mock.calls[0];
    expect(address).toBe(`${tag}new@example.com`);

    const wrong = code === '000000' ? '000001' : '000000';
    expect((await confirm(wrong)).status).toBe(400);
    const done = await confirm(code);
    expect(done.body.data).toEqual({ email: `${tag}new@example.com` });
    expect(notice).toHaveBeenCalledWith(user.email);
    expect((await confirm(code)).status).toBe(400);

    // Five wrong guesses use up a code, even if the sixth is right.
    await ask(`${tag}later@example.com`);
    const next = send.mock.calls[1][1];
    const bad = next === '000000' ? '000001' : '000000';
    for (let i = 0; i < 5; i++) expect((await confirm(bad)).status).toBe(400);
    expect((await confirm(next)).status).toBe(400);
    configured.mockRestore();
    send.mockRestore();
    notice.mockRestore();
  });

  it('links Apple, and revokes it on unlink and on deletion', async () => {
    const user = await addUser('apple');
    const rival = await addUser('rival');
    const apple = {
      isConfigured: () => true,
      exchangeCode: jest.fn().mockResolvedValue('apple-refresh'),
      revoke: jest.fn().mockResolvedValue(true),
    } as unknown as AppleTokenService & { revoke: jest.Mock };
    const social = new SocialAuthService(apple);
    const profile = { provider: 'apple' as const, providerId: `${tag}-sub`, email: '' };

    await social.linkToUser(user.id, profile, 'code');
    await expect(social.linkToUser(rival.id, profile)).rejects.toMatchObject({ statusCode: 409 });
    await expect(social.getLinkedProviders(user.id)).resolves.toEqual(['apple']);

    const refused = await request(app)
      .delete('/api/account/social/apple')
      .set('Authorization', user.bearer)
      .send({ password: 'wrong' });
    expect(refused.status).toBe(400);
    await social.unlink(user.id, 'apple');
    expect(apple.revoke).toHaveBeenCalledWith('apple-refresh');
    await expect(social.getLinkedProviders(user.id)).resolves.toEqual([]);

    await social.linkToUser(user.id, profile, 'code');
    apple.revoke.mockClear();
    await new DataRetentionService(apple).executeAccountDeletion(user.id);
    expect(apple.revoke).toHaveBeenCalledWith('apple-refresh');
  });

  it('imports shows for a new area and offers them nearby', async () => {
    const user = await addUser('fan');
    const savedKey = process.env.TICKETMASTER_API_KEY;
    process.env.TICKETMASTER_API_KEY = 'test';
    try {
      // Mid-Pacific, so no other data gets in the way
      const [lat, lon] = [-40.4, -140.3];
      const coverage = new EventCoverageService();
      await coverage.ensureCoverage(user.id, lat, lon);
      expect(trigger).toHaveBeenCalledTimes(1);
      const regionId = trigger.mock.calls[0][0];
      regions.push(regionId);
      const { rows } = await db.query('SELECT * FROM sync_regions WHERE id = $1', [regionId]);
      expect([Number(rows[0].latitude), Number(rows[0].longitude)]).toEqual([-40, -140]);

      // Same area again: nothing new, now or after the hourly check expires.
      await coverage.ensureCoverage(user.id, lat + 0.1, lon);
      expect(trigger).toHaveBeenCalledTimes(1);

      const date = new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 10);
      const adapter = new TicketmasterAdapter();
      const event = (suffix: string, code: string) =>
        adapter.normalizeEvent({
          id: `${tag}${suffix}`,
          name: `${tag} show ${suffix}`,
          url: 'https://tickets.example/1',
          dates: { start: { localDate: date, localTime: '20:00:00' }, status: { code } },
          _embedded: {
            venues: [
              {
                id: `${tag}v`,
                name: `${tag} Hall`,
                city: { name: 'Ocean' },
                country: { countryCode: 'US' },
                location: { latitude: String(lat), longitude: String(lon) },
              },
            ],
            attractions: [{ id: `${tag}b${suffix}`, name: `${tag} Band ${suffix}` }],
          },
        } as any)!;
      const orchestrator = new EventSyncOrchestrator(
        {
          isConfigured: () => true,
          fetchEventsForRegion: async () => ({
            events: [event('1', 'onsale'), event('2', 'canceled')],
            eventsFetched: 2,
          }),
        } as any,
        new SyncLogService(),
        new BandMatcher(),
        new EventService()
      );
      await expect(orchestrator.runSync(regionId)).resolves.toMatchObject({
        eventsCreated: 2,
        eventsSkipped: 0,
      });

      const nearby = await new EventService().getNearbyUpcoming(lat, lon, 50, 30, 20);
      expect(nearby.map((item) => item.eventName)).toEqual([`${tag} show 1`]);

      trigger.mockClear();
      resetCoverageMemory();
      await coverage.ensureCoverage(user.id, lat, lon);
      expect(trigger).not.toHaveBeenCalled();
      await expect(new SyncLogService().loadSyncRegions()).resolves.toEqual(
        expect.arrayContaining([expect.objectContaining({ id: regionId })])
      );
      await db.query(
        `UPDATE sync_regions SET last_requested_at = NOW() - INTERVAL '31 days' WHERE id = $1`,
        [regionId]
      );
      const active = await new SyncLogService().loadSyncRegions();
      expect(active.map((region) => region.id)).not.toContain(regionId);
    } finally {
      if (savedKey === undefined) delete process.env.TICKETMASTER_API_KEY;
      else process.env.TICKETMASTER_API_KEY = savedKey;
    }
  });
});
