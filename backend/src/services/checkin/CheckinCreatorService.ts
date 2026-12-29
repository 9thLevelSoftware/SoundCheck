/**
 * CheckinCreatorService -- Check-in creation and deletion
 *
 * Extracted from CheckinService as part of v1-launch tech debt cleanup.
 * Handles:
 *   - createEventCheckin() -- event-first format (the only creation path)
 *   - deleteCheckin()
 *   - Location verification helpers
 *   - Time window validation
 */

import Database from '../../config/database';
import { PoolClient } from 'pg';
// VenueService and BandService imports removed — legacy createCheckin() path deleted
import { EventService } from '../EventService';
import { FeedService } from '../FeedService';
import { badgeEvalQueue } from '../../jobs/badgeQueue';
import { QueueContracts } from '../../jobs/queueContracts';
import { cache, CacheKeys, incrementCacheVersion } from '../../utils/cache';
import { getRedis } from '../../utils/redisRateLimiter';
import { notificationBatchService } from '../NotificationBatchService';
import { Checkin, CreateEventCheckinRequest, CreateManualCheckinRequest } from './types';
import logger from '../../utils/logger';
import { BadRequestError, clientStatusError } from '../../utils/errors';
import { venueClock } from '../../utils/eventDates';

// Venue type radius mapping for location verification
const VENUE_TYPE_RADIUS_KM: Record<string, number> = {
  stadium: 2.0,
  arena: 2.0,
  outdoor: 1.5,
  concert_hall: 0.5,
  theater: 0.5,
  club: 0.3,
  bar: 0.3,
};

const DEFAULT_VENUE_RADIUS_KM = 1.0;

function utcCalendarDay(ymd: string): number | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})/.exec(ymd);
  if (!match) return null;
  return Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3]));
}

/** Whole days from the event date to the local calendar date. */
function calendarDayOffset(eventDateStr: string, todayStr: string): number {
  const eventDay = utcCalendarDay(eventDateStr);
  const today = utcCalendarDay(todayStr);
  if (eventDay === null || today === null) return Number.NaN;
  return Math.round((today - eventDay) / 86_400_000);
}

// Listings often have no times; the last set still runs past midnight.
const UNTIMED_SHOW_CUTOFF_MINUTES = 3 * 60;

const FEED_INVALIDATION_CONCURRENCY = 10;

async function runWithConcurrency<T>(
  items: T[],
  concurrency: number,
  worker: (item: T) => Promise<void>
) {
  let nextIndex = 0;
  const workers = Array.from({ length: Math.min(concurrency, items.length) }, async () => {
    while (nextIndex < items.length) {
      const item = items[nextIndex++];
      await worker(item);
    }
  });

  await Promise.all(workers);
}

export class CheckinCreatorService {
  private db = Database.getInstance();
  private eventService = new EventService();
  private feedService = new FeedService();

  // Callback to get check-in by ID (injected by facade to avoid circular dependency)
  private getCheckinByIdFn: (checkinId: string, userId?: string) => Promise<Checkin>;

  constructor(getCheckinByIdFn: (checkinId: string, userId?: string) => Promise<Checkin>) {
    this.getCheckinByIdFn = getCheckinByIdFn;
  }

  // ============================================
  // Event-first check-in creation
  // ============================================

