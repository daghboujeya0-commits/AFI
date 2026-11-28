-- ============================================================================
-- HAKIM - AGENT IA MARCHES PUBLICS AFI  |  BASE DE DONNEES v2
-- SGBD : MariaDB 10.11+  |  utf8mb4 (arabe, francais, tunisien)
-- Derive de afi_marches_ia.sql. Les noms de tables d'origine sont conserves ;
-- voir la liste des modifications en fin de fichier.
-- Principe : aucune donnee inventee. Tout ce qui vient du cahier des charges est
-- marque "a valider" tant qu'un administrateur juridique AFI ne l'a pas valide.
-- ============================================================================
CREATE DATABASE IF NOT EXISTS `afi_marches_ia` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE `afi_marches_ia`;
SET NAMES utf8mb4;
SET FOREIGN_KEY_CHECKS = 0;

-- ============================================================================
-- BLOC 0 : UTILISATEURS, ROLES, HABILITATIONS (CC section XI : acces interne par role)
-- ============================================================================
CREATE TABLE `roles` (
  `code` VARCHAR(40) PRIMARY KEY,
  `libelle` VARCHAR(120) NOT NULL,
  `peut_valider_juridique` BOOLEAN NOT NULL DEFAULT FALSE,
  `peut_valider_actions_reservees` BOOLEAN NOT NULL DEFAULT FALSE
) ENGINE=InnoDB;

CREATE TABLE `utilisateurs` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `nom` VARCHAR(150) NOT NULL,
  `email` VARCHAR(190) NOT NULL UNIQUE,
  `mot_de_passe_hash` VARCHAR(255) NULL COMMENT 'Hash (bcrypt/argon2), jamais en clair',
  `role_code` VARCHAR(40) NOT NULL,
  `direction` VARCHAR(120) NULL,
  `actif` BOOLEAN NOT NULL DEFAULT TRUE,
  `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (`role_code`) REFERENCES `roles`(`code`)
) ENGINE=InnoDB;

CREATE TABLE `habilitations` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `utilisateur_id` INT NOT NULL,
  `marche_id` INT NULL COMMENT 'NULL = tous les marches de la direction',
  `niveau_confidentialite` ENUM('PUBLIC','INTERNE','CONFIDENTIEL','OFFRES_NON_PUBLIQUES') NOT NULL DEFAULT 'INTERNE',
  UNIQUE KEY `uq_hab` (`utilisateur_id`,`marche_id`,`niveau_confidentialite`),
  FOREIGN KEY (`utilisateur_id`) REFERENCES `utilisateurs`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB;

-- ============================================================================
-- BLOC 1 : REFERENTIEL JURIDIQUE (CC sections II, annexe 1)
-- ============================================================================
CREATE TABLE `sources_juridiques` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `titre` VARCHAR(255) NOT NULL,
  `type_source` ENUM('LOI','DECRET','ARRETE_CIRCULAIRE','CCAG','CAHIER_CHARGES','NOTE_INTERNE_AFI','DOCTRINE_ONMP','FAQ_ONMP') NOT NULL,
  `qualification` ENUM('REGLEMENTAIRE','CONTRACTUEL','INTERNE_AFI','DOCTRINE') NOT NULL COMMENT 'Etiquette affichee dans chaque reponse (BF03)',
  `rang_affichage` TINYINT NOT NULL COMMENT 'Ordre d''affichage uniquement ; un conflit de normes n''est JAMAIS tranche par ce nombre (CC section II)',
  `reference_officielle` VARCHAR(150) NOT NULL,
  `organisme_emetteur` VARCHAR(150) NULL,
  `date_publication` DATE NULL,
  `date_entree_en_vigueur` DATE NULL,
  `statut` ENUM('EN_VIGUEUR','MODIFIE','ABROGE','REMPLACE','PROJET_NON_CONFIRME') NOT NULL DEFAULT 'EN_VIGUEUR',
  `version_label` VARCHAR(60) NULL,
  `url_source` VARCHAR(500) NULL,
  `fichier_path` VARCHAR(500) NULL,
  `hash_contenu` CHAR(64) NULL,
  `collecte_le` DATETIME NULL,
  `verifie_le` DATETIME NULL,
  `valide_par_juriste` BOOLEAN NOT NULL DEFAULT FALSE COMMENT 'FALSE par defaut : rien n''est valide tant qu''un juriste AFI ne l''a pas fait',
  `valide_par` INT NULL,
  `valide_le` DATETIME NULL,
  `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  FOREIGN KEY (`valide_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

CREATE TABLE `liens_textes` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `source_id` INT NOT NULL,
  `cible_id` INT NOT NULL,
  `type_lien` ENUM('MODIFIE','ABROGE','COMPLETE','RENVOIE','DEROGE') NOT NULL,
  `articles_vises` VARCHAR(200) NULL,
  `disposition_transitoire` TEXT NULL,
  FOREIGN KEY (`source_id`) REFERENCES `sources_juridiques`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`cible_id`) REFERENCES `sources_juridiques`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB;

-- Un article peut avoir plusieurs versions dans le temps (test de version temporelle, annexe 3)
CREATE TABLE `articles_juridiques` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `source_id` INT NOT NULL,
  `numero_article` VARCHAR(50) NOT NULL,
  `alinea` VARCHAR(20) NULL,
  `theme` VARCHAR(120) NOT NULL,
  `contenu_fr` TEXT NOT NULL,
  `contenu_ar` TEXT NULL,
  `mots_cles` VARCHAR(255) NULL,
  `version` INT NOT NULL DEFAULT 1,
  `date_effet_debut` DATE NULL,
  `date_effet_fin` DATE NULL COMMENT 'NULL = toujours en vigueur',
  `est_texte_officiel` BOOLEAN NOT NULL DEFAULT FALSE COMMENT 'FALSE = reformulation/resume ; a remplacer par le texte JORT',
  `verifie_jort` BOOLEAN NOT NULL DEFAULT FALSE,
  UNIQUE KEY `uq_article_version` (`source_id`,`numero_article`,`version`),
  FULLTEXT KEY `ft_art_fr` (`theme`,`contenu_fr`,`mots_cles`),
  FULLTEXT KEY `ft_art_ar` (`contenu_ar`),
  FOREIGN KEY (`source_id`) REFERENCES `sources_juridiques`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB;

-- Passages indexes (PDF/Word/OCR arabe). Les embeddings vivent dans un index vectoriel externe.
CREATE TABLE `passages_documents` (
  `id` BIGINT AUTO_INCREMENT PRIMARY KEY,
  `source_id` INT NOT NULL,
  `article_id` INT NULL,
  `page` INT NULL,
  `texte` MEDIUMTEXT NOT NULL,
  `langue` ENUM('fr','ar') NOT NULL,
  `ocr_confiance` DECIMAL(4,3) NULL,
  FULLTEXT KEY `ft_passage` (`texte`),
  FOREIGN KEY (`source_id`) REFERENCES `sources_juridiques`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`article_id`) REFERENCES `articles_juridiques`(`id`) ON DELETE SET NULL
) ENGINE=InnoDB;

-- Questions/reponses ONMP (annexe 1.4) : une question sans reponse n'est jamais une position de l'ONMP
CREATE TABLE `onmp_questions_reponses` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `question` TEXT NOT NULL,
  `reponse` TEXT NULL,
  `reference` VARCHAR(100) NULL,
  `date_question` DATE NULL,
  `date_reponse` DATE NULL,
  `theme` VARCHAR(100) NULL,
  `procedure_concernee` VARCHAR(100) NULL,
  `portee` ENUM('GENERALE','CAS_PARTICULIER') NOT NULL DEFAULT 'CAS_PARTICULIER',
  `statut` ENUM('EN_PREPARATION','DEPOSEE','EN_ATTENTE','REPONDUE','CLASSEE') NOT NULL DEFAULT 'EN_PREPARATION',
  `preuve_depot` VARCHAR(255) NULL,
  `origine` ENUM('PORTAIL_FAQ','COMMUNIQUEE_AFI') NOT NULL,
  `url_source` VARCHAR(500) NULL,
  `ajoute_par` INT NULL,
  FULLTEXT KEY `ft_qr` (`question`,`reponse`),
  FOREIGN KEY (`ajoute_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

-- Veille ONMP/HAICOP : quotidienne les jours ouvrables (annexe 1.3)
CREATE TABLE `sources_veille` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `libelle` VARCHAR(150) NOT NULL,
  `url` VARCHAR(500) NOT NULL,
  `rubrique` ENUM('PORTAIL','LEGISLATION','DOCUMENTATION','GUIDES','FAQ','ACTUALITES','PLAN_SITE') NOT NULL,
  `actif` BOOLEAN NOT NULL DEFAULT TRUE,
  `derniere_verification` DATETIME NULL,
  `dernier_hash` CHAR(64) NULL,
  `dernier_statut_http` SMALLINT NULL,
  `derniere_erreur` VARCHAR(300) NULL,
  UNIQUE KEY `uq_veille_url` (`url`(300))
) ENGINE=InnoDB;

