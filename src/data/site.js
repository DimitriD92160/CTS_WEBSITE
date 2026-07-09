// Données centrales du site — à maintenir à jour ici, elles alimentent
// automatiquement les pages, le footer, les JSON-LD et le simulateur.

export const SITE = {
  nom: 'Crédit Taux Service',
  url: 'https://www.credit-taux-service.fr',
  slogan: 'Nous négocions pour vous les meilleurs taux',
  telephone: '02 41 88 49 49',
  email: 'angers@credit-taux-service.fr',
  facebook: 'https://www.facebook.com/credittauxservice/',
  sitePortugal: 'https://www.credito-taxa-servico.pt/',
  // ⚠️ OBLIGATION LÉGALE : compléter le numéro ORIAS avant mise en ligne
  // (vérifiable sur https://www.orias.fr)
  orias: 'XX000000', // À COMPLÉTER
  siret: '52805718500019',
  clientsAccompagnes: '20 000',
  anneesExperience: new Date().getFullYear() - 2010,
};

// Barème indicatif — METTRE À JOUR CHAQUE MOIS (dateMaj incluse dans l'affichage)
export const TAUX = {
  dateMaj: '2026-07-01', // À COMPLÉTER : date de la dernière mise à jour du barème
  bareme: [
    { duree: '10 ans', taux: null }, // À COMPLÉTER : taux constatés
    { duree: '15 ans', taux: null },
    { duree: '20 ans', taux: null },
    { duree: '25 ans', taux: null },
  ],
  tauxDefautSimulateur: 3.2,
};

export const AGENCES = [
  {
    slug: 'angers',
    ville: 'Angers',
    departement: 'Maine-et-Loire (49)',
    adresse: '7, esplanade de la Gare',
    codePostal: '49100',
    telephone: '02 41 88 49 49',
    email: 'angers@credit-taux-service.fr',
    geo: { lat: 47.4645, lng: -0.5567 },
    zone: ['Angers', 'Maine-et-Loire', 'Pays de la Loire'],
    texte:
      "Notre agence historique, face à la gare d'Angers Saint-Laud, accompagne depuis plus de 15 ans les projets immobiliers sur Angers et tout le Maine-et-Loire : achat de résidence principale ou secondaire, investissement locatif, construction, renégociation.",
  },
  {
    slug: 'cholet',
    ville: 'Cholet',
    departement: 'Maine-et-Loire (49)',
    adresse: '14, boulevard Faidherbe',
    codePostal: '49300',
    telephone: '02 41 46 49 49',
    email: 'cholet@credit-taux-service.fr',
    geo: { lat: 47.0586, lng: -0.8797 },
    zone: ['Cholet', 'Les Mauges', 'Maine-et-Loire'],
    texte:
      "Au cœur de Cholet, notre équipe négocie vos financements immobiliers sur le Choletais et les Mauges, un bassin dynamique où un dossier bien présenté fait toute la différence auprès des banques locales.",
  },
  {
    slug: 'la-rochelle',
    ville: 'La Rochelle',
    departement: 'Charente-Maritime (17)',
    adresse: '15-17, rue Dompierre',
    codePostal: '17000',
    telephone: '05 46 42 17 17',
    email: 'larochelle@credit-taux-service.fr',
    geo: { lat: 46.1622, lng: -1.1511 },
    zone: ['La Rochelle', 'Charente-Maritime', 'Nouvelle-Aquitaine'],
    texte:
      "Sur un marché rochelais tendu où les prix exigent un financement optimisé, notre agence de la rue Dompierre vous obtient les meilleures conditions de taux et d'assurance pour concrétiser votre projet sur La Rochelle et sa région.",
  },
  {
    slug: 'laval',
    ville: 'Laval',
    departement: 'Mayenne (53)',
    adresse: '14, quai Jehan Fouquet',
    codePostal: '53000',
    telephone: '02 43 53 53 30',
    email: 'laval@credit-taux-service.fr',
    geo: { lat: 48.0698, lng: -0.7669 },
    zone: ['Laval', 'Mayenne', 'Pays de la Loire'],
    texte:
      "Installée sur les quais de la Mayenne, notre agence lavalloise accompagne particuliers et primo-accédants dans toute la Mayenne, avec une connaissance fine des banques et du marché immobilier local.",
  },
  {
    slug: 'saumur',
    ville: 'Saumur',
    departement: 'Maine-et-Loire (49)',
    adresse: '20, rue Dacier',
    codePostal: '49400',
    telephone: '02 41 53 19 19',
    email: 'saumur@credit-taux-service.fr',
    geo: { lat: 47.2599, lng: -0.0771 },
    zone: ['Saumur', 'Saumurois', 'Maine-et-Loire'],
    texte:
      "En plein centre de Saumur, notre équipe finance vos projets dans tout le Saumurois : maisons de ville, longères, investissement locatif — avec l'appui de nos partenaires bancaires régionaux.",
  },
];

export const AGENCE_PORTO = {
  ville: 'Porto (Portugal)',
  adresse: 'Estrada da Circunvalação nº10381, R/C Esquerdo',
  codePostal: '4250-151',
  telephone: '00 351 221 122 248',
  site: 'https://www.credito-taxa-servico.pt/',
};

export const PARTENAIRES = [
  'LCL', 'BNP Paribas', 'Crédit Mutuel', 'CIC', 'Caisse d’Épargne',
  'Banque Populaire', 'Crédit Agricole', 'BNP Paribas Cardif', 'April',
  'Mutlog', 'AFI ESCA', 'Banque Tarneaud',
];
