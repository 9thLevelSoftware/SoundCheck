import Database from '../config/database';
import {
  getCache,
  setCache,
  incrementCacheVersion,
  getCacheVersion,
  viewerCacheScope,
  CacheTTL,
} from '../utils/cache';
import { BlockService } from './BlockService';
import { currentEventSQL, notFinishedEventSQL } from '../utils/eventDates';
import logger from '../utils/logger';

// ============================================
// Interfaces
// ============================================

export interface FeedItem {
  id: string;
  checkinId: string;
  userId: string;
  username: string;
  userAvatarUrl: string | null;
  eventId: string | null; // null for a manual (band + venue) check-in
  eventName: string;
  venueName: string;
  eventDate: string | null;
  commentPreview: string | null;
  photoUrl: string | null;
  createdAt: string;
  hasBadgeEarned: boolean;
  toastCount: number;
  commentCount: number;
  hasUserToasted: boolean;
}

export interface FeedPage {
  items: FeedItem[];
  nextCursor: string | null;
  hasMore: boolean;
}

export interface HappeningNowGroup {
  eventId: string;
  eventName: string;
  venueName: string;
  friends: { userId: string; username: string; profileImageUrl: string | null }[];
  totalFriendCount: number;
  lastCheckinAt: string;
}

interface FeedCursor {
  createdAt: string; // ISO 8601
  id: string; // UUID
}

// ============================================
// Cursor helpers (module-level exports)
// ============================================

export function encodeCursor(cursor: FeedCursor): string {
  return Buffer.from(JSON.stringify(cursor)).toString('base64url');
}

export function decodeCursor(encoded: string): FeedCursor | null {
  try {
    const json = Buffer.from(encoded, 'base64url').toString('utf8');
    const parsed = JSON.parse(json);
    if (parsed.createdAt && parsed.id) return parsed;
    return null;
  } catch {
    return null;
  }
}

// ============================================
// FeedService
// ============================================

export class FeedService {
  private db = Database.getInstance();
  private blockService = new BlockService();

  private getUserFeedVersionScope(userId: string): string {
    return `feed:friends:${userId}`;
  }

  private getHappeningVersionScope(userId: string): string {
    return `feed:happening:${userId}`;
  }

  private getEventFeedVersionScope(eventId: string): string {
    return `feed:event:${eventId}`;
  }

  private getGlobalFeedVersionScope(): string {
    return 'feed:global';
  }

