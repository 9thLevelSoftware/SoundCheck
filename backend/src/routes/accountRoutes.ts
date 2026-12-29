/**
 * Account settings for the signed-in user.
 *
 * GET    /api/account                    - linked sign-ins, and whether to show admin tools
 * POST   /api/account/password           - change password
 * POST   /api/account/email              - send a code to a new address
 * POST   /api/account/email/confirm      - confirm the code
 * POST   /api/account/social/google      - link Google
 * POST   /api/account/social/apple       - link Apple
 * DELETE /api/account/social/:provider   - unlink
 */
import { Router, Request, Response } from 'express';
import { z } from 'zod';
import { authenticateToken } from '../middleware/auth';
import { createPerUserRateLimit } from '../middleware/perUserRateLimit';
import { validate } from '../middleware/validate';
import { AccountSecurityService } from '../services/user/AccountSecurityService';
import { OAuthStateError, SocialAuthService, SocialProfile } from '../services/SocialAuthService';
import { AuditService } from '../services/AuditService';
import { asyncHandler } from '../utils/asyncHandler';
import { BadRequestError } from '../utils/errors';
import { newPasswordSchema } from '../utils/validationSchemas';
import { appleAuthFields, googleAuthFields } from './socialAuthRoutes';

const router = Router();
const accountSecurity = new AccountSecurityService();
const socialAuth = new SocialAuthService();
const audit = new AuditService();

// Guesses at the current password or an emailed code are counted here.
const sensitiveLimit = createPerUserRateLimit({
  maxRequests: 10,
  windowMs: 15 * 60 * 1000,
  message: 'Too many attempts. Try again in 15 minutes.',
});
// Each of these sends a message to an address the user typed.
const emailCodeLimit = createPerUserRateLimit({
  maxRequests: 5,
  windowMs: 60 * 60 * 1000,
  message: 'Too many codes requested. Try again in an hour.',
});

const password = z.string().min(1, 'Password is required').max(200);

router.use(authenticateToken);

router.get(
  '/',
  asyncHandler(async (req: Request, res: Response): Promise<void> => {
    res.json({
      success: true,
      data: {
        isAdmin: req.user!.isAdmin === true,
        linkedProviders: await socialAuth.getLinkedProviders(req.user!.id),
        availableProviders: socialAuth.getAvailableProviders(),
      },
    });
  })
);

router.post(
  '/password',
  sensitiveLimit,
  validate(
    z.object({
      body: z.object({ currentPassword: password, newPassword: newPasswordSchema }),
    })
  ),
  asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const { currentPassword, newPassword } = req.body;
    const tokens = await accountSecurity.changePassword(req.user!.id, currentPassword, newPassword);
    audit.logCredentialChange(req.user!.id, 'password_changed', req);
    res.json({ success: true, data: tokens });
  })
);

router.post(
  '/email',
  emailCodeLimit,
  validate(
    z.object({
      body: z.object({
        newEmail: z.string().trim().email('Please provide a valid email address').max(255),
        password,
      }),
    })
  ),
  asyncHandler(async (req: Request, res: Response): Promise<void> => {
    await accountSecurity.requestEmailChange(req.user!.id, req.body.newEmail, req.body.password);
    res.json({
      success: true,
      message: 'If that address can be used, a code is on its way to it.',
    });
  })
);

router.post(
  '/email/confirm',
  sensitiveLimit,
  validate(
    z.object({ body: z.object({ code: z.string().regex(/^\d{6}$/, 'Enter the 6 digits') }) })
  ),
  asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const result = await accountSecurity.confirmEmailChange(req.user!.id, req.body.code);
    audit.logCredentialChange(req.user!.id, 'email_changed', req);
    res.json({ success: true, data: result });
  })
);

async function verifyForLink(verify: () => Promise<SocialProfile | null>): Promise<SocialProfile> {
  let profile: SocialProfile | null = null;
  try {
    profile = await verify();
  } catch (error) {
    if (error instanceof OAuthStateError) {
      throw new BadRequestError('That took too long. Please try again.');
    }
  }
  if (!profile) throw new BadRequestError('The sign-in could not be verified');
  return profile;
}

router.post(
  '/social/google',
  sensitiveLimit,
  validate(z.object({ body: googleAuthFields })),
  asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const { idToken, state } = req.body;
    const profile = await verifyForLink(() => socialAuth.verifyGoogleToken(idToken, state));
    await socialAuth.linkToUser(req.user!.id, profile);
    audit.logSocialAuthLinked(req.user!.id, 'google', req);
    res.json({ success: true });
  })
);

router.post(
  '/social/apple',
  sensitiveLimit,
  validate(z.object({ body: appleAuthFields })),
  asyncHandler(async (req: Request, res: Response): Promise<void> => {
    const { identityToken, state, authorizationCode } = req.body;
    const profile = await verifyForLink(() =>
      socialAuth.verifyAppleToken(identityToken, undefined, state)
    );
    await socialAuth.linkToUser(req.user!.id, profile, authorizationCode);
    audit.logSocialAuthLinked(req.user!.id, 'apple', req);
    res.json({ success: true });
  })
);

router.delete(
  '/social/:provider',
  sensitiveLimit,
  validate(
    z.object({
      params: z.object({ provider: z.enum(['google', 'apple']) }),
      body: z.object({ password }),
    })
  ),
  asyncHandler(async (req: Request, res: Response): Promise<void> => {
    // A known password proves the person can still sign in afterwards.
    await accountSecurity.assertPassword(req.user!.id, req.body.password);
    const provider = req.params.provider as 'google' | 'apple';
    await socialAuth.unlink(req.user!.id, provider);
    audit.logCredentialChange(req.user!.id, `${provider}_unlinked`, req);
    res.json({ success: true });
  })
);

export default router;
