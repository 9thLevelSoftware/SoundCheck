import Database from '../config/database';
import { UserBlock } from '../types';
import { invalidateViewerCaches } from '../utils/cache';
import { mapDbRowToUserBlock } from '../utils/dbMappers';
import logger from '../utils/logger';
import { clientStatusError } from '../utils/errors';

/**
 * BlockService: Manages user blocking with bilateral content filtering.
 *
 * Key design:
 *   - Blocks are unidirectional in storage (blocker_id -> blocked_id)
 *   - Content filtering is bilateral (both users cannot see each other)
 *   - getBlockFilterSQL() returns a reusable SQL fragment for all content queries
 *   - Blocking auto-unfollows in both directions
 *
 * Phase 9: Trust & Safety Foundation (Plan 03)
 */
export class BlockService {
  private db: Database;

  constructor(db?: Database) {
    this.db = db || Database.getInstance();
  }

  /**
   * Block a user. Idempotent: re-blocking an already-blocked user succeeds silently.
   * Also unfollows in both directions (blocker unfollows blocked, blocked unfollows blocker).
   *
   * @throws Error if blockerId === blockedId (cannot block yourself)
   */
  async blockUser(blockerId: string, blockedId: string): Promise<UserBlock> {
    if (blockerId === blockedId) {
      throw clientStatusError(400, 'Cannot block yourself');
    }

    // Validate UUIDs before any DB operations
    this.validateUUID(blockerId);
    this.validateUUID(blockedId);

    try {
      // Insert block record (idempotent via ON CONFLICT)
      const result = await this.db.query(
        `INSERT INTO user_blocks (blocker_id, blocked_id)
         VALUES ($1, $2)
         ON CONFLICT (blocker_id, blocked_id) DO UPDATE SET blocker_id = $1
         RETURNING *`,
        [blockerId, blockedId]
      );

      // Unfollow in both directions
      await this.db.query(
        `DELETE FROM user_followers
         WHERE (follower_id = $1 AND following_id = $2)
            OR (follower_id = $2 AND following_id = $1)`,
        [blockerId, blockedId]
      );

      // Clean up existing notifications from the blocked user
      await this.db.query(
        `DELETE FROM notifications
         WHERE (user_id = $1 AND from_user_id = $2)
            OR (user_id = $2 AND from_user_id = $1)`,
        [blockerId, blockedId]
      );

      await invalidateViewerCaches(blockerId, blockedId);

      return mapDbRowToUserBlock(result.rows[0]);
    } catch (error: any) {
      // Re-throw custom errors
      if (error.statusCode) throw error;
      logger.error('Block user error', {
        error: error instanceof Error ? error.message : String(error),
        stack: error instanceof Error ? error.stack : undefined,
      });
      throw error;
    }
  }

  /**
   * Unblock a user.
   *
   * @throws Error if the block doesn't exist
   */
  async unblockUser(blockerId: string, blockedId: string): Promise<void> {
    const result = await this.db.query(
      `DELETE FROM user_blocks
       WHERE blocker_id = $1 AND blocked_id = $2`,
      [blockerId, blockedId]
    );

    if (result.rowCount === 0) {
      throw clientStatusError(404, 'Not blocked');
    }
    await invalidateViewerCaches(blockerId, blockedId);
  }

  /**
   * Check if a bilateral block exists between two users.
   * Returns true if EITHER user has blocked the other.
   */
  async isBlocked(userA: string, userB: string): Promise<boolean> {
    const result = await this.db.query(
      `SELECT 1 FROM user_blocks
       WHERE (blocker_id = $1 AND blocked_id = $2)
          OR (blocker_id = $2 AND blocked_id = $1)
       LIMIT 1`,
      [userA, userB]
    );

    return result.rows.length > 0;
  }

  /**
   * Get all users blocked by a given user.
   * Returns blocks initiated by this user only (not blocks where they are the target).
   */
  async getBlockedUsers(userId: string): Promise<UserBlock[]> {
    const result = await this.db.query(
      `SELECT ub.*, u.username, u.profile_image_url
       FROM user_blocks ub
       JOIN users u ON u.id = ub.blocked_id
       WHERE ub.blocker_id = $1
       ORDER BY ub.created_at DESC`,
      [userId]
    );

    return result.rows.map((row: any) => ({
      ...mapDbRowToUserBlock(row),
      blockedUser: {
        id: row.blocked_id,
        username: row.username,
        profileImageUrl: row.profile_image_url,
      },
    }));
  }

  /**
   * Returns a SQL fragment that filters out content from blocked users (bilateral)
   * and from accounts that are deactivated or being deleted.
   *
   * Usage: Append this to any WHERE clause that serves user-generated content.
   * The fragment checks both directions: content author blocked by viewer,
   * AND viewer blocked by content author.
   *
   * DB-017: userId is cast to UUID in the SQL fragment using PostgreSQL's ::uuid
   * cast rather than string interpolation. The userId is still embedded as a
   * literal (not a $N parameter) because this fragment is composed into larger
   * queries with pre-existing parameter lists. The UUID regex validation
   * ensures the literal is safe from injection.
   *
   * @param userId - The authenticated user viewing content
   * @param userColumn - The SQL column referencing the content author (e.g., 'c.user_id', 'u.id')
   * @returns SQL AND clause string
   */
  getBlockFilterSQL(userId: string, userColumn: string): string {
    this.validateUUID(userId);
    // Allowlist userColumn to known safe column references
    this.validateColumnRef(userColumn);

    return `AND NOT EXISTS (
      SELECT 1 FROM user_blocks
      WHERE (blocker_id = '${userId}'::uuid AND blocked_id = ${userColumn})
         OR (blocker_id = ${userColumn} AND blocked_id = '${userId}'::uuid)
    )
    AND NOT EXISTS (
      SELECT 1 FROM users author
      WHERE author.id = ${userColumn} AND author.is_active = false
    )`;
  }

  /**
   * Validate that a string is a valid UUID v4 format.
   * Prevents SQL injection when userId is used in SQL fragments.
   */
  private validateUUID(value: string): void {
    const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    if (!uuidRegex.test(value)) {
      throw clientStatusError(400, 'Invalid user ID format');
    }
  }

  /**
   * Validate that a column reference matches expected patterns.
   * DB-017: Prevents injection through the userColumn parameter by
   * restricting to known safe SQL column references.
   */
  private validateColumnRef(column: string): void {
    // Allow patterns like: c.user_id, u.id, er.user_id, c2.user_id
    const columnRefRegex = /^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*$/i;
    if (!columnRefRegex.test(column)) {
      throw clientStatusError(400, 'Invalid column reference format');
    }
  }
}
