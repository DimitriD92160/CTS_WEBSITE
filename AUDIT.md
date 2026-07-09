# Audit complet — credit-taux-service.fr

**Date de l'audit :** 9 juillet 2026
**Site audité :** https://www.credit-taux-service.fr
**Activité :** Courtage en prêts immobiliers, assurance de prêt et rachat de crédits — agences à Angers, Cholet, La Rochelle, Laval, Saumur et Porto (PT)
**Méthode :** analyse à distance du site en production (HTML source, en-têtes HTTP, poids des ressources, 10 pages parcourues, robots.txt, sitemap, mentions légales, redirections)

---

## 1. Synthèse exécutive

| Thème | Note | Constat en une phrase |
|---|---|---|
| Technique / infrastructure | 🔴 3/10 | CMS e-majine daté (template 2018), jQuery 1.10 de 2013, aucun outil de mesure d'audience |
| SEO on-page | 🔴 3/10 | Title d'accueil sans mot-clé, meta description identique sur toutes les pages, aucune donnée structurée |
| SEO local | 🔴 2/10 | Aucune page dédiée par ville alors que c'est le levier n°1 d'un courtier multi-agences |
| Performance | 🟠 5/10 | Images non optimisées (~515 Ko), pas de lazy loading, JS bloquant |
| UX / design | 🟠 4/10 | Design de 2018, calculatrice basique, pas d'avis clients, taux affichés obsolètes |
| Accessibilité | 🔴 3/10 | Zoom mobile bloqué, images sans alt, structure Hn incohérente |
| Conformité (RGPD + réglementaire) | 🔴 2/10 | **Numéro ORIAS absent des mentions légales**, widget Facebook sans consentement, mentions RGPD datées |

**Verdict global : le site remplit encore sa fonction de vitrine, mais il est techniquement figé en 2018, quasi invisible sur les recherches locales (« courtier immobilier Angers », etc.), et présente des non-conformités réglementaires à corriger en priorité.** Une refonte est recommandée ; en attendant, une série de corrections rapides peut être appliquée sur le site actuel (voir roadmap, section 9).

---

## 2. Audit technique

### 2.1 Stack identifiée

| Élément | Constat | Source |
|---|---|---|
| CMS | **e-majine** (Medialibs), core `2.17c` | Mentions légales + chemins `/core/2.17c/` |
| Conception | Mediapilote Angers, template `CreditTauxService2018` | Mentions légales + chemin CSS |
| Serveur | Apache, PHP (cookie `PHPSESSID`), hébergé OVH Roubaix | En-têtes HTTP + mentions légales |
| JavaScript | **jQuery 1.10 (2013)** + jquery-migrate + `wom.js` | `<script src="/script-jquery-1.10.0">` |
| Protocole | HTTP/2 actif, HTTPS OK | En-têtes HTTP |

### 2.2 Problèmes relevés

