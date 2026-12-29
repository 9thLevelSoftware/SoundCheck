import crypto from 'crypto';
import { Router, Request, Response, NextFunction } from 'express';
import multer from 'multer';
import { UserController } from '../controllers/UserController';
import { FollowController } from '../controllers/FollowController';
import {
  authenticateToken,
  rateLimit,
  scopedRateLimit,
  consumeScopedLimit,
  addJitter,
} from '../middleware/auth';
import { buildErrorResponse, validate } from '../middleware/validate';
import { uploadProfileImage } from '../middleware/upload';
import {
  createUserSchema,
  loginUserSchema,
  updateProfileSchema,
  checkEmailSchema,
  checkUsernameSchema,
} from '../utils/validationSchemas';
import { pushNotificationService } from '../services/PushNotificationService';
import { DataRetentionService } from '../services/DataRetentionService';
import { AuditService } from '../services/AuditService';

// Multer error handler for profile image uploads
const handleMulterError = (
  err: Error | null,
  req: Request,
  res: Response,
  next: NextFunction
): void => {
  if (err instanceof multer.MulterError) {
    if (err.code === 'LIMIT_FILE_SIZE') {
      res.status(400).json({ success: false, error: 'File too large. Maximum size is 5MB.' });
      return;
    }
    res.status(400).json({ success: false, error: err.message });
    return;
  }
  if (err) {
    res.status(400).json({ success: false, error: err.message });
    return;
  }
  next();
};

const router = Router();
const userController = new UserController();
const followController = new FollowController();
const dataRetentionService = new DataRetentionService();
const auditService = new AuditService();

// Rate limiting for auth endpoints
// Per IP, so high enough for a crowd signing in on one venue's Wi-Fi. Password
// guessing is held back per account in loginAccountLimit.
const registerRateLimit = rateLimit(15 * 60 * 1000, 20);
const loginRateLimit = rateLimit(15 * 60 * 1000, 60);

const loginAccountLimit = async (
  req: Request,
  res: Response,
  next: NextFunction
): Promise<void> => {
  const email = String(req.body.email).trim().toLowerCase();
  const subject = crypto.createHash('sha256').update(email).digest('hex');
  const { allowed } = await consumeScopedLimit('login-account', subject, 15 * 60 * 1000, 10);
  if (!allowed) {
    res.status(429).json({
      success: false,
      error: 'Too many sign-in attempts for this account. Try again in 15 minutes.',
    });
    return;
  }
  next();
};
const generalRateLimit = rateLimit(15 * 60 * 1000, 120);

// Signup username checks. Own bucket so they cannot lock out login.
// 30/15m covers a debounced typing burst without opening a high-volume oracle.
const usernameAvailabilityLimit = scopedRateLimit('username-availability', 15 * 60 * 1000, 30);

const SIGNUP_MAIL_WINDOW_MS = 15 * 60 * 1000;
const SIGNUP_MAIL_PER_IP = 5;
const SIGNUP_MAIL_PER_ADDRESS = 3;

const limitSignupMail = async (req: Request, res: Response, next: NextFunction): Promise<void> => {
  const clientIP = req.ip || req.socket.remoteAddress || 'unknown';
  const email = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';
  const addressHash = crypto.createHash('sha256').update(email).digest('hex');

  const ipLimit = await consumeScopedLimit(
    'signup-mail-ip',
    clientIP,
    SIGNUP_MAIL_WINDOW_MS,
    SIGNUP_MAIL_PER_IP
  );
  const addressLimit = await consumeScopedLimit(
    'signup-mail-address',
    addressHash,
    SIGNUP_MAIL_WINDOW_MS,
    SIGNUP_MAIL_PER_ADDRESS
  );

  if (!ipLimit.allowed || !addressLimit.allowed) {
    res.status(429).json({
      success: false,
      error: 'Too many requests, please try again later',
    });
    return;
  }

  next();
};

const canonicalizeAuthErrors = (_req: Request, res: Response, next: NextFunction): void => {
  const originalJson = res.json.bind(res);
  res.json = ((body?: any) => {
    if (
      !res.headersSent &&
      res.statusCode === 401 &&
      body?.success === false &&
      typeof body.error === 'string'
    ) {
      return originalJson(buildErrorResponse('UNAUTHORIZED', body.error));
    }
    if (
      !res.headersSent &&
      res.statusCode >= 500 &&
      body?.success === false &&
      typeof body.error === 'string'
    ) {
      return originalJson(buildErrorResponse('INTERNAL_ERROR', body.error));
    }
    return originalJson(body);
  }) as Response['json'];
  next();
};

// Public routes (no authentication required)
router.post(
  '/register',
  registerRateLimit,
  validate(createUserSchema),
  limitSignupMail,
  userController.register
);
router.post(
  '/login',
  loginRateLimit,
  validate(loginUserSchema),
  loginAccountLimit,
  userController.login
);

// Protected routes (authentication required) - MUST come before /:username
router.get('/me', authenticateToken, userController.getProfile);
router.put('/me', authenticateToken, validate(updateProfileSchema), userController.updateProfile);
router.post(
  '/me/profile-image',
  authenticateToken,
  (req: Request, res: Response, next: NextFunction) => {
    uploadProfileImage(req, res, (err) => {
      if (err) {
        return handleMulterError(err, req, res, next);
      }
      next();
    });
  },
  userController.uploadProfileImage
);
router.delete('/me', authenticateToken, userController.deactivateAccount);

