import { Router } from 'express';
import { z } from 'zod';
import { EventController } from '../controllers/EventController';
import { authenticateToken, scopedRateLimit } from '../middleware/auth';
import { validate } from '../middleware/validate';
import { createPerUserRateLimit, RateLimitPresets } from '../middleware/perUserRateLimit';

// Public catalog reads. Isolated from the login limiter (RA-017).
const eventsPublicRateLimit = scopedRateLimit('events-public', 15 * 60 * 1000, 120);

const uuid = z.string().uuid();
const clockTime = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d(:[0-5]\d)?$/, 'Time must be HH:MM');

const createEventSchema = z.object({
  body: z.object({
    venueId: uuid,
    bandId: uuid.optional(),
    eventDate: z
      .string()
      .regex(/^\d{4}-\d{2}-\d{2}/, 'eventDate must start with YYYY-MM-DD')
      .refine((value) => !Number.isNaN(Date.parse(value)), 'A valid eventDate is required'),
    eventName: z.string().trim().max(255).optional(),
    description: z.string().max(5000).optional(),
    doorsTime: clockTime.optional(),
    startTime: clockTime.optional(),
    ticketUrl: z
      .string()
      .url()
      .regex(/^https?:/i, 'ticketUrl must be a web link')
      .max(500)
      .optional(),
    lineup: z
      .array(
        z.object({
          bandId: uuid.optional(),
          bandName: z.string().trim().min(1).max(255).optional(),
          setOrder: z.number().int().min(0).max(100).optional(),
          isHeadliner: z.boolean().optional(),
        })
      )
      .max(50)
      .optional(),
  }),
});

const router = Router();
const eventController = new EventController();

// Get upcoming events (public)
router.get('/upcoming', eventsPublicRateLimit, eventController.getUpcomingEvents);

// Get trending events (public, enhanced with optional lat/lon)
router.get('/trending', eventsPublicRateLimit, eventController.getTrendingEvents);

// Discovery: nearby upcoming events (requires auth for GPS-based queries)
router.get('/discover', authenticateToken, eventController.getNearbyUpcoming);

// Discovery: events by genre (public)
router.get('/genre/:genre', eventsPublicRateLimit, eventController.getByGenre);

// Discovery: event search (public)
router.get('/search', eventsPublicRateLimit, eventController.searchEvents);

// Personalized recommendations (requires auth for user-based scoring)
router.get('/recommended', authenticateToken, eventController.getRecommendedEvents);

// Get nearby events (requires auth) - check-in auto-suggest (today only)
// MUST be before /:id to avoid param conflict
router.get('/nearby', authenticateToken, eventController.getNearbyEvents);

// On-demand Ticketmaster event lookup (requires auth)
// MUST be before /:id to avoid param conflict
router.get(
  '/lookup/:ticketmasterId',
  authenticateToken,
  createPerUserRateLimit(RateLimitPresets.expensive),
  eventController.lookupEvent
);

// Create a new event (requires auth)
// SEC-013/CFR-014: Rate limit event creation
router.post(
  '/',
  authenticateToken,
  createPerUserRateLimit(RateLimitPresets.write),
  validate(createEventSchema),
  eventController.createEvent
);

// Get event by ID (public)
router.get('/:id', eventsPublicRateLimit, eventController.getEventById);

// Delete event (requires auth)
// SEC-013/CFR-014: Rate limit event deletion
router.delete(
  '/:id',
  authenticateToken,
  createPerUserRateLimit(RateLimitPresets.write),
  eventController.deleteEvent
);

export default router;
