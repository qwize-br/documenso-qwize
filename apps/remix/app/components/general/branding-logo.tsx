import type { SVGAttributes } from 'react';

import { QWIZE_LOGO_DARK_THEME, QWIZE_LOGO_LIGHT_THEME } from './branding-logo-data';

export type LogoProps = SVGAttributes<SVGSVGElement>;

const LOGO_STYLES = `
.qz-logo-dark{display:none}
.dark .qz-logo-dark{display:inline}
.dark .qz-logo-light{display:none}
`;

export const BrandingLogo = ({ ...props }: LogoProps) => {
  return (
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 307 96" role="img" aria-label="QWize" {...props}>
      <style>{LOGO_STYLES}</style>
      <image className="qz-logo-light" href={QWIZE_LOGO_LIGHT_THEME} width="307" height="96" />
      <image className="qz-logo-dark" href={QWIZE_LOGO_DARK_THEME} width="307" height="96" />
    </svg>
  );
};