  /**
   * Create an event-first check-in.
   * Requires eventId. Performs location verification (non-blocking)
   * and time window validation (with venue timezone).
   * Enforces one check-in per user per event via unique constraint.
   */
  async createEventCheckin(data: CreateEventCheckinRequest): Promise<Checkin> {
    const { userId, eventId, locationLat, locationLon, comment, rating, vibeTagIds } = data;
    const client = await this.db.getClient();
    let released = false;

    try {
      await client.query('BEGIN');

      // Validate event exists and is not cancelled, get venue info
      const eventResult = await client.query(
        `SELECT e.*, v.latitude as venue_lat, v.longitude as venue_lon,
                v.venue_type, v.timezone, v.id as v_id
         FROM events e
         JOIN venues v ON e.venue_id = v.id
         WHERE e.id = $1 AND e.is_cancelled = FALSE`,
        [eventId]
      );

      if (eventResult.rows.length === 0) {
        throw clientStatusError(404, 'Event not found or cancelled');
      }

      const event = eventResult.rows[0];

      // Validate time window using venue timezone
      if (!this.isWithinTimeWindow(event)) {
        throw new BadRequestError('Check-in is only open around the time of the show');
      }

      // Non-blocking location verification
      const isVerified = this.verifyLocation(
        locationLat,
        locationLon,
        event.venue_lat ? parseFloat(event.venue_lat) : null,
        event.venue_lon ? parseFloat(event.venue_lon) : null,
        event.venue_type
      );

      // Get headliner band_id from event_lineup for backward compat
      const headlinerResult = await client.query(
        `SELECT band_id FROM event_lineup
         WHERE event_id = $1
         ORDER BY is_headliner DESC, set_order ASC
         LIMIT 1`,
        [eventId]
      );
      const headlinerBandId =
        headlinerResult.rows.length > 0 ? headlinerResult.rows[0].band_id : null;

      // INSERT the check-in
      const insertQuery = `
        INSERT INTO checkins (
          user_id, event_id, venue_id, band_id,
          is_verified, review_text, checkin_latitude, checkin_longitude,
          event_date, rating
        )
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
        RETURNING *
      `;

      let result;
      try {
        result = await client.query(insertQuery, [
          userId,
          eventId,
          event.venue_id,
          headlinerBandId,
          isVerified,
          comment || null,
          locationLat ?? null,
          locationLon ?? null,
          event.event_date,
          rating ?? 0,
        ]);
      } catch (error: any) {
        // Catch unique constraint violation for user+event
        if (error.code === '23505' && error.constraint && error.constraint.includes('user_event')) {
          throw clientStatusError(409, 'You have already checked in to this event');
        }
        throw error;
      }

      const checkinId = result.rows[0].id;

      // Add vibe tags if provided
      if (vibeTagIds && vibeTagIds.length > 0) {
        await this.addVibeTagsToCheckin(checkinId, vibeTagIds, client);
      }

      await client.query('COMMIT');
      // Everything below uses the pool. Holding this client meanwhile would let
      // a burst of check-ins deadlock on an exhausted pool.
      released = true;
      client.release();

      // Promote user-created events if organic verification threshold met
      // Fire-and-forget: outside transaction
      try {
        await this.eventService.promoteIfVerified(eventId);
      } catch (err) {
        logger.debug('Warning: could not check organic verification', {
          error: err instanceof Error ? err.message : String(err),
        });
      }

      // Enqueue async badge evaluation (30-second delay for anti-farming)
      if (badgeEvalQueue) {
        try {
          await badgeEvalQueue.add(
            QueueContracts.badgeEvaluation.jobs.evaluate,
            { userId, checkinId },
            {
              delay: 30000,
              jobId: `badge-eval-${userId}-${checkinId}`,
            }
          );
        } catch (err) {
          logger.debug('Warning: failed to enqueue badge evaluation', {
            error: err instanceof Error ? err.message : String(err),
          });
          // Non-fatal -- check-in succeeds even if badge queue fails
        }
      }

      // PERF-013: Query follower IDs once and pass to both cache invalidation
      // and Pub/Sub notification, avoiding a duplicate followers query.
      const followerIdsPromise = this.db
        .query('SELECT follower_id FROM user_followers WHERE following_id = $1', [userId])
        .then((r) => r.rows.map((row: any) => row.follower_id as string))
        .catch((err) => {
          logger.debug('Warning: follower query failed', {
            error: err instanceof Error ? err.message : String(err),
          });
          return [] as string[];
        });

      // Fire-and-forget: invalidate feed caches for followers and event
      followerIdsPromise
        .then((followerIds) => this.invalidateFeedCachesForCheckin(userId, eventId, followerIds))
        .catch((err) =>
          logger.debug('Warning: feed cache invalidation failed', {
            error: err instanceof Error ? err.message : String(err),
          })
        );

      // Fire-and-forget: invalidate concert cred stats cache
      cache.del(`stats:concert-cred:${userId}`).catch((err) =>
        logger.debug('Warning: stats cache invalidation failed', {
          error: err instanceof Error ? err.message : String(err),
        })
      );

      // Fire-and-forget: invalidate recommendation cache (new check-in changes genre affinity + excludes event)
      incrementCacheVersion(CacheKeys.recommendations(userId)).catch((err) =>
        logger.debug('Warning: recommendations cache invalidation failed', {
          error: err instanceof Error ? err.message : String(err),
        })
      );

      // Fire-and-forget: publish to Redis Pub/Sub for WebSocket fan-out
      // and enqueue batched push notifications for followers
      followerIdsPromise
        .then((followerIds) =>
          this.publishCheckinAndNotify(
            checkinId,
            userId,
            eventId,
            event.event_name || '',
            event.venue_id,
            result.rows[0].created_at,
            followerIds
          )
        )
        .catch((err) =>
          logger.debug('Warning: Pub/Sub publish or notification enqueue failed', {
            error: err instanceof Error ? err.message : String(err),
          })
        );

      // Return full check-in with details
      return this.getCheckinByIdFn(checkinId, userId);
    } catch (error) {
      if (!released) await client.query('ROLLBACK').catch(() => undefined);
      logger.error('Create event check-in error', {
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : undefined,
      });
      throw error;
    } finally {
      if (!released) client.release();
    }
  }

