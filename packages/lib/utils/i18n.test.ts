import { afterEach, describe, expect, it } from 'vitest';

import { getDefaultLanguage } from '../constants/locales';
import { extractLocaleData } from './i18n';

const detect = (acceptLanguage?: string) =>
  extractLocaleData({
    headers: new Headers(acceptLanguage === undefined ? {} : { 'accept-language': acceptLanguage }),
  }).lang;

describe('extractLocaleData', () => {
  afterEach(() => {
    delete process.env.NEXT_PUBLIC_DEFAULT_LOCALE;
  });

  it('uses pt-BR when the header is missing', () => {
    expect(detect()).toBe('pt-BR');
  });

  it('uses pt-BR when no language in the header is supported', () => {
    expect(detect('ru-RU,ru;q=0.9')).toBe('pt-BR');
  });

  it('detects pt-BR from the browser', () => {
    expect(detect('pt-BR,pt;q=0.9,en;q=0.8')).toBe('pt-BR');
    expect(detect('pt-PT')).toBe('pt-BR');
  });

  it('keeps detecting other supported languages', () => {
    expect(detect('en-US,en;q=0.9')).toBe('en');
    expect(detect('de-AT,de;q=0.9')).toBe('de');
    expect(detect('fr')).toBe('fr');
  });

  it('honours NEXT_PUBLIC_DEFAULT_LOCALE and ignores invalid values', () => {
    process.env.NEXT_PUBLIC_DEFAULT_LOCALE = 'en';
    expect(detect('ru')).toBe('en');

    process.env.NEXT_PUBLIC_DEFAULT_LOCALE = 'xx';
    expect(getDefaultLanguage()).toBe('pt-BR');
  });
});
