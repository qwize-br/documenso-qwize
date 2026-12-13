import {
  createResendTransportWithRetry,
  type EmailRetryPolicy,
  getEmailDeliveryState,
  isRetryableResendError,
} from '@documenso/email/transports/resend-with-retry';
import { runInEmailSendScope } from '@documenso/email/transports/send-scope';
import { ResendTransport } from '@documenso/nodemailer-resend';
import { createTransport } from 'nodemailer';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

/**
 * Contract tests: the real @documenso/nodemailer-resend and resend SDK run against a fake
 * `fetch`, so a change in how they report errors or build the request breaks these tests.
 */

type FetchCall = { url: string; headers: Headers; body: string };

type FetchStep = Response | Error | 'hang' | 'hang-ignoring-abort';

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

const ok = () => json(200, { id: 'email-id' });

const html = (status: number) => new Response('<html>Bad gateway</html>', { status });

const networkError = () =>
  new TypeError('fetch failed', { cause: Object.assign(new Error('getaddrinfo EAI_AGAIN'), { code: 'EAI_AGAIN' }) });

const policy: EmailRetryPolicy = {
  maxAttempts: 5,
  attemptTimeoutMs: 8_000,
  totalTimeoutMs: 20_000,
  minAttemptMs: 2_000,
  baseDelayMs: 1_000,
  maxDelayMs: 8_000,
};

const message = {
  from: 'QWize <noreply@example.com>',
  to: 'signer@example.com',
  subject: 'Please sign',
  html: '<p>Sign</p>',
  text: 'Sign',
};

let calls: FetchCall[] = [];

const stubFetch = (steps: FetchStep[]) => {
  const fetchMock = vi.fn((url: string, init: RequestInit): Promise<Response> => {
    calls.push({ url, headers: new Headers(init.headers), body: String(init.body) });

    const step = steps.shift() ?? ok();

    if (step === 'hang') {
      return new Promise<Response>((_resolve, reject) => {
        init.signal?.addEventListener('abort', () => reject(init.signal?.reason));
      });
    }

    if (step === 'hang-ignoring-abort') {
      return new Promise<Response>(() => undefined);
    }

    return step instanceof Error ? Promise.reject(step) : Promise.resolve(step);
  });

  vi.stubGlobal('fetch', fetchMock);

  return fetchMock;
};

const build = (overrides: { syncPolicy?: EmailRetryPolicy; backgroundPolicy?: EmailRetryPolicy } = {}) => {
  const clock = { t: 0 };
  const sleep = vi.fn((ms: number) => {
    clock.t += ms;

    return Promise.resolve();
  });

  const mailer = createTransport(
    createResendTransportWithRetry({
      apiKey: 're_test',
      syncPolicy: overrides.syncPolicy ?? policy,
      backgroundPolicy: overrides.backgroundPolicy ?? policy,
      deps: { sleep, now: () => clock.t, random: () => 0.5 },
    }),
  );

  return { mailer, sleep, clock };
};

const idempotencyKeys = () => calls.map((call) => call.headers.get('idempotency-key'));