  // ============================================
  // Manual check-in creation (band + venue fallback)
  // ============================================

  /**
   * Create a manual check-in when no event is available.
   * Fallback for users at shows not in the Ticketmaster pipeline.
   * Skips event lookup and time window validation.
   * Enforces one check-in per user per band+venue per day via application logic.
   */
  async createManualCheckin(data: CreateManualCheckinRequest): Promise<Checkin> {
    try {
      const { userId, bandId, venueId, rating, locationLat, locationLon, comment, vibeTagIds } =
        data;

      // Validate band and venue exist
      const [bandResult, venueResult] = await Promise.all([
        this.db.query('SELECT id, name FROM bands WHERE id = $1', [bandId]),
        this.db.query(
          'SELECT id, name, latitude, longitude, venue_type FROM venues WHERE id = $1',
          [venueId]
        ),
      ]);

      if (bandResult.rows.length === 0) {
        throw clientStatusError(404, 'Band not found');
      }

      if (venueResult.rows.length === 0) {
        throw clientStatusError(404, 'Venue not found');
      }

      const venue = venueResult.rows[0];
      const band = bandResult.rows[0];

      // Non-blocking location verification
      const isVerified = this.verifyLocation(
        locationLat,
        locationLon,
        venue.latitude ? parseFloat(venue.latitude) : null,
        venue.longitude ? parseFloat(venue.longitude) : null,
        venue.venue_type
      );

      // INSERT the check-in (no event_id)
      const insertQuery = `
        INSERT INTO checkins (
          user_id, venue_id, band_id,
          is_verified, review_text, rating,
          checkin_latitude, checkin_longitude
        )
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
        RETURNING *
      `;

      let result;
      try {
        result = await this.db.query(insertQuery, [
          userId,
          venueId,
          bandId,
          isVerified,
          comment || null,
          rating ?? 0,
          locationLat ?? null,
          locationLon ?? null,
        ]);
      } catch (error: any) {
        if (error.code === '23505') {
          throw clientStatusError(
            409,
            'You have already checked in to this band at this venue today'
          );
        }
        throw error;
      }

      const checkinId = result.rows[0].id;

      // Add vibe tags if provided
      if (vibeTagIds && vibeTagIds.length > 0) {
        await this.addVibeTagsToCheckin(checkinId, vibeTagIds);
      }

      // Enqueue async badge evaluation (30-second delay for anti-farming)
      if (badgeEvalQueue) {
        try {
          await badgeEvalQueue.add(
            QueueContracts.badgeEvaluation.jobs.evaluate,
            { userId, checkinId },
            {
              delay: 30000,
              jobId: `badge-eval-${userId}-${checkinId}`,
            }
          );
        } catch (err) {
          logger.debug('Warning: failed to enqueue badge evaluation', {
            error: err instanceof Error ? err.message : String(err),
          });
        }
      }

      // Fire-and-forget: follower queries, cache invalidation, notifications
      const followerIdsPromise = this.db
        .query('SELECT follower_id FROM user_followers WHERE following_id = $1', [userId])
        .then((r) => r.rows.map((row: any) => row.follower_id as string))
        .catch((err) => {
          logger.debug('Warning: follower query failed', {
            error: err instanceof Error ? err.message : String(err),
          });
          return [] as string[];
        });

      followerIdsPromise
        .then((followerIds) => this.invalidateFeedCachesForCheckin(userId, null, followerIds))
        .catch((err) =>
          logger.debug('Warning: feed cache invalidation failed', {
            error: err instanceof Error ? err.message : String(err),
          })
        );

      cache.del(`stats:concert-cred:${userId}`).catch((err) =>
        logger.debug('Warning: stats cache invalidation failed', {
          error: err instanceof Error ? err.message : String(err),
        })
      );

      incrementCacheVersion(CacheKeys.recommendations(userId)).catch((err) =>
        logger.debug('Warning: recommendations cache invalidation failed', {
          error: err instanceof Error ? err.message : String(err),
        })
      );

      // Pub/Sub + push notifications
      followerIdsPromise
        .then((followerIds) =>
          this.publishCheckinAndNotify(
            checkinId,
            userId,
            null, // no eventId
            band.name, // stands in for the event name in notifications
            venueId,
            result.rows[0].created_at,
            followerIds
          )
        )
        .catch((err) =>
          logger.debug('Warning: Pub/Sub publish or notification enqueue failed', {
            error: err instanceof Error ? err.message : String(err),
          })
        );

      return this.getCheckinByIdFn(checkinId, userId);
    } catch (error) {
      logger.error('Create manual check-in error', {
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : undefined,
      });
      throw error;
    }
  }

