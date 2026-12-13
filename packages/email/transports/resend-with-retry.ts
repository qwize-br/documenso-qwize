import { createHash, randomUUID } from 'node:crypto';

import { ResendTransport } from '@documenso/nodemailer-resend';
import type { SentMessageInfo, Transport } from 'nodemailer';
import type MailMessage from 'nodemailer/lib/mailer/mail-message';
import type { CreateEmailRequestOptions, Resend } from 'resend';

import { getEmailSendScope } from './send-scope';

export type EmailRetryPolicy = {
  /** Total attempts, the first one included. */
  maxAttempts: number;
  /** Each attempt is aborted after this long, so a connection that never answers cannot hang. */
  attemptTimeoutMs: number;
  /** Budget for the whole send, waits included. No attempt runs past it. */
  totalTimeoutMs: number;
  /** An attempt is not started with less budget than this left. */
  minAttemptMs: number;
  baseDelayMs: number;
  maxDelayMs: number;
};

/**
 * Used when nothing marked the send as background work: tRPC routes, auth emails and any other
 * request that waits for the email. Worst case around 20s.
 */
export const SYNC_EMAIL_RETRY_POLICY: EmailRetryPolicy = {
  maxAttempts: 5,
  attemptTimeoutMs: 8_000,
  totalTimeoutMs: 20_000,
  minAttemptMs: 2_000,
  baseDelayMs: 1_000,
  maxDelayMs: 8_000,
};

/**
 * Used inside background jobs (see runInEmailSendScope). Nobody waits on the response, and the
 * job runner re-runs the job right away on failure, so the budget is longer.
 */
export const BACKGROUND_EMAIL_RETRY_POLICY: EmailRetryPolicy = {
  maxAttempts: 8,
  attemptTimeoutMs: 10_000,
  totalTimeoutMs: 60_000,
  minAttemptMs: 2_000,
  baseDelayMs: 1_000,
  maxDelayMs: 15_000,
};

const RETRYABLE_STATUS_CODES = new Set([502, 503, 504]);

// @documenso/nodemailer-resend turns a Resend SDK error into `[<statusCode ?? 500>]: <name> <message>`.
const NODEMAILER_RESEND_ERROR = /^\[(\d{3})\]: (\S+) ([\s\S]*)$/;

// The Resend SDK catches any exception thrown by fetch (DNS, connect, reset, TLS, abort) and returns
// this error with statusCode null, which the transport prints as 500.
const RESEND_FETCH_FAILED_MESSAGE = 'Unable to fetch data.';

export class EmailAttemptTimeoutError extends Error {
  constructor(timeoutMs: number) {
    super(`Resend request timed out after ${timeoutMs}ms`);
    this.name = 'EmailAttemptTimeoutError';
  }
}

/**
 * True only for failures where the request did not get an answer (network error, timeout) or got
 * a 502/503/504. Validation errors, other 4xx and other 5xx are never retried.
 */
export const isRetryableResendError = (error: unknown): boolean => {
  if (error instanceof EmailAttemptTimeoutError) {
    return true;
  }

  if (!(error instanceof Error)) {
    return false;
  }

  const match = NODEMAILER_RESEND_ERROR.exec(error.message);

  if (!match) {
    return false;
  }

  const [, statusCode, name, message] = match;

  if (RETRYABLE_STATUS_CODES.has(Number(statusCode))) {
    return true;
  }

  return statusCode === '500' && name === 'application_error' && message.startsWith(RESEND_FETCH_FAILED_MESSAGE);
};

/**
 * Same key for the same scope and the same request body. Buffers (attachments) are hashed so the
 * key does not depend on how they serialize.
 */
const buildIdempotencyKey = (scope: string, payload: unknown): string => {
  const body = JSON.stringify(payload, function (this: Record<string, unknown>, key, value: unknown) {
    const raw = this[key];

    return Buffer.isBuffer(raw) ? createHash('sha256').update(raw).digest('hex') : value;
  });

  return `documenso:${scope}:${createHash('sha256').update(body).digest('hex').slice(0, 40)}`;
};

type ResendEmails = Pick<Resend['emails'], 'send'>;

/**
 * @documenso/nodemailer-resend calls `emails.send(payload)` with no request options, so there is
 * no public way to pass the Idempotency-Key or an AbortSignal. Its client is read here and its
 * `send` is wrapped to add them. The contract test fails if the package stops working this way.
 */
const getResendEmails = (transport: ResendTransport): ResendEmails | null => {
  const client: unknown = Reflect.get(transport, '_client');
  const emails: unknown = client && typeof client === 'object' ? Reflect.get(client, 'emails') : null;

  if (!emails || typeof emails !== 'object' || typeof Reflect.get(emails, 'send') !== 'function') {
    return null;
  }

  // eslint-disable-next-line @typescript-eslint/consistent-type-assertions
  return emails as ResendEmails;
};

