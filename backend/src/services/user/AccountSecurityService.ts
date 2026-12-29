import crypto from 'crypto';
import Database from '../../config/database';
import { EmailService } from '../EmailService';
import { AuthUtils, generateRefreshToken, revokeAllUserTokens } from '../../utils/auth';
import { isPgErrorCode, clientStatusError } from '../../utils/errors';
import { logError, logInfo } from '../../utils/logger';

const CODE_TTL_MS = 15 * 60 * 1000;
const MAX_CODE_ATTEMPTS = 5;

function hashCode(userId: string, code: string): string {
  return crypto.createHash('sha256').update(`${userId}:${code}`).digest('hex');
}

/** Changes to how a signed-in person gets into their account. */
export class AccountSecurityService {
  private db = Database.getInstance();

  constructor(private emailService: EmailService = new EmailService()) {}

  /** Throws 400, because clients treat 401 as an expired session. */
  async assertPassword(userId: string, password: string): Promise<void> {
    const result = await this.db.query('SELECT password_hash FROM users WHERE id = $1', [userId]);
    const hash = result.rows[0]?.password_hash as string | null | undefined;
    if (!hash || !(await AuthUtils.comparePassword(password, hash))) {
      throw clientStatusError(400, 'That password is not correct');
    }
  }

  /**
   * Set a new password and sign out every other device. Returns new tokens so
   * the device that made the change stays signed in.
   */
  async changePassword(
    userId: string,
    currentPassword: string,
    newPassword: string
  ): Promise<{ token: string; refreshToken: string }> {
    await this.assertPassword(userId, currentPassword);
    const validation = AuthUtils.validatePassword(newPassword);
    if (!validation.isValid) {
      throw clientStatusError(400, validation.errors.join('. '));
    }

    const passwordHash = await AuthUtils.hashPassword(newPassword);
    const updated = await this.db.query(
      `UPDATE users SET password_hash = $1, credentials_changed_at = CURRENT_TIMESTAMP,
              updated_at = CURRENT_TIMESTAMP
       WHERE id = $2
       RETURNING email, username`,
      [passwordHash, userId]
    );
    await this.db.query(
      'UPDATE password_reset_tokens SET used_at = CURRENT_TIMESTAMP WHERE user_id = $1 AND used_at IS NULL',
      [userId]
    );
    await revokeAllUserTokens(userId);
    logInfo('Password changed', { userId });

    const { email, username } = updated.rows[0];
    return {
      token: AuthUtils.generateToken({ userId, email, username }),
      refreshToken: await generateRefreshToken(userId),
    };
  }

  /**
   * Send a code to the new address. An address that already has an account gets
   * the same answer and no mail, so this cannot be used to look addresses up.
   */
  async requestEmailChange(userId: string, newEmail: string, password: string): Promise<void> {
    if (!this.emailService.isConfigured()) {
      throw clientStatusError(503, 'Email cannot be changed right now. Try again later.');
    }
    await this.assertPassword(userId, password);

    const email = newEmail.trim().toLowerCase();
    const existing = await this.db.query('SELECT id FROM users WHERE LOWER(email) = $1', [email]);
    if (existing.rows[0]?.id === userId) {
      throw clientStatusError(400, 'That is already your email address');
    }

    const code = crypto.randomInt(0, 1_000_000).toString().padStart(6, '0');
    await this.db.query(
      `INSERT INTO email_change_requests (user_id, new_email, code_hash, expires_at)
       VALUES ($1, $2, $3, $4)
       ON CONFLICT (user_id) DO UPDATE SET
         new_email = EXCLUDED.new_email, code_hash = EXCLUDED.code_hash,
         expires_at = EXCLUDED.expires_at, attempts = 0, created_at = CURRENT_TIMESTAMP`,
      [userId, email, hashCode(userId, code), new Date(Date.now() + CODE_TTL_MS)]
    );
    if (existing.rows.length > 0) {
      logInfo('Email change requested for an address already in use', { userId });
      return;
    }
    await this.emailService.sendEmailChangeCode(email, code);
  }

  /** Confirm the code and move the account to the new address. */
  async confirmEmailChange(userId: string, code: string): Promise<{ email: string }> {
    const invalid = clientStatusError(400, 'That code is wrong or has expired');

    // Counting the attempt first keeps parallel guesses inside the limit.
    const attempt = await this.db.query(
      `UPDATE email_change_requests SET attempts = attempts + 1
       WHERE user_id = $1 AND attempts < $2 AND expires_at > CURRENT_TIMESTAMP
       RETURNING new_email, code_hash`,
      [userId, MAX_CODE_ATTEMPTS]
    );
    const request = attempt.rows[0];
    if (
      !request ||
      !crypto.timingSafeEqual(Buffer.from(request.code_hash), Buffer.from(hashCode(userId, code)))
    ) {
      throw invalid;
    }

    const current = await this.db.query('SELECT email FROM users WHERE id = $1', [userId]);
    try {
      await this.db.query(
        'UPDATE users SET email = $1, updated_at = CURRENT_TIMESTAMP WHERE id = $2',
        [request.new_email, userId]
      );
    } catch (error) {
      if (isPgErrorCode(error, '23505')) throw invalid;
      throw error;
    }
    await this.db.query('DELETE FROM email_change_requests WHERE user_id = $1', [userId]);
    // Reset links already mailed to the old address must stop working.
    await this.db.query(
      'UPDATE password_reset_tokens SET used_at = CURRENT_TIMESTAMP WHERE user_id = $1 AND used_at IS NULL',
      [userId]
    );
    logInfo('Account email changed', { userId });

    try {
      await this.emailService.sendEmailChangedNotice(current.rows[0].email);
    } catch {
      logError('Could not notify the previous address of an email change', { userId });
    }
    return { email: request.new_email };
  }
}