  // ============================================
  // Delete check-in
  // ============================================

  /**
   * Delete a check-in
   */
  async deleteCheckin(userId: string, checkinId: string): Promise<void> {
    const client = await this.db.getClient();
    let venueId: string | null;
    let bandIds: string[];
    let committed = false;
    try {
      await client.query('BEGIN');

      const bandRatingsResult = await client.query(
        'SELECT DISTINCT band_id FROM checkin_band_ratings WHERE checkin_id = $1',
        [checkinId]
      );
      bandIds = bandRatingsResult.rows.map((r: any) => r.band_id);

      const del = await client.query(
        'DELETE FROM checkins WHERE id = $1 AND user_id = $2 RETURNING venue_id, event_id',
        [checkinId, userId]
      );

      if (del.rowCount === 0) {
        const exists = await client.query('SELECT user_id FROM checkins WHERE id = $1', [
          checkinId,
        ]);
        if (exists.rows.length === 0) {
          throw clientStatusError(404, 'Check-in not found');
        }
        throw clientStatusError(403, 'Unauthorized to delete this check-in');
      }

      venueId = del.rows[0].venue_id ?? null;
      const eventId: string | null = del.rows[0].event_id ?? null;
      await client.query('COMMIT');
      committed = true;

      // Fire-and-forget: a deleted check-in must leave cached feeds too
      this.db
        .query('SELECT follower_id FROM user_followers WHERE following_id = $1', [userId])
        .then((r) =>
          this.invalidateFeedCachesForCheckin(
            userId,
            eventId,
            r.rows.map((row: any) => row.follower_id as string)
          )
        )
        .catch((err) =>
          logger.debug('Warning: feed cache invalidation failed', {
            error: err instanceof Error ? err.message : String(err),
          })
        );

      // Fire-and-forget: invalidate concert cred stats cache
      cache.del(`stats:concert-cred:${userId}`).catch((err) =>
        logger.debug('Warning: stats cache invalidation failed', {
          error: err instanceof Error ? err.message : String(err),
        })
      );

      // Fire-and-forget: invalidate recommendation cache (deleted check-in changes genre affinity)
      incrementCacheVersion(CacheKeys.recommendations(userId)).catch((err) =>
        logger.debug('Warning: recommendations cache invalidation failed', {
          error: err instanceof Error ? err.message : String(err),
        })
      );

      // Fire-and-forget: invalidate band aggregate caches
      for (const bandId of bandIds) {
        cache.del(CacheKeys.bandAggregate(bandId)).catch((err) =>
          logger.debug('Warning: band aggregate cache invalidation failed', {
            error: err instanceof Error ? err.message : String(err),
          })
        );
      }

      // Fire-and-forget: invalidate venue aggregate cache
      if (venueId) {
        cache.del(CacheKeys.venueAggregate(venueId)).catch((err) =>
          logger.debug('Warning: venue aggregate cache invalidation failed', {
            error: err instanceof Error ? err.message : String(err),
          })
        );
      }
    } catch (error) {
      if (!committed) await client.query('ROLLBACK').catch(() => undefined);
      logger.error('Delete check-in error', {
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : undefined,
      });
      throw error;
    } finally {
      client.release();
    }
  }

  // ============================================
  // Location verification (non-blocking helper)
  // ============================================

  /**
   * Verify user is near the venue using Haversine formula.
   * Returns boolean. Never throws -- non-blocking.
   * Radius varies by venue type (stadiums get larger radius).
   */
  private verifyLocation(
    userLat: number | undefined | null,
    userLon: number | undefined | null,
    venueLat: number | null,
    venueLon: number | null,
    venueType: string | null
  ): boolean {
    // If user didn't share location, can't verify
    if (userLat === null || userLat === undefined || userLon === null || userLon === undefined)
      return false;
    // If venue has no coordinates, can't verify
    if (venueLat === null || venueLon === null) return false;

    const radiusKm = venueType
      ? VENUE_TYPE_RADIUS_KM[venueType] || DEFAULT_VENUE_RADIUS_KM
      : DEFAULT_VENUE_RADIUS_KM;

    const distanceKm = this.haversineDistance(userLat, userLon, venueLat, venueLon);
    return distanceKm <= radiusKm;
  }