CREATE TABLE `veille_liens_vus` (
  `source_veille_id` INT NOT NULL,
  `url_hash` CHAR(64) NOT NULL,
  `url` VARCHAR(700) NOT NULL,
  `intitule` VARCHAR(300) NULL,
  `premiere_vue_le` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`source_veille_id`,`url_hash`),
  FOREIGN KEY (`source_veille_id`) REFERENCES `sources_veille`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE `veille_executions` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `lance_le` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `declencheur` ENUM('AUTO','ADMIN') NOT NULL DEFAULT 'AUTO',
  `nb_urls` INT NOT NULL DEFAULT 0,
  `nb_nouveautes` INT NOT NULL DEFAULT 0,
  `rapport` TEXT NULL COMMENT 'Y compris "aucune nouvelle publication detectee"'
) ENGINE=InnoDB;

CREATE TABLE `veille_nouveautes` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `execution_id` INT NOT NULL,
  `source_veille_id` INT NOT NULL,
  `intitule` VARCHAR(300) NOT NULL,
  `organisme` VARCHAR(150) NULL,
  `date_publication` DATE NULL,
  `categorie` VARCHAR(80) NULL,
  `url` VARCHAR(500) NOT NULL,
  `resume` TEXT NULL,
  `themes` VARCHAR(255) NULL,
  `phases_concernees` VARCHAR(255) NULL,
  `impact_potentiel` TEXT NULL,
  `conflit_detecte` BOOLEAN NOT NULL DEFAULT FALSE,
  `statut_validation` ENUM('A_VALIDER','VALIDEE','REJETEE') NOT NULL DEFAULT 'A_VALIDER' COMMENT 'La collecte automatique ne vaut jamais validation juridique',
  `valide_par` INT NULL,
  `valide_le` DATETIME NULL,
  `motif` VARCHAR(300) NULL,
  FOREIGN KEY (`execution_id`) REFERENCES `veille_executions`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`source_veille_id`) REFERENCES `sources_veille`(`id`),
  FOREIGN KEY (`valide_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

-- Notes et instructions de la Direction Generale (annexe 2.3) : source des delais internes
CREATE TABLE `notes_dg` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `reference` VARCHAR(100) NOT NULL,
  `date_note` DATE NOT NULL,
  `objet` VARCHAR(300) NOT NULL,
  `fichier_path` VARCHAR(500) NULL,
  `delais_extraits` JSON NULL,
  `conflit_avec_texte_superieur` BOOLEAN NOT NULL DEFAULT FALSE COMMENT 'Si TRUE : la note ne doit pas etre presentee comme regle applicable',
  `statut` ENUM('VERSEE','VALIDEE','REJETEE') NOT NULL DEFAULT 'VERSEE',
  `valide_par` INT NULL,
  `valide_le` DATETIME NULL,
  FOREIGN KEY (`valide_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

-- ============================================================================
-- BLOC 2 : ORGANES, SEUILS, EVENEMENTS, DELAIS (CC sections III, IV, VI, annexe 2)
-- ============================================================================
CREATE TABLE `organes` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `code` VARCHAR(40) NOT NULL UNIQUE,
  `denomination_fr` VARCHAR(250) NOT NULL COMMENT 'Denomination exacte : ne jamais fusionner',
  `denomination_ar` VARCHAR(250) NULL,
  `type` ENUM('ACHETEUR','COMMISSION','CONSEIL','DIRECTION') NOT NULL,
  `interne_afi` BOOLEAN NOT NULL DEFAULT FALSE,
  `fondement` VARCHAR(200) NULL,
  `precaution` TEXT NULL
) ENGINE=InnoDB;

-- Art. 50 : une ligne par categorie. Hors de cette plage, AUCUNE regle n'est inventee :
-- l'agent repond "hors plage art. 50 : voir art. 52 et suivants / manuel AFI, a confirmer".
CREATE TABLE `regles_seuils_procedures` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `categorie_commande` ENUM('TRAVAUX','ETUDES_FOURNITURES_TIC','FOURNITURES_AUTRES','ETUDES_AUTRES') NOT NULL
     COMMENT 'ETUDES_FOURNITURES_TIC = etudes ET fournitures/services du secteur informatique et TIC ; FOURNITURES_AUTRES = fournitures de biens ou services des autres secteurs',
  `montant_min_ttc` DECIMAL(15,3) NOT NULL COMMENT 'Borne incluse',
  `montant_max_ttc` DECIMAL(15,3) NOT NULL COMMENT 'Borne incluse',
  `procedure_applicable` VARCHAR(150) NOT NULL DEFAULT 'Procédure simplifiée',
  `commission_ouverture_eval` VARCHAR(250) NOT NULL,
  `commission_controle` VARCHAR(250) NULL COMMENT 'A confirmer par l''AFI : seuils de competence non fournis',
  `article_reference` VARCHAR(50) NOT NULL DEFAULT 'Art. 50 et 51',
  `version_texte` VARCHAR(60) NULL,
  `date_effet` DATE NULL,
  `statut_verification` ENUM('A_VERIFIER_VERSION_CONSOLIDEE','VERIFIE') NOT NULL DEFAULT 'A_VERIFIER_VERSION_CONSOLIDEE',
  `actif` BOOLEAN NOT NULL DEFAULT TRUE,
  UNIQUE KEY `uq_seuil_cat` (`categorie_commande`,`version_texte`)
) ENGINE=InnoDB;

CREATE TABLE `types_evenements` (
  `code` VARCHAR(60) PRIMARY KEY,
  `libelle_fr` VARCHAR(200) NOT NULL,
  `phase_marche` ENUM('PROGRAMMATION','PUBLICITE_OUVERTURE','EVALUATION_CONTROLE','ATTRIBUTION_SIGNATURE','EXECUTION','RECEPTION_REGLEMENT') NOT NULL
) ENGINE=InnoDB;

