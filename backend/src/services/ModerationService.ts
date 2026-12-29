/**
 * ModerationService - Moderation Queue Management
 *
 * Manages the admin moderation queue: creating moderation items,
 * auto-hiding flagged content, paginated queue retrieval, and
 * admin review actions (approve, remove, warn).
 *
 * Phase 9: Trust & Safety Foundation
 */

import Database from '../config/database';
import { ModerationItem, ContentType } from '../types';
import { mapDbRowToModerationItem } from '../utils/dbMappers';
import { logInfo, logWarn, logError } from '../utils/logger';
import { FeedService } from './FeedService';
import { NotificationService } from './NotificationService';
import { NotFoundError } from '../utils/errors';

export class ModerationService {
  private db: Database;
  private feedService = new FeedService();
  private notificationService = new NotificationService();

  constructor(db?: Database) {
    this.db = db || Database.getInstance();
  }

  /**
   * Create a new moderation queue item.
   * Called when content is auto-flagged by SafeSearch or manually reported.
   */
  async createModerationItem(data: {
    contentType: ContentType;
    contentId: string;
    source: 'user_report' | 'auto_safesearch';
    reportId?: string;
    safesearchResults?: Record<string, string>;
  }): Promise<ModerationItem> {
    const result = await this.db.query(
      `INSERT INTO moderation_items (content_type, content_id, source, report_id, safesearch_results)
       VALUES ($1, $2, $3, $4, $5)
       RETURNING *`,
      [
        data.contentType,
        data.contentId,
        data.source,
        data.reportId || null,
        data.safesearchResults ? JSON.stringify(data.safesearchResults) : null,
      ]
    );

    const item = mapDbRowToModerationItem(result.rows[0]);

    logInfo(`Moderation item created`, {
      itemId: item.id,
      contentType: data.contentType,
      contentId: data.contentId,
      source: data.source,
    });

    return item;
  }

  /**
   * Put reported content in front of the moderators. One open item per piece of
   * content is enough: further reports show up in its report count.
   */
  async queueReport(contentType: ContentType, contentId: string, reportId: string): Promise<void> {
    await this.db.query(
      `INSERT INTO moderation_items (content_type, content_id, source, report_id)
       SELECT $1::content_type_enum, $2::uuid, 'user_report', $3::uuid
       WHERE NOT EXISTS (
         SELECT 1 FROM moderation_items
         WHERE content_type = $1::content_type_enum AND content_id = $2::uuid
           AND status = 'pending_review')`,
      [contentType, contentId, reportId]
    );
  }

  /**
   * Auto-hide content that has been flagged by SafeSearch or admin action.
   * Sets is_hidden = true on the appropriate table.
   */
  async autoHideContent(contentType: ContentType, contentId: string): Promise<void> {
    switch (contentType) {
      case 'checkin':
      case 'photo':
        // Photos are stored on checkins table
        await this.db.query(`UPDATE checkins SET is_hidden = true WHERE id = $1`, [contentId]);
        break;
      case 'comment':
        await this.db.query(`UPDATE checkin_comments SET is_hidden = true WHERE id = $1`, [
          contentId,
        ]);
        break;
      case 'user':
        // User hiding is handled differently (deactivation), not via is_hidden
        logWarn(`autoHideContent called for user type - skipping`, { contentId });
        return;
      default:
        logWarn(`autoHideContent: unknown content type ${contentType}`, { contentId });
        return;
    }

    logInfo(`Content auto-hidden`, { contentType, contentId });

    // Invalidate feed caches so hidden content disappears immediately
    this.invalidateFeedCachesForContent(contentType, contentId).catch((err) =>
      logError('Failed to invalidate feed caches after hiding content', {
        error: err,
        contentType,
        contentId,
      })
    );
  }

  /**
   * Unhide content (used when admin approves content).
   */
  private async unhideContent(contentType: ContentType, contentId: string): Promise<void> {
    switch (contentType) {
      case 'checkin':
      case 'photo':
        await this.db.query(`UPDATE checkins SET is_hidden = false WHERE id = $1`, [contentId]);
        break;
      case 'comment':
        await this.db.query(`UPDATE checkin_comments SET is_hidden = false WHERE id = $1`, [
          contentId,
        ]);
        break;
      default:
        break;
    }

    logInfo(`Content unhidden`, { contentType, contentId });

    // Invalidate feed caches so unhidden content reappears immediately
    this.invalidateFeedCachesForContent(contentType, contentId).catch((err) =>
      logError('Failed to invalidate feed caches after unhiding content', {
        error: err,
        contentType,
        contentId,
      })
    );
  }

