import type { SVGAttributes } from 'react';

import { QWIZE_LOGO_ICON } from './branding-logo-data';

export type LogoProps = SVGAttributes<SVGSVGElement>;

export const BrandingLogoIcon = ({ ...props }: LogoProps) => {
  return (
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 84 84" role="img" aria-label="QWize" {...props}>
      <image href={QWIZE_LOGO_ICON} width="84" height="84" />
    </svg>
  );
};