CREATE TABLE `referentiel_delais` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `code_regle` VARCHAR(60) NOT NULL UNIQUE,
  `intitule` VARCHAR(255) NOT NULL,
  `phase_marche` ENUM('PROGRAMMATION','PUBLICITE_OUVERTURE','EVALUATION_CONTROLE','ATTRIBUTION_SIGNATURE','EXECUTION','RECEPTION_REGLEMENT') NOT NULL,
  `categorie_delai` ENUM('REGLEMENTAIRE','INTERNE_AFI','CONTRACTUEL','INDICATIF') NOT NULL,
  `duree` INT NULL COMMENT 'NULL = delai fixe par l''acheteur/la commission : le moteur ne calcule rien et ne l''invente pas',
  `unite` ENUM('JOURS_CALENDAIRES','JOURS_OUVRABLES','A_CONFIRMER') NOT NULL COMMENT 'A_CONFIRMER si le texte ne precise pas (CC : ne pas presumer)',
  `unite_calcul_provisoire` ENUM('JOURS_CALENDAIRES','JOURS_OUVRABLES') NULL COMMENT 'Hypothese d''affichage quand unite=A_CONFIRMER ; l''agent doit la signaler',
  `evenement_declencheur` VARCHAR(60) NOT NULL,
  `sens` ENUM('APRES','AVANT') NOT NULL DEFAULT 'APRES' COMMENT 'AVANT : le delai se compte en remontant depuis l''evenement (ex. convocation au moins 3 jours avant l''ouverture)',
  `evenement_cloture` VARCHAR(60) NULL COMMENT 'Evenement dont la survenue clot le delai (respecte ou depasse)',
  `source_reference` VARCHAR(150) NOT NULL,
  `source_id` INT NULL,
  `article_numero` VARCHAR(50) NULL,
  `note_dg_id` INT NULL,
  `regle_texte` VARCHAR(500) NULL,
  `inclure_jour_initial` BOOLEAN NULL COMMENT 'NULL = a confirmer selon la source',
  `responsable_role` VARCHAR(40) NULL,
  `rappel_avant_jours` SMALLINT NOT NULL DEFAULT 5 COMMENT 'Parametre interne de pilotage, pas un delai legal',
  `statut_activation` ENUM('ACTIF','EN_ATTENTE_VALIDATION','INACTIF') NOT NULL DEFAULT 'EN_ATTENTE_VALIDATION',
  `est_valide_juridiquement` BOOLEAN NOT NULL DEFAULT FALSE,
  `valide_par` INT NULL,
  `valide_le` DATETIME NULL,
  `version` INT NOT NULL DEFAULT 1,
  `date_effet` DATE NULL,
  FOREIGN KEY (`evenement_declencheur`) REFERENCES `types_evenements`(`code`),
  FOREIGN KEY (`evenement_cloture`) REFERENCES `types_evenements`(`code`),
  FOREIGN KEY (`source_id`) REFERENCES `sources_juridiques`(`id`),
  FOREIGN KEY (`note_dg_id`) REFERENCES `notes_dg`(`id`),
  FOREIGN KEY (`valide_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

-- A remplir depuis le calendrier officiel (aucune date inventee ici) : seulement quand la regle l'exige
CREATE TABLE `jours_feries` (
  `date_ferie` DATE PRIMARY KEY,
  `libelle` VARCHAR(120) NOT NULL,
  `type` ENUM('CIVIL','RELIGIEUX','EXCEPTIONNEL') NOT NULL,
  `source` VARCHAR(200) NOT NULL,
  `valide_par` INT NULL,
  FOREIGN KEY (`valide_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

-- ============================================================================
-- BLOC 3 : MARCHES (PASSATION ET EXECUTION)
-- ============================================================================
CREATE TABLE `plan_annuel_marches` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `annee` YEAR NOT NULL,
  `code_projet` VARCHAR(50) NOT NULL,
  `code_zone` INT NULL COMMENT 'zones.code_zone de la base afi',
  `zone_industrielle` VARCHAR(150) NULL,
  `objet` TEXT NOT NULL,
  `categorie_commande` ENUM('TRAVAUX','ETUDES_FOURNITURES_TIC','FOURNITURES_AUTRES','ETUDES_AUTRES') NULL,
  `estimation_ttc` DECIMAL(15,3) NULL,
  `date_lancement_prevue` DATE NULL,
  `statut` ENUM('PLANIFIE','LANCE','INFRUCTUEUX','REPORTE','ANNULE') NOT NULL DEFAULT 'PLANIFIE',
  `alerte_fractionnement` BOOLEAN NOT NULL DEFAULT FALSE COMMENT 'Risque de fractionnement artificiel (art. 6)'
) ENGINE=InnoDB;

CREATE TABLE `marches` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `plan_id` INT NULL,
  `numero_ordre` INT NULL COMMENT 'N° dans le tableau de suivi',
  `reference_marche` VARCHAR(100) NOT NULL UNIQUE,
  `reference_provisoire` BOOLEAN NOT NULL DEFAULT FALSE COMMENT 'TRUE = pas encore de reference AO officielle',
  `objet` TEXT NOT NULL,
  `objet_langue` ENUM('ar','fr') NOT NULL DEFAULT 'fr',
  `code_zone` INT NULL,
  `zone_industrielle` VARCHAR(150) NULL,
  `categorie_commande` ENUM('TRAVAUX','ETUDES_FOURNITURES_TIC','FOURNITURES_AUTRES','ETUDES_AUTRES') NULL,
  `nature_prestation` ENUM('TRAVAUX','ETUDES','MISSION_CONTROLE','FOURNITURES','SERVICES') NULL,
  `categorie_deduite` BOOLEAN NOT NULL DEFAULT FALSE COMMENT 'TRUE = deduite de l''objet, a confirmer par le service des marches',
  `procedure_code` ENUM('ORDINAIRE','SIMPLIFIEE','CADRE','AUTRE') NULL,
  `procedure_retenue` VARCHAR(150) NULL,
  `inscrit_plan_annuel` BOOLEAN NOT NULL DEFAULT TRUE,
  `autorisation_dg_requise` BOOLEAN NULL,
  `titulaire` VARCHAR(200) NULL,
  `montant_estimatif_ttc` DECIMAL(15,3) NULL,
  `montant_contractuel_ttc` DECIMAL(15,3) NULL,
  `delai_execution_jours` INT NULL COMMENT 'Delai contractuel (jours calendaires sauf indication du marche)',
  `taux_penalite_jour` DECIMAL(8,6) NULL COMMENT 'Pris dans le CCAG / le marche, JAMAIS de valeur par defaut',
  `plafond_penalite_pct` DECIMAL(5,2) NULL,
  `penalite_source` VARCHAR(200) NULL COMMENT 'Clause du CCAG/marche qui fonde le taux et le plafond',
  `taux_avancement_physique` DECIMAL(5,2) NOT NULL DEFAULT 0.00,
  `taux_avancement_financier` DECIMAL(5,2) NOT NULL DEFAULT 0.00,
  `statut_global` ENUM('PREPARATION','PUBLICITE','EVALUATION','CONTROLE_COMMISSION','APPROBATION_SIGNATURE','EN_EXECUTION','ARRET_TRAVAUX','RECEPTION_PROVISOIRE','RECEPTION_DEFINITIVE','CLOTURE','INFRUCTUEUX','ANNULE') NOT NULL DEFAULT 'PREPARATION',
  `progression_texte_source` VARCHAR(400) NULL,
  `source_donnee` ENUM('EXCEL_SUIVI_2026','SAISIE','TUNEPS') NOT NULL DEFAULT 'SAISIE',
  `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  `updated_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  KEY `idx_marches_statut` (`statut_global`),
  FOREIGN KEY (`plan_id`) REFERENCES `plan_annuel_marches`(`id`) ON DELETE SET NULL
) ENGINE=InnoDB;

-- Lots / tranches (القسط) d'un meme appel d'offres
CREATE TABLE `marche_tranches` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `libelle` VARCHAR(80) NOT NULL,
  `titulaire` VARCHAR(200) NULL,
  `montant_ttc` DECIMAL(15,3) NULL,
  `statut` ENUM('EN_ATTENTE','ATTRIBUEE','INFRUCTUEUSE') NOT NULL DEFAULT 'EN_ATTENTE',
  `observations` VARCHAR(300) NULL,
  UNIQUE KEY `uq_tranche` (`marche_id`,`libelle`),
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB;

