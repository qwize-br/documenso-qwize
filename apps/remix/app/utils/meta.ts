import { NEXT_PUBLIC_WEBAPP_URL } from '@documenso/lib/constants/app';
import { i18n, type MessageDescriptor } from '@lingui/core';

export const appMetaTags = (title?: MessageDescriptor) => {
  const description = 'QWize Assinaturas: envie, assine e acompanhe documentos online de forma simples e segura.';

  return [
    {
      title: title ? `${i18n._(title)} - QWize Assinaturas` : 'QWize Assinaturas',
    },
    {
      name: 'description',
      content: description,
    },
    {
      name: 'keywords',
      content: 'QWize, assinatura eletrônica, assinatura de documentos, documentos online, assinaturas',
    },
    {
      name: 'author',
      content: 'QWize',
    },
    {
      name: 'robots',
      content: 'index, follow',
    },
    {
      property: 'og:title',
      content: 'QWize Assinaturas',
    },
    {
      property: 'og:description',
      content: description,
    },
    {
      property: 'og:image',
      content: `${NEXT_PUBLIC_WEBAPP_URL()}/opengraph-image.jpg`,
    },
    {
      property: 'og:type',
      content: 'website',
    },
    {
      name: 'twitter:card',
      content: 'summary_large_image',
    },
    {
      name: 'twitter:description',
      content: description,
    },
    {
      name: 'twitter:image',
      content: `${NEXT_PUBLIC_WEBAPP_URL()}/opengraph-image.jpg`,
    },
  ];
};
