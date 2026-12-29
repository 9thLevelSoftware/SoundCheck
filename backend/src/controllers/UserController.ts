import fs from 'fs/promises';
import { Request, Response } from 'express';
import { r2Service } from '../services/R2Service';
import { routeParams } from '../utils/requestParams';
import { UserService } from '../services/UserService';
import type { UserStats } from '../services/user/UserStatsService';
import { StatsService } from '../services/StatsService';
import { AuditService } from '../services/AuditService';
import { CreateUserRequest, LoginRequest, ApiResponse } from '../types';
import { sanitizeUserForClient } from '../utils/dbMappers';
import { asyncHandler } from '../utils/asyncHandler';
import { UnauthorizedError, NotFoundError, BadRequestError } from '../utils/errors';
import { isValidUUID } from '../utils/validationSchemas';

// UUID validation regex (supports UUID v1-5)
const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

/** Same copy for a new signup and an email that is already registered. */
export const SIGNUP_ACKNOWLEDGEMENT_MESSAGE = 'Check your email to finish creating your account.';

/** The app reads these from the user itself, not from `stats`. */
const profileCounts = (stats: UserStats) => ({
  totalCheckins: stats.totalCheckins,
  uniqueBands: stats.uniqueBands,
  uniqueVenues: stats.uniqueVenues,
  followersCount: stats.followersCount,
  followingCount: stats.followingCount,
  badgesCount: stats.badgesEarned,
});

export class UserController {
  private userService: UserService;
  private statsService: StatsService;
  private auditService: AuditService;

  constructor(userService?: UserService) {
    this.userService = userService ?? new UserService();
    this.statsService = new StatsService();
    this.auditService = new AuditService();
  }

  /**
   * Register a new user
   * POST /api/users/register
   */
  register = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const userData: CreateUserRequest = req.body;

    await this.userService.createUser(userData);

    const response: ApiResponse = {
      success: true,
      message: SIGNUP_ACKNOWLEDGEMENT_MESSAGE,
    };