-- Dates reelles : declencheurs des delais (une ligne = un evenement date et justifie)
CREATE TABLE `jalons_et_evenements` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `type_evenement` VARCHAR(60) NOT NULL,
  `date_evenement` DATE NOT NULL,
  `heure_evenement` TIME NULL,
  `piece_justificative` VARCHAR(255) NULL COMMENT 'PV, OS, courrier... ; NULL tolere a l''import, a completer',
  `saisi_par` INT NULL,
  `valide_par` INT NULL,
  `valide_le` DATETIME NULL,
  `source_donnee` ENUM('EXCEL_SUIVI_2026','SAISIE','AGENT','TUNEPS') NOT NULL DEFAULT 'SAISIE',
  `observations` TEXT NULL,
  KEY `idx_jalon` (`marche_id`,`type_evenement`),
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`type_evenement`) REFERENCES `types_evenements`(`code`),
  FOREIGN KEY (`saisi_par`) REFERENCES `utilisateurs`(`id`),
  FOREIGN KEY (`valide_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

-- La completude d'un dossier est CONSTATEE par un agent habilite, jamais presumee (annexe 2.5)
CREATE TABLE `constats_completude` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `type_dossier` ENUM('COMMISSION_CONTROLE','REGLEMENT_DEFINITIF','PAIEMENT','AUTRE') NOT NULL,
  `date_constat` DATE NOT NULL,
  `pieces` JSON NOT NULL,
  `constate_par` INT NOT NULL,
  `observations` VARCHAR(300) NULL,
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`constate_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

-- Evaluation des offres (CC section VIII) : l'agent prepare, la commission decide
CREATE TABLE `offres` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `soumissionnaire` VARCHAR(200) NOT NULL,
  `montant_ttc` DECIMAL(15,3) NULL,
  `recue_le` DATETIME NULL,
  `canal` ENUM('TUNEPS','PHYSIQUE') NOT NULL DEFAULT 'TUNEPS',
  `pieces_completes` BOOLEAN NULL COMMENT 'Constate par un agent habilite',
  `confidentialite` ENUM('OFFRES_NON_PUBLIQUES','PUBLIC') NOT NULL DEFAULT 'OFFRES_NON_PUBLIQUES',
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE `evaluation_criteres` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `famille` ENUM('ADMINISTRATIF','TECHNIQUE','FINANCIER') NOT NULL,
  `libelle` VARCHAR(250) NOT NULL,
  `ponderation` DECIMAL(5,2) NULL,
  `publie_dans_cdc` BOOLEAN NOT NULL DEFAULT TRUE,
  `cree_le` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `date_limite_reception_offres` DATETIME NULL COMMENT 'Un critere cree apres cette date doit etre refuse (BF09)',
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE `anomalies_controle` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `offre_id` INT NULL,
  `type_anomalie` ENUM('PIECE_MANQUANTE','ERREUR_CALCUL','INCOHERENCE','OFFRE_ANORMALEMENT_BASSE','CRITERE_NON_ANNONCE','AUTRE') NOT NULL,
  `detail` TEXT NOT NULL,
  `source_article` VARCHAR(80) NULL,
  `statut` ENUM('SIGNALEE','PRISE_EN_COMPTE','REJETEE_PAR_COMMISSION') NOT NULL DEFAULT 'SIGNALEE',
  `cree_le` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`offre_id`) REFERENCES `offres`(`id`) ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE `decomptes_paiements` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `numero_decompte` VARCHAR(50) NOT NULL,
  `type_decompte` ENUM('PROVISOIRE','DEFINITIF') NOT NULL,
  `montant_ttc` DECIMAL(15,3) NOT NULL,
  `date_depot` DATE NULL,
  `date_constatation` DATE NULL,
  `date_notification_motifs` DATE NULL COMMENT 'Art. 102',
  `date_mandatement` DATE NULL,
  `date_ordre_paiement` DATE NULL,
  `date_paiement` DATE NULL,
  `penalites_retenues` DECIMAL(15,3) NOT NULL DEFAULT 0.000,
  `interets_moratoires` DECIMAL(15,3) NOT NULL DEFAULT 0.000,
  `statut` ENUM('EN_VERIFICATION','MANDATE','PAYE','BLOQUE_MOTIF_NOTIFIE') NOT NULL DEFAULT 'EN_VERIFICATION',
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE `garanties_avenants` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `type_acte` ENUM('CAUTION_PROVISOIRE','CAUTION_DEFINITIVE','RETENUE_GARANTIE','AVENANT') NOT NULL,
  `reference_acte` VARCHAR(100) NOT NULL,
  `montant_ou_variation_ttc` DECIMAL(15,3) NOT NULL,
  `impact_delai_jours` INT NOT NULL DEFAULT 0,
  `avis_prealable_requis` BOOLEAN NULL COMMENT 'Avenants : avis/approbation a obtenir AVANT mise en oeuvre (BF13)',
  `avis_prealable_obtenu_le` DATE NULL,
  `date_effet` DATE NOT NULL,
  `date_echeance` DATE NULL,
  `statut` ENUM('ACTIF','MAINLEVEE_A_PREPARER','RESTITUE') NOT NULL DEFAULT 'ACTIF' COMMENT 'Aucune restitution automatique',
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE
) ENGINE=InnoDB;

-- Calculs de penalites archives : formule, donnees sources et validation humaine (BF14)
CREATE TABLE `calculs_penalites` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `jours_retard` INT NOT NULL,
  `montant_base_ttc` DECIMAL(15,3) NOT NULL,
  `taux_jour` DECIMAL(8,6) NOT NULL,
  `plafond_pct` DECIMAL(5,2) NULL,
  `penalite_brute` DECIMAL(15,3) NOT NULL,
  `penalite_retenue` DECIMAL(15,3) NOT NULL,
  `formule_texte` VARCHAR(400) NOT NULL,
  `clause_source` VARCHAR(200) NOT NULL,
  `simulation` BOOLEAN NOT NULL DEFAULT TRUE,
  `valide_par` INT NULL,
  `calcule_le` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`valide_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

-- ============================================================================
-- BLOC 4 : MOTEUR DE DELAIS ET ALERTES (deterministe ; CC VI et annexe 2.5)
-- ============================================================================
CREATE TABLE `delais_instances` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `delai_id` INT NOT NULL,
  `jalon_id` INT NOT NULL COMMENT 'Evenement declencheur',
  `constat_completude_id` INT NULL,
  `date_depart` DATE NOT NULL,
  `date_echeance` DATE NOT NULL,
  `unite_utilisee` ENUM('JOURS_CALENDAIRES','JOURS_OUVRABLES') NOT NULL,
  `unite_hypothese` BOOLEAN NOT NULL DEFAULT FALSE COMMENT 'TRUE si la regle est A_CONFIRMER : l''agent doit l''indiquer',
  `methode_calcul` JSON NOT NULL COMMENT 'jour initial inclus ?, jours feries utilises, suspensions appliquees',
  `statut` ENUM('EN_COURS','RESPECTE','DEPASSE','SUSPENDU','ANNULE','REMPLACE') NOT NULL DEFAULT 'EN_COURS',
  `remplace_instance_id` INT NULL COMMENT 'Historique des recalculs (avenant, suspension...)',
  `calcule_le` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_di_echeance` (`date_echeance`,`statut`),
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`delai_id`) REFERENCES `referentiel_delais`(`id`),
  FOREIGN KEY (`jalon_id`) REFERENCES `jalons_et_evenements`(`id`),
  FOREIGN KEY (`constat_completude_id`) REFERENCES `constats_completude`(`id`)
) ENGINE=InnoDB;

