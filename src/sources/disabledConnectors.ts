import { SyncError, type SourceConnector, type SourceDefinition } from './types.js';

/**
 * Sources commerciales : déclarées pour qu'un administrateur voie leur état (licence, activation), mais **inertes**.
 * Aucune requête réseau, aucun import, tant que le contrat de licence n'est pas validé ET qu'un connecteur réel
 * (format de fichier / API confirmés par le fournisseur) remplace ce squelette. Le worker les ignore (`disabled`)
 * puisque `enabled = false` et `license_validated = false`. Aucun format ni API n'est supposé ici.
 */
function placeholder(definition: Pick<SourceDefinition, 'name' | 'provenance' | 'license' | 'refreshIntervalHours'>): SourceConnector {
  return {
    definition: { ...definition, sourceType: 'partner', licenseValidated: false, redistributionAllowed: false, enabled: false },
    // Garde-fou : même activé par erreur en base, ce squelette ne fait rien d'autre que d'échouer proprement.
    async run() { throw new SyncError('connector_not_implemented'); },
  };
}

export const disabledConnectors = (): SourceConnector[] => [
  placeholder({ name: 'tellows', provenance: 'Export CSV fourni par le fournisseur (non configuré)', license: 'À valider (contrat Tellows)', refreshIntervalHours: 24 }),
  placeholder({ name: 'telcheck', provenance: 'Consultation à la demande (non configurée)', license: 'À valider (contrat TelCheck, base légale RGPD)', refreshIntervalHours: 24 }),
  placeholder({ name: 'callcontrol', provenance: 'API Call Control (non configurée)', license: 'À valider (contrat Call Control)', refreshIntervalHours: 24 }),
];