  /**
   * Get friends feed: check-ins from followed users with cursor pagination.
   * Uses cache-aside pattern with Redis (60s TTL).
   */
  async getFriendsFeed(userId: string, cursor?: string, limit: number = 20): Promise<FeedPage> {
    const version = await getCacheVersion(this.getUserFeedVersionScope(userId));
    const viewerVersion = await getCacheVersion(viewerCacheScope(userId));
    const cacheKey = `feed:friends:${userId}:v${version}.${viewerVersion}:${cursor || 'head'}`;

    const cached = await getCache<FeedPage>(cacheKey);
    if (cached) return cached;

    const cursorData = cursor ? decodeCursor(cursor) : null;

    const cursorClause = cursorData ? 'AND (c.created_at, c.id) < ($3::timestamptz, $4::uuid)' : '';

    const query = `
      SELECT
        c.id,
        c.user_id,
        c.event_id,
        c.created_at,
        COALESCE(c.photo_url, c.image_urls[1]) AS photo_url,
        c.review_text,
        u.username,
        u.profile_image_url AS user_avatar_url,
        COALESCE(e.event_name, b.name) AS event_name,
        e.event_date,
        v.name AS venue_name,
        c.toast_count,
        c.comment_count,
        EXISTS(
          SELECT 1 FROM user_badges ub
          WHERE ub.user_id = c.user_id
            AND ub.earned_at >= c.created_at - INTERVAL '1 minute'
            AND ub.earned_at <= c.created_at + INTERVAL '1 hour'
        ) AS has_badge_earned,
        EXISTS(
          SELECT 1 FROM toasts t2
          WHERE t2.checkin_id = c.id AND t2.user_id = $1
        ) AS has_user_toasted
      FROM checkins c
      JOIN user_followers uf ON c.user_id = uf.following_id
      JOIN users u ON c.user_id = u.id
      LEFT JOIN events e ON c.event_id = e.id
      LEFT JOIN venues v ON v.id = COALESCE(e.venue_id, c.venue_id)
      LEFT JOIN bands b ON c.band_id = b.id
      WHERE uf.follower_id = $1
        AND (c.is_hidden IS NOT TRUE)
        ${this.blockService.getBlockFilterSQL(userId, 'c.user_id')}
        ${cursorClause}
      ORDER BY c.created_at DESC, c.id DESC
      LIMIT $2
    `;

    const params: any[] = cursorData
      ? [userId, limit + 1, cursorData.createdAt, cursorData.id]
      : [userId, limit + 1];

    const result = await this.db.query(query, params);
    const rows = result.rows;

    const hasMore = rows.length > limit;
    if (hasMore) rows.pop();

    const items: FeedItem[] = rows.map((row: any) => this.mapRowToFeedItem(row));

    const nextCursor =
      items.length > 0
        ? encodeCursor({
            createdAt:
              rows[rows.length - 1].created_at instanceof Date
                ? rows[rows.length - 1].created_at.toISOString()
                : rows[rows.length - 1].created_at,
            id: rows[rows.length - 1].id,
          })
        : null;

    const feedPage: FeedPage = { items, nextCursor, hasMore };

    await setCache(cacheKey, feedPage, CacheTTL.SHORT);

    return feedPage;
  }

  /**
   * Get event feed: all check-ins for a specific event with cursor pagination.
   * Uses cache-aside pattern with Redis (60s TTL).
   */
  async getEventFeed(
    eventId: string,
    userId?: string,
    cursor?: string,
    limit: number = 20
  ): Promise<FeedPage> {
    const version = await getCacheVersion(this.getEventFeedVersionScope(eventId));
    const viewerVersion = userId ? await getCacheVersion(viewerCacheScope(userId)) : 0;
    const cacheKey = userId
      ? `feed:event:${eventId}:v${version}:${userId}.${viewerVersion}:${cursor || 'head'}`
      : `feed:event:${eventId}:v${version}:${cursor || 'head'}`;

    const cached = await getCache<FeedPage>(cacheKey);
    if (cached) return cached;

    const cursorData = cursor ? decodeCursor(cursor) : null;

    const cursorClause = cursorData ? 'AND (c.created_at, c.id) < ($3::timestamptz, $4::uuid)' : '';

    const blockFilter = userId ? this.blockService.getBlockFilterSQL(userId, 'c.user_id') : '';

    const toastSelect = userId
      ? cursorData
        ? `EXISTS(
          SELECT 1 FROM toasts t2
          WHERE t2.checkin_id = c.id AND t2.user_id = $5::uuid
        ) AS has_user_toasted`
        : `EXISTS(
          SELECT 1 FROM toasts t2
          WHERE t2.checkin_id = c.id AND t2.user_id = $3::uuid
        ) AS has_user_toasted`
      : 'false AS has_user_toasted';

    const query = `
      SELECT
        c.id,
        c.user_id,
        c.event_id,
        c.created_at,
        COALESCE(c.photo_url, c.image_urls[1]) AS photo_url,
        c.review_text,
        u.username,
        u.profile_image_url AS user_avatar_url,
        COALESCE(e.event_name, b.name) AS event_name,
        e.event_date,
        v.name AS venue_name,
        c.toast_count,
        c.comment_count,
        EXISTS(
          SELECT 1 FROM user_badges ub
          WHERE ub.user_id = c.user_id
            AND ub.earned_at >= c.created_at - INTERVAL '1 minute'
            AND ub.earned_at <= c.created_at + INTERVAL '1 hour'
        ) AS has_badge_earned,
        ${toastSelect}
      FROM checkins c
      JOIN users u ON c.user_id = u.id
      LEFT JOIN events e ON c.event_id = e.id
      LEFT JOIN venues v ON v.id = COALESCE(e.venue_id, c.venue_id)
      LEFT JOIN bands b ON c.band_id = b.id
      WHERE c.event_id = $1
        AND (c.is_hidden IS NOT TRUE)
        ${blockFilter}
        ${cursorClause}
      ORDER BY c.created_at DESC, c.id DESC
      LIMIT $2
    `;

    const params: any[] = (() => {
      if (cursorData) {
        const base = [eventId, limit + 1, cursorData.createdAt, cursorData.id];
        return userId ? [...base, userId] : base;
      }
      const base = [eventId, limit + 1];
      return userId ? [...base, userId] : base;
    })();

    const result = await this.db.query(query, params);
    const rows = result.rows;

    const hasMore = rows.length > limit;
    if (hasMore) rows.pop();

    const items: FeedItem[] = rows.map((row: any) => this.mapRowToFeedItem(row));

    const nextCursor =
      items.length > 0
        ? encodeCursor({
            createdAt:
              rows[rows.length - 1].created_at instanceof Date
                ? rows[rows.length - 1].created_at.toISOString()
                : rows[rows.length - 1].created_at,
            id: rows[rows.length - 1].id,
          })
        : null;

    const feedPage: FeedPage = { items, nextCursor, hasMore };

    await setCache(cacheKey, feedPage, CacheTTL.SHORT);

    return feedPage;
  }

