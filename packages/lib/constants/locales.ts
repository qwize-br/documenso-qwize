import { z } from 'zod';

import { env } from '../utils/env';

export const SUPPORTED_LANGUAGE_CODES = ['de', 'en', 'fr', 'es', 'it', 'nl', 'pl', 'pt-BR', 'ja', 'ko', 'zh'] as const;

export type SupportedLanguageCodes = (typeof SUPPORTED_LANGUAGE_CODES)[number];

/**
 * Idioma usado quando a pessoa nao escolheu um (cookie) e o navegador nao anuncia
 * nenhum idioma suportado. Fork QWize: pt-BR por padrao, ajustavel por
 * NEXT_PUBLIC_DEFAULT_LOCALE. Valores fora de SUPPORTED_LANGUAGE_CODES caem em pt-BR.
 */
export const getDefaultLanguage = (): SupportedLanguageCodes => {
  const configured = env('NEXT_PUBLIC_DEFAULT_LOCALE');

  return SUPPORTED_LANGUAGE_CODES.find((code) => code === configured) ?? 'pt-BR';
};

export const APP_I18N_OPTIONS = {
  supportedLangs: SUPPORTED_LANGUAGE_CODES,
  sourceLang: 'en',
  defaultLocale: 'en-US',
} as const;

export const ZSupportedLanguageCodeSchema = z.enum(SUPPORTED_LANGUAGE_CODES).catch('en');
