# Installation et exploitation

## Installation rapide

Sur Ubuntu ou Debian :

```bash
curl -fsSL https://raw.githubusercontent.com/Vixtraa-off/nexuspanel/main/install.sh | sudo bash
```

Un menu se pilote avec les flèches et Entrée : installer le panel, un node ou les deux, tout mettre à jour, quitter Docker, changer l'adresse du panel, ou désinstaller. Le script place l'installateur dans `/opt/nexus-panel`, puis lance les commandes décrites plus bas. Si une étape échoue, son journal est dans `/var/log/nexus-install.log` ; relancez la commande avec le même choix pour reprendre.

## Avec ou sans Docker

Par défaut, rien ne passe par Docker : le panel tourne en services systemd, avec PostgreSQL, Redis et nginx du système, et le moteur Nexus isole les serveurs. Il demande Linux 5.12 et cgroup v2, donc Ubuntu 22.04, Debian 12 ou plus récent. Sur un système plus ancien, l'installation rapide se rabat sur Docker et le dit.

| | Sans Docker | Avec Docker |
| --- | --- | --- |
| Commande | `sudo ./install/native.sh panel` et `node` | `./install/panel.sh` et `sudo ./install/node.sh` |
| Configuration du panel | `/etc/nexus-panel/panel.env` | `.env` du projet |
| Copies de la base | `/var/backups/nexus` | `backups/` du projet |
| Journaux | `journalctl -u nexus-api` | `docker compose logs api` |

**Passer de Docker au moteur Nexus.** Choisissez « Quitter Docker » dans le menu, ou lancez `sudo ./install/native.sh from-docker`. Le panel s'arrête environ une minute, le temps de reprendre la base, les réglages et les fichiers. Les serveurs de jeu restent éteints ensuite : relancez-les depuis le panel. Les conteneurs et volumes Docker sont arrêtés mais conservés : supprimez-les une fois tout vérifié.

Le moteur télécharge les images depuis les registres publics, comme Docker : les eggs existants fonctionnent sans changement. Il fonctionne aussi sur un VPS qui est lui-même un conteneur (LXC non privilégié), si l'hébergeur y autorise l'imbrication, comme pour Docker. Il ne gère ni les registres privés, ni la publication de ports en IPv6.

La suite décrit l'installation à la main. Lancez les commandes depuis le dossier du projet.

## Panel

L'installation génère les secrets, télécharge la version compilée et vérifie son empreinte, applique les migrations, démarre le tout et crée le premier administrateur. Le mot de passe généré s'affiche une seule fois. Avec Docker, remplacez `sudo ./install/native.sh panel` par `./install/panel.sh` : les options sont les mêmes.

**Avec un domaine.** Le DNS doit déjà pointer vers la machine, ports 80 et 443 ouverts. Le certificat vient de Let's Encrypt et se renouvelle seul ; utiliser cette option vaut acceptation de ses conditions.

```bash
sudo ./install/native.sh panel --domain panel.exemple.fr --acme-email vous@exemple.fr
```