  /**
   * Haversine distance in kilometers between two lat/lon points.
   * Same formula used by VenueService.getVenuesNear().
   */
  private haversineDistance(lat1: number, lon1: number, lat2: number, lon2: number): number {
    const toRad = (deg: number) => (deg * Math.PI) / 180;
    const R = 6371; // Earth radius in km
    const dLat = toRad(lat2 - lat1);
    const dLon = toRad(lon2 - lon1);
    const a =
      Math.sin(dLat / 2) * Math.sin(dLat / 2) +
      Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
    const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
    return R * c;
  }

  // ============================================
  // Time window validation
  // ============================================

  /**
   * Check if current time is within the event's check-in window.
   * Uses the venue's clock: its timezone, or an estimate from its longitude.
   *
   * Window logic:
   *   start: doors_time or (start_time - 2h) or 16:00 (default)
   *   end: (end_time + 1h buffer) or (start_time + 6h), which may fall after midnight
   *
   * If no times at all: all day on event_date, until 3am the next morning.
   */
  private isWithinTimeWindow(event: any): boolean {
    try {
      const eventDate = event.event_date; // DATE type from Postgres
      if (!eventDate) return false;

      // Normalize event_date to YYYY-MM-DD string
      const eventDateStr =
        typeof eventDate === 'string'
          ? eventDate.substring(0, 10)
          : new Date(eventDate).toISOString().substring(0, 10);

      const { date: todayStr, minutes: clockMinutes } = venueClock(
        event.timezone,
        event.venue_lon === null || event.venue_lon === undefined ? null : Number(event.venue_lon)
      );

      const doorsTime = event.doors_time;
      const startTime = event.start_time;
      const endTime = event.end_time;

      const dayOffset = calendarDayOffset(eventDateStr, todayStr);
      if (!doorsTime && !startTime && !endTime) {
        return dayOffset === 0 || (dayOffset === 1 && clockMinutes < UNTIMED_SHOW_CUTOFF_MINUTES);
      }

      if (dayOffset !== 0 && dayOffset !== 1) return false;

      // Parse time helper: converts "HH:MM:SS" or "HH:MM" to minutes since midnight
      const parseTimeToMinutes = (timeStr: string): number => {
        const parts = timeStr.split(':');
        return parseInt(parts[0], 10) * 60 + parseInt(parts[1] || '0', 10);
      };

      // Minutes since the event-date midnight, so 01:00 the next morning is 1500.
      const nowMinutes = clockMinutes + dayOffset * 24 * 60;

      let windowStartMinutes: number;
      if (doorsTime) {
        windowStartMinutes = parseTimeToMinutes(doorsTime);
      } else if (startTime) {
        windowStartMinutes = Math.max(0, parseTimeToMinutes(startTime) - 120); // 2 hours before
      } else {
        windowStartMinutes = 16 * 60; // 4:00 PM default
      }

      let windowEndMinutes: number;
      if (endTime) {
        windowEndMinutes = parseTimeToMinutes(endTime) + 60; // 1 hour after
      } else if (startTime) {
        windowEndMinutes = parseTimeToMinutes(startTime) + 360; // 6 hours after
      } else {
        windowEndMinutes = 23 * 60 + 59;
      }

      // An end clock at or before the start belongs to the next morning.
      if (windowEndMinutes <= windowStartMinutes) {
        windowEndMinutes += 24 * 60;
      }

      return nowMinutes >= windowStartMinutes && nowMinutes <= windowEndMinutes;
    } catch (error) {
      // On any error, be permissive -- allow the check-in
      logger.debug('Time window validation error, allowing check-in', {
        error: error instanceof Error ? error.message : String(error),
      });
      return true;
    }
  }

  // ============================================
  // Helper methods
  // ============================================

