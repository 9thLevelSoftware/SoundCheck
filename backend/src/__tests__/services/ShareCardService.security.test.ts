import { beforeEach, describe, expect, it, jest } from '@jest/globals';

const mockSatori = jest.fn<(...args: unknown[]) => Promise<string>>();
const mockUploadBuffer = jest.fn<(...args: unknown[]) => Promise<string>>();
const mockHeadObject = jest.fn<(...args: unknown[]) => Promise<{ exists: boolean }>>();

jest.mock('satori', () => ({
  __esModule: true,
  default: mockSatori,
}));

jest.mock('@resvg/resvg-js', () => ({
  Resvg: jest.fn().mockImplementation(() => ({
    render: () => ({
      asPng: () => Buffer.from('png'),
    }),
  })),
}));

jest.mock('../../services/R2Service', () => ({
  r2Service: {
    isReady: true,
    configured: true,
    headObject: mockHeadObject,
    uploadBuffer: mockUploadBuffer,
    getPublicUrl: (key: string) => `https://cdn.example.com/${key}`,
  },
}));

jest.mock('../../utils/logger', () => ({
  __esModule: true,
  default: {
    warn: jest.fn(),
    error: jest.fn(),
  },
}));

import { ShareCardService } from '../../services/ShareCardService';

describe('ShareCardService public card reuse', () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockSatori.mockResolvedValue('<svg></svg>');
    mockUploadBuffer.mockImplementation(async (_buffer, key) => `https://cdn.example.com/${key}`);
  });

  it('uses deterministic check-in card keys and reuses existing R2 objects', async () => {
    const service = new ShareCardService();
    const data = {
      username: 'alice',
      venueName: 'Venue',
      bandNames: ['Band'],
      date: '2026-05-17',
    } as any;

    mockHeadObject
      .mockResolvedValueOnce({ exists: false })
      .mockResolvedValueOnce({ exists: false });

    const generated = await service.generateCheckinCard('checkin-1', data);

    expect(generated).toEqual({
      ogUrl: expect.stringMatching(/cards\/checkin\/checkin-1-og-[0-9a-f]{16}\.png$/),
      storiesUrl: expect.stringMatching(/cards\/checkin\/checkin-1-stories-[0-9a-f]{16}\.png$/),
    });
    expect(mockUploadBuffer.mock.calls.map((call) => call[1])).toEqual([
      expect.stringMatching(/^cards\/checkin\/checkin-1-og-[0-9a-f]{16}\.png$/),
      expect.stringMatching(/^cards\/checkin\/checkin-1-stories-[0-9a-f]{16}\.png$/),
    ]);

    mockUploadBuffer.mockClear();
    mockHeadObject.mockResolvedValueOnce({ exists: true }).mockResolvedValueOnce({ exists: true });

    const reused = await service.generateCheckinCard('checkin-1', data);

    expect(reused).toEqual(generated);
    expect(mockUploadBuffer).not.toHaveBeenCalled();

    mockHeadObject.mockResolvedValue({ exists: false });
    const rated = await service.generateCheckinCard('checkin-1', { ...data, rating: 4.5 });
    expect(rated.ogUrl).not.toBe(generated.ogUrl);
  });

  it('uses deterministic badge card keys and reuses existing R2 objects', async () => {
    const service = new ShareCardService();
    const data = {
      username: 'alice',
      badgeName: 'Night Owl',
      badgeDescription: 'Late show',
      badgeIcon: 'moon',
    } as any;

    mockHeadObject
      .mockResolvedValueOnce({ exists: false })
      .mockResolvedValueOnce({ exists: false });

    await service.generateBadgeCard('badge-award-1', data);

    expect(mockUploadBuffer.mock.calls.map((call) => call[1])).toEqual([
      expect.stringMatching(/^cards\/badge\/badge-award-1-og-[0-9a-f]{16}\.png$/),
      expect.stringMatching(/^cards\/badge\/badge-award-1-stories-[0-9a-f]{16}\.png$/),
    ]);

    mockUploadBuffer.mockClear();
    mockHeadObject.mockResolvedValueOnce({ exists: true }).mockResolvedValueOnce({ exists: true });

    await service.generateBadgeCard('badge-award-1', data);

    expect(mockUploadBuffer).not.toHaveBeenCalled();
  });

  it('uses deterministic wrapped card keys and reuses existing R2 objects', async () => {
    const service = new ShareCardService();
    const data = {
      username: 'alice',
      year: 2026,
      totalShows: 10,
      uniqueBands: 8,
      uniqueVenues: 5,
      topGenre: 'Punk',
      topArtist: 'Band',
    } as any;

    mockHeadObject
      .mockResolvedValueOnce({ exists: false })
      .mockResolvedValueOnce({ exists: false });

    await service.generateWrappedCard('user-1', 2026, data);

    expect(mockUploadBuffer.mock.calls.map((call) => call[1])).toEqual([
      expect.stringMatching(/^cards\/wrapped\/user-1-2026-summary-og-[0-9a-f]{16}\.png$/),
      expect.stringMatching(/^cards\/wrapped\/user-1-2026-summary-stories-[0-9a-f]{16}\.png$/),
    ]);

    mockUploadBuffer.mockClear();
    mockHeadObject.mockResolvedValueOnce({ exists: true }).mockResolvedValueOnce({ exists: true });

    await service.generateWrappedCard('user-1', 2026, data);

    expect(mockUploadBuffer).not.toHaveBeenCalled();
  });

  it('uses deterministic wrapped stat card keys and reuses existing R2 objects', async () => {
    const service = new ShareCardService();
    const data = {
      username: 'alice',
      year: 2026,
      statType: 'top-artist',
      statLabel: '#1 Artist',
      statValue: 'Band',
      statDetail: 'Seen 10 times',
    } as any;

    mockHeadObject
      .mockResolvedValueOnce({ exists: false })
      .mockResolvedValueOnce({ exists: false });

    await service.generateWrappedStatCard('user-1', 2026, data);

    expect(mockUploadBuffer.mock.calls.map((call) => call[1])).toEqual([
      expect.stringMatching(/^cards\/wrapped\/user-1-2026-top-artist-og-[0-9a-f]{16}\.png$/),
      expect.stringMatching(/^cards\/wrapped\/user-1-2026-top-artist-stories-[0-9a-f]{16}\.png$/),
    ]);

    mockUploadBuffer.mockClear();
    mockHeadObject.mockResolvedValueOnce({ exists: true }).mockResolvedValueOnce({ exists: true });

    await service.generateWrappedStatCard('user-1', 2026, data);

    expect(mockUploadBuffer).not.toHaveBeenCalled();
  });
});
