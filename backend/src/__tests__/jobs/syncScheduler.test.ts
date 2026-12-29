import { describe, expect, it, jest } from '@jest/globals';

const upsert = jest.fn(async (..._args: unknown[]) => undefined);
jest.mock('../../jobs/queue', () => ({ eventSyncQueue: { upsertJobScheduler: upsert } }));

import { registerSyncJobs } from '../../jobs/syncScheduler';

describe('registerSyncJobs', () => {
  it('upserts each schedule under a fixed id, in UTC', async () => {
    await registerSyncJobs();
    expect(upsert.mock.calls).toEqual([
      ['scheduled-event-sync', { pattern: '0 */4 * * *', tz: 'UTC' }, { name: 'scheduled-sync' }],
      [
        'daily-cancellation-check',
        { pattern: '0 6 * * *', tz: 'UTC' },
        { name: 'check-cancellations' },
      ],
      [
        'daily-retention-cleanup',
        { pattern: '0 3 * * *', tz: 'UTC' },
        { name: 'retention-cleanup' },
      ],
      ['hourly-show-reminders', { pattern: '10 * * * *', tz: 'UTC' }, { name: 'show-reminders' }],
      ['daily-wishlist-alerts', { pattern: '20 17 * * *', tz: 'UTC' }, { name: 'wishlist-alerts' }],
    ]);
  });
});
