import * as appleSignin from 'apple-signin-auth';
import crypto from 'crypto';
import jwt from 'jsonwebtoken';
import { AppleTokenService } from '../../services/AppleTokenService';

jest.mock('../../utils/logger', () => ({
  __esModule: true,
  default: { error: jest.fn(), info: jest.fn(), warn: jest.fn() },
}));

const names = ['APPLE_BUNDLE_ID', 'APPLE_TEAM_ID', 'APPLE_KEY_ID', 'APPLE_PRIVATE_KEY'] as const;

/** The package keeps its own reference to fetch, and this hook to replace it. */
const setFetch = (appleSignin as unknown as { _setFetch: (fn: unknown) => void })._setFetch;

/** Uses the real apple-signin-auth package; only the network is replaced. */
describe('AppleTokenService', () => {
  const saved = Object.fromEntries(names.map((name) => [name, process.env[name]]));
  const fetchMock = jest.fn();
  const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', {
    namedCurve: 'P-256',
    privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
    publicKeyEncoding: { type: 'spki', format: 'pem' },
  });

  beforeEach(() => {
    process.env.APPLE_BUNDLE_ID = 'com.test.app';
    process.env.APPLE_TEAM_ID = 'TEAM';
    process.env.APPLE_KEY_ID = 'KEY';
    process.env.APPLE_PRIVATE_KEY = privateKey.replace(/\n/g, '\\n');
    fetchMock.mockReset();
    setFetch(fetchMock);
  });

  afterAll(() => {
    setFetch(global.fetch);
    for (const name of names) {
      if (saved[name] === undefined) delete process.env[name];
      else process.env[name] = saved[name];
    }
  });

  const reply = (body: string) => fetchMock.mockResolvedValue({ text: async () => body });

  it('exchanges a code with a signed client secret', async () => {
    reply(JSON.stringify({ refresh_token: 'refresh' }));
    await expect(new AppleTokenService().exchangeCode('code')).resolves.toBe('refresh');

    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe('https://appleid.apple.com/auth/token');
    expect(init.body.get('code')).toBe('code');
    const claims = jwt.verify(init.body.get('client_secret'), publicKey) as jwt.JwtPayload;
    expect(claims).toMatchObject({ iss: 'TEAM', sub: 'com.test.app' });
  });

  it('returns null when Apple refuses the code', async () => {
    reply(JSON.stringify({ error: 'invalid_grant' }));
    await expect(new AppleTokenService().exchangeCode('code')).resolves.toBeNull();
  });

  it('reports whether a revocation worked', async () => {
    reply('');
    await expect(new AppleTokenService().revoke('refresh')).resolves.toBe(true);
    expect(fetchMock.mock.calls[0][0]).toBe('https://appleid.apple.com/auth/revoke');
    reply(JSON.stringify({ error: 'invalid_client' }));
    await expect(new AppleTokenService().revoke('refresh')).resolves.toBe(false);
  });

  it('does nothing without credentials', async () => {
    delete process.env.APPLE_PRIVATE_KEY;
    await expect(new AppleTokenService().exchangeCode('code')).resolves.toBeNull();
    await expect(new AppleTokenService().revoke('refresh')).resolves.toBe(false);
    expect(fetchMock).not.toHaveBeenCalled();
  });
});
