# Données personnelles (RGPD)

Le panel fournit les outils, l'hébergeur reste responsable. Aucun logiciel ne rend conforme à lui seul : le contrat avec vos clients, vos sous-traitants et vos obligations nationales dépendent de vous. Cette page n'est pas un avis juridique.

## À faire avant d'ouvrir

1. Dans *Administration → Paramètres → Données personnelles*, indiquez le responsable du traitement, une adresse de contact et les durées de conservation.
2. Relisez la page `/privacy`, visible de tous, qui se met à jour avec ces réglages.
3. Téléchargez le registre des traitements au même endroit et complétez ce qui manque : pays d'hébergement, sous-traitants, bases légales propres à votre activité.
4. Signez un accord de sous-traitance (article 28) avec vos clients professionnels : leurs fichiers peuvent contenir les données de leurs joueurs.

## Droits des personnes

| Droit | Pour l'utilisateur | Pour l'administrateur |
| --- | --- | --- |
| Accès et portabilité | *Compte → Mes données → Télécharger*, fichier JSON | *Utilisateurs → Exporter ses données* |
| Rectification | *Compte → Profil* | *Utilisateurs → Modifier* |
| Effacement | *Compte → Mes données → Supprimer mon compte* | *Utilisateurs → Supprimer* |

Un compte ne s'efface qu'une fois ses serveurs supprimés. Ses sites, images, thèmes privés et clés partent avec lui ; un thème proposé à tous reste, sans auteur. Le journal d'audit garde alors les actions, sans l'identifiant, l'adresse e-mail ni l'adresse IP de la personne.

## Conservation

| Données | Durée |
| --- | --- |
| Journal d'audit et adresses IP | 365 jours par défaut, réglables séparément |
| Sessions | 14 jours par défaut |
| Notifications | 90 jours |
| Mesures de consommation | 30 jours par défaut |
| Compte, serveurs, sites et images | jusqu'à leur suppression |

La purge passe toutes les dix minutes. Certains pays imposent aux hébergeurs une durée minimale pour les données de connexion : vérifiez avant de réduire celle des adresses IP. Les copies de la base et les sauvegardes S3 suivent vos propres règles : pensez à les faire expirer.

## Cookies et services tiers

Les sites créés dans le panel ne posent aucun cookie et ne comptent que des totaux de visites et de clics. Un visiteur ne contacte YouTube, Vimeo ou Discord qu'après avoir cliqué sur le bloc concerné. L'auteur d'un site ouvert au public doit y placer ses propres mentions légales.

La connexion avec Google ou Discord est facultative et désactivée au départ. Le panel n'en garde que l'identifiant, le nom et l'adresse e-mail, jamais le jeton d'accès.

Un seul cookie durable, celui de la session, et deux de dix minutes au plus pendant une connexion avec Google ou Discord. Tous sont strictement nécessaires : aucun bandeau de consentement n'est requis pour eux. Le thème est gardé dans le navigateur ; les requêtes récentes du gestionnaire SQL aussi, jusqu'à la fermeture de l'onglet. Le panel ne charge aucune police, mesure d'audience ou ressource extérieure.

Le serveur, lui, contacte GitHub pour les mises à jour (adresse IP du panel et numéro de version, désactivable), la boutique du vendeur pour la licence (adresse IP du panel et clé, une fois par heure), les registres d'images, et les services que vous configurez : courriels, S3, webhooks.