    res.status(201).json(response);
  });

  /**
   * User login
   * POST /api/users/login
   */
  login = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const loginData: LoginRequest = req.body;

    try {
      const authResponse = await this.userService.authenticateUser(loginData);

      // Audit log: login success
      this.auditService.logLoginSuccess(authResponse.user.id, 'email', req);

      const response: ApiResponse = {
        success: true,
        data: authResponse,
        message: 'Login successful',
      };

      res.status(200).json(response);
    } catch (error) {
      // Audit log: login failure
      const reason = error instanceof Error ? error.message : 'Unknown error';
      const email = req.body?.email || 'unknown';
      this.auditService.logLoginFailure(email, reason, req);
      throw error;
    }
  });

  /**
   * Get current user profile
   * GET /api/users/me
   */
  getProfile = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    if (!req.user) {
      throw new UnauthorizedError('User not authenticated');
    }

    const user = await this.userService.findById(req.user.id);

    if (!user) {
      throw new NotFoundError('User not found');
    }

    // Get user statistics
    const stats = await this.userService.getUserStats(user.id);

    const response: ApiResponse = {
      success: true,
      data: {
        ...sanitizeUserForClient(user),
        ...profileCounts(stats),
        stats,
      },
    };

    res.status(200).json(response);
  });

  /**
   * Update user profile
   * PUT /api/users/me
   */
  updateProfile = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    if (!req.user) {
      throw new UnauthorizedError('User not authenticated');
    }

    const updateData = req.body;
    const updatedUser = await this.userService.updateProfile(req.user.id, updateData);

    // Audit log: profile update
    this.auditService.logProfileUpdated(req.user.id, Object.keys(updateData), req);

    const stats = await this.userService.getUserStats(updatedUser.id);

    const response: ApiResponse = {
      success: true,
      data: { ...sanitizeUserForClient(updatedUser), ...profileCounts(stats) },
      message: 'Profile updated successfully',
    };

    res.status(200).json(response);
  });

  /**
   * Get a public profile by username, or by user id when the param is a UUID.
   * GET /api/users/:username
   */
  getUserByUsername = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const { username } = routeParams(req);

    const user = isValidUUID(username)
      ? await this.userService.findById(username)
      : await this.userService.findByUsername(username);

    if (!user) {
      throw new NotFoundError('User not found');
    }

    // Get user statistics
    const stats = await this.userService.getUserStats(user.id);

    // Remove sensitive information for public profiles
    const publicProfile = {
      id: user.id,
      username: user.username,
      firstName: user.firstName,
      lastName: user.lastName,
      bio: user.bio,
      profileImageUrl: user.profileImageUrl,
      location: user.location,
      isVerified: user.isVerified,
      createdAt: user.createdAt,
      ...profileCounts(stats),
      stats,
    };

    const response: ApiResponse = {
      success: true,
      data: publicProfile,
    };

    res.status(200).json(response);
  });

  /**
   * Deactivate user account
   * DELETE /api/users/me
   */
  deactivateAccount = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    if (!req.user) {
      throw new UnauthorizedError('User not authenticated');
    }

    await this.userService.deactivateAccount(req.user.id);

    const response: ApiResponse = {
      success: true,
      message: 'Account deactivated successfully',
    };

    res.status(200).json(response);
  });

  /**
   * Check username availability
   * GET /api/users/check-username/:username
   *
   * Signup needs this check. It uses the `username-availability` rate-limit
   * bucket (30 requests / 15 minutes / IP) plus response jitter, separate from
   * login. The Flutter form debounces keystrokes by 500ms.
   */
  checkUsername = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const { username } = routeParams(req);

    const existingUser = await this.userService.findByUsername(username);
    const isAvailable = !existingUser;

    const response: ApiResponse = {
      success: true,
      data: {
        username,
        available: isAvailable,
      },
    };

    res.status(200).json(response);
  });

  /**
   * GET /api/users/check-email?email=...
   *
   * Kept so older clients still have a route, but the body never says whether
   * the address is registered.
   */
  checkEmail = asyncHandler(async (_req: Request, res: Response): Promise<void> => {
    const response: ApiResponse = {
      success: true,
      message: SIGNUP_ACKNOWLEDGEMENT_MESSAGE,
    };

    res.status(200).json(response);
  });

  /**
   * Get user stats by ID
   * GET /api/users/:userId/stats
   */
  getUserStats = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const { userId } = routeParams(req);

    // Validate UUID format
    if (!UUID_REGEX.test(userId)) {
      throw new BadRequestError('Invalid user ID format');
    }

    // Verify user exists
    const user = await this.userService.findById(userId);
    if (!user) {
      throw new NotFoundError('User not found');
    }

    const stats = await this.userService.getUserStats(userId);

    const response: ApiResponse = {
      success: true,
      data: stats,
    };
    // API-033: Use explicit status code
    res.status(200).json(response);
  });

  /**
   * Get concert cred stats for a user
   * GET /api/users/:userId/concert-cred
   */
  getConcertCred = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const { userId } = routeParams(req);

    // Validate UUID format
    if (!UUID_REGEX.test(userId)) {
      throw new BadRequestError('Invalid user ID format');
    }

    const concertCred = await this.statsService.getConcertCred(userId);

    const response: ApiResponse = {
      success: true,
      data: concertCred,
    };
    // API-033: Use explicit status code
    res.status(200).json(response);
  });

  /**
   * Search users by username or display name
   * GET /api/search/users?q=query&limit=20&offset=0
   */
  searchUsers = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const { q, limit = '20', offset = '0' } = req.query;

    if (!q || typeof q !== 'string' || q.length < 2) {
      throw new BadRequestError('Query must be at least 2 characters');
    }

    const parsedLimit = Math.min(Math.max(parseInt(limit as string, 10) || 20, 1), 50);
    const parsedOffset = Math.max(parseInt(offset as string, 10) || 0, 0);

    const result = await this.userService.searchUsers(q, parsedLimit, parsedOffset, req.user?.id);

    const response: ApiResponse = {
      success: true,
      data: result.users,
      pagination: {
        limit: parsedLimit,
        offset: parsedOffset,
        hasMore: result.hasMore,
      },
    };

    res.status(200).json(response);
  });

  /**
   * Upload profile image
   * POST /api/users/me/profile-image
   */
  uploadProfileImage = asyncHandler(async (req: Request, res: Response): Promise<void> => {
    if (!req.user) {
      throw new UnauthorizedError('User not authenticated');
    }

    if (!req.file) {
      throw new BadRequestError('No image file provided');
    }

    const previousUrl = req.user.profileImageUrl;
    const imageUrl = await this.storeProfileImage(req.file);

    await this.userService.updateProfile(req.user.id, { profileImageUrl: imageUrl });
    void r2Service.deleteByUrl(previousUrl);

    res.status(200).json({
      success: true,
      data: { imageUrl },
      message: 'Profile image uploaded successfully',
    });
  });

  /**
   * Keep a profile photo in R2, which survives a deploy. The local disk is only
   * for machines with no R2 configured.
   */
  private async storeProfileImage(file: NonNullable<Request['file']>): Promise<string> {
    if (!r2Service.configured) {
      const baseUrl = process.env.BASE_URL || `http://localhost:${process.env.PORT || 3000}`;
      return `${baseUrl}/api/uploads/profiles/${file.filename}`;
    }
    try {
      const image = await fs.readFile(file.path);
      return await r2Service.uploadBuffer(image, `profiles/${file.filename}`, file.mimetype);
    } finally {
      await fs.unlink(file.path).catch(() => undefined);
    }
  }
}