  /**
   * Get pending moderation items with pagination.
   * Returns items ordered by creation date (oldest first).
   */
  async getPendingItems(
    page: number,
    limit: number
  ): Promise<{ items: ModerationItem[]; total: number }> {
    const offset = (page - 1) * limit;

    const [itemsResult, countResult] = await Promise.all([
      this.db.query(
        `SELECT mi.*, r.report_count, r.reasons, r.descriptions,
                COALESCE(u.id, c.user_id, cc.user_id) AS author_id,
                author.username AS author_username,
                COALESCE(u.username, cc.content, c.review_text, c.comment) AS content_text,
                c.image_urls
         FROM moderation_items mi
         LEFT JOIN checkins c
           ON mi.content_type IN ('checkin', 'photo') AND c.id = mi.content_id
         LEFT JOIN checkin_comments cc ON mi.content_type = 'comment' AND cc.id = mi.content_id
         LEFT JOIN users u ON mi.content_type = 'user' AND u.id = mi.content_id
         LEFT JOIN users author ON author.id = COALESCE(u.id, c.user_id, cc.user_id)
         LEFT JOIN LATERAL (
           SELECT COUNT(*)::int AS report_count,
                  array_agg(DISTINCT reason::text) AS reasons,
                  array_agg(description) FILTER (WHERE description IS NOT NULL) AS descriptions
           FROM reports
           WHERE content_type = mi.content_type AND content_id = mi.content_id
         ) r ON true
         WHERE mi.status = 'pending_review'
         ORDER BY mi.created_at ASC
         LIMIT $1 OFFSET $2`,
        [limit, offset]
      ),
      this.db.query(`SELECT COUNT(*) FROM moderation_items WHERE status = 'pending_review'`),
    ]);

    return {
      items: itemsResult.rows.map((row: any) => ({
        ...mapDbRowToModerationItem(row),
        authorId: row.author_id ?? undefined,
        authorUsername: row.author_username ?? undefined,
        contentText: row.content_text ?? undefined,
        imageUrls: row.image_urls ?? undefined,
        reportCount: row.report_count ?? 0,
        reportReasons: row.reasons ?? [],
        reportDescriptions: row.descriptions ?? [],
      })),
      total: parseInt(countResult.rows[0].count, 10),
    };
  }

  /**
   * Admin reviews a moderation item.
   * - 'approved': unhide the content, dismiss its reports
   * - 'removed': hide the content (or deactivate the account), action its reports
   * - 'user_warned': leave the content as it is, action its reports
   * The author is told when content is removed or they are warned.
   */
  async reviewItem(
    itemId: string,
    adminId: string,
    action: 'approved' | 'removed' | 'user_warned',
    notes?: string
  ): Promise<ModerationItem> {
    // Fetch the item first
    const existing = await this.getItemById(itemId);
    if (!existing) {
      throw new NotFoundError(`Moderation item not found: ${itemId}`);
    }

    // Update the moderation item
    const result = await this.db.query(
      `UPDATE moderation_items
       SET reviewed_by = $1, reviewed_at = CURRENT_TIMESTAMP,
           action_taken = $2, status = 'reviewed', notes = $4
       WHERE id = $3
       RETURNING *`,
      [adminId, action, itemId, notes?.trim() || null]
    );

    const item = mapDbRowToModerationItem(result.rows[0]);

    // Handle the action
    if (action === 'approved') {
      await this.unhideContent(item.contentType, item.contentId);
    } else if (action === 'removed') {
      if (item.contentType === 'user') {
        await this.db.query('UPDATE users SET is_active = false WHERE id = $1', [item.contentId]);
      } else {
        await this.autoHideContent(item.contentType, item.contentId);
      }
    }
    await this.db.query(
      `UPDATE reports
       SET status = $3::report_status, reviewed_by = $4, reviewed_at = CURRENT_TIMESTAMP
       WHERE content_type = $1 AND content_id = $2 AND status = 'pending'`,
      [item.contentType, item.contentId, action === 'approved' ? 'dismissed' : 'actioned', adminId]
    );

    await this.notifyAuthor(item.contentType, item.contentId, action);

    logInfo(`Moderation item reviewed`, {
      itemId: item.id,
      adminId,
      action,
      contentType: item.contentType,
      contentId: item.contentId,
    });

    return item;
  }

