/**
 * Informations d'aide statiques. Ni 33700 ni Cybermalveillance ne fournissent d'API ni d'export de numéros :
 * on ne présente donc que des conseils et des liens de signalement, jamais de données de numéros.
 * Les adresses sont à re-vérifier avant chaque publication de l'app.
 */
export const phoneHelp = {
  version: 1,
  reportChannels: [
    {
      id: '33700',
      title: 'Plateforme 33700',
      description: "Signalez les SMS et appels indésirables ou frauduleux : transférez le SMS au 33700 ou utilisez le site de la plateforme.",
      url: 'https://www.33700.fr',
    },
    {
      id: 'cybermalveillance',
      title: 'Cybermalveillance.gouv.fr',
      description: "Dispositif national d'assistance aux victimes de cybermalveillance : diagnostic et conseils si vous avez été piégé.",
      url: 'https://www.cybermalveillance.gouv.fr',
    },
    {
      id: 'pharos',
      title: "Portail officiel de signalement",
      description: "Signalement des contenus et comportements illicites en ligne auprès des autorités.",
      url: 'https://www.internet-signalement.gouv.fr',
    },
  ],
  advice: [
    "Le numéro affiché peut être usurpé : un numéro qui paraît légitime n'est jamais une preuve.",
    "Ne communiquez jamais un code reçu par SMS, un mot de passe ou des coordonnées bancaires par téléphone.",
    "En cas de doute, raccrochez et rappelez l'organisme au numéro figurant sur son site officiel ou sur votre carte bancaire.",
    "Un conseiller bancaire ne vous demandera jamais de valider une opération « pour annuler une fraude » ni d'installer une application.",
    "Si vous avez communiqué des informations bancaires, faites opposition immédiatement auprès de votre banque.",
  ],
  disclaimer: "Vérifie pour moi ne qualifie un numéro de menace qu'après vérification : l'absence d'un numéro dans la liste ne signifie pas qu'il est sûr.",
} as const;