CREATE TABLE `suspensions_delais` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `delai_instance_id` INT NULL,
  `type` ENUM('SUSPENSION','PROROGATION','INTERRUPTION','REPRISE') NOT NULL,
  `date_debut` DATE NOT NULL,
  `date_fin` DATE NULL,
  `piece_justificative` VARCHAR(255) NOT NULL COMMENT 'Obligatoire : datee et validee',
  `validee_par` INT NULL,
  `validee_le` DATETIME NULL,
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`delai_instance_id`) REFERENCES `delais_instances`(`id`) ON DELETE SET NULL,
  FOREIGN KEY (`validee_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

CREATE TABLE `alertes_systeme` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NOT NULL,
  `regle_delai_id` INT NOT NULL,
  `delai_instance_id` INT NULL,
  `date_declenchement` DATE NOT NULL,
  `date_echeance_calculee` DATE NOT NULL,
  `niveau_alerte` ENUM('RAPPEL_PREALABLE','ECHEANCE','DEPASSEMENT','ESCALADE_DG') NOT NULL,
  `destinataire_role` VARCHAR(40) NULL,
  `detail_calcul` TEXT NOT NULL COMMENT 'Depart + duree + unite + source : verifiable par l''utilisateur',
  `est_resolue` BOOLEAN NOT NULL DEFAULT FALSE,
  `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_alertes_actives` (`est_resolue`,`niveau_alerte`),
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`regle_delai_id`) REFERENCES `referentiel_delais`(`id`),
  FOREIGN KEY (`delai_instance_id`) REFERENCES `delais_instances`(`id`) ON DELETE SET NULL
) ENGINE=InnoDB;

-- ============================================================================
-- BLOC 5 : GOUVERNANCE DE L'IA (audit, validations, documents, moteurs, indicateurs)
-- ============================================================================
CREATE TABLE `audit_logs_ia` (
  `id` BIGINT AUTO_INCREMENT PRIMARY KEY,
  `utilisateur_id` INT NULL,
  `utilisateur_role` VARCHAR(100) NOT NULL COMMENT 'Copie du role authentifie cote serveur, jamais saisi par le client',
  `session_id` VARCHAR(64) NULL,
  `langue_detectee` ENUM('fr','ar','tn') NOT NULL,
  `question_utilisateur` TEXT NOT NULL,
  `reponse_ia` MEDIUMTEXT NOT NULL,
  `sources_citees` JSON NULL,
  `versions_juridiques` JSON NULL,
  `outils_appeles` JSON NULL,
  `calculs` JSON NULL,
  `moteur_llm` VARCHAR(80) NULL,
  `donnees_confidentielles_envoyees` BOOLEAN NOT NULL DEFAULT FALSE,
  `action_reservee_detectee` VARCHAR(40) NULL COMMENT 'attribution, elimination, signature, paiement...',
  `action_bloquee_non_substitution` BOOLEAN NOT NULL DEFAULT FALSE,
  `duree_ms` INT NULL,
  `created_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_audit_bloque` (`action_bloquee_non_substitution`),
  FOREIGN KEY (`utilisateur_id`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

-- Toute action reservee ou a effet externe passe par ici (BF18, section XI)
CREATE TABLE `validations_humaines` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `action_type` ENUM('ATTRIBUTION','ELIMINATION','APPROBATION','SIGNATURE','NOTIFICATION','PAIEMENT','ENVOI_COURRIER','MODIFICATION_DONNEE_MARCHE','ACTIVATION_REGLE','RESTITUTION_CAUTION') NOT NULL,
  `marche_id` INT NULL,
  `demande_par` INT NULL,
  `demande_le` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  `statut` ENUM('EN_ATTENTE','ACCORDEE','REFUSEE','BLOQUEE_PAR_AGENT') NOT NULL DEFAULT 'EN_ATTENTE',
  `validee_par` INT NULL,
  `validee_le` DATETIME NULL,
  `motif` VARCHAR(400) NULL,
  `audit_log_id` BIGINT NULL,
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE SET NULL,
  FOREIGN KEY (`demande_par`) REFERENCES `utilisateurs`(`id`),
  FOREIGN KEY (`validee_par`) REFERENCES `utilisateurs`(`id`),
  FOREIGN KEY (`audit_log_id`) REFERENCES `audit_logs_ia`(`id`) ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE `documents_generes` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `marche_id` INT NULL,
  `type` ENUM('AVIS','COURRIER','PV_OUVERTURE','FICHE','RAPPORT_EVALUATION','NOTE') NOT NULL,
  `langue` ENUM('fr','ar','tn') NOT NULL DEFAULT 'fr',
  `contenu` MEDIUMTEXT NOT NULL,
  `mention` VARCHAR(60) NOT NULL DEFAULT 'PROJET À VALIDER',
  `statut` ENUM('BROUILLON','VALIDE','REJETE') NOT NULL DEFAULT 'BROUILLON',
  `audit_log_id` BIGINT NULL,
  `valide_par` INT NULL,
  `valide_le` DATETIME NULL,
  FOREIGN KEY (`marche_id`) REFERENCES `marches`(`id`) ON DELETE SET NULL,
  FOREIGN KEY (`audit_log_id`) REFERENCES `audit_logs_ia`(`id`) ON DELETE SET NULL,
  FOREIGN KEY (`valide_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

CREATE TABLE `signalements_erreurs` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `audit_log_id` BIGINT NOT NULL,
  `signale_par` INT NULL,
  `description` TEXT NOT NULL,
  `correction` TEXT NULL,
  `statut` ENUM('OUVERT','CORRIGE','REJETE') NOT NULL DEFAULT 'OUVERT',
  `cree_le` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (`audit_log_id`) REFERENCES `audit_logs_ia`(`id`) ON DELETE CASCADE,
  FOREIGN KEY (`signale_par`) REFERENCES `utilisateurs`(`id`)
) ENGINE=InnoDB;

CREATE TABLE `config_moteurs_ia` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `type` ENUM('LLM','EMBEDDING','OCR','STT','TTS') NOT NULL,
  `nom` VARCHAR(80) NOT NULL,
  `modele` VARCHAR(120) NULL,
  `local_` BOOLEAN NOT NULL DEFAULT FALSE,
  `autorise_donnees_confidentielles` BOOLEAN NOT NULL DEFAULT FALSE COMMENT 'Point a confirmer par l''AFI (CC section XIV)',
  `cle_env` VARCHAR(80) NULL COMMENT 'Nom de la variable d''environnement ; jamais la cle',
  `licence` VARCHAR(120) NULL,
  `cout_estime` VARCHAR(120) NULL,
  `actif` BOOLEAN NOT NULL DEFAULT TRUE
) ENGINE=InnoDB;

-- Chaque indicateur du tableau de bord DG est defini et tracable (BF16)
CREATE TABLE `indicateurs_def` (
  `code` VARCHAR(50) PRIMARY KEY,
  `libelle` VARCHAR(200) NOT NULL,
  `definition` VARCHAR(500) NOT NULL,
  `tables_sources` VARCHAR(200) NOT NULL,
  `type_info` ENUM('FAIT','ALERTE','RECOMMANDATION') NOT NULL DEFAULT 'FAIT'
) ENGINE=InnoDB;

CREATE OR REPLACE VIEW `v_marches_synthese` AS
SELECT m.id, m.reference_marche, m.objet, m.categorie_commande, m.procedure_code, m.statut_global,
       m.montant_estimatif_ttc, m.montant_contractuel_ttc, m.taux_avancement_physique,
       (SELECT COUNT(*) FROM alertes_systeme a WHERE a.marche_id = m.id AND a.est_resolue = 0) AS alertes_actives
FROM marches m;

SET FOREIGN_KEY_CHECKS = 1;

-- ============================================================================
-- DONNEES DE REFERENCE (issues du cahier des charges uniquement)
-- ============================================================================
INSERT INTO `roles` (`code`,`libelle`,`peut_valider_juridique`,`peut_valider_actions_reservees`) VALUES
('ADMIN_SYSTEME','Administrateur système',FALSE,FALSE),
('ADMIN_JURIDIQUE','Administrateur juridique AFI',TRUE,FALSE),
('AGENT_MARCHES','Agent du service des marchés',FALSE,FALSE),
('MEMBRE_COMMISSION','Membre de commission',FALSE,TRUE),
('DIRECTION_TECHNIQUE','Direction technique / chef de projet',FALSE,TRUE),
('DIRECTION_FINANCIERE','Direction financière / comptable habilité',FALSE,TRUE),
('DIRECTION_GENERALE','Direction Générale',FALSE,TRUE);

