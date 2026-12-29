/**
 * Shared BullMQ queue and job names.
 *
 * Producers, schedulers, and workers must all import these values instead of
 * duplicating string literals. This keeps an otherwise runtime-only contract
 * visible to TypeScript and to the Phase 33 async-contract verifier.
 */
export const QueueContracts = {
  badgeEvaluation: {
    queueName: 'badge-eval',
    jobs: {
      evaluate: 'evaluate',
    },
  },
  eventSync: {
    // v2: BullMQ 6 refuses the recurring-job records that BullMQ 5 left in the
    // old 'event-sync' queue, so the schedules start clean under a new name.
    queueName: 'event-sync-v2',
    jobs: {
      scheduledSync: 'scheduled-sync',
      checkCancellations: 'check-cancellations',
      regionSync: 'region-sync',
      retentionCleanup: 'retention-cleanup',
      showReminders: 'show-reminders',
      wishlistAlerts: 'wishlist-alerts',
    },
  },
  imageModeration: {
    queueName: 'image-moderation',
    jobs: {
      scanImage: 'scan-image',
    },
  },
  notificationBatch: {
    queueName: 'notification-batch',
    jobs: {
      sendBatch: 'send-batch',
    },
  },
} as const;