beforeEach(() => {
  calls = [];
  vi.spyOn(console, 'warn').mockImplementation(() => undefined);
  vi.spyOn(console, 'error').mockImplementation(() => undefined);
});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('error format of nodemailer-resend + resend SDK (contract)', () => {
  const errorFor = (step: FetchStep): Promise<unknown> => {
    stubFetch([step]);

    const { mailer } = build({ syncPolicy: { ...policy, maxAttempts: 1 } });

    return mailer.sendMail(message).then(
      () => null,
      (error: unknown) => error,
    );
  };

  it.each([
    ['fetch exception (DNS)', networkError(), '[500]: application_error Unable to fetch data.', true],
    ['502 without JSON (proxy)', html(502), '[502]: application_error', true],
    ['503 without JSON', html(503), '[503]: application_error', true],
    ['504 without JSON', html(504), '[504]: application_error', true],
    [
      '503 with JSON',
      json(503, { statusCode: 503, name: 'service_unavailable', message: 'Down' }),
      '[503]: service_unavailable',
      true,
    ],
    [
      '200 with unreadable body',
      new Response('{"id":', { status: 200 }),
      '[500]: application_error Unable to fetch',
      true,
    ],
    [
      '500 internal_server_error',
      json(500, { statusCode: 500, name: 'internal_server_error', message: 'Boom' }),
      '[500]: internal_server_error Boom',
      false,
    ],
    ['500 without JSON', html(500), '[500]: application_error Internal server error', false],
    [
      '422 validation_error',
      json(422, { statusCode: 422, name: 'validation_error', message: 'Invalid `to` field.' }),
      '[422]: validation_error',
      false,
    ],
    [
      '429 rate_limit_exceeded',
      json(429, { statusCode: 429, name: 'rate_limit_exceeded', message: 'Too many requests' }),
      '[429]: rate_limit_exceeded',
      false,
    ],
    [
      '409 concurrent_idempotent_requests',
      json(409, { statusCode: 409, name: 'concurrent_idempotent_requests', message: 'In progress' }),
      '[409]: concurrent_idempotent_requests',
      true,
    ],
    [
      '409 invalid_idempotent_request',
      json(409, { statusCode: 409, name: 'invalid_idempotent_request', message: 'Different body' }),
      '[409]: invalid_idempotent_request',
      false,
    ],
    ['502 from a gateway with JSON body', json(502, { message: 'Bad gateway' }), '[500]: undefined Bad gateway', true],
    [
      '401 missing_api_key',
      json(401, { statusCode: 401, name: 'missing_api_key', message: 'No key' }),
      '[401]:',
      false,
    ],
  ])('%s', async (_label, step, expectedPrefix, retryable) => {
    const error = await errorFor(step);

    expect(error).toBeInstanceOf(Error);
    expect((error as Error).message.startsWith(expectedPrefix)).toBe(true);
    expect(isRetryableResendError(error)).toBe(retryable);
  });

  it('sends the Idempotency-Key and the message to the Resend API', async () => {
    stubFetch([ok()]);

    const { mailer } = build();

    await expect(mailer.sendMail(message)).resolves.toMatchObject({ messageId: 'email-id' });

    expect(calls).toHaveLength(1);
    expect(calls[0].url).toMatch(/\/emails$/);
    expect(calls[0].headers.get('idempotency-key')).toMatch(/^documenso:[\w-]+:[0-9a-f]{40}$/);
    expect(JSON.parse(calls[0].body)).toMatchObject({ to: ['signer@example.com'], subject: 'Please sign' });
  });

  it('does not treat unrelated errors as retryable', () => {
    expect(isRetryableResendError(new Error('Missing required fields "to" or "from"'))).toBe(false);
    expect(isRetryableResendError(new Error('Attachment content must be a string or a buffer'))).toBe(false);
    expect(isRetryableResendError('[500]: application_error Unable to fetch data.')).toBe(false);
    expect(isRetryableResendError(null)).toBe(false);
  });
});

