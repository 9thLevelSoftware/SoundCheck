import type { MigrationBuilder } from 'node-pg-migrate';

/**
 * Which show alerts each person has been sent, so none is sent twice, even
 * after they delete the notification.
 */
export async function up(pgm: MigrationBuilder): Promise<void> {
  pgm.sql(`
    CREATE TABLE IF NOT EXISTS show_alerts (
      user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      event_id UUID NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      kind VARCHAR(20) NOT NULL CHECK (kind IN ('reminder', 'wishlist')),
      created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
      PRIMARY KEY (user_id, event_id, kind)
    );
    CREATE INDEX IF NOT EXISTS idx_show_alerts_event_id ON show_alerts(event_id);
  `);
}

export async function down(pgm: MigrationBuilder): Promise<void> {
  pgm.sql('DROP TABLE IF EXISTS show_alerts;');
}
