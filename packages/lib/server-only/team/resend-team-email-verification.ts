import { getEmailDeliveryState } from '@documenso/email/transports/resend-with-retry';
import { TEAM_MEMBER_ROLE_PERMISSIONS_MAP } from '@documenso/lib/constants/teams';
import { AppError } from '@documenso/lib/errors/app-error';
import { createTokenVerification } from '@documenso/lib/utils/token-verification';
import { prisma } from '@documenso/prisma';

import { buildTeamWhereQuery } from '../../utils/teams';
import { sendTeamEmailVerificationEmail } from './create-team-email-verification';

export type ResendTeamMemberInvitationOptions = {
  userId: number;
  teamId: number;
};

/**
 * Resend a team email verification with a new token.
 */
export const resendTeamEmailVerification = async ({
  userId,
  teamId,
}: ResendTeamMemberInvitationOptions): Promise<void> => {
  const team = await prisma.team.findFirst({
    where: buildTeamWhereQuery({
      teamId,
      userId,
      roles: TEAM_MEMBER_ROLE_PERMISSIONS_MAP['MANAGE_TEAM'],
    }),
    include: {
      emailVerification: true,
    },
  });

  if (!team) {
    throw new AppError('TeamNotFound', {
      message: 'User is not a member of the team.',
    });
  }

  const { emailVerification } = team;

  if (!emailVerification) {
    throw new AppError('VerificationNotFound', {
      message: 'No team email verification exists for this team.',
    });
  }

  const { token, expiresAt } = createTokenVerification({ hours: 1 });

  await prisma.teamEmailVerification.update({
    where: {
      teamId,
    },
    data: {
      token,
      expiresAt,
    },
  });

  // Send email outside any transaction to avoid holding a connection
  // open during network I/O.
  try {
    await sendTeamEmailVerificationEmail(emailVerification.email, token, team);
  } catch (error) {
    // Put the previous link back only when the transport says the email certainly did not go out.
    // After a timeout or network error the new link may have arrived, so it stays valid. Only if
    // the token is still ours, so a concurrent resend is not undone.
    if (getEmailDeliveryState(error) !== 'not-sent') {
      throw error;
    }

    await prisma.teamEmailVerification
      .updateMany({
        where: {
          teamId,
          token,
        },
        data: {
          token: emailVerification.token,
          expiresAt: emailVerification.expiresAt,
        },
      })
      .catch((restoreError) =>
        console.error('[TEAM_EMAIL]: Could not restore the previous verification token', restoreError),
      );

    throw error;
  }
};
