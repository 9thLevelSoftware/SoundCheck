import appleSignin from 'apple-signin-auth';
import logger from '../utils/logger';

/**
 * Exchanges and revokes Apple sign-in tokens. App Store rule 5.1.1(v) requires
 * apps that offer Sign in with Apple to revoke it when an account is deleted.
 *
 * Needs APPLE_BUNDLE_ID, APPLE_TEAM_ID, APPLE_KEY_ID and APPLE_PRIVATE_KEY (the
 * contents of the .p8 key). Without them sign-in still works and this does nothing.
 */
export class AppleTokenService {
  isConfigured(): boolean {
    return Boolean(
      process.env.APPLE_BUNDLE_ID &&
      process.env.APPLE_TEAM_ID &&
      process.env.APPLE_KEY_ID &&
      process.env.APPLE_PRIVATE_KEY
    );
  }

  private credentials(): { clientID: string; clientSecret: string } {
    const clientID = process.env.APPLE_BUNDLE_ID!;
    return {
      clientID,
      clientSecret: appleSignin.getClientSecret({
        clientID,
        teamID: process.env.APPLE_TEAM_ID!,
        keyIdentifier: process.env.APPLE_KEY_ID!,
        // Hosting dashboards store the key on one line with literal \n
        privateKey: process.env.APPLE_PRIVATE_KEY!.replace(/\\n/g, '\n'),
        expAfter: 300,
      }),
    };
  }

  /**
   * Trade a one-time authorization code for a refresh token. Returns null on
   * failure, because the sign-in itself has already been verified.
   */
  async exchangeCode(code: string): Promise<string | null> {
    if (!this.isConfigured()) return null;
    try {
      const response = await appleSignin.getAuthorizationToken(code, {
        ...this.credentials(),
        redirectUri: '',
      });
      if (!response.refresh_token) {
        logger.error('Apple did not return a refresh token');
        return null;
      }
      return response.refresh_token;
    } catch (error) {
      logger.error('Apple authorization code exchange failed', {
        error: error instanceof Error ? error.message : String(error),
      });
      return null;
    }
  }

  /** Returns false when Apple could not be told, so the caller can log it. */
  async revoke(refreshToken: string): Promise<boolean> {
    if (!this.isConfigured()) return false;
    try {
      // The library resolves with Apple's error body instead of rejecting.
      const response = await appleSignin.revokeAuthorizationToken(refreshToken, {
        ...this.credentials(),
        tokenTypeHint: 'refresh_token',
      });
      if (response?.error) throw new Error(String(response.error));
      return true;
    } catch (error) {
      logger.error('Apple token revocation failed', {
        error: error instanceof Error ? error.message : String(error),
      });
      return false;
    }
  }
}
