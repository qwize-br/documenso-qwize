import { beforeEach, describe, expect, it, vi } from 'vitest';

const prismaMock = vi.hoisted(() => ({
  team: { findFirst: vi.fn() },
  teamEmailVerification: { update: vi.fn(), updateMany: vi.fn() },
}));

const sendMock = vi.hoisted(() => vi.fn());

vi.mock('@documenso/prisma', () => ({ prisma: prismaMock }));

vi.mock('./create-team-email-verification', () => ({ sendTeamEmailVerificationEmail: sendMock }));

const { resendTeamEmailVerification } = await import('./resend-team-email-verification');

const previousExpiresAt = new Date('2026-12-12T12:00:00Z');

describe('resendTeamEmailVerification', () => {
  beforeEach(() => {
    vi.clearAllMocks();

    prismaMock.team.findFirst.mockResolvedValue({
      id: 1,
      emailVerification: { email: 'team@example.com', token: 'old-token', expiresAt: previousExpiresAt },
    });
    prismaMock.teamEmailVerification.update.mockResolvedValue({});
    prismaMock.teamEmailVerification.updateMany.mockResolvedValue({ count: 1 });
  });

  it('keeps the new token when the email is sent', async () => {
    sendMock.mockResolvedValue(undefined);

    await resendTeamEmailVerification({ userId: 1, teamId: 1 });

    expect(prismaMock.teamEmailVerification.update).toHaveBeenCalledTimes(1);
    expect(prismaMock.teamEmailVerification.updateMany).not.toHaveBeenCalled();
  });

  it('restores the previous token when the email fails', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => undefined);
    sendMock.mockRejectedValue(new Error('[500]: application_error Unable to fetch data.'));

    await expect(resendTeamEmailVerification({ userId: 1, teamId: 1 })).rejects.toThrow('Unable to fetch data');

    const newToken = prismaMock.teamEmailVerification.update.mock.calls[0][0].data.token;

    expect(newToken).not.toBe('old-token');
    expect(prismaMock.teamEmailVerification.updateMany).toHaveBeenCalledWith({
      where: { teamId: 1, token: newToken },
      data: { token: 'old-token', expiresAt: previousExpiresAt },
    });
  });
});