type RetryDeps = {
  sleep: (ms: number) => Promise<void>;
  now: () => number;
  random: () => number;
};

const defaultDeps: RetryDeps = {
  sleep: async (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
  now: () => Date.now(),
  random: () => Math.random(),
};

export type ResendTransportWithRetryOptions = {
  apiKey: string;
  syncPolicy?: EmailRetryPolicy;
  backgroundPolicy?: EmailRetryPolicy;
  deps?: Partial<RetryDeps>;
};

/**
 * Resend transport that retries network failures and 502/503/504 answers.
 *
 * Every attempt of a message sends the same Idempotency-Key, so Resend accepts it once even when an
 * earlier attempt reached it and only the answer was lost. Inside a background job the key comes
 * from the job id and the request body, so a re-run of the job does not send the email again.
 */
export const createResendTransportWithRetry = ({
  apiKey,
  syncPolicy = SYNC_EMAIL_RETRY_POLICY,
  backgroundPolicy = BACKGROUND_EMAIL_RETRY_POLICY,
  deps = {},
}: ResendTransportWithRetryOptions): Transport<SentMessageInfo> => {
  const { sleep, now, random } = { ...defaultDeps, ...deps };

  const inner = ResendTransport.makeTransport({ apiKey });
  const emails = getResendEmails(inner);

  if (!emails) {
    console.error('[EMAIL]: Could not attach Idempotency-Key to @documenso/nodemailer-resend, sending without retries');

    return inner;
  }

  // Set right before each attempt calls the inner transport, which calls emails.send synchronously.
  let pendingRequest: { idempotencyScope: string; signal: AbortSignal; used: boolean } | null = null;

  const originalSend = emails.send.bind(emails);

  emails.send = (payload, options?: CreateEmailRequestOptions) => {
    const request = pendingRequest;

    if (!request) {
      return originalSend(payload, options);
    }

    request.used = true;

    return originalSend(payload, {
      ...options,
      idempotencyKey: buildIdempotencyKey(request.idempotencyScope, payload),
      signal: request.signal,
    });
  };

  const attemptOnce = async (mail: MailMessage, idempotencyScope: string, timeoutMs: number) =>
    new Promise<SentMessageInfo>((resolve, reject) => {
      const controller = new AbortController();

      const timer = setTimeout(() => {
        const error = new EmailAttemptTimeoutError(timeoutMs);

        controller.abort(error);
        reject(error);
      }, timeoutMs);

      const request = { idempotencyScope, signal: controller.signal, used: false };

      pendingRequest = request;

      try {
        inner.send(mail, (error, info) => {
          clearTimeout(timer);

          if (error) {
            reject(error);
            return;
          }

          resolve(info);
        });
      } catch (error) {
        clearTimeout(timer);
        reject(error);
      } finally {
        pendingRequest = null;
      }

      if (!request.used) {
        // The request went out without the Idempotency-Key, so it must not be repeated.
        clearTimeout(timer);
        reject(new Error('[EMAIL]: Resend request was sent without Idempotency-Key, not retrying'));
      }
    });

  const sendWithRetry = async (mail: MailMessage): Promise<SentMessageInfo> => {
    const scope = getEmailSendScope();
    const policy = scope ? backgroundPolicy : syncPolicy;
    const idempotencyScope = scope ? scope.idempotencyScope : randomUUID();
    const label = scope ? ` (${scope.idempotencyScope})` : '';

    const startedAt = now();
    const deadline = startedAt + policy.totalTimeoutMs;

    for (let attempt = 1; ; attempt++) {
      const attemptStartedAt = now();
      const timeoutMs = Math.max(1, Math.min(policy.attemptTimeoutMs, deadline - attemptStartedAt));

      try {
        return await attemptOnce(mail, idempotencyScope, timeoutMs);
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error);
        const failedAfterMs = now() - attemptStartedAt;

        if (!isRetryableResendError(error)) {
          throw error;
        }

        const backoff = Math.min(policy.baseDelayMs * 2 ** (attempt - 1), policy.maxDelayMs);
        const delay = Math.round(backoff * (0.8 + random() * 0.4));
        const remainingAfterDelay = deadline - now() - delay;

        if (attempt >= policy.maxAttempts || remainingAfterDelay < policy.minAttemptMs) {
          console.error(
            `[EMAIL]: Resend failed, giving up after ${attempt} attempts in ${now() - startedAt}ms${label}: ${message}`,
          );

          throw error;
        }

        console.warn(
          `[EMAIL]: Resend attempt ${attempt}/${policy.maxAttempts} failed after ${failedAfterMs}ms${label}, retrying in ${delay}ms: ${message}`,
        );

        await sleep(delay);
      }
    }
  };

  return {
    name: inner.name,
    version: inner.version,
    send: (mail, callback) => {
      sendWithRetry(mail).then(
        (info) => callback(null, info),
        (error: Error) => callback(error),
      );
    },
  };
};