  /** A failed notice must not undo or repeat the decision. */
  private async notifyAuthor(
    contentType: ContentType,
    contentId: string,
    action: 'approved' | 'removed' | 'user_warned'
  ): Promise<void> {
    // A removed account cannot sign in to read a notification.
    if (action === 'approved' || (action === 'removed' && contentType === 'user')) return;
    const label = {
      checkin: 'check-in',
      photo: 'check-in photo',
      comment: 'comment',
      user: 'profile',
    }[contentType];
    try {
      const author =
        contentType === 'user'
          ? contentId
          : (
              await this.db.query(
                contentType === 'comment'
                  ? 'SELECT user_id FROM checkin_comments WHERE id = $1'
                  : 'SELECT user_id FROM checkins WHERE id = $1',
                [contentId]
              )
            ).rows[0]?.user_id;
      if (!author) return;
      await this.notificationService.createNotification({
        userId: author,
        type: action === 'removed' ? 'content_removed' : 'moderation_warning',
        title: action === 'removed' ? `Your ${label} was removed` : 'Warning from SoundCheck',
        message:
          action === 'removed'
            ? `A moderator removed your ${label} because it breaks our community rules.`
            : `A moderator reviewed your ${label} and found it breaks our community rules. Repeated problems can lead to your account being removed.`,
      });
    } catch (error) {
      logError('Failed to notify the author of a moderation decision', {
        error: error instanceof Error ? error.message : String(error),
        contentType,
        contentId,
      });
    }
  }

  /**
   * Fetch a single moderation item by ID.
   */
  async getItemById(itemId: string): Promise<ModerationItem | null> {
    const result = await this.db.query(`SELECT * FROM moderation_items WHERE id = $1`, [itemId]);

    if (result.rows.length === 0) {
      return null;
    }

    return mapDbRowToModerationItem(result.rows[0]);
  }

  /**
   * Invalidate feed caches for content that was hidden or unhidden.
   * Looks up the checkin's author and event, then invalidates follower
   * feed caches and event feed cache so the change is reflected immediately.
   *
   * For comments, traces back to the parent checkin to find the correct
   * user_id and event_id for cache invalidation.
   *
   * Fire-and-forget: errors are caught by the caller (.catch pattern).
   */
  private async invalidateFeedCachesForContent(
    contentType: ContentType,
    contentId: string
  ): Promise<void> {
    let checkinUserId: string | null = null;
    let checkinEventId: string | null = null;

    if (contentType === 'checkin' || contentType === 'photo') {
      // Content is a checkin -- look up user_id and event_id directly
      const result = await this.db.query(`SELECT user_id, event_id FROM checkins WHERE id = $1`, [
        contentId,
      ]);
      if (result.rows.length > 0) {
        checkinUserId = result.rows[0].user_id;
        checkinEventId = result.rows[0].event_id;
      }
    } else if (contentType === 'comment') {
      // Content is a comment -- trace back to parent checkin
      const commentResult = await this.db.query(
        `SELECT checkin_id FROM checkin_comments WHERE id = $1`,
        [contentId]
      );
      if (commentResult.rows.length > 0) {
        const checkinId = commentResult.rows[0].checkin_id;
        const checkinResult = await this.db.query(
          `SELECT user_id, event_id FROM checkins WHERE id = $1`,
          [checkinId]
        );
        if (checkinResult.rows.length > 0) {
          checkinUserId = checkinResult.rows[0].user_id;
          checkinEventId = checkinResult.rows[0].event_id;
        }
      }
    }

    if (!checkinUserId) {
      return; // Could not resolve content to a checkin -- nothing to invalidate
    }

    // Invalidate feed caches for all followers of the content author
    const followers = await this.db.query(
      'SELECT follower_id FROM user_followers WHERE following_id = $1',
      [checkinUserId]
    );

    for (const f of followers.rows) {
      await this.feedService.invalidateUserFeedCache(f.follower_id);
    }

    // Also invalidate the author's own feed cache
    await this.feedService.invalidateUserFeedCache(checkinUserId);

    // Invalidate event feed cache if the checkin is tied to an event
    if (checkinEventId) {
      await this.feedService.invalidateEventFeedCache(checkinEventId);
    }
  }
}
