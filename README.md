# Nexus Panel

Plateforme de gestion de serveurs de jeu et d'applications : Minecraft, FiveM, RedM, bots Discord, Node.js, Python, et tout ce que décrit un egg Pterodactyl. Elle fait tourner les serveurs avec son propre moteur d'isolation, sans Docker.

- **Serveurs** : console en direct, fichiers avec éditeur et accès SFTP, ressources, sauvegardes locales ou S3, planifications, bases MySQL/MariaDB, collaborateurs avec droits fins.
- **Gestionnaire SQL** : à l'adresse `/sql` du panel, sans phpMyAdmin. Tables et lignes modifiables sur place, structure, console avec complétion, import et export `.sql` ou `.csv`.
- **Performances** : Java réglé pour le jeu au lancement, réglages Minecraft trop lourds repérés et allégés sur demande, mesure du temps où un serveur est freiné par sa limite CPU.
- **Régie** : tous les serveurs d'un node sur une table de mixage. RAM et CPU se règlent à chaud avec des curseurs, et des scènes enregistrées replacent tout d'un clic ou à l'heure programmée.
- **Fil du temps** : un curseur pour revoir l'état d'un serveur à un moment précis, ce qui a changé depuis, et la sauvegarde la plus proche.
- **Sites et publicités** : un créateur de sites sans code, publiés sur le panel ou sur leur propre domaine, et vos publicités, avec vues et clics.
- **État des services** : page publique avec disponibilité jour par jour, incidents, maintenances et flux Atom.
- **Connexion** : mot de passe, clé d'accès, Google, Discord, double authentification, inscription libre. Tout se règle dans l'administration.
- **Pour les hébergeurs** : capacité des nodes mesurée sur la machine, clients qui créent leurs serveurs dans un quota, actions groupées, suspension motivée, annonces, placement automatique, références de facturation.
- **Administration** : nodes et ports, déploiement en un clic, modèles, eggs (import et export Pterodactyl), utilisateurs, rôles, journal d'audit, migration d'un node à l'autre.
- **Surveillance** : métriques, alertes préventives (CPU, fuite de mémoire, disque bientôt plein, node injoignable), redémarrage automatique après un plantage.
- **Données personnelles** : export et effacement par l'utilisateur, durées de conservation réglables, registre des traitements prérempli.
- **Interface** : thèmes prêts à l'emploi et atelier pour composer les vôtres, du téléphone au grand écran, dossiers et serveurs épinglés.
- **Ouverture** : API REST documentée, clés d'API à droits limités, webhooks signés, six extensions fournies et un éditeur pour écrire les vôtres, exécutées isolées.

## Installer

Sur un serveur Ubuntu ou Debian (4 Go de RAM conseillés) :

```bash
curl -fsSL https://raw.githubusercontent.com/Vixtraa-off/nexuspanel/main/install.sh | sudo bash
```

MariaDB est installé et relié avec le panel et le node. Un menu aux flèches propose d'installer le panel, un node ou les deux, de tout mettre à jour ou de désinstaller. Docker n'est utilisé que sur un système trop ancien pour le moteur Nexus. Le panel prévient ensuite les administrateurs quand une nouvelle version sort.

**Licence obligatoire.** Sans licence, liée à son adresse, le panel reste fermé. L'installateur demande d'en accepter les conditions avant d'installer ou de mettre à jour, puis attend la licence : elle s'active depuis le panel, avec la boutique, ou se colle dans le terminal.

Pour HTTPS, le domaine doit déjà pointer vers le serveur, ports 80 et 443 ouverts. Installation manuelle, nodes distants, proxy existant, sauvegardes : [docs/installation.md](docs/installation.md).

## Documentation

| Sujet | Fichier |
| --- | --- |
| Installation, licence et exploitation | [docs/installation.md](docs/installation.md) |
| Sécurité et limites connues | [docs/securite.md](docs/securite.md) |
| Données personnelles (RGPD) | [docs/rgpd.md](docs/rgpd.md) |
| API REST, temps réel et webhooks | [docs/api.md](docs/api.md) |
| Écrire une extension | [docs/extensions.md](docs/extensions.md) |

## Licence

Logiciel propriétaire : voir [LICENSE](LICENSE). Les composants tiers et leurs licences sont dans le fichier `TIERS.txt` de chaque version.
