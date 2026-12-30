/**
 * RsvpController - Refactored with asyncHandler pattern
 * Standardized async error handling by wrapping all methods with asyncHandler
 * Replaces manual try-catch with automatic error forwarding
 */

import { Request, Response } from 'express';
import { routeParams } from '../utils/requestParams';
import { EventService } from '../services/EventService';
import { RsvpService } from '../services/RsvpService';
import { ApiResponse } from '../types';
import { asyncHandler } from '../utils/asyncHandler';
import { UnauthorizedError } from '../utils/errors';
import { parseBoundedInt } from '../utils/queryBounds';

/**
 * RsvpController: HTTP handlers for event RSVP ("I'm Going") operations.
 *
 * Phase 10: Viral Growth Engine (Plan 01)
 */
export class RsvpController {
  private rsvpService: RsvpService;
  private eventService = new EventService();

  constructor(rsvpService?: RsvpService) {
    this.rsvpService = rsvpService ?? new RsvpService();
  }

  /**
   * Toggle RSVP for an event.
   * POST /api/rsvp/:eventId
   */
  toggle = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const userId = req.user?.id;
    if (!userId) {
      throw new UnauthorizedError('Authentication required');
    }

    const { eventId } = routeParams(req);

    const result = await this.rsvpService.toggleRsvp(userId, eventId);

    const response: ApiResponse = {
      success: true,
      data: result,
    };
    res.status(200).json(response);
  });

  /**
   * Get friends going to an event.
   * GET /api/rsvp/:eventId/friends
   */
  getFriendsGoing = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const userId = req.user?.id;
    if (!userId) {
      throw new UnauthorizedError('Authentication required');
    }

    const { eventId } = routeParams(req);

    const result = await this.rsvpService.getFriendsGoing(userId, eventId);

    const response: ApiResponse = {
      success: true,
      data: result,
    };
    res.status(200).json(response);
  });

  /**
   * Get current user's RSVP'd event IDs.
   * GET /api/rsvp/me
   */
  getUserRsvps = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const userId = req.user?.id;
    if (!userId) {
      throw new UnauthorizedError('Authentication required');
    }

    const eventIds = await this.rsvpService.getUserRsvps(userId);

    const response: ApiResponse = {
      success: true,
      data: { eventIds },
    };
    res.status(200).json(response);
  });

  /**
   * Get the upcoming shows the current user is going to.
   * GET /api/rsvp/me/events?page=&limit=
   */
  getMyEvents = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const userId = req.user?.id;
    if (!userId) {
      throw new UnauthorizedError('Authentication required');
    }

    const events = await this.eventService.getAttending(
      userId,
      parseBoundedInt(req.query.page, 1, { min: 1, max: 1000 }),
      parseBoundedInt(req.query.limit, 20, { min: 1, max: 100 })
    );

    const response: ApiResponse = {
      success: true,
      data: { events },
    };
    res.status(200).json(response);
  });
}