INSERT INTO `sources_juridiques` (`titre`,`type_source`,`qualification`,`rang_affichage`,`reference_officielle`,`organisme_emetteur`,`date_publication`,`statut`,`url_source`) VALUES
('Décret gouvernemental portant réglementation des marchés publics','DECRET','REGLEMENTAIRE',1,'Décret n° 2014-1039 du 13 mars 2014 (JORT n° 22 du 18 mars 2014)','Présidence du Gouvernement','2014-03-13','MODIFIE','https://www.marchespublics.gov.tn/fr/legislation'),
('Décret gouvernemental modifiant et complétant le décret n° 2014-1039 (appel d’offres, TUNEPS)','DECRET','REGLEMENTAIRE',1,'Décret gouvernemental n° 2018-416 du 11 mai 2018','Présidence du Gouvernement','2018-05-11','EN_VIGUEUR','https://www.marchespublics.gov.tn/fr/legislation');
-- Aucun CCAG, guide ONMP ni note DG n'est insere : leurs references/dates ne figurent pas dans les documents fournis.
-- Les ajouter via l'import documentaire ; valide_par_juriste reste FALSE jusqu'a validation.

INSERT INTO `liens_textes` (`source_id`,`cible_id`,`type_lien`) VALUES (2,1,'MODIFIE');

-- Resumes issus du cahier des charges AFI : est_texte_officiel = FALSE (a remplacer par le texte JORT)
INSERT INTO `articles_juridiques` (`source_id`,`numero_article`,`theme`,`contenu_fr`,`mots_cles`) VALUES
(1,'Art. 50','Procédure simplifiée : seuils','Procédure simplifiée selon la valeur estimée TTC : travaux de 200 000 à 500 000 DT ; études et fournitures de biens ou services du secteur informatique et TIC de 100 000 à 200 000 DT ; fournitures de biens ou services des autres secteurs de 100 000 à 300 000 DT ; études des autres secteurs de 50 000 à 100 000 DT. À vérifier sur la version consolidée applicable.','seuil, procédure simplifiée, montant, travaux, études, fournitures, TIC'),
(1,'Art. 51','Procédure simplifiée : modalités et commission d’achats spécifique','L’acheteur public fixe les modalités selon la nature, le volume et les caractéristiques de la commande. Procédure écrite prévue par un manuel de procédures. Publicité sur les supports requis avec un délai raisonnable fixé par l’acheteur. Commission d’achats spécifique chargée de l’ouverture, de l’évaluation et de la proposition d’attribution ; elle examine aussi les avenants et litiges visés. Le président invite les membres au moins trois jours ouvrables avant l’ouverture ; quorum : majorité des membres dont obligatoirement le président ; ouverture le jour de la date limite de réception.','procédure simplifiée, commission achats spécifique, convocation, publicité, avenants'),
(1,'Art. 58','Commission d’ouverture des offres : convocation','Le représentant de l’acheteur public préside la commission d’ouverture des offres et convoque les membres au moins trois jours avant la date fixée pour l’ouverture. Unité du délai (calendaires/ouvrables) à confirmer sur le texte.','ouverture, convocation, commission ouverture'),
(1,'Art. 60','Complétude des offres','La commission d’ouverture (ou la commission d’achats spécifique) peut inviter par écrit les soumissionnaires à fournir les documents manquants, dont les pièces administratives, dans un délai qu’elle détermine selon la nature du marché.','pièces manquantes, complétude, offres'),
(1,'Art. 72','Avis de la commission de contrôle','La commission de contrôle des marchés compétente émet son avis dans un délai maximum de 20 jours à compter de la réception d’un dossier complet avec les documents et éclaircissements requis.','commission de contrôle, avis, 20 jours, dossier complet'),
(1,'Art. 101','Constatation des prestations','Délai maximum de 8 jours pour la constatation et l’acceptation des décomptes provisoires de travaux ; 15 jours à compter de la livraison pour les fournitures et services.','décompte, constatation, 8 jours, 15 jours'),
(1,'Art. 102','Motifs empêchant l’acompte ou le paiement pour solde','Notification des motifs dans un délai maximum de 15 jours à compter de la constatation.','paiement, motifs, notification, 15 jours'),
(1,'Art. 103','Mandatement et paiement','Mandatement dans un délai maximum de 30 jours à compter de la constatation des droits ou de la régularisation du dossier (45 jours dans le cas particulier prévu par le texte) ; paiement par le comptable ou l’agent habilité dans un délai maximal de 15 jours à compter de la réception de l’ordre de paiement, pièces justificatives présentées.','mandatement, paiement, 30 jours, 45 jours, intérêts moratoires'),
(1,'Art. 104','Règlement définitif','Soumission à la commission de contrôle compétente dans un délai maximum de 90 jours à compter de la réception définitive ; examen par la commission dans les 20 jours à compter de la réception de toutes les pièces et éclaircissements requis.','règlement définitif, 90 jours, réception définitive, 20 jours'),
(1,'Art. 163','Conseil d’administration et avis des commissions de contrôle','Le Conseil d’administration examine les avis des commissions de contrôle des marchés et peut décider de passer outre leurs avis, dans le respect des conditions et formalités prévues par cet article. Ces avis sont consultatifs.','conseil administration, passer outre, avis consultatif');

INSERT INTO `organes` (`code`,`denomination_fr`,`type`,`interne_afi`,`fondement`,`precaution`) VALUES
('ACHETEUR_PUBLIC','Acheteur public','ACHETEUR',TRUE,'Décret 2014-1039','L’IA prépare et assiste ; elle ne décide pas à sa place.'),
('COMMISSION_ACHATS_SPECIFIQUE','Commission d’achats spécifique aux marchés à procédure simplifiée','COMMISSION',TRUE,'Art. 50-51','Ne pas la confondre avec la commission d’ouverture, d’évaluation ou de contrôle.'),
('COMMISSION_OUVERTURE','Commission d’ouverture des offres','COMMISSION',TRUE,'Art. 58-60','Ne pas lui attribuer l’évaluation.'),
('COMMISSION_EVALUATION','Commission d’évaluation des offres','COMMISSION',TRUE,'Art. 63 à 71 selon procédure','Le rapport est établi et signé par les membres compétents.'),
('COMMISSION_CONTROLE','Commission de contrôle des marchés compétente','COMMISSION',FALSE,'Art. 72 et compétences','Suivre transmissions, réserves et avis sans préjuger de la décision.'),
('COMMISSION_INTERNE_CONTROLE_AFI','Commission interne de contrôle des marchés de l’AFI / secrétariat permanent','COMMISSION',TRUE,'Décisions internes AFI à confirmer','Ne pas lui attribuer automatiquement les compétences de la commission de l’art. 51.'),
('COMMISSION_SUPERIEURE_MARCHES','Commission supérieure des marchés','COMMISSION',FALSE,'Mentionnée dans le tableau de suivi AFI 2026','Dénomination et compétences à confirmer par l’AFI.'),
('CONSEIL_ADMINISTRATION','Conseil d’administration','CONSEIL',TRUE,'Art. 163','Les avis des commissions de contrôle sont consultatifs.'),
('DIRECTION_TECHNIQUE','Direction technique / chef de projet','DIRECTION',TRUE,NULL,'L’IA ne valide pas les quantités ni les services faits.'),
('DIRECTION_FINANCIERE','Direction financière / comptable habilité','DIRECTION',TRUE,NULL,'L’IA ne déclenche aucun paiement.'),
('DIRECTION_GENERALE','Direction Générale','DIRECTION',TRUE,NULL,'Distinguer faits, alertes et recommandations.');

-- Art. 50 : valeurs du cahier des charges, a verifier sur la version consolidee
INSERT INTO `regles_seuils_procedures` (`categorie_commande`,`montant_min_ttc`,`montant_max_ttc`,`commission_ouverture_eval`,`commission_controle`) VALUES
('TRAVAUX',200000.000,500000.000,'Commission d’achats spécifique aux marchés à procédure simplifiée','À confirmer par l’AFI (seuils de compétence)'),
('ETUDES_FOURNITURES_TIC',100000.000,200000.000,'Commission d’achats spécifique aux marchés à procédure simplifiée','À confirmer par l’AFI (seuils de compétence)'),
('FOURNITURES_AUTRES',100000.000,300000.000,'Commission d’achats spécifique aux marchés à procédure simplifiée','À confirmer par l’AFI (seuils de compétence)'),
('ETUDES_AUTRES',50000.000,100000.000,'Commission d’achats spécifique aux marchés à procédure simplifiée','À confirmer par l’AFI (seuils de compétence)');