  /**
   * Add vibe tags to a check-in
   */
  private async addVibeTagsToCheckin(
    checkinId: string,
    vibeTagIds: string[],
    client?: PoolClient
  ): Promise<void> {
    try {
      if (!vibeTagIds || vibeTagIds.length === 0) return;

      const values = vibeTagIds.map((_, i) => `($1, $${i + 2})`).join(', ');
      const params = [checkinId, ...vibeTagIds];

      const db = client || this.db;
      await db.query(
        `INSERT INTO checkin_vibes (checkin_id, vibe_tag_id) VALUES ${values}
         ON CONFLICT (checkin_id, vibe_tag_id) DO NOTHING`,
        params
      );
    } catch (error) {
      logger.error('Add vibe tags error', {
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : undefined,
      });
      throw error;
    }
  }

  /**
   * Invalidate feed caches after a check-in is created.
   * Clears friends feed cache for all followers of the creator,
   * event feed cache, and happening-now cache.
   * Fire-and-forget: errors are logged but never block check-in response.
   */
  private async invalidateFeedCachesForCheckin(
    userId: string,
    eventId: string | null,
    followerIds: string[]
  ): Promise<void> {
    try {
      const startedAt = Date.now();
      const impactedUserIds = Array.from(new Set([...followerIds, userId]));

      await runWithConcurrency(impactedUserIds, FEED_INVALIDATION_CONCURRENCY, (impactedUserId) =>
        this.feedService.invalidateUserFeedCache(impactedUserId)
      );

      // Invalidate event feed cache
      if (eventId) {
        await this.feedService.invalidateEventFeedCache(eventId);
      }

      // Invalidate global feed cache so new check-in appears promptly
      await this.feedService.invalidateGlobalFeedCache();

      logger.debug('Feed cache versions invalidated for check-in', {
        impactedUserCount: impactedUserIds.length,
        followerCount: followerIds.length,
        hasEvent: !!eventId,
        durationMs: Date.now() - startedAt,
      });
    } catch (error) {
      logger.error('Feed cache invalidation error', {
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : undefined,
      });
      // Non-fatal: do not rethrow
    }
  }

  /**
   * Publish a new check-in event to Redis Pub/Sub for WebSocket fan-out
   * AND enqueue batched push notifications for each follower.
   *
   * Queries follower IDs once, then:
   * 1. Publishes structured payload to 'checkin:new' Pub/Sub channel
   * 2. For each follower, RPUSHes to their notification batch Redis list
   *    and enqueues a delayed BullMQ job (2-minute batching window)
   *
   * Fire-and-forget: errors are logged but never block check-in response.
   */
  private async publishCheckinAndNotify(
    checkinId: string,
    userId: string,
    eventId: string | null,
    eventName: string,
    venueId: string,
    createdAt: string,
    followerIds: string[]
  ): Promise<void> {
    try {
      const redis = getRedis();
      if (!redis) return;
      if (followerIds.length === 0) return;

      // PERF-013: followerIds are pre-fetched by caller. Only query user
      // and venue info here (these were already parallelized).
      const [userResult, venueResult] = await Promise.all([
        this.db.query('SELECT username, profile_image_url FROM users WHERE id = $1', [userId]),
        this.db.query('SELECT name FROM venues WHERE id = $1', [venueId]),
      ]);

      const username = userResult.rows[0]?.username || '';
      const userAvatarUrl = userResult.rows[0]?.profile_image_url || null;
      const venueName = venueResult.rows[0]?.name || '';

      // 1. Publish to Redis Pub/Sub for WebSocket fan-out
      const pubSubPayload = {
        type: 'new_checkin',
        checkin: {
          id: checkinId,
          checkinId,
          userId,
          username,
          userAvatarUrl,
          eventId,
          eventName: eventName || '',
          venueName,
          photoUrl: null,
          createdAt,
          hasBadgeEarned: false,
          toastCount: 0,
          commentCount: 0,
          hasUserToasted: false,
        },
        followerIds,
        eventId,
      };

      await redis.publish('checkin:new', JSON.stringify(pubSubPayload));

      // 2. Enqueue batched push notifications for each follower
      const notifData = {
        username: username || 'Someone',
        eventName: eventName || 'a show',
        venueName: venueName || '',
        checkinId,
        eventId,
        deepLink: `/checkins/${checkinId}`,
      };

      for (const followerId of followerIds) {
        try {
          await notificationBatchService.appendForUser(followerId, notifData);
        } catch (err) {
          // Non-fatal per follower -- continue with others
          logger.debug(`Warning: notification enqueue failed for follower ${followerId}`, {
            error: err instanceof Error ? err.message : String(err),
          });
        }
      }
    } catch (error) {
      logger.error('Pub/Sub publish + notification enqueue error', {
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : undefined,
      });
      // Non-fatal: do not rethrow
    }
  }
}
