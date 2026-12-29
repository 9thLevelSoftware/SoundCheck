import Database from '../../config/database';
import { consumeScopedLimit } from '../../middleware/auth';
import { triggerManualSync } from '../../jobs/syncScheduler';
import logger from '../../utils/logger';

/** Areas are centred on whole degrees, so nobody's own position is stored. */
const GRID_DEGREES = 1;
/**
 * The app looks 50 km (31 miles) around someone who can be 49 miles from the
 * centre of their grid cell. An area has to reach that far to cover the cell.
 */
const REGION_RADIUS_MILES = 80;
const RECHECK_MS = 60 * 60 * 1000;
const NEW_REGIONS_PER_USER_PER_DAY = 5;
const DAY_MS = 24 * 60 * 60 * 1000;

const recentlyChecked = new Map<string, number>();

/** Test hook: forget which areas were checked in the last hour. */
export function resetCoverageMemory(): void {
  recentlyChecked.clear();
}

function toGrid(value: number): number {
  return Math.round(value / GRID_DEGREES) * GRID_DEGREES;
}

/**
 * Imports concerts for the places people look for shows. The event sync only
 * covers rows in sync_regions; this adds one the first time somebody opens the
 * app in a new area, and keeps the ones still in use alive.
 */
export class EventCoverageService {
  private db = Database.getInstance();

  /** Never throws: a failed import must not break the request that asked for it. */
  async ensureCoverage(userId: string, lat: number, lon: number): Promise<void> {
    if (!process.env.TICKETMASTER_API_KEY) return;

    const latitude = toGrid(lat);
    const longitude = toGrid(lon);
    const cell = `${latitude},${longitude}`;
    const now = Date.now();
    if (now - (recentlyChecked.get(cell) ?? 0) < RECHECK_MS) return;
    for (const [key, checkedAt] of recentlyChecked) {
      if (now - checkedAt >= RECHECK_MS) recentlyChecked.delete(key);
    }
    recentlyChecked.set(cell, now);

    try {
      // An inactive region was switched off on purpose, so it still counts.
      const covered = await this.db.query(
        `UPDATE sync_regions
         SET last_requested_at = CASE
               WHEN last_requested_at IS NULL THEN NULL ELSE CURRENT_TIMESTAMP END
         WHERE id = (
           SELECT id FROM (
             SELECT id, radius_miles, is_active,
                    3959 * acos(LEAST(GREATEST(
                      cos(radians($1)) * cos(radians(latitude)) *
                      cos(radians(longitude) - radians($2)) +
                      sin(radians($1)) * sin(radians(latitude)), -1), 1)) AS miles
             FROM sync_regions
           ) r
           WHERE miles + $3 <= radius_miles + 1
           ORDER BY is_active DESC, miles
           LIMIT 1
         )
         RETURNING id, is_active,
                   (last_synced_at IS NULL OR last_synced_at < CURRENT_TIMESTAMP - INTERVAL '1 day')
                     AS stale`,
        [latitude, longitude, REGION_RADIUS_MILES]
      );
      const region = covered.rows[0];
      if (region) {
        if (region.is_active && region.stale) await triggerManualSync(region.id);
        return;
      }

      const { allowed } = await consumeScopedLimit(
        'event-region',
        userId,
        DAY_MS,
        NEW_REGIONS_PER_USER_PER_DAY
      );
      if (!allowed) return;

      const created = await this.db.query(
        `INSERT INTO sync_regions (label, latitude, longitude, radius_miles, last_requested_at)
         VALUES ($1, $2, $3, $4, CURRENT_TIMESTAMP)
         RETURNING id`,
        [`Area ${cell}`, latitude, longitude, REGION_RADIUS_MILES]
      );
      await triggerManualSync(created.rows[0].id);
    } catch (error) {
      recentlyChecked.delete(cell);
      logger.error('[EventCoverageService] Could not arrange event import for an area', {
        error: error instanceof Error ? error.message : String(error),
      });
    }
  }
}
