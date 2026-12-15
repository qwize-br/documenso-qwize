import { AsyncLocalStorage } from 'node:async_hooks';

export type EmailSendScope = {
  /**
   * Stable id of the unit of work that sends the email, such as a background job id. Re-runs of
   * the same unit reuse it, so the Resend Idempotency-Key stays the same and a re-run does not
   * send the email again.
   */
  idempotencyScope: string;
};

// Kept on globalThis so that a second copy of this module (different bundles) shares the store.
const STORAGE_KEY = Symbol.for('documenso.email.send-scope');

const globalStore = globalThis as typeof globalThis & {
  [STORAGE_KEY]?: AsyncLocalStorage<EmailSendScope>;
};

if (!globalStore[STORAGE_KEY]) {
  globalStore[STORAGE_KEY] = new AsyncLocalStorage<EmailSendScope>();
}

const storage = globalStore[STORAGE_KEY];

/**
 * Runs `fn` as background work: emails sent inside it get the longer background retry budget and
 * an Idempotency-Key derived from `idempotencyScope` and the message content.
 *
 * Only the local job provider (packages/lib/jobs/client/local.ts, the default) calls this. With
 * NEXT_PRIVATE_JOBS_PROVIDER=bullmq or inngest, emails sent by jobs use the sync policy and a new
 * key per sendMail, so a job re-run can send the email again, as before this transport existed.
 */
export const runInEmailSendScope = <T>(scope: EmailSendScope, fn: () => T): T => storage.run(scope, fn);

export const getEmailSendScope = (): EmailSendScope | undefined => storage.getStore();
