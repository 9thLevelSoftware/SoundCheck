import { Router, Request, Response } from 'express';
import {
  AuthUtils,
  consumeRefreshToken,
  generateRefreshToken,
  verifyRefreshToken,
  revokeRefreshToken,
} from '../utils/auth';
import { rateLimit } from '../middleware/auth';
import { AuditService } from '../services/AuditService';
import { ApiResponse } from '../types';
import Database from '../config/database';
import logger from '../utils/logger';

const router = Router();
const auditService = new AuditService();

// Rate limiting for token endpoints (security critical)
// Per IP. Refresh tokens are long random strings, so guessing is not the risk;
// a low cap would sign out everyone behind a shared address.
const tokenRateLimit = rateLimit(15 * 60 * 1000, 300);

/**
 * POST /api/tokens/refresh
 *
 * Exchange a valid refresh token for a new access token and refresh token.
 * Implements token rotation: the old refresh token is revoked when a new one is issued.
 *
 * Request body:
 *   - refreshToken: string (required)
 *
 * Response:
 *   - accessToken: string (new JWT access token)
 *   - refreshToken: string (new refresh token)
 */
router.post('/refresh', tokenRateLimit, async (req: Request, res: Response) => {
  try {
    const { refreshToken } = req.body;

    if (!refreshToken) {
      const response: ApiResponse = {
        success: false,
        error: 'Refresh token required',
      };
      return res.status(400).json(response);
    }

    if (typeof refreshToken !== 'string') {
      const response: ApiResponse = {
        success: false,
        error: 'Invalid refresh token format',
      };
      return res.status(400).json(response);
    }

    // Token rotation in a transaction to prevent race conditions
    // If server crashes between revoking and generating, the transaction rolls back.
    const db = Database.getInstance();
    const client = await db.getClient();

    try {
      await client.query('BEGIN');

      const result = await consumeRefreshToken(refreshToken, client);
      if (!result.valid || !result.userId) {
        await client.query('ROLLBACK');
        const response: ApiResponse = {
          success: false,
          error: 'Invalid or expired refresh token',
        };
        return res.status(401).json(response);
      }

      // Fetch user to get email and username for the new access token.
      // This stays inside the token transaction so rotation observes one
      // consistent user-active check.
      const userResult = await client.query(
        'SELECT id, email, username, is_active FROM users WHERE id = $1',
        [result.userId]
      );
      const user = userResult.rows[0];
      if (!user || !user.is_active) {
        await client.query('ROLLBACK');
        const response: ApiResponse = {
          success: false,
          error: 'User not found or inactive',
        };
        return res.status(401).json(response);
      }

      // Generate new tokens
      const newAccessToken = AuthUtils.generateToken({
        userId: user.id,
        email: user.email,
        username: user.username,
      });
      const newRefreshToken = await generateRefreshToken(user.id, client);

      await client.query('COMMIT');

      const response: ApiResponse = {
        success: true,
        data: {
          accessToken: newAccessToken,
          refreshToken: newRefreshToken,
        },
      };

      res.json(response);
    } catch (txError) {
      await client.query('ROLLBACK');
      throw txError;
    } finally {
      client.release();
    }
  } catch (error) {
    // Structured error logging - don't expose stack traces
    const errorMessage = error instanceof Error ? error.message : 'Unknown error';
    logger.error('Token refresh failed', {
      error: errorMessage,
      timestamp: new Date().toISOString(),
    });
    const response: ApiResponse = {
      success: false,
      error: 'Token refresh failed',
    };
    res.status(500).json(response);
  }
});

/**
 * POST /api/tokens/revoke
 *
 * Revoke a refresh token (logout).
 * Can be called with an invalid/expired token without error (idempotent).
 *
 * Request body:
 *   - refreshToken: string (optional - if not provided, just returns success)
 */
router.post('/revoke', tokenRateLimit, async (req: Request, res: Response) => {
  try {
    const { refreshToken } = req.body;

    let userId: string | undefined;
    if (refreshToken && typeof refreshToken === 'string') {
      // Get user ID before revoking (for audit logging)
      const result = await verifyRefreshToken(refreshToken);
      userId = result.userId;

      await revokeRefreshToken(refreshToken);
    }

    // Audit log: logout (if we have a userId)
    if (userId) {
      auditService.logLogout(userId, req);
    }

    const response: ApiResponse = {
      success: true,
      data: { message: 'Token revoked' },
    };

    res.json(response);
  } catch (error) {
    // Structured error logging - don't expose stack traces
    const errorMessage = error instanceof Error ? error.message : 'Unknown error';
    logger.error('Token revocation failed', {
      error: errorMessage,
      timestamp: new Date().toISOString(),
    });
    const response: ApiResponse = {
      success: false,
      error: 'Token revocation failed',
    };
    res.status(500).json(response);
  }
});

export default router;
