/**
 * Sync Job Scheduler
 *
 * Registers BullMQ job schedulers for automatic event syncing:
 *   - 'scheduled-sync': Every 4 hours (main sync)
 *   - 'check-cancellations': Daily at 6 AM UTC (cancellation check)
 *   - 'show-reminders' (hourly) and 'wishlist-alerts' (daily): show notifications
 *
 * Calling registerSyncJobs() on every server start is safe: each schedule is
 * upserted under a fixed id, so it never creates duplicates.
 *
 * Also provides triggerManualSync() for on-demand testing.
 */

import { eventSyncQueue } from './queue';
import { QueueContracts } from './queueContracts';
import logger from '../utils/logger';

/**
 * Register the recurring sync jobs in the BullMQ queue.
 *
 * Safe to call on every server startup -- each
 * schedule is upserted under a fixed id, so no duplicates are created.
 */
export async function registerSyncJobs(): Promise<void> {
  if (!eventSyncQueue) {
    logger.warn('Event sync queue not available. Scheduled sync jobs are disabled.');
    return;
  }

  try {
    // Main sync: every 4 hours
    await eventSyncQueue.upsertJobScheduler(
      'scheduled-event-sync',
      { pattern: '0 */4 * * *', tz: 'UTC' },
      { name: QueueContracts.eventSync.jobs.scheduledSync }
    );

    // Cancellation check: daily at 6 AM UTC
    await eventSyncQueue.upsertJobScheduler(
      'daily-cancellation-check',
      { pattern: '0 6 * * *', tz: 'UTC' },
      { name: QueueContracts.eventSync.jobs.checkCancellations }
    );

    // Retention and expired-token cleanup: daily at 3 AM UTC
    await eventSyncQueue.upsertJobScheduler(
      'daily-retention-cleanup',
      { pattern: '0 3 * * *', tz: 'UTC' },
      { name: QueueContracts.eventSync.jobs.retentionCleanup }
    );

    // Reminders go out in the venue's morning, so check every hour
    await eventSyncQueue.upsertJobScheduler(
      'hourly-show-reminders',
      { pattern: '10 * * * *', tz: 'UTC' },
      { name: QueueContracts.eventSync.jobs.showReminders }
    );

    // Daytime across the Americas and evening in Europe
    await eventSyncQueue.upsertJobScheduler(
      'daily-wishlist-alerts',
      { pattern: '20 17 * * *', tz: 'UTC' },
      { name: QueueContracts.eventSync.jobs.wishlistAlerts }
    );

    logger.info(
      'Registered sync jobs: scheduled-sync (every 4h), check-cancellations (daily 6AM UTC), retention-cleanup (daily 3AM UTC), show-reminders (hourly), wishlist-alerts (daily 5:20PM UTC)'
    );
  } catch (err) {
    logger.error('Failed to register sync jobs', {
      error: (err as Error).message,
    });
    throw err;
  }
}

/**
 * Trigger a manual sync job (for testing or admin use).
 *
 * Optionally specify a regionId to sync a single region.
 * Returns the job ID for tracking.
 */
export async function triggerManualSync(regionId?: string): Promise<string | null> {
  if (!eventSyncQueue) {
    logger.warn('Event sync queue not available. Cannot trigger manual sync.');
    return null;
  }

  try {
    const job = await eventSyncQueue.add(
      QueueContracts.eventSync.jobs.regionSync,
      { regionId: regionId || null },
      {
        // No repeat -- one-off job
        priority: 1, // Higher priority than scheduled syncs
      }
    );

    logger.info('Manual sync triggered', { jobId: job.id, regionId });
    return job.id || null;
  } catch (err) {
    logger.error('Failed to trigger manual sync', {
      error: (err as Error).message,
    });
    return null;
  }
}