**Sans domaine**, sur un réseau de confiance (rien n'est chiffré) :

```bash
sudo ./install/native.sh panel --url http://192.168.1.10:8080 --bind 0.0.0.0:8080
```

**Derrière votre propre proxy.** Installez avec l'adresse publique finale :

```bash
sudo ./install/native.sh panel --url https://panel.exemple.fr
```

Dirigez ensuite le proxy vers `127.0.0.1:8080`, avec les en-têtes WebSocket, `X-Forwarded-For`, et sans limite de taille d'envoi. Si le proxy est sur une autre machine, ajoutez `--bind 0.0.0.0:8080` et indiquez son adresse dans la configuration du panel, puis relancez la commande sans option. Sans ce réglage, tous les visiteurs semblent partager la même adresse IP :

```
NEXUS_TRUSTED_PROXY=192.168.1.5
```

`APP_URL` doit correspondre exactement à l'adresse du navigateur : toute autre origine est refusée.

## Changer d'adresse

Un panel installé sur une adresse IP peut passer sur un nom de domaine, et un domaine peut en remplacer un autre. Créez d'abord l'enregistrement DNS (type A, vers l'IP de la machine) et ouvrez les ports 80 et 443. Ensuite, au choix :

- dans le panel : *Administration → Adresse du panel* (installation sans Docker) ;
- dans le menu de l'installation rapide : *Changer l'adresse du panel* ;
- à la main, depuis le dossier du projet :

```bash
sudo ./install/address.sh --domain panel.exemple.fr
```

Le certificat est obtenu pendant que l'ancienne adresse sert encore. Le panel redémarre ensuite, quelques secondes, avec sa nouvelle configuration. Si une étape échoue, l'adresse précédente est rétablie. Les serveurs de jeu ne s'arrêtent pas.

Après le changement :

- **L'ancienne adresse** renvoie vers la nouvelle. Gardez l'ancien domaine pointé vers la machine tant que des liens l'utilisent, puis retirez-le avec `sudo ./install/native.sh drop-domain --domain ancien.exemple.fr`. Avec Docker, seul le dernier ancien domaine est gardé.
- **La licence** est à activer pour la nouvelle adresse : le panel le demande à la première connexion, et reste fermé jusque-là.
- **Tout le monde se reconnecte.** Les clés d'accès, liées à l'adresse, sont à ajouter à nouveau. Un compte qui n'a que cela doit choisir un mot de passe avant.
- **Google et Discord** : ajoutez chez eux la nouvelle adresse de retour, affichée dans *Administration → Adresse du panel*.
- **Les programmes qui utilisent une clé d'API** doivent recevoir la nouvelle adresse.
- **Les nodes et l'adresse des serveurs de jeu** ne changent pas.

Pour revenir à une adresse IP, ou passer derrière votre propre proxy :

```bash
sudo ./install/address.sh --url http://203.0.113.10:8080 --bind 0.0.0.0:8080
```

Le panel n'a aucun droit sur le système : il dépose sa demande, et le service `nexus-address`, lancé en root, n'en lit qu'un domaine et un e-mail. Son journal : `journalctl -u nexus-address`. Ce service n'est installé que si root est seul à pouvoir modifier le dossier du projet.

## Licence

Une licence est obligatoire. L'installateur demande d'en accepter les conditions avant d'installer ou de mettre à jour : un refus ne modifie rien. Il attend ensuite la licence, à activer depuis le panel ou à coller dans le terminal. Le quitter avant laisse le panel installé, mais fermé.

À la première connexion, le panel demande cette licence. *Activer avec la boutique* ouvre la boutique : connectez-vous avec Discord, choisissez votre licence, et la clé s'installe toute seule. Sans licence valable, le panel ne montre que cette page. Les serveurs de jeu déjà lancés, leurs planifications et leurs sauvegardes continuent.

La clé est liée au nom de domaine ou à l'adresse IP du panel : en changer demande une nouvelle clé, voir [Changer d'adresse](#changer-dadresse). Les administrateurs sont prévenus à partir de 30 jours avant la fin. Le panel suit la licence sur la boutique chaque heure : un renouvellement s'installe tout seul, une suspension ferme le panel. Si la boutique ne répond pas, le panel continue pendant 14 jours, prévient les administrateurs à partir de 7 jours avant la fin du délai, puis se ferme. Il rouvre dès qu'elle répond : le serveur doit donc pouvoir joindre la boutique en HTTPS. Une clé peut aussi se coller à la main dans *Administration → Licence*, ou en ligne de commande :

```bash
sudo ./install/native.sh licence --key NXS1.…
```

Avec Docker : `docker compose exec api node dist/cli.js licence --key NXS1.…`. La signature est vérifiée sur place. Seule la clé est envoyée à la boutique, en HTTPS ; aucune donnée de vos clients ou de vos serveurs ne l'accompagne.

## Nodes

Un node est une machine qui exécute les serveurs. L'agent y tourne sous un compte `nexus` sans privilège. Avec Docker, remplacez `./install/native.sh node` par `./install/node.sh`.

**Sur la machine du panel.** Le node est déclaré tout seul et l'agent n'ouvre aucun port :

```bash
sudo ./install/native.sh node --local
```

Cœurs, RAM et disque sont mesurés sur la machine, et la part du système est mise de côté. La fiche du node compare ensuite ce qui est promis à ce que la machine tient vraiment. `--memory`, `--disk`, `--ports` et `--public-host` imposent d'autres valeurs (`--help` pour le détail).

**Sur une autre machine.** Créez d'abord le node dans *Administration → Nodes* et copiez son jeton. Sur la machine, lancez l'installation rapide et choisissez « Node », ou clonez ce dépôt, puis :

```bash
sudo ./install/native.sh node --cert fullchain.pem --key privkey.pem
```

- Le certificat doit être reconnu publiquement et correspondre à l'adresse saisie dans le panel. Relancez la même commande après chaque renouvellement.
- Sans certificat, les échanges sont authentifiés mais lisibles : passez par un VPN (WireGuard) et limitez l'écoute avec `--bind <ip du VPN>`.
- Le port 8443 ne doit être joignable que par le panel. Le plus sûr est de filtrer chez l'hébergeur. Les ports publiés des serveurs de jeu contournent `ufw`, avec Docker comme avec le moteur Nexus.
- Les horloges du panel et du node doivent être synchronisées (NTP) : au-delà de 30 secondes d'écart, les requêtes sont refusées.
- Ouvrez aux joueurs les ports attribués au node.

**SFTP.** L'agent ouvre le port 2022 pour les transferts de fichiers, même avec `--local` : autorisez-le dans le pare-feu. `--sftp-port` en choisit un autre, `0` ferme l'accès. Avec Docker, si le port est déjà pris, par exemple par Wings, l'accès reste fermé et l'installation le dit. Chaque utilisateur trouve ses identifiants dans *Fichiers → Accès SFTP*. Un mot de passe n'est accepté que si la liaison entre le panel et l'agent est chiffrée ou interne ; une clé SSH l'est toujours.

**Réseau privé.** Avec le moteur Nexus, un serveur de jeu ne joint ni les autres conteneurs de la machine, ni le réseau de l'hébergeur, ni un VPN. Pour lui ouvrir une base ou un service, indiquez son adresse, ou un réseau comme `10.0.0.0/24` :

```bash
sudo ./install/native.sh allow-private --address 192.168.1.20
```

L'adresse est ouverte à tous les serveurs du node, sans les interrompre. `block-private` la referme. La liste est dans `/etc/nexus/engine.env`, hors de portée du panel et de l'agent. Un bot qui appelle l'API du panel doit passer par son adresse publique.

## Mettre à jour

Avec l'installation rapide, relancez la commande et choisissez « Tout mettre à jour ». Sinon, récupérez la nouvelle version (`git pull`), puis relancez l'installation. La base est d'abord copiée, puis migrée :

```bash
sudo ./install/native.sh panel
```

Sur chaque node, avec `--local` si c'est la machine du panel :

```bash
sudo ./install/native.sh node
```

Les serveurs de jeu continuent de tourner pendant la mise à jour. Les deux versions précédentes du programme restent dans `/opt/nexus/releases`.

**Être prévenu.** *Administration → Mises à jour* compare la version installée au dépôt GitHub toutes les six heures, liste les changements et signale les nodes en retard. Les administrateurs reçoivent une notification, une par jour au plus. GitHub ne voit que l'adresse IP du panel et le numéro de version ; la vérification se désactive sur la même page. Rien ne s'installe tout seul.

## Désinstaller

Relancez l'installation rapide et choisissez ce qu'il faut retirer. Deux possibilités :

- **Garder les données** : les services disparaissent, mais la base, la configuration, `/var/lib/nexus` et `/etc/nexus` restent. Une réinstallation reprend où vous en étiez.
- **Tout effacer** : définitif. Pour le panel, la base, sa configuration et `/opt/nexus-panel` ; pour le node, les fichiers des serveurs, leurs sauvegardes locales et le jeton.

Les serveurs de jeu sont arrêtés proprement avant le retrait du node. PostgreSQL, Redis, nginx ou Docker restent installés.

## Sauvegarder et restaurer le panel

À conserver hors de la machine : la configuration du panel (sans `APP_KEY`, les secrets de la base sont illisibles) et une copie de la base :

```bash
sudo -u postgres pg_dump nexus | gzip > nexus.sql.gz
```

Pour restaurer sur une machine neuve, installez le panel, arrêtez-le, remplacez la base, remettez l'ancien `APP_KEY` dans `/etc/nexus-panel/panel.env`, puis redémarrez :

```bash
sudo systemctl stop nexus-api nexus-worker
```

```bash
sudo -u postgres dropdb nexus && sudo -u postgres createdb -O nexus nexus
```

```bash
gunzip -c nexus.sql.gz | sudo -u postgres psql nexus
```

```bash
sudo systemctl start nexus-api nexus-worker
```

Avec Docker, la copie se fait par `docker compose exec -T postgres pg_dump -U nexus nexus`, et `.env` porte la configuration.

Les fichiers des serveurs sont sur les nodes, dans `/var/lib/nexus`. Les sauvegardes locales aussi : activez S3 dans *Paramètres* pour qu'elles survivent à la perte du node.

## Régler

- **Courriels, S3, seuils d'alerte, sécurité, maintenance** : *Administration → Paramètres*. Une maintenance peut être planifiée ; elle est annoncée avant et se termine seule.
- **Bases de données** : MariaDB est installé avec le panel et le node. Pour en ajouter d'autres, voir « Bases de données et gestionnaire SQL ».
- **Clients autonomes** : donnez un quota à un compte dans *Utilisateurs*, puis cochez « Proposer en libre-service » sur les modèles concernés.
- **État des services** : *Administration → État des services* publie la page `/status`, surveille vos sites et ports, et tient les incidents et maintenances. Les annonces s'écrivent dans *Administration → Annonces*.
- **Thèmes** : chacun compose le sien dans *Compte → Apparence* ; un administrateur peut en proposer un à tous et le choisir par défaut.
- **Eggs** : l'export JSON d'un egg Pterodactyl s'importe dans *Nests et eggs*. Relisez toujours le script d'installation d'un egg que vous n'avez pas écrit.

## Bases de données et gestionnaire SQL

Le gestionnaire s'ouvre à l'adresse `/sql` du panel, par exemple `https://panel.exemple.fr/sql`. Il montre les bases des serveurs auxquels le compte a accès.

Installer le panel et le node sur la même machine, sans Docker, installe aussi MariaDB et le déclare dans *Hôtes de bases*. Il n'écoute que sur `127.0.0.1` ; les serveurs de jeu de cette machine le joignent par `10.213.0.1`, l'adresse affichée dans leur onglet *Bases*. Il reste à :

1. donner au serveur une limite de bases supérieure à zéro dans *Tous les serveurs* ;
2. créer la base dans son onglet *Bases*, puis « Ouvrir ».

Un MySQL ou MariaDB déjà utilisé sur la machine n'est jamais modifié : ajoutez-le vous-même. `--no-database` évite l'installation. Une désinstallation avec effacement des données supprime les bases créées par le panel et laisse les autres.

### Ajouter un hôte à la main

Avec Docker, ou pour une base sur une autre machine :

```bash
sudo mariadb -e "CREATE USER 'nexus'@'<adresse du panel>' IDENTIFIED BY 'un-mot-de-passe-long'; GRANT ALL PRIVILEGES ON *.* TO 'nexus'@'<adresse du panel>' WITH GRANT OPTION;"
```

Ajoutez ensuite l'hôte, son port et ce compte dans *Administration → Hôtes de bases*. Pour que des serveurs de jeu d'une autre machine s'y connectent, MariaDB doit écouter sur une adresse qu'ils joignent (`bind-address`), à indiquer comme adresse publique. Si cette adresse est privée, autorisez-la sur chaque node avec `allow-private`. Fermez alors le port 3306 au reste d'internet avec le pare-feu.

Un MySQL 8 distant qui impose `caching_sha2_password` est refusé, car le mot de passe passerait sur le réseau sans protection suffisante : préférez MariaDB, ou un MySQL sur la machine du panel.

## Performances

**Sur le node**, l'installation sans Docker règle ce qui compte pour des jeux : tampons réseau UDP agrandis, swap utilisé en dernier recours, jeux prioritaires sur les sauvegardes. Les valeurs sont dans `/etc/sysctl.d/60-nexus.conf` ; retirez une ligne pour garder la vôtre. *Administration → Nodes* prévient si l'hébergeur reprend du temps de processeur ou si celui-ci est en économie d'énergie.

**Sur chaque serveur**, l'onglet *Démarrage* contient une carte *Performances* :

- **Java** : options du ramasse-miettes ajoutées au lancement, sans changer la commande. Rien n'est ajouté si elle choisit déjà un ramasse-miettes. « RAM réservée » prend toute la RAM au démarrage.
- **Minecraft** : réglages de `server.properties`, Spigot et Paper qui coûtent cher, à alléger un par un. Ceux que les joueurs remarquent sont signalés et décochés.
- **Limites** : le panel mesure le temps pendant lequel un serveur est freiné par sa limite CPU, que la moyenne ne montre pas, et prévient quand cela dure.

*Nests et eggs → Catalogue* ajoute Purpur, Fabric, Velocity, FiveM et RedM à un panel déjà installé. FiveM et RedM demandent une clé de licence, à créer sur [portal.cfx.re](https://portal.cfx.re) ; elle se remplit dans l'onglet *Démarrage*.

## Connexion et inscription

*Administration → Connexion* active ou coupe chaque moyen d'entrer : mot de passe, clé d'accès, Google, Discord, et l'inscription libre, avec vérification de l'adresse, domaines acceptés et quota offert.

Google et Discord demandent un identifiant client à votre nom. L'adresse de retour à y déclarer est affichée, prête à copier, sur la même page :

- **Google** : [console.cloud.google.com](https://console.cloud.google.com/apis/credentials), « Créer des identifiants », « ID client OAuth », type « Application Web ».
- **Discord** : [discord.com/developers](https://discord.com/developers/applications), « New Application », puis « OAuth2 », où se trouvent l'identifiant, le secret et « Redirects ».

Les clés d'accès demandent un panel en HTTPS avec un nom de domaine.

## Sites et publicités

*Mes sites* crée des pages sans code, publiées sous `/s/<nom>`. Les clients n'y ont accès que si vous l'ouvrez dans *Administration → Sites et publicités*, où se gèrent aussi vos publicités : tableau de bord des clients, sites des clients, ou les deux.

**Sur son propre domaine.** Faites pointer le domaine vers le panel, ports 80 et 443 ouverts. Préparez le certificat, qui vient de Let's Encrypt et vaut acceptation de ses conditions :

```bash
sudo ./install/domain.sh exemple.fr
```

Reliez ensuite le domaine dans *Mes sites → Adresse*, avec l'enregistrement TXT demandé. `--remove` arrête de le servir. Derrière votre propre proxy, transmettez le domaine au panel en gardant l'en-tête `Host`.

## Dépanner

| Symptôme | À vérifier |
| --- | --- |
| Le panel ne répond pas | `systemctl status nexus-api`, puis `journalctl -u nexus-api` |
| « Origine de la requête refusée » | `APP_URL` diffère de l'adresse du navigateur |
| Node hors ligne | `journalctl -u nexus-agent -u nexus-engine` sur le node, puis *Tester la connexion* |
| « Le node refuse la signature » | jeton différent ou horloges désynchronisées |
| Paper s'arrête aussitôt | la variable « Accepter le CLUF Minecraft » doit passer à `true`, après lecture |
| FiveM ou RedM s'arrête aussitôt | la clé de licence Cfx.re manque ou est refusée, voir la console |
| Un serveur ne joint plus sa base ou un service interne | le réseau privé lui est fermé : `sudo ./install/native.sh allow-private --address <ip>` sur le node |
| SFTP refusé avec le bon mot de passe | second facteur actif, ou liaison entre panel et agent non chiffrée : utilisez une clé SSH |
| Google ou Discord renvoie une erreur d'adresse | l'adresse de retour déclarée chez eux doit être exactement celle affichée dans *Connexion* |
| Compte administrateur perdu | `sudo ./install/native.sh admin --admin-email … --admin-name …`, ou avec Docker `docker compose exec api node dist/cli.js create-admin --email … --username …` |
