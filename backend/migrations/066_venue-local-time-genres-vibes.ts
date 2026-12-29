import type { MigrationBuilder } from 'node-pg-migrate';

/**
 * Data-layer fixes found by running the mobile client against a migrated
 * database:
 *
 * 1. venue_local_now(): event_date is the venue's calendar date, but queries
 *    compared it to CURRENT_DATE (UTC), so evening shows in the Americas
 *    dropped out of "today" while they were still on.
 * 2. wilson_lower_bound(): took the square root of a negative number whenever
 *    positive > total, which weighted trending signals always produce.
 * 3. bands.genres was backfilled once in 035 and never written again, so every
 *    band created since then was invisible to genre browse and recommendations.
 * 4. events.event_type and events.source defaulted to strings with literal quotes.
 * 5. vibe_tags were only ever seeded by the removed database-schema.sql.
 */

export async function up(pgm: MigrationBuilder): Promise<void> {
  // Wall-clock time at a venue: named timezone, else solar offset from the
  // longitude (within about an hour or two of the legal zone), else UTC.
  pgm.sql(`
    CREATE OR REPLACE FUNCTION venue_local_now(tz TEXT, lon NUMERIC)
    RETURNS TIMESTAMP AS $$
    BEGIN
      IF tz IS NOT NULL AND tz <> '' THEN
        BEGIN
          RETURN NOW() AT TIME ZONE tz;
        EXCEPTION WHEN invalid_parameter_value THEN
          NULL; -- unknown zone name: fall through to the longitude estimate
        END;
      END IF;
      RETURN (NOW() AT TIME ZONE 'UTC')
        + make_interval(hours => COALESCE(ROUND(lon / 15.0), 0)::int);
    END;
    $$ LANGUAGE plpgsql STABLE;
  `);

  pgm.sql(`
    CREATE OR REPLACE FUNCTION wilson_lower_bound(positive BIGINT, total BIGINT)
    RETURNS DOUBLE PRECISION AS $$
    DECLARE
      z CONSTANT DOUBLE PRECISION := 1.96;
      n DOUBLE PRECISION;
      p_hat DOUBLE PRECISION;
    BEGIN
      IF total <= 0 THEN RETURN 0; END IF;
      n := total::DOUBLE PRECISION;
      p_hat := LEAST(GREATEST(positive, 0), total)::DOUBLE PRECISION / n;
      RETURN (p_hat + z*z/(2*n) - z * SQRT((p_hat*(1-p_hat) + z*z/(4*n)) / n)) / (1 + z*z/n);
    END;
    $$ LANGUAGE plpgsql IMMUTABLE STRICT;
  `);

  pgm.sql(`
    CREATE OR REPLACE FUNCTION sync_band_genres() RETURNS TRIGGER AS $$
    BEGIN
      -- A caller that sets genres itself wins; otherwise derive it from genre.
      IF TG_OP = 'INSERT' AND COALESCE(cardinality(NEW.genres), 0) > 0 THEN
        RETURN NEW;
      END IF;
      IF TG_OP = 'UPDATE' AND (NEW.genre IS NOT DISTINCT FROM OLD.genre
          OR NEW.genres IS DISTINCT FROM OLD.genres) THEN
        RETURN NEW;
      END IF;
      NEW.genres := CASE
        WHEN NULLIF(TRIM(NEW.genre), '') IS NULL THEN ARRAY[]::TEXT[]
        ELSE regexp_split_to_array(TRIM(NEW.genre), '\\s*,\\s*')
      END;
      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql;

    DROP TRIGGER IF EXISTS trg_sync_band_genres ON bands;
    CREATE TRIGGER trg_sync_band_genres
      BEFORE INSERT OR UPDATE ON bands
      FOR EACH ROW EXECUTE FUNCTION sync_band_genres();

    UPDATE bands
      SET genres = regexp_split_to_array(TRIM(genre), '\\s*,\\s*')
      WHERE COALESCE(cardinality(genres), 0) = 0
        AND NULLIF(TRIM(genre), '') IS NOT NULL;
  `);

  pgm.sql(`
    ALTER TABLE events ALTER COLUMN event_type SET DEFAULT 'concert';
    ALTER TABLE events ALTER COLUMN source SET DEFAULT 'user_created';
    UPDATE events SET source = 'user_created' WHERE source = '''user_created''';
    UPDATE events SET event_type = 'concert' WHERE event_type = '''concert''';
  `);

  pgm.sql(`
    INSERT INTO vibe_tags (name, display_name, icon, category) VALUES
      ('mosh_pit', 'Mosh Pit', '🤘', 'energy'),
      ('crowd_surfing', 'Crowd Surfing', '🏄', 'energy'),
      ('wall_of_death', 'Wall of Death', '💀', 'energy'),
      ('headbanging', 'Headbanging', '🎸', 'energy'),
      ('acoustic', 'Acoustic', '🎵', 'sound'),
      ('great_sound', 'Great Sound', '🔊', 'sound'),
      ('too_loud', 'Too Loud', '📢', 'sound'),
      ('intimate', 'Intimate', '🕯️', 'atmosphere'),
      ('epic_lighting', 'Epic Lighting', '✨', 'atmosphere'),
      ('pyro', 'Pyro', '🔥', 'atmosphere'),
      ('packed', 'Packed House', '👥', 'crowd'),
      ('good_vibes', 'Good Vibes', '✌️', 'crowd'),
      ('singing_along', 'Singing Along', '🎤', 'crowd'),
      ('encore', 'Epic Encore', '🙌', 'atmosphere'),
      ('meet_and_greet', 'Meet & Greet', '🤝', 'special')
    ON CONFLICT (name) DO NOTHING;
  `);
}

export async function down(pgm: MigrationBuilder): Promise<void> {
  // The data repairs, seeded tags, column default and wilson_lower_bound()
  // guard are kept: reverting them would only reintroduce the defects.
  pgm.sql(`
    DROP TRIGGER IF EXISTS trg_sync_band_genres ON bands;
    DROP FUNCTION IF EXISTS sync_band_genres();
    DROP FUNCTION IF EXISTS venue_local_now(TEXT, NUMERIC);
  `);
}
