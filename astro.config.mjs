import { defineConfig } from 'astro/config';
import sitemap from '@astrojs/sitemap';

export default defineConfig({
  site: 'https://www.credit-taux-service.fr',
  integrations: [sitemap()],
  trailingSlash: 'always',
  build: {
    format: 'directory',
  },
  // Anciennes URLs du site 2018 → nouvelles pages (préservation SEO)
  redirects: {
    '/presentation/': '/presentation/qui-sommes-nous/',
    '/presentation/nos-agences/': '/nos-agences/',
    '/nos-offres/': '/nos-offres/pret-credit-immobilier/',
  },
});
