import { describe, expect, it } from '@jest/globals';
import { venueClock } from '../../utils/eventDates';
import { AppError, fromPgError } from '../../utils/errors';

describe('venueClock', () => {
  const now = new Date('2026-07-02T03:30:00Z');

  it('uses the named timezone', () => {
    expect(venueClock('America/New_York', null, now)).toEqual({
      date: '2026-07-01',
      minutes: 1410,
    });
  });

  it.each([null, 'Not/AZone'])('estimates from the longitude when the zone is %s', (zone) => {
    expect(venueClock(zone, -120, now)).toEqual({ date: '2026-07-01', minutes: 1170 });
  });

  it('falls back to UTC', () => {
    expect(venueClock(null, null, now)).toEqual({ date: '2026-07-02', minutes: 210 });
  });
});

describe('fromPgError', () => {
  it.each([
    ['22P02', 400],
    ['22008', 400],
    ['23505', 409],
    ['23503', 404],
  ])('maps %s to %i without leaking the database message', (code, status) => {
    const error = fromPgError(Object.assign(new Error('relation "users"'), { code })) as AppError;
    expect(error.statusCode).toBe(status);
    expect(error.message).not.toContain('users');
  });

  it('leaves anything else alone', () => {
    const error = new Error('boom');
    expect(fromPgError(error)).toBe(error);
  });
});
