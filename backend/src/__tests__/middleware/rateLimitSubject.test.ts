import { afterAll, beforeEach, describe, expect, it, jest } from '@jest/globals';
import express from 'express';
import request from 'supertest';

jest.mock('../../utils/redisRateLimiter', () => ({
  ...(jest.requireActual('../../utils/redisRateLimiter') as object),
  getRedis: jest.fn(() => null),
}));

import { rateLimit } from '../../middleware/auth';
import { createPerUserRateLimit, rateLimiter } from '../../middleware/perUserRateLimit';
import { AuthUtils } from '../../utils/auth';

const bearer = (userId: string) =>
  `Bearer ${AuthUtils.generateToken({ userId, email: `${userId}@example.com`, username: userId })}`;

describe('rate limit counters', () => {
  let app: express.Express;

  beforeEach(() => {
    app = express();
    app.get('/one', rateLimit(60_000, 1), (_req, res) => void res.json({}));
    app.get('/two', rateLimit(60_000, 1), (_req, res) => void res.json({}));
  });

  afterAll(() => rateLimiter.destroy());

  it('counts signed-in people behind one address separately', async () => {
    const get = (user: string) => request(app).get('/one').set('Authorization', bearer(user));
    expect((await get('ann')).status).toBe(200);
    expect((await get('bob')).status).toBe(200);
    expect((await get('ann')).status).toBe(429);
  });

  it('does not let a made-up token escape the address limit', async () => {
    const get = (token: string) => request(app).get('/one').set('Authorization', `Bearer ${token}`);
    expect((await get('forged-1')).status).toBe(200);
    expect((await get('forged-2')).status).toBe(429);
  });

  it('gives every limiter its own counter', async () => {
    expect((await request(app).get('/one')).status).toBe(200);
    expect((await request(app).get('/two')).status).toBe(200);

    app.get(
      '/three',
      createPerUserRateLimit({ maxRequests: 1, windowMs: 60_000 }),
      (_q, res) => void res.json({})
    );
    app.get(
      '/four',
      createPerUserRateLimit({ maxRequests: 1, windowMs: 60_000 }),
      (_q, res) => void res.json({})
    );
    expect((await request(app).get('/three')).status).toBe(200);
    expect((await request(app).get('/four')).status).toBe(200);
    expect((await request(app).get('/three')).status).toBe(429);
  });
});
