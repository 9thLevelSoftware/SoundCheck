import type { MigrationBuilder } from 'node-pg-migrate';

/**
 * 1. email_change_requests: a pending change of account email, confirmed with a
 *    code sent to the new address.
 * 2. user_social_accounts.provider_refresh_token: Apple's refresh token, kept
 *    only so the sign-in can be revoked when the account is deleted or unlinked.
 * 3. moderation_items.notes: the note a moderator leaves with a decision.
 * 4. sync_regions.last_requested_at: when someone last looked for shows there.
 *    NULL marks a region added by hand, which is always synced.
 */
export async function up(pgm: MigrationBuilder): Promise<void> {
  pgm.sql(`
    CREATE TABLE IF NOT EXISTS email_change_requests (
      user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      new_email VARCHAR(255) NOT NULL,
      code_hash VARCHAR(64) NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0,
      expires_at TIMESTAMPTZ NOT NULL,
      created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
    );
    ALTER TABLE user_social_accounts ADD COLUMN IF NOT EXISTS provider_refresh_token TEXT;
    ALTER TABLE moderation_items ADD COLUMN IF NOT EXISTS notes TEXT;
    ALTER TABLE sync_regions ADD COLUMN IF NOT EXISTS last_requested_at TIMESTAMPTZ;
  `);
}

export async function down(pgm: MigrationBuilder): Promise<void> {
  pgm.sql(`
    ALTER TABLE sync_regions DROP COLUMN IF EXISTS last_requested_at;
    ALTER TABLE moderation_items DROP COLUMN IF EXISTS notes;
    ALTER TABLE user_social_accounts DROP COLUMN IF EXISTS provider_refresh_token;
    DROP TABLE IF EXISTS email_change_requests;
  `);
}