INSERT INTO `types_evenements` (`code`,`libelle_fr`,`phase_marche`) VALUES
('PLAN_INSERTION','Insertion au plan prévisionnel annuel','PROGRAMMATION'),
('PUBLICATION_TUNEPS','Publication de l’appel à la concurrence (TUNEPS)','PUBLICITE_OUVERTURE'),
('DATE_OUVERTURE_OFFRES','Date et heure d’ouverture des offres','PUBLICITE_OUVERTURE'),
('RECEPTION_DOSSIER_EVALUATION','Envoi / réception du dossier pour évaluation','EVALUATION_CONTROLE'),
('RECEPTION_RAPPORT_EVALUATION','Réception du rapport d’évaluation','EVALUATION_CONTROLE'),
('SOUMISSION_COMMISSION_CONTROLE','Soumission à la commission de contrôle','EVALUATION_CONTROLE'),
('RECEPTION_DOSSIER_COMPLET_COMMISSION','Réception du dossier complet par la commission de contrôle','EVALUATION_CONTROLE'),
('AVIS_COMMISSION_CONTROLE','Avis de la commission de contrôle','EVALUATION_CONTROLE'),
('DECISION_CONSEIL_ADMINISTRATION','Décision / examen du Conseil d’administration','ATTRIBUTION_SIGNATURE'),
('SIGNATURE_PDG','Signature du contrat par le PDG','ATTRIBUTION_SIGNATURE'),
('ENREGISTREMENT_RECETTE_FINANCES','Enregistrement à la recette des finances','ATTRIBUTION_SIGNATURE'),
('NOTIFICATION_MARCHE','Notification du marché','ATTRIBUTION_SIGNATURE'),
('OS_COMMENCEMENT','Ordre de service de commencement','EXECUTION'),
('DEPOT_DECOMPTE','Dépôt du décompte','EXECUTION'),
('LIVRAISON_PRESTATION','Livraison de la prestation (fournitures/services)','EXECUTION'),
('CONSTATATION_DROITS','Constatation des droits','EXECUTION'),
('ORDRE_PAIEMENT_RECU','Réception de l’ordre de paiement par le comptable','EXECUTION'),
('RECEPTION_PROVISOIRE','Réception provisoire','RECEPTION_REGLEMENT'),
('RECEPTION_DEFINITIVE','Réception définitive','RECEPTION_REGLEMENT'),
('RECEPTION_DOSSIER_REGLEMENT_COMPLET','Réception du dossier complet de règlement définitif','RECEPTION_REGLEMENT'),
('CONVOCATION_ENVOYEE','Envoi de la convocation aux membres de la commission','PUBLICITE_OUVERTURE'),
('NOTIFICATION_MOTIFS_PAIEMENT','Notification des motifs empêchant le paiement','EXECUTION'),
('MANDATEMENT','Mandatement','EXECUTION'),
('PAIEMENT_EFFECTUE','Paiement effectué','EXECUTION'),
('SOUMISSION_REGLEMENT_DEFINITIF','Soumission du règlement définitif à la commission de contrôle','RECEPTION_REGLEMENT'),
('AVIS_REGLEMENT_DEFINITIF','Avis de la commission sur le règlement définitif','RECEPTION_REGLEMENT');

-- Delais : issus de la section VI du cahier des charges. Aucun delai n'est valide juridiquement par defaut.
-- L'unite n'est fixee que lorsque le texte la precise ; sinon A_CONFIRMER + hypothese d'affichage.
INSERT INTO `referentiel_delais` (`code_regle`,`intitule`,`phase_marche`,`categorie_delai`,`duree`,`unite`,`unite_calcul_provisoire`,`evenement_declencheur`,`source_reference`,`article_numero`,`regle_texte`,`statut_activation`) VALUES
('DEL_CONV_COMM_51','Convocation des membres de la commission d’achats spécifique','PUBLICITE_OUVERTURE','REGLEMENTAIRE',3,'JOURS_OUVRABLES',NULL,'DATE_OUVERTURE_OFFRES','Art. 51 Décret 2014-1039','Art. 51','Au moins 3 jours ouvrables avant l’ouverture','ACTIF'),
('DEL_CONV_COMM_58','Convocation des membres de la commission d’ouverture','PUBLICITE_OUVERTURE','REGLEMENTAIRE',3,'A_CONFIRMER','JOURS_CALENDAIRES','DATE_OUVERTURE_OFFRES','Art. 58 Décret 2014-1039','Art. 58','Au moins 3 jours avant la date d’ouverture','ACTIF'),
('DEL_PUBLICITE_51','Publicité et réception des offres (procédure simplifiée)','PUBLICITE_OUVERTURE','REGLEMENTAIRE',NULL,'A_CONFIRMER',NULL,'PUBLICATION_TUNEPS','Art. 51 Décret 2014-1039','Art. 51','Délai raisonnable fixé par l’acheteur public selon l’importance du marché : aucune valeur uniforme','ACTIF'),
('DEL_DOCS_MANQUANTS_60','Fourniture des documents manquants par les soumissionnaires','PUBLICITE_OUVERTURE','REGLEMENTAIRE',NULL,'A_CONFIRMER',NULL,'DATE_OUVERTURE_OFFRES','Art. 60 Décret 2014-1039','Art. 60','Délai déterminé par la commission d’ouverture ou la commission d’achats spécifique','ACTIF'),
('DEL_EVAL_INTERNE_15','Établissement du rapport d’évaluation (délai interne AFI)','EVALUATION_CONTROLE','INTERNE_AFI',15,'JOURS_OUVRABLES',NULL,'RECEPTION_DOSSIER_EVALUATION','Note DG AFI à verser et valider',NULL,NULL,'EN_ATTENTE_VALIDATION'),
('DEL_AVIS_CONTROLE_72','Avis de la commission de contrôle sur le rapport d’évaluation','EVALUATION_CONTROLE','REGLEMENTAIRE',20,'A_CONFIRMER','JOURS_CALENDAIRES','RECEPTION_DOSSIER_COMPLET_COMMISSION','Art. 72 Décret 2014-1039','Art. 72','À compter de la réception d’un dossier complet constaté par un agent habilité','ACTIF'),
('DEL_CONSTAT_DECOMPTE_101','Constatation et acceptation des décomptes provisoires de travaux','EXECUTION','REGLEMENTAIRE',8,'A_CONFIRMER','JOURS_CALENDAIRES','DEPOT_DECOMPTE','Art. 101 Décret 2014-1039','Art. 101',NULL,'ACTIF'),
('DEL_CONSTAT_FOURNITURES_101','Constatation des prestations de fournitures et services','EXECUTION','REGLEMENTAIRE',15,'A_CONFIRMER','JOURS_CALENDAIRES','LIVRAISON_PRESTATION','Art. 101 Décret 2014-1039','Art. 101',NULL,'ACTIF'),
('DEL_MOTIFS_102','Notification des motifs empêchant l’acompte ou le paiement pour solde','EXECUTION','REGLEMENTAIRE',15,'A_CONFIRMER','JOURS_CALENDAIRES','CONSTATATION_DROITS','Art. 102 Décret 2014-1039','Art. 102',NULL,'ACTIF'),
('DEL_MANDATEMENT_103','Mandatement ou acte équivalent','EXECUTION','REGLEMENTAIRE',30,'A_CONFIRMER','JOURS_CALENDAIRES','CONSTATATION_DROITS','Art. 103 Décret 2014-1039','Art. 103','À compter de la constatation des droits ou de la régularisation du dossier','ACTIF'),
('DEL_MANDATEMENT_103_CAS_PART','Mandatement : cas particulier à 45 jours','EXECUTION','REGLEMENTAIRE',45,'A_CONFIRMER','JOURS_CALENDAIRES','CONSTATATION_DROITS','Art. 103 Décret 2014-1039','Art. 103','Condition du cas particulier à identifier dans le texte avant activation','INACTIF'),
('DEL_PAIEMENT_COMPTABLE_103','Paiement par le comptable ou l’agent habilité','EXECUTION','REGLEMENTAIRE',15,'A_CONFIRMER','JOURS_CALENDAIRES','ORDRE_PAIEMENT_RECU','Art. 103 Décret 2014-1039','Art. 103','Sous réserve de la présentation de toutes les pièces justificatives','ACTIF'),
('DEL_REG_DEF_SOUMISSION_104','Soumission du règlement définitif à la commission de contrôle','RECEPTION_REGLEMENT','REGLEMENTAIRE',90,'A_CONFIRMER','JOURS_CALENDAIRES','RECEPTION_DEFINITIVE','Art. 104 Décret 2014-1039','Art. 104',NULL,'ACTIF'),
('DEL_REG_DEF_EXAMEN_104','Examen du règlement définitif par la commission de contrôle','RECEPTION_REGLEMENT','REGLEMENTAIRE',20,'A_CONFIRMER','JOURS_CALENDAIRES','RECEPTION_DOSSIER_REGLEMENT_COMPLET','Art. 104 Décret 2014-1039','Art. 104','À compter de la réception de toutes les pièces et éclaircissements requis','ACTIF');
UPDATE `referentiel_delais` SET `source_reference`='Note DG AFI à verser et valider (aucune référence fournie)' WHERE `code_regle`='DEL_EVAL_INTERNE_15';
UPDATE `referentiel_delais` SET `regle_texte`='Délai interne de 15 jours ouvrables cité dans le cahier des charges ; ne jamais le présenter comme un délai légal ; inactif tant que la note DG n’est pas versée et validée' WHERE `code_regle`='DEL_EVAL_INTERNE_15';
UPDATE `referentiel_delais` SET `source_id`=1 WHERE `categorie_delai`='REGLEMENTAIRE';
UPDATE `referentiel_delais` SET `sens`='AVANT', `evenement_cloture`='CONVOCATION_ENVOYEE' WHERE `code_regle` IN ('DEL_CONV_COMM_51','DEL_CONV_COMM_58');
UPDATE `referentiel_delais` SET `evenement_cloture`='RECEPTION_RAPPORT_EVALUATION' WHERE `code_regle`='DEL_EVAL_INTERNE_15';
UPDATE `referentiel_delais` SET `evenement_cloture`='AVIS_COMMISSION_CONTROLE' WHERE `code_regle`='DEL_AVIS_CONTROLE_72';
UPDATE `referentiel_delais` SET `evenement_cloture`='CONSTATATION_DROITS' WHERE `code_regle` IN ('DEL_CONSTAT_DECOMPTE_101','DEL_CONSTAT_FOURNITURES_101');
UPDATE `referentiel_delais` SET `evenement_cloture`='NOTIFICATION_MOTIFS_PAIEMENT' WHERE `code_regle`='DEL_MOTIFS_102';
UPDATE `referentiel_delais` SET `evenement_cloture`='MANDATEMENT' WHERE `code_regle` IN ('DEL_MANDATEMENT_103','DEL_MANDATEMENT_103_CAS_PART');
UPDATE `referentiel_delais` SET `evenement_cloture`='PAIEMENT_EFFECTUE' WHERE `code_regle`='DEL_PAIEMENT_COMPTABLE_103';
UPDATE `referentiel_delais` SET `evenement_cloture`='SOUMISSION_REGLEMENT_DEFINITIF' WHERE `code_regle`='DEL_REG_DEF_SOUMISSION_104';
UPDATE `referentiel_delais` SET `evenement_cloture`='AVIS_REGLEMENT_DEFINITIF' WHERE `code_regle`='DEL_REG_DEF_EXAMEN_104';