  /**
   * Get global feed: all users' check-ins with cursor pagination.
   * Shows all non-hidden check-ins from non-blocked users.
   * Uses cache-aside pattern with Redis (60s TTL, keyed per user due to block filter).
   */
  async getGlobalFeed(userId: string, cursor?: string, limit: number = 20): Promise<FeedPage> {
    const version = await getCacheVersion(this.getGlobalFeedVersionScope());
    const viewerVersion = await getCacheVersion(viewerCacheScope(userId));
    const cacheKey = `feed:global:v${version}:${userId}.${viewerVersion}:${cursor || 'head'}`;

    const cached = await getCache<FeedPage>(cacheKey);
    if (cached) return cached;

    const cursorData = cursor ? decodeCursor(cursor) : null;

    const cursorClause = cursorData ? 'AND (c.created_at, c.id) < ($3::timestamptz, $4::uuid)' : '';

    const query = `
      SELECT
        c.id,
        c.user_id,
        c.event_id,
        c.created_at,
        COALESCE(c.photo_url, c.image_urls[1]) AS photo_url,
        c.review_text,
        u.username,
        u.profile_image_url AS user_avatar_url,
        COALESCE(e.event_name, b.name) AS event_name,
        e.event_date,
        v.name AS venue_name,
        c.toast_count,
        c.comment_count,
        EXISTS(
          SELECT 1 FROM user_badges ub
          WHERE ub.user_id = c.user_id
            AND ub.earned_at >= c.created_at - INTERVAL '1 minute'
            AND ub.earned_at <= c.created_at + INTERVAL '1 hour'
        ) AS has_badge_earned,
        EXISTS(
          SELECT 1 FROM toasts t2
          WHERE t2.checkin_id = c.id AND t2.user_id = $1
        ) AS has_user_toasted
      FROM checkins c
      JOIN users u ON c.user_id = u.id
      LEFT JOIN events e ON c.event_id = e.id
      LEFT JOIN venues v ON v.id = COALESCE(e.venue_id, c.venue_id)
      LEFT JOIN bands b ON c.band_id = b.id
      WHERE (c.is_hidden IS NOT TRUE)
        ${this.blockService.getBlockFilterSQL(userId, 'c.user_id')}
        ${cursorClause}
      ORDER BY c.created_at DESC, c.id DESC
      LIMIT $2
    `;

    const params: any[] = cursorData
      ? [userId, limit + 1, cursorData.createdAt, cursorData.id]
      : [userId, limit + 1];

    const result = await this.db.query(query, params);
    const rows = result.rows;

    const hasMore = rows.length > limit;
    if (hasMore) rows.pop();

    const items: FeedItem[] = rows.map((row: any) => this.mapRowToFeedItem(row));

    const nextCursor =
      items.length > 0
        ? encodeCursor({
            createdAt:
              rows[rows.length - 1].created_at instanceof Date
                ? rows[rows.length - 1].created_at.toISOString()
                : rows[rows.length - 1].created_at,
            id: rows[rows.length - 1].id,
          })
        : null;

    const feedPage: FeedPage = { items, nextCursor, hasMore };

    await setCache(cacheKey, feedPage, CacheTTL.SHORT);

    return feedPage;
  }

