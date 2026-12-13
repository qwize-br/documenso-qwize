import { AsyncLocalStorage } from 'node:async_hooks';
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

// Resend answers this while it still processes an earlier request with the same Idempotency-Key.
// Its docs say it is safe to retry, and the key guarantees a single email.
const RESEND_CONCURRENT_IDEMPOTENT_REQUEST = 'concurrent_idempotent_requests';

export class EmailAttemptTimeoutError extends Error {
  constructor(timeoutMs: number) {
    super(`Resend request timed out after ${timeoutMs}ms`);
    this.name = 'EmailAttemptTimeoutError';
  }
}

export class EmailIdempotencyKeyMissingError extends Error {
  constructor() {
    super('[EMAIL]: Refusing to call Resend without an Idempotency-Key');
    this.name = 'EmailIdempotencyKeyMissingError';
  }
}

/**
 * True only when repeating with the same Idempotency-Key is safe and may help: no answer (network
 * error, timeout), 502/503/504, a 5xx JSON body that did not come from the Resend API (no `name`,
 * so a gateway in between), or Resend's 409 concurrent_idempotent_requests. Validation errors,
 * other 4xx and Resend's own 5xx are never retried.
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

  if (statusCode === '409') {
    return name === RESEND_CONCURRENT_IDEMPOTENT_REQUEST;
  }

  if (statusCode !== '500') {
    return false;
  }

  // Resend API errors always carry a name. A JSON body without one (and so without statusCode,
  // printed as 500) came from a proxy or gateway in front of the API.
  return (name === 'application_error' && message.startsWith(RESEND_FETCH_FAILED_MESSAGE)) || name === 'undefined';
};

/**
 * What a failed send means for the recipient, set on the error the transport rejects with.
 * - `not-sent`: Resend certainly did not send it (rejected locally or with a 4xx, and no earlier
 *   attempt could have reached it).
 * - `unknown`: some attempt may have been accepted (timeout, network error, 5xx, 409 concurrent).
 */
export type EmailDeliveryState = 'not-sent' | 'unknown';

const DELIVERY_STATE = Symbol.for('documenso.email.delivery-state');

const setDeliveryState = (error: unknown, state: EmailDeliveryState) => {
  if (error instanceof Error) {
    Object.defineProperty(error, DELIVERY_STATE, { value: state, configurable: true });
  }
};

/** `undefined` when the error did not come from this transport (other transports, render errors). */
export const getEmailDeliveryState = (error: unknown): EmailDeliveryState | undefined => {
  if (!(error instanceof Error)) {
    return undefined;
  }

  const state: unknown = Reflect.get(error, DELIVERY_STATE);

  return state === 'not-sent' || state === 'unknown' ? state : undefined;
};

const isCertainlyNotSent = (error: unknown): boolean => {
  if (error instanceof EmailAttemptTimeoutError || !(error instanceof Error)) {
    return false;
  }

  const match = NODEMAILER_RESEND_ERROR.exec(error.message);

  // Not a Resend answer: thrown by the transport before the request (missing to/from, bad
  // attachment) or the missing-key refusal.
  if (!match) {
    return true;
  }

  const [, statusCode, name] = match;
  const status = Number(statusCode);

  return status >= 400 && status < 500 && name !== RESEND_CONCURRENT_IDEMPOTENT_REQUEST;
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

type AttemptRequest = { idempotencyScope: string; signal: AbortSignal };

/**
 * Resend transport that retries network failures, 502/503/504 and 409 concurrent answers.
 *
 * Every attempt of a message sends the same Idempotency-Key, so Resend accepts it once even when an
 * earlier attempt reached it and only the answer was lost. Inside a background job the key comes
 * from the job id and the request body, so a re-run of the job does not send the email again.
 * A call to Resend that is not tied to an attempt is refused, so no email goes out without a key.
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
    // Same as before this transport existed: one attempt, no key, no retries.
    console.error('[EMAIL]: Could not attach Idempotency-Key to @documenso/nodemailer-resend, sending without retries');

    return inner;
  }

  // Ties each Resend call to the attempt that made it, even if the inner transport reaches
  // emails.send after an await.
  const attemptStorage = new AsyncLocalStorage<AttemptRequest>();

  const originalSend = emails.send.bind(emails);

  emails.send = (payload, options?: CreateEmailRequestOptions) => {
    const request = attemptStorage.getStore();

    if (!request) {
      return Promise.reject(new EmailIdempotencyKeyMissingError());
    }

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

      try {
        attemptStorage.run({ idempotencyScope, signal: controller.signal }, () => {
          inner.send(mail, (error, info) => {
            clearTimeout(timer);

            if (error) {
              reject(error);
              return;
            }

            resolve(info);
          });
        });
      } catch (error) {
        clearTimeout(timer);
        reject(error);
      }
    });

  const sendWithRetry = async (mail: MailMessage): Promise<SentMessageInfo> => {
    const scope = getEmailSendScope();
    const policy = scope ? backgroundPolicy : syncPolicy;
    const idempotencyScope = scope ? scope.idempotencyScope : randomUUID();
    const label = scope ? ` (${scope.idempotencyScope})` : '';

    const startedAt = now();
    const deadline = startedAt + policy.totalTimeoutMs;
    let mayHaveBeenSent = false;

    for (let attempt = 1; ; attempt++) {
      const attemptStartedAt = now();
      const timeoutMs = Math.max(1, Math.min(policy.attemptTimeoutMs, deadline - attemptStartedAt));

      try {
        return await attemptOnce(mail, idempotencyScope, timeoutMs);
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error);
        const failedAfterMs = now() - attemptStartedAt;

        mayHaveBeenSent ||= !isCertainlyNotSent(error);

        if (!isRetryableResendError(error)) {
          setDeliveryState(error, mayHaveBeenSent ? 'unknown' : 'not-sent');

          throw error;
        }

        const backoff = Math.min(policy.baseDelayMs * 2 ** (attempt - 1), policy.maxDelayMs);
        const delay = Math.round(backoff * (0.8 + random() * 0.4));
        const remainingAfterDelay = deadline - now() - delay;

        if (attempt >= policy.maxAttempts || remainingAfterDelay < policy.minAttemptMs) {
          console.error(
            `[EMAIL]: Resend failed, giving up after ${attempt} attempts in ${now() - startedAt}ms${label}: ${message}`,
          );

          setDeliveryState(error, 'unknown');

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