INSERT INTO `sources_veille` (`libelle`,`url`,`rubrique`) VALUES
('Portail national de la commande publique - HAICOP/ONMP','https://www.marchespublics.gov.tn/fr/','PORTAIL'),
('Législation','https://www.marchespublics.gov.tn/fr/legislation','LEGISLATION'),
('Documentation','https://www.marchespublics.gov.tn/fr/documentation','DOCUMENTATION'),
('Guides pour les acheteurs publics','https://www.marchespublics.gov.tn/fr/guides-pour-les-acheteurs-publics','GUIDES'),
('FAQ','https://www.marchespublics.gov.tn/fr/faq-84','FAQ'),
('Plan du site (découverte de nouvelles rubriques)','https://www.marchespublics.gov.tn/fr/plan-du-site','PLAN_SITE'),
('Présidence du Gouvernement - références légales','https://cgdp.pm.gov.tn/fr/articles-references-legales/49','LEGISLATION');

INSERT INTO `indicateurs_def` (`code`,`libelle`,`definition`,`tables_sources`,`type_info`) VALUES
('NB_MARCHES_SUIVIS','Nombre de marchés suivis','COUNT(marches) hors ANNULE','marches','FAIT'),
('BUDGET_CONTRACTUEL','Montant contractuel cumulé (DT TTC)','SUM(montant_contractuel_ttc)','marches, marche_tranches','FAIT'),
('TAUX_REALISATION_PLAN','Appels d’offres réalisés / inscrits au plan, par nature','Tableau de suivi AFI : réalisés vs inscrits (études, travaux, fournitures)','marches','FAIT'),
('ALERTES_ACTIVES','Alertes de délais non résolues','COUNT(alertes_systeme WHERE est_resolue = 0)','alertes_systeme','ALERTE'),
('MARCHES_EN_DEPASSEMENT','Marchés avec au moins un délai dépassé','COUNT(DISTINCT marche_id) des delais_instances DEPASSE','delais_instances','ALERTE');

INSERT INTO `config_moteurs_ia` (`type`,`nom`,`local_`,`autorise_donnees_confidentielles`,`cle_env`,`licence`,`cout_estime`) VALUES
('LLM','gemini',FALSE,FALSE,'GEMINI_API_KEY','A completer','A completer'),
('LLM','ollama',TRUE,FALSE,NULL,'A completer','Materiel local');

-- ============================================================================
-- MODIFICATIONS PAR RAPPORT A afi_marches_ia.sql
--  1. Supprime les donnees inventees (3 marches fictifs, Note DG 2026-14, dates CCAG/guide ONMP).
--  2. valide_par_juriste : FALSE par defaut + qui/quand ; qualification REGLEMENTAIRE/DOCTRINE/INTERNE/CONTRACTUEL.
--  3. rang_hierarchique -> rang_affichage (un nombre ne tranche pas un conflit de normes).
--  4. Articles : versions dans le temps, FULLTEXT fr/ar, flag est_texte_officiel (resumes = FALSE) ; +Art. 58, 60, 101, 102, 103.
--  5. Seuils : 1 ligne/categorie, bornes incluses, categorie ETUDES_TIC -> ETUDES_FOURNITURES_TIC ;
--     lignes "au-dessus du plafond" supprimees (procedure non fournie par le CC).
--  6. Delais : unite A_CONFIRMER quand le texte ne precise pas, duree NULL pour "delai fixe par l'acheteur",
--     statut d'activation, FK vers types_evenements ; 14 delais au lieu de 7.
--  7. Penalites : plus de taux/plafond par defaut inventes ; calculs archives dans calculs_penalites.
--  8. Nouveau : roles/utilisateurs/habilitations, organes, jours_feries, delais_instances, suspensions,
--     constats_completude, offres/criteres/anomalies, veille ONMP, onmp_questions_reponses, notes_dg,
--     validations_humaines, documents_generes, signalements_erreurs, config_moteurs_ia, indicateurs_def.
--  9. referentiel_delais : sens (AVANT/APRES) + evenement_cloture ; 6 types d'evenements ; veille_liens_vus.
--  10. audit_logs_ia : utilisateur authentifie, outils, versions juridiques, calculs, moteur, fuite de donnees.
-- ============================================================================
