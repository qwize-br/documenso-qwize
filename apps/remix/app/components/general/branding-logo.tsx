import type { SVGAttributes } from 'react';

import { QWIZE_LOGO_DARK_THEME, QWIZE_LOGO_LIGHT_THEME } from './branding-logo-data';

export type LogoProps = SVGAttributes<SVGSVGElement> & {
  /** `onPrimary`: logo escuro nos dois temas, para uso sobre fundo `bg-primary`. */
  variant?: 'default' | 'onPrimary';
};

export const BrandingLogo = ({ variant = 'default', ...props }: LogoProps) => {
  if (variant === 'onPrimary') {
    return (
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 307 96" role="img" aria-label="QWize" {...props}>
        <image href={QWIZE_LOGO_LIGHT_THEME} width="307" height="96" />
      </svg>
    );
  }

  return (
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 307 96" role="img" aria-label="QWize" {...props}>
      <image className="dark:hidden" href={QWIZE_LOGO_LIGHT_THEME} width="307" height="96" />
      <image className="hidden dark:inline" href={QWIZE_LOGO_DARK_THEME} width="307" height="96" />
    </svg>
  );
};