// Account deletion routes (GDPR-compliant with 30-day grace period)
router.post(
  '/me/delete-account',
  authenticateToken,
  async (req: Request, res: Response, next: NextFunction) => {
    try {
      const userId = req.user?.id;
      if (!userId) {
        res.status(401).json({ success: false, error: 'Authentication required' });
        return;
      }
      const result = await dataRetentionService.requestAccountDeletion(userId);

      // Audit log: user deletion request
      auditService.logUserDeleted(userId, result.deletionRequest.scheduledFor, req);

      res.json({ success: true, data: result });
    } catch (error) {
      if (
        error instanceof Error &&
        (error.message === 'User not found' || error.message.includes('pending deletion request'))
      ) {
        res.status(400).json({ success: false, error: error.message });
        return;
      }
      next(error);
    }
  }
);

router.post(
  '/me/cancel-deletion',
  authenticateToken,
  async (req: Request, res: Response, next: NextFunction) => {
    try {
      const userId = req.user?.id;
      if (!userId) {
        res.status(401).json({ success: false, error: 'Authentication required' });
        return;
      }
      const result = await dataRetentionService.cancelDeletionRequest(userId);
      res.json({ success: true, data: result });
    } catch (error) {
      if (error instanceof Error && error.message === 'No pending deletion request found') {
        res.status(400).json({ success: false, error: error.message });
        return;
      }
      next(error);
    }
  }
);

router.get(
  '/me/deletion-status',
  authenticateToken,
  async (req: Request, res: Response, next: NextFunction) => {
    try {
      const userId = req.user?.id;
      if (!userId) {
        res.status(401).json({ success: false, error: 'Authentication required' });
        return;
      }
      const result = await dataRetentionService.getDeletionRequestStatus(userId);
      res.json({ success: true, data: result });
    } catch (error) {
      next(error);
    }
  }
);

// Device token management for push notifications - MUST come before /:username
router.post(
  '/device-token',
  canonicalizeAuthErrors,
  authenticateToken,
  async (req: Request, res: Response, next: NextFunction) => {
    try {
      const userId = req.user?.id;
      if (!userId) {
        res.status(401).json(buildErrorResponse('UNAUTHORIZED', 'Authentication required'));
        return;
      }
      const { token, platform } = req.body;

      if (!token || typeof token !== 'string' || token.trim().length === 0) {
        res
          .status(400)
          .json(
            buildErrorResponse(
              'VALIDATION_ERROR',
              'Token is required and must be a non-empty string'
            )
          );
        return;
      }

      if (!platform || !['android', 'ios'].includes(platform)) {
        res
          .status(400)
          .json(buildErrorResponse('VALIDATION_ERROR', 'Platform must be "android" or "ios"'));
        return;
      }

      await pushNotificationService.registerDeviceToken(userId, token.trim(), platform);
      res.json({ success: true });
    } catch (error) {
      next(error);
    }
  }
);

router.delete(
  '/device-token',
  canonicalizeAuthErrors,
  authenticateToken,
  async (req: Request, res: Response, next: NextFunction) => {
    try {
      const userId = req.user?.id;
      if (!userId) {
        res.status(401).json(buildErrorResponse('UNAUTHORIZED', 'Authentication required'));
        return;
      }
      const { token } = req.body;

      if (!token || typeof token !== 'string' || token.trim().length === 0) {
        res
          .status(400)
          .json(
            buildErrorResponse(
              'VALIDATION_ERROR',
              'Token is required and must be a non-empty string'
            )
          );
        return;
      }

      await pushNotificationService.removeDeviceToken(userId, token.trim());
      res.json({ success: true });
    } catch (error) {
      next(error);
    }
  }
);

// Username availability stays for signup UX. Email check does not reveal
// whether an address is registered. Both must be registered before /:username.
router.get(
  '/check-username/:username',
  usernameAvailabilityLimit,
  addJitter(50, 150),
  validate(checkUsernameSchema),
  userController.checkUsername
);
router.get(
  '/check-email',
  scopedRateLimit('signup-email-ack', 15 * 60 * 1000, 30),
  validate(checkEmailSchema),
  userController.checkEmail
);

// Followers/Following routes - use userId (UUID) for these
// These are public routes since follower/following lists are typically public info
// GET /api/users/:userId/followers - get followers of a user
router.get('/:userId/followers', generalRateLimit, followController.getFollowers);

// GET /api/users/:userId/following - get users that this user is following
router.get('/:userId/following', generalRateLimit, followController.getFollowing);

// GET /api/users/:userId/stats - get user stats by ID
router.get('/:userId/stats', authenticateToken, userController.getUserStats);

// GET /api/users/:userId/concert-cred - get concert cred stats
router.get('/:userId/concert-cred', authenticateToken, userController.getConcertCred);

// Public user profiles - MUST be last as it's a catch-all
router.get('/:username', generalRateLimit, userController.getUserByUsername);

export default router;
