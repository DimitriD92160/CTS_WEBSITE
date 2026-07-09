# Crédit Taux Service — nouveau site

Refonte du site [credit-taux-service.fr](https://www.credit-taux-service.fr) en site statique
[Astro](https://astro.build) — issue de l'audit complet documenté dans [`AUDIT.md`](./AUDIT.md).

## Démarrer

```bash
npm install
npm run dev      # serveur de développement sur http://localhost:4321
npm run build    # build de production dans dist/
npm run preview  # prévisualisation du build
```

## Où modifier quoi

| Quoi | Où |
|---|---|
| Agences (adresses, téléphones), coordonnées, ORIAS | `src/data/site.js` |
| **Barème des taux (à mettre à jour chaque mois)** | `src/data/site.js` → `TAUX` |
| Textes des pages | `src/pages/**/*.astro` |
| Design (couleurs, boutons, typographie) | `src/styles/global.css` |
| En-tête / pied de page | `src/components/Header.astro`, `Footer.astro` |

## ⚠️ Avant la mise en ligne

1. **Compléter le numéro ORIAS** dans `src/data/site.js` (obligation légale IOBSP — vérifiable sur orias.fr).
2. **Renseigner le barème des taux** et sa date (`TAUX` dans `src/data/site.js`).
3. **Brancher le formulaire d'étude** : renseigner `FORM_ENDPOINT` dans
   `src/pages/nos-offres/demande-d-une-etude-en-ligne.astro` (webhook n8n, Formspree…).
   Sans endpoint, le formulaire ouvre un e-mail pré-rempli vers l'agence choisie.
4. Créer une image de partage `public/images/og-image.png` (1200×630).
5. Mettre en place les redirections 301 des anciennes URLs côté hébergeur si besoin
   (les principales sont déjà gérées dans `astro.config.mjs`).
6. Vérifier le site dans Google Search Console et soumettre `sitemap-index.xml`.

## Ce que cette refonte apporte (vs site 2018)

- HTML statique ultra-rapide, zéro CMS exposé, zéro jQuery
- SEO : titles/descriptions uniques, JSON-LD (FinancialService par agence, FAQ, JobPosting),
  sitemap automatique, 5 pages locales `courtier-immobilier-<ville>`, vraie page 404
- RGPD : aucun cookie tiers, aucune police externe, politique de confidentialité complète
- Conformité IOBSP : mentions ORIAS, art. L.322-2 et avertissements crédit dans le footer et les pages
- Accessibilité : zoom libre, navigation clavier, alt, lien d'évitement
- Simulateur de mensualités interactif orienté conversion (vanilla JS, ~1 Ko)