describe('createResendTransportWithRetry', () => {
  it('sends once when the first attempt works', async () => {
    const fetchMock = stubFetch([ok()]);
    const { mailer, sleep } = build();

    await mailer.sendMail(message);

    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(sleep).not.toHaveBeenCalled();
  });

  it('retries network failures and 502/503/504, then succeeds with the same Idempotency-Key', async () => {
    const fetchMock = stubFetch([networkError(), html(502), html(503), ok()]);
    const { mailer, sleep } = build();

    await expect(mailer.sendMail(message)).resolves.toMatchObject({ messageId: 'email-id' });

    expect(fetchMock).toHaveBeenCalledTimes(4);
    expect(sleep.mock.calls.map(([ms]) => ms)).toEqual([1_000, 2_000, 4_000]);
    expect(new Set(idempotencyKeys()).size).toBe(1);
    expect(idempotencyKeys()[0]).toBeTruthy();
    expect(new Set(calls.map((call) => call.body)).size).toBe(1);
  });

  it('retries 409 concurrent_idempotent_requests with the same key', async () => {
    const fetchMock = stubFetch([
      json(409, { statusCode: 409, name: 'concurrent_idempotent_requests', message: 'In progress' }),
      ok(),
    ]);
    const { mailer } = build();

    await expect(mailer.sendMail(message)).resolves.toMatchObject({ messageId: 'email-id' });
    expect(fetchMock).toHaveBeenCalledTimes(2);
    expect(new Set(idempotencyKeys()).size).toBe(1);
  });

  it('gives up after maxAttempts', async () => {
    const fetchMock = stubFetch(Array.from({ length: 10 }, networkError));
    const { mailer } = build();

    await expect(mailer.sendMail(message)).rejects.toThrow('[500]: application_error Unable to fetch data.');
    expect(fetchMock).toHaveBeenCalledTimes(5);
  });

  it('does not retry 4xx', async () => {
    const fetchMock = stubFetch([
      json(422, { statusCode: 422, name: 'validation_error', message: 'Invalid `to` field.' }),
      ok(),
    ]);
    const { mailer, sleep } = build();

    await expect(mailer.sendMail(message)).rejects.toThrow('[422]: validation_error');
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(sleep).not.toHaveBeenCalled();
  });

  it('does not retry invalid messages', async () => {
    const fetchMock = stubFetch([]);
    const { mailer } = build();

    await expect(mailer.sendMail({ ...message, to: undefined })).rejects.toThrow();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('still sends the key when the inner transport calls Resend after an await', async () => {
    const originalSend = ResendTransport.prototype.send;

    vi.spyOn(ResendTransport.prototype, 'send').mockImplementation(function (this: ResendTransport, mail, callback) {
      void Promise.resolve().then(() => originalSend.call(this, mail, callback));
    });

    stubFetch([networkError(), ok()]);
    const { mailer } = build();

    await expect(mailer.sendMail(message)).resolves.toMatchObject({ messageId: 'email-id' });
    expect(calls).toHaveLength(2);
    expect(calls.every((call) => call.headers.get('idempotency-key'))).toBe(true);
    expect(new Set(idempotencyKeys()).size).toBe(1);
  });

  it('refuses to call Resend outside an attempt, so nothing goes out without a key', async () => {
    const originalSend = ResendTransport.prototype.send;
    const detached: Array<() => void> = [];

    // Simulates a version that queues the request and sends it from another async context.
    vi.spyOn(ResendTransport.prototype, 'send').mockImplementation(function (this: ResendTransport, mail, callback) {
      detached.push(() => originalSend.call(this, mail, callback));
    });

    const fetchMock = stubFetch([ok()]);
    const { mailer, sleep } = build();

    const sending = mailer.sendMail(message).then(
      () => null,
      (error: unknown) => error,
    );

    await vi.waitFor(() => expect(detached).toHaveLength(1));
    detached[0]();

    const error = await sending;

    expect(error).toBeInstanceOf(Error);
    expect((error as Error).message).toContain('without an Idempotency-Key');
    expect(getEmailDeliveryState(error)).toBe('not-sent');
    expect(fetchMock).not.toHaveBeenCalled();
    expect(sleep).not.toHaveBeenCalled();
  });

  it.each([
    [
      '4xx on the first attempt',
      [json(422, { statusCode: 422, name: 'validation_error', message: 'Bad' })],
      'not-sent',
    ],
    [
      '4xx after a network error',
      [networkError(), json(429, { statusCode: 429, name: 'rate_limit_exceeded', message: 'Slow down' })],
      'unknown',
    ],
    [
      '500 internal_server_error',
      [json(500, { statusCode: 500, name: 'internal_server_error', message: 'x' })],
      'unknown',
    ],
    ['network errors until the limit', Array.from({ length: 10 }, networkError), 'unknown'],
  ])('marks the delivery state: %s', async (_label, steps, expected) => {
    stubFetch(steps);
    const { mailer } = build();

    const error = await mailer.sendMail(message).then(
      () => null,
      (rejection: unknown) => rejection,
    );

    expect(getEmailDeliveryState(error)).toBe(expected);
  });

  it('marks a local validation error as not sent', async () => {
    stubFetch([]);
    const { mailer } = build();

    const error = await mailer.sendMail({ ...message, to: undefined }).then(
      () => null,
      (rejection: unknown) => rejection,
    );

    expect(getEmailDeliveryState(error)).toBe('not-sent');
  });

  it('stops before the total budget runs out when attempts are slow', async () => {
    const { mailer, clock } = build();

    // Each failed attempt takes 6s (slow DNS). Attempts start at 0, 7 and 15s; at 21s + 4s wait the
    // budget of 20s is gone.
    const fetchMock = vi.fn(() => {
      clock.t += 6_000;

      return Promise.reject(networkError());
    });
    vi.stubGlobal('fetch', fetchMock);

    await expect(mailer.sendMail(message)).rejects.toThrow('Unable to fetch data');
    expect(fetchMock).toHaveBeenCalledTimes(3);
  });

  it('uses a new Idempotency-Key for each message outside a job', async () => {
    stubFetch([ok(), ok()]);
    const { mailer } = build();

    await mailer.sendMail(message);
    await mailer.sendMail(message);

    const [first, second] = idempotencyKeys();

    expect(first).not.toEqual(second);
  });

  it('reuses the Idempotency-Key when a job re-runs and sends the same message', async () => {
    stubFetch([ok(), ok(), ok(), ok()]);
    const { mailer } = build();

    const runJob = async (jobId: string, to = message.to) =>
      runInEmailSendScope({ idempotencyScope: `job:${jobId}` }, async () => mailer.sendMail({ ...message, to }));

    await runJob('job-1');
    await runJob('job-1');
    await runJob('job-1', 'other@example.com');
    await runJob('job-2');

    const [first, rerun, otherRecipient, otherJob] = idempotencyKeys();

    expect(rerun).toEqual(first);
    expect(otherRecipient).not.toEqual(first);
    expect(otherJob).not.toEqual(first);
  });

  it('uses the background policy inside a job', async () => {
    const fetchMock = stubFetch(Array.from({ length: 10 }, networkError));
    const { mailer } = build({ backgroundPolicy: { ...policy, maxAttempts: 7, totalTimeoutMs: 60_000 } });

    await expect(
      runInEmailSendScope({ idempotencyScope: 'job:1' }, async () => mailer.sendMail(message)),
    ).rejects.toThrow();
    expect(fetchMock).toHaveBeenCalledTimes(7);
  });
});

describe('per-attempt timeout (real timers)', () => {
  const fastPolicy: EmailRetryPolicy = {
    maxAttempts: 3,
    attemptTimeoutMs: 50,
    totalTimeoutMs: 1_000,
    minAttemptMs: 10,
    baseDelayMs: 1,
    maxDelayMs: 1,
  };

  const buildReal = () =>
    createTransport(createResendTransportWithRetry({ apiKey: 're_test', syncPolicy: fastPolicy }));

  it('aborts a request that never answers and retries with the same key', async () => {
    const fetchMock = stubFetch(['hang', 'hang', ok()]);
    const startedAt = Date.now();

    await expect(buildReal().sendMail(message)).resolves.toMatchObject({ messageId: 'email-id' });

    expect(fetchMock).toHaveBeenCalledTimes(3);
    expect(Date.now() - startedAt).toBeLessThan(900);
    expect(new Set(idempotencyKeys()).size).toBe(1);
    expect(calls.every((call) => call.headers.get('idempotency-key'))).toBe(true);
  });

  it('times out even if the request ignores the abort signal', async () => {
    const fetchMock = stubFetch(['hang-ignoring-abort', 'hang-ignoring-abort', 'hang-ignoring-abort']);
    const startedAt = Date.now();

    await expect(buildReal().sendMail(message)).rejects.toThrow('timed out after 50ms');

    expect(fetchMock).toHaveBeenCalledTimes(3);
    expect(Date.now() - startedAt).toBeLessThan(900);
  });
});