1. **jQuery 1.10 (2013) est obsolète et comporte des failles XSS connues** (CVE-2015-9251, CVE-2019-11358, CVE-2020-11022/11023). À défaut de refonte, une mise à jour vers jQuery 3.7 s'impose.
2. **`Strict-Transport-Security: max-age=600`** : 10 minutes, autant dire inexistant. Recommandé : `max-age=31536000; includeSubDomains`.
3. **Aucun outil d'analytics** (ni GA4, ni Matomo) : impossible de mesurer le trafic, les conversions ou l'effet d'une amélioration. C'est le préalable à tout le reste.
4. **Liens sortants en `http://`** vers le site portugais (`http://www.credito-taxa-servico.pt/`) alors qu'il répond en HTTPS.
5. **Erreurs 404 gérées en redirection 301 vers l'accueil** (« soft 404 ») : mauvaise pratique SEO — Google recommande un vrai code 404 avec une page d'erreur utile.
6. **En-têtes de sécurité incomplets** : pas de `Content-Security-Policy`, pas de `Referrer-Policy`, `X-XSS-Protection` dupliqué (en-tête d'ailleurs déprécié).
7. Points positifs : redirections http→https et non-www→www propres (301), `X-Content-Type-Options: nosniff` et `X-Frame-Options: sameorigin` présents, canonical présent.

---

## 3. Audit SEO on-page

### 3.1 Balises title — le problème n°1

Le title est la balise la plus importante du SEO. Constat sur les pages analysées :

| Page | Title actuel | Title recommandé |
|---|---|---|
| Accueil | `Crédit Taux Service` | `Courtier en prêt immobilier à Angers, Cholet, Laval, La Rochelle \| Crédit Taux Service` |
| /nos-offres/pret-credit-immobilier/ | `Prêt / Crédit Immobilier` | `Prêt immobilier au meilleur taux — courtier à Angers et Pays de la Loire \| CTS` |
| /nos-offres/assurance-de-pret/ | `Assurance de prêts` | `Assurance de prêt immobilier : économisez jusqu'à 50 % \| Crédit Taux Service` |
| /nos-offres/rachat-de-credits/ | `Rachat de crédits` | `Rachat et regroupement de crédits à Angers \| Crédit Taux Service` |
| /presentation/nos-agences/ | `Nos agences` | `Nos agences de courtage : Angers, Cholet, Laval, La Rochelle, Saumur \| CTS` |

Aucun title ne contient à la fois le métier (« courtier », « prêt immobilier ») et la géographie (Angers…), qui sont pourtant les deux composantes de toutes les requêtes cibles.

### 3.2 Meta descriptions

**La même meta description est utilisée sur les 10 pages testées** (celle de l'accueil, dupliquée partout). Chaque page doit avoir une description unique de 150-160 caractères avec un appel à l'action (« Étude gratuite », « Devis en 24 h »).

### 3.3 Structure des titres (Hn)

- `/contactez-nous/` : **aucun H1**.
- Accueil : plusieurs H2 vides (`<h2></h2>`), mauvais signal de qualité.
- `/presentation/nos-agences/` : H1 = « Ou nous contacter? » — **faute d'orthographe** (« Où nous contacter ? ») sur une balise stratégique.
- `/parrainage/` : H1 tronqué (« Crédit Taux Service, ») sans mot-clé.

### 3.4 Contenu

- **Pages très courtes** : 500 à 700 mots *navigation et footer compris*, soit ~200-300 mots de contenu réel par page. Les pages concurrentes qui rankent sur « courtier immobilier angers » dépassent généralement 1 000 mots utiles.
- **Section « Actualités » = un simple widget Facebook embarqué** : contenu invisible pour Google (iframe), aucune valeur SEO, et dépendance à un réseau tiers. À remplacer par un vrai blog (voir section 4.3).
- **Taux affichés en dur sur la page d'accueil (2,66 % à 3,25 %)** sans date de mise à jour : si ces taux sont périmés, c'est à la fois un problème de crédibilité et un risque réglementaire (information trompeuse). Toujours dater les barèmes.

### 3.5 SEO technique

| Élément | État | Action |
|---|---|---|
| sitemap.xml | ❌ Absent (redirige 301 vers l'accueil) | Générer un sitemap et le déclarer dans robots.txt + Search Console |
| robots.txt | ⚠️ Présent mais vide (pas de ligne `Sitemap:`) | Ajouter la référence sitemap |
| Données structurées | ❌ **Aucune** (0 JSON-LD, 0 microdata) | Ajouter JSON-LD (voir 4.2) |
| hreflang | ❌ Absent malgré le site jumeau portugais | Ajouter `hreflang="fr"` / `hreflang="pt"` croisés |
| Canonical | ✅ Présent | — |
| Attributs alt | ⚠️ 5 images sans alt sur l'accueil (dont toutes décoratives non vides) | Compléter |
| Open Graph | ⚠️ Présent mais sans `og:image` | Ajouter une image de partage 1200×630 |
| Indexation des erreurs | ⚠️ 404 → 301 vers accueil | Renvoyer un vrai 404 |

---

## 4. SEO local — le levier prioritaire

Pour un courtier, l'essentiel du trafic qualifié vient de requêtes « courtier immobilier + ville ». Le site n'exploite quasiment pas ce levier.

### 4.1 Créer une page par agence / ville

Actuellement, une seule page « Nos agences » liste tout. Il faut **une page dédiée par implantation** :

```
/courtier-immobilier-angers/
/courtier-immobilier-cholet/
/courtier-immobilier-laval/
/courtier-immobilier-la-rochelle/
/courtier-immobilier-saumur/
```

Structure type de chaque page (800-1 200 mots) :
- H1 : « Courtier en prêt immobilier à Angers »
- Coordonnées complètes de l'agence (NAP : nom, adresse, téléphone identiques partout), carte, horaires, photo de l'équipe
- Contenu localisé : marché immobilier local, banques partenaires locales, témoignages de clients de la ville
- CTA : demande d'étude gratuite pré-remplie avec l'agence
- JSON-LD `FinancialService` propre à l'agence (voir ci-dessous)

### 4.2 Données structurées (exemple à intégrer)

```json
{
  "@context": "https://schema.org",
  "@type": "FinancialService",
  "name": "Crédit Taux Service — Angers",
  "url": "https://www.credit-taux-service.fr/courtier-immobilier-angers/",
  "telephone": "+33 2 XX XX XX XX",
  "address": {
    "@type": "PostalAddress",
    "streetAddress": "7 esplanade de la Gare",
    "postalCode": "49000",
    "addressLocality": "Angers",
    "addressCountry": "FR"
  },
  "geo": { "@type": "GeoCoordinates", "latitude": 47.464, "longitude": -0.556 },
  "openingHours": "Mo-Fr 09:00-18:00",
  "priceRange": "Gratuit (honoraires au succès)",
  "areaServed": ["Angers", "Maine-et-Loire", "Pays de la Loire"],
  "sameAs": ["https://www.facebook.com/credittauxservice/"]
}
```

À décliner par agence, plus un bloc `Organization` global (logo, réseaux sociaux) et `FAQPage` sur les pages offres.

### 4.3 Google Business Profile + avis

- **Créer/optimiser une fiche Google Business Profile par agence** (catégorie « Courtier en prêts hypothécaires »), avec photos, horaires, lien vers la page ville correspondante.
- **Collecter des avis Google systématiquement** après chaque dossier financé (un simple SMS/e-mail avec le lien d'avis). Les avis sont le premier critère de choix d'un courtier et un facteur de classement local majeur.
- Afficher ces avis sur le site (note agrégée + extraits) — actuellement il n'y a **aucune preuve sociale** sur le site.

### 4.4 Contenu éditorial (blog)

Remplacer le widget Facebook par un blog alimenté 1-2 fois/mois :
- « Taux immobiliers en Pays de la Loire — baromètre [mois année] » (mise à jour récurrente = fraîcheur)
- « PTZ 2026 : conditions et plafonds dans le 49 »
- « Combien coûte un courtier ? », « Courtier vs banque directe », « Assurance emprunteur : la loi Lemoine en pratique »

Ces contenus captent le trafic amont et alimentent les pages offres en maillage interne.

### 4.5 hreflang FR/PT

Le site portugais `credito-taxa-servico.pt` est un jumeau. Ajouter sur chaque page équivalente :

```html
<link rel="alternate" hreflang="fr" href="https://www.credit-taux-service.fr/..." />
<link rel="alternate" hreflang="pt-PT" href="https://www.credito-taxa-servico.pt/..." />
```

---

## 5. Performance

Mesures effectuées (téléchargements réels) :

| Ressource | Poids | Problème |
|---|---|---|
| 7 images principales de l'accueil | **515 Ko** | JPEG/PNG non compressés, pas de WebP/AVIF, pas de `srcset` |
| `visuelformdemandeinfo.png` | 170 Ko | Un PNG photographique : en WebP ≈ 25 Ko (–85 %) |
| Diaporama (2 JPEG) | 245 Ko | Chargés d'emblée, non responsive |
| jQuery 1.10 | 90 Ko | Bloquant dans le `<head>`, sans `defer` |
| ~14 logos partenaires | non optimisés | Aucun `loading="lazy"` sur tout le site (0 occurrence) |
| HTML accueil | 41 Ko | Correct |
| TTFB observé | ~0,3-1,2 s | Variable ; cache serveur à activer |

**Plan d'optimisation (sans refonte) :**
1. Convertir toutes les images en WebP + dimensions adaptées (gain estimé : 60-80 % du poids images).
2. Ajouter `loading="lazy"` sur toutes les images sous la ligne de flottaison (logos partenaires, sections basses).
3. Passer jQuery en `defer` (ou le supprimer lors de la refonte — le site n'en a pas réellement besoin).
4. Héberger la police Poppins en local avec `font-display: swap` (supprime un aller-retour vers Google Fonts + règle le problème RGPD, cf. §8).
5. Activer la mise en cache navigateur (`Cache-Control` avec durée longue sur les assets versionnés) — actuellement `max-age=0`.

**Mesure recommandée :** lancer https://pagespeed.web.dev/ sur l'accueil pour obtenir les Core Web Vitals réels (données CrUX) et suivre l'évolution après corrections. (La mesure Lighthouse n'a pas pu être exécutée depuis l'environnement d'audit, le proxy réseau bloquant le navigateur headless.)

---

## 6. UX / Modernisation

### 6.1 Constats

- **Design de 2018** : bandeau diaporama, blocs figés, typographie et iconographie datées. Pour un métier fondé sur la confiance, l'image renvoyée compte énormément.
- **Calculatrice de mensualités** basique (montant/durée/taux) sans passerelle vers la conversion : le résultat ne propose pas « Obtenez ce taux → étude gratuite ».
- **Aucune preuve sociale** : pas d'avis clients, pas de chiffres clés (dossiers financés, montant moyen économisé), pas de labels.
- **Taux affichés potentiellement périmés** (2,66 %-3,25 %, sans date) — voir §3.4.
- **Parcours de conversion faible** : un seul formulaire générique « demande d'information » ; pas de démarche guidée (simulateur → estimation → rappel).
- Le « fil d'actualités » Facebook donne une impression de site à l'abandon si la page FB n'est pas active.

### 6.2 Recommandations de modernisation

1. **Refonte graphique complète** : design sobre et rassurant (banque/fintech), photos réelles des équipes (levier de confiance majeur pour un courtier de proximité), palette réduite, vraie hiérarchie visuelle mobile-first.
2. **Simulateur modernisé comme point d'entrée principal** : capacité d'emprunt + mensualités, en 3 étapes, se terminant par la prise de rendez-vous (avec agence pré-sélectionnée selon la ville saisie).
3. **Bloc réassurance au-dessus de la ligne de flottaison** : note Google ★, années d'expérience, nombre de dossiers, « étude gratuite et sans engagement ».
4. **Prise de rendez-vous en ligne** (Calendly ou équivalent) par agence — le téléphone ne suffit plus.
5. **Baromètre des taux daté et mis à jour** (« Taux constatés au 1er juillet 2026 ») — c'est LE contenu que les visiteurs viennent chercher, et un aimant à liens.
6. **Stack recommandée pour la refonte** : site statique **Astro** (ou Next.js) + formulaires via API — pages servies en HTML pur ultra-rapide (Core Web Vitals au vert d'office), hébergement simple, sécurité maximale (pas de CMS exposé), contenu éditable via CMS headless léger (Decap CMS gratuit sur ce dépôt Git, ou Directus/Strapi si besoin d'interface plus riche). Le dépôt `CTS_WEBSITE` (actuellement vide) peut accueillir ce nouveau site.

---

## 7. Accessibilité (RGAA / WCAG)

1. **`user-scalable=false` + `maximum-scale=1.0` dans le viewport : le zoom est bloqué sur mobile.** Violation WCAG 1.4.4, pénalisée aussi par l'audit Lighthouse/Google. À supprimer immédiatement (une ligne).
2. **5 images sans attribut `alt`** sur l'accueil (les logos partenaires en ont, d'autres non ; le drapeau PT a un `alt` vide alors qu'il est porteur de sens).
3. **Structure Hn incohérente** (H1 manquant, H2 vides) — pénalise les lecteurs d'écran comme le SEO.
4. Le lien Facebook du header est un SVG **sans intitulé accessible** (pas de `aria-label`, pas de `<title>`).
5. À vérifier lors de la refonte : contrastes de couleurs, focus visible au clavier, étiquettes de formulaire associées (`<label for>`), captcha accessible (le captcha actuel repose sur un champ masqué en CSS).

---

## 8. Conformité RGPD et réglementaire

### 8.1 Réglementaire courtier (IOBSP) — ⚠️ point critique

Les mentions légales affichent le SIRET et le capital, **mais aucun numéro d'immatriculation ORIAS n'apparaît sur le site**. Or un intermédiaire en opérations de banque et services de paiement doit afficher son numéro ORIAS (et la mention du registre, www.orias.fr) sur ses supports, ainsi que les informations sur sa catégorie (courtier IOBSP), l'absence ou non de lien capitalistique avec des établissements, et les modalités de réclamation + médiateur. **À corriger en priorité absolue** (risque de sanction ACPR/DGCCRF).

À ajouter également : mention de rémunération (« aucun versement avant obtention des fonds » — art. L.322-2 du code de la consommation), et l'avertissement légal sur tout contenu évoquant le rachat de crédits (« La souscription d'un regroupement de crédits entraîne… » / « Un crédit vous engage… »).

### 8.2 RGPD

- **Widget Facebook embarqué sans recueil de consentement** : dépose des cookies tiers dès l'arrivée sur la page → non conforme (lignes directrices CNIL). Le supprimer ou le charger après consentement.
- **Google Fonts chargé depuis les serveurs Google** : transmission d'IP à Google sans consentement (jurisprudence européenne) → héberger la police en local.
- Les mentions « données personnelles » citent la **loi de 1978 seule**, sans les mentions RGPD complètes attendues : base légale, durées de conservation, destinataires, droit de réclamation CNIL. La page dédiée existe mais doit être mise à niveau.
- Aucune bannière cookies : acceptable **uniquement** si plus aucun cookie tiers n'est déposé avant consentement (ce qui n'est pas le cas aujourd'hui à cause du widget Facebook). Si un analytics est ajouté : Matomo configuré en exemption CNIL (pas de bannière nécessaire) ou GA4 derrière une CMP.

---

## 9. Roadmap priorisée

### Volet 1 — Quick wins sur le site actuel (quelques heures, via l'agence ou l'admin e-majine)

| # | Action | Impact |
|---|---|---|
| 1 | **Ajouter le numéro ORIAS + mentions IOBSP complètes** | Conformité (critique) |
| 2 | Réécrire les `<title>` des ~10 pages (modèles fournis §3.1) | SEO fort |
| 3 | Rédiger une meta description unique par page | SEO |
| 4 | Corriger « Ou nous contacter? » → « Où nous contacter ? », ajouter le H1 manquant sur Contact, supprimer les H2 vides | SEO/qualité |
| 5 | Supprimer `user-scalable=false` du viewport | Accessibilité |
| 6 | Retirer le widget Facebook (ou le conditionner à un consentement) | RGPD |
| 7 | Passer les liens vers le site PT en `https://` | Sécurité |
| 8 | Dater le tableau des taux et le mettre à jour | Crédibilité/réglementaire |
| 9 | Compléter les `alt` manquants | SEO/accessibilité |
| 10 | Installer un analytics (Matomo exempté CNIL recommandé) + Google Search Console | Pilotage |

### Volet 2 — Chantier SEO (2 à 4 semaines)

1. Générer et déclarer un **sitemap.xml** ; référencer dans robots.txt ; soumettre à la Search Console.
2. **Créer les 5 pages villes** (§4.1) avec JSON-LD `FinancialService` par agence.
3. Créer/optimiser les **fiches Google Business Profile** par agence + processus de collecte d'avis.
4. Ajouter les **données structurées** globales (Organization, FAQPage) et l'`og:image`.
5. Mettre en place les **hreflang** FR/PT.
6. Étoffer les pages offres (1 000+ mots utiles : processus, FAQ, exemples chiffrés).
7. Lancer le blog / baromètre mensuel des taux.
8. Optimiser les images (WebP + lazy loading) et différer jQuery.

### Volet 3 — Refonte complète (recommandée, 4 à 8 semaines de réalisation)

1. Design moderne mobile-first (photos d'équipes réelles, bloc réassurance, avis Google intégrés).
2. Stack statique (Astro/Next.js) + CMS headless léger, hébergée derrière un CDN — performances maximales, sécurité, coût d'hébergement quasi nul.
3. Simulateur de capacité d'emprunt / mensualités en parcours guidé 3 étapes → prise de rendez-vous en ligne par agence.
4. Reprise de toutes les URLs actuelles avec redirections 301 (préservation de l'historique SEO), vraie page 404.
5. En-têtes de sécurité complets (CSP, HSTS 1 an, Referrer-Policy), police locale, zéro cookie tiers par défaut.
6. Conformité intégrée dès la conception : mentions IOBSP, avertissements légaux crédit, page RGPD complète.

### Indicateurs de suivi à mettre en place

- Positions Google sur « courtier immobilier + [ville] » (5 villes) — objectif top 3 local pack à 6 mois
- Trafic organique mensuel (Search Console) et taux de conversion formulaire/rendez-vous
- Note et volume d'avis Google par agence
- Core Web Vitals (PageSpeed Insights / CrUX) — objectif tout au vert après refonte

---

## Annexe — Preuves techniques collectées

- `<title>Crédit Taux Service</title>` sur l'accueil ; meta description identique sur les 10 pages testées
- `https://www.credit-taux-service.fr/sitemap.xml` → `301 Location: /` ; robots.txt : `User-agent: * / Disallow:` (aucune ligne Sitemap)
- 0 occurrence de `application/ld+json` ou `schema.org` dans le HTML ; 0 `loading="lazy"`
- `<script src="/script-jquery-1.10.0">` + `/script-jquery-migrate` ; CSS template `CreditTauxService2018` (mtime 2018)
- En-têtes : `strict-transport-security: max-age=600`, `cache-control: max-age=0`, `server: Apache`, cookie `PHPSESSID`
- Poids mesurés : diapo01 120 Ko, diapo02 125 Ko, visuelformdemandeinfo.png 170 Ko, jQuery 90 Ko
- Viewport : `width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=false`
- `curl /page-inexistante-xyz/` → `301 Location: /`
- Mentions légales : éditeur SARL Crédit Taux Service (SIRET 52805718500019, NAF 6619B), CMS e-majine (Medialibs), conception Mediapilote Angers, hébergeur OVH Roubaix — **aucune mention ORIAS détectée**