  /**
   * Get "Happening Now": friends checked in to events happening today,
   * grouped by event. Expiry follows the venue's clock (see notFinishedEventSQL). Cache 30s TTL (shorter for live data).
   */
  async getHappeningNow(userId: string): Promise<HappeningNowGroup[]> {
    const version = await getCacheVersion(this.getHappeningVersionScope(userId));
    const viewerVersion = await getCacheVersion(viewerCacheScope(userId));
    const cacheKey = `feed:happening:${userId}:v${version}.${viewerVersion}`;

    const cached = await getCache<HappeningNowGroup[]>(cacheKey);
    if (cached) return cached;

    const query = `
      SELECT
        e.id AS event_id,
        e.event_name,
        v.name AS venue_name,
        json_agg(
          json_build_object(
            'userId', u.id,
            'username', u.username,
            'profileImageUrl', u.profile_image_url
          ) ORDER BY c.created_at DESC
        ) AS friends,
        COUNT(c.id)::int AS total_friend_count,
        MAX(c.created_at) AS last_checkin_at
      FROM checkins c
      JOIN events e ON c.event_id = e.id
      JOIN venues v ON e.venue_id = v.id
      JOIN users u ON c.user_id = u.id
      JOIN user_followers uf ON c.user_id = uf.following_id AND uf.follower_id = $1
      WHERE ${currentEventSQL()}
        AND (c.is_hidden IS NOT TRUE)
        AND e.is_cancelled = FALSE
        ${this.blockService.getBlockFilterSQL(userId, 'c.user_id')}
        AND ${notFinishedEventSQL()}
      GROUP BY e.id, e.event_name, v.name
      ORDER BY MAX(c.created_at) DESC
    `;

    const result = await this.db.query(query, [userId]);

    const groups: HappeningNowGroup[] = result.rows.map((row: any) => ({
      eventId: row.event_id,
      eventName: row.event_name || 'Unnamed Event',
      venueName: row.venue_name || 'Unknown Venue',
      friends: row.friends || [],
      totalFriendCount: row.total_friend_count,
      lastCheckinAt:
        row.last_checkin_at instanceof Date
          ? row.last_checkin_at.toISOString()
          : row.last_checkin_at,
    }));

    // 30s TTL for live data
    await setCache(cacheKey, groups, 30);

    return groups;
  }

  /**
   * Get unseen counts per feed tab.
   * Returns { friends, event, happening_now } with count of new items
   * since last_seen_at for each tab.
   */
  async getUnseenCounts(
    userId: string
  ): Promise<{ friends: number; event: number; happening_now: number }> {
    // Get all cursor records for this user
    const cursorResult = await this.db.query(
      `SELECT feed_type, last_seen_at FROM feed_read_cursors WHERE user_id = $1`,
      [userId]
    );

    const cursors: Record<string, string> = {};
    for (const row of cursorResult.rows) {
      cursors[row.feed_type] =
        row.last_seen_at instanceof Date ? row.last_seen_at.toISOString() : row.last_seen_at;
    }

    // Count unseen friends feed items
    let friendsCount = 0;
    if (cursors.friends) {
      const friendsResult = await this.db.query(
        `SELECT COUNT(*)::int AS cnt
         FROM checkins c
         JOIN user_followers uf ON c.user_id = uf.following_id
         WHERE uf.follower_id = $1 AND c.created_at > $2
           AND (c.is_hidden IS NOT TRUE)`,
        [userId, cursors.friends]
      );
      friendsCount = friendsResult.rows[0]?.cnt || 0;
    }

    // Count unseen happening_now items
    let happeningNowCount = 0;
    if (cursors.happening_now) {
      const hnResult = await this.db.query(
        `SELECT COUNT(*)::int AS cnt
         FROM checkins c
         JOIN events e ON c.event_id = e.id
         JOIN venues v ON e.venue_id = v.id
         JOIN user_followers uf ON c.user_id = uf.following_id AND uf.follower_id = $1
         WHERE ${currentEventSQL()}
           AND c.created_at > $2
           AND (c.is_hidden IS NOT TRUE)`,
        [userId, cursors.happening_now]
      );
      happeningNowCount = hnResult.rows[0]?.cnt || 0;
    }

    return {
      friends: friendsCount,
      event: 0, // Event feed unseen count is per-event, not global; return 0 for global tab
      happening_now: happeningNowCount,
    };
  }

