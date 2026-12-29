import { generateKeyPairSync } from 'crypto';

// Uses the real firebase-admin package: a mock hid that a major version had
// removed the API this service called, which left push off in production.
describe('PushNotificationService with the installed firebase-admin', () => {
  const original = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;

  afterEach(() => {
    if (original === undefined) delete process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
    else process.env.FIREBASE_SERVICE_ACCOUNT_JSON = original;
  });

  async function isAvailable(config: string | undefined): Promise<boolean> {
    if (config === undefined) delete process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
    else process.env.FIREBASE_SERVICE_ACCOUNT_JSON = config;
    let available = false;
    await jest.isolateModulesAsync(async () => {
      const { pushNotificationService } = await import('../../services/PushNotificationService');
      available = pushNotificationService.isAvailable;
    });
    return available;
  }

  it('initializes from a service account', async () => {
    const { privateKey } = generateKeyPairSync('rsa', {
      modulusLength: 2048,
      publicKeyEncoding: { type: 'spki', format: 'pem' },
      privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
    });
    const account = {
      type: 'service_account',
      project_id: 'soundcheck-test',
      client_email: 'firebase@example.com',
      private_key: privateKey,
    };
    expect(await isAvailable(JSON.stringify(account))).toBe(true);
  });

  it('reports push as unavailable when the credentials are missing or unusable', async () => {
    expect(await isAvailable(undefined)).toBe(false);
    expect(await isAvailable('{}')).toBe(false);
  });
});