  /**
   * Mark a feed tab as read. UPSERTs feed_read_cursors row.
   */
  async markFeedRead(
    userId: string,
    feedType: string,
    lastSeenAt: string,
    lastSeenCheckinId?: string
  ): Promise<void> {
    await this.db.query(
      `INSERT INTO feed_read_cursors (user_id, feed_type, last_seen_at, last_seen_checkin_id, updated_at)
       VALUES ($1, $2, $3, $4, CURRENT_TIMESTAMP)
       ON CONFLICT (user_id, feed_type) DO UPDATE SET
         last_seen_at = $3,
         last_seen_checkin_id = $4,
         updated_at = CURRENT_TIMESTAMP`,
      [userId, feedType, lastSeenAt, lastSeenCheckinId || null]
    );
  }

  /**
   * Invalidate feed cache for a user (friends + happening_now).
   * Called when a followed user creates a check-in.
   */
  async invalidateUserFeedCache(userId: string): Promise<void> {
    try {
      await incrementCacheVersion(this.getUserFeedVersionScope(userId));
      await incrementCacheVersion(this.getHappeningVersionScope(userId));
    } catch (error) {
      logger.error('Feed cache invalidation error (user)', {
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : undefined,
      });
    }
  }

  /**
   * Invalidate feed cache for an event.
   * Called when a new check-in is created at an event.
   */
  async invalidateEventFeedCache(eventId: string): Promise<void> {
    try {
      await incrementCacheVersion(this.getEventFeedVersionScope(eventId));
    } catch (error) {
      logger.error('Feed cache invalidation error (event)', {
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : undefined,
      });
    }
  }

  /**
   * Invalidate global feed cache for all users.
   * Called when a new check-in is created.
   * Bumps a global version so old keys expire naturally.
   */
  async invalidateGlobalFeedCache(): Promise<void> {
    try {
      await incrementCacheVersion(this.getGlobalFeedVersionScope());
    } catch (error) {
      logger.error('Feed cache invalidation error (global)', {
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : undefined,
      });
    }
  }

  /**
   * Map a database row to a FeedItem.
   */
  private mapRowToFeedItem(row: any): FeedItem {
    return {
      id: row.id,
      checkinId: row.id,
      userId: row.user_id,
      username: row.username,
      userAvatarUrl: row.user_avatar_url || null,
      eventId: row.event_id || null,
      eventName: row.event_name || 'Unnamed Event',
      venueName: row.venue_name || 'Unknown Venue',
      eventDate: row.event_date || null,
      commentPreview: row.review_text ? String(row.review_text).slice(0, 140) : null,
      photoUrl: row.photo_url || null,
      createdAt: row.created_at instanceof Date ? row.created_at.toISOString() : row.created_at,
      hasBadgeEarned: row.has_badge_earned === true || row.has_badge_earned === 't',
      toastCount: row.toast_count || 0,
      commentCount: row.comment_count || 0,
      hasUserToasted: row.has_user_toasted === true || row.has_user_toasted === 't',
    };
  }
}
