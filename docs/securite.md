# Sécurité

## Ce qui est en place

**Comptes**
- Mots de passe hachés en argon2id. Verrouillage temporaire après des échecs répétés.
- Double authentification TOTP avec codes de secours à usage unique ; peut être exigée des administrateurs.
- Connexion avec Google ou Discord en OAuth avec PKCE. Une adresse e-mail identique ne relie jamais deux comptes d'office, et le second facteur du compte reste demandé.
- Clés d'accès (WebAuthn) avec vérification de l'utilisateur. Ajouter une clé, d'accès ou SSH, exige une identité confirmée depuis moins de dix minutes.
- Sessions révocables, en cookie `HttpOnly`, `SameSite=Strict`, et `Secure` en HTTPS. La base n'en garde que l'empreinte.
- Clés d'API : droits limités, expiration et filtrage par IP possibles. Une clé ne dépasse jamais les droits de son propriétaire.

**Droits**
- Chaque route vérifie ses droits côté serveur. Un serveur auquel on n'a pas accès répond 404.
- Personne ne peut accorder un droit qu'il ne possède pas.
- Les actions sensibles vont au journal d'audit, avec auteur et adresse IP.

**Panel et agent**
- Chaque requête est signée en HMAC-SHA256 : méthode, chemin, horodatage, valeur unique et empreinte du contenu. Un rejeu ou plus de 30 secondes d'écart sont refusés.
- Les envois de fichiers sont signés sans l'empreinte de leur contenu, car ils sont transmis au fil de l'eau : TLS ou un VPN en garantit l'intégrité.

**Serveurs de jeu**
- Compte non privilégié, aucune capacité Linux, `no-new-privileges`, système en lecture seule sauf `/home/container` et `/tmp`.
- Limites de RAM, CPU, processus et entrées-sorties appliquées par le noyau.
- Avec le moteur Nexus : espaces de noms séparés, appels système dangereux bloqués par seccomp, et les serveurs d'un node ne se joignent entre eux que par leurs ports publiés.
- Avec le moteur Nexus, le réseau privé est fermé aux serveurs : autres conteneurs, réseau de l'hébergeur, VPN, et la machine par ses adresses internes. Restent ouverts Internet, le DNS de la machine, la base installée avec le panel et les adresses que vous autorisez.

**Bases de données installées avec le panel**
- MariaDB n'écoute que sur `127.0.0.1`. Seuls les serveurs de jeu de la machine l'atteignent, par une règle du pare-feu limitée à ce port.
- Chaque base a son utilisateur, qui ne voit qu'elle. Le mot de passe du compte d'administration est chiffré avec les autres secrets.

**Fichiers**
- Chemins confinés au dossier du serveur, liens symboliques compris. Les archives sont contrôlées avant extraction.
- SFTP : ni terminal, ni commande, ni redirection de port. Chaque connexion est accordée par le panel, ses droits sont relus chaque minute, et un compte protégé par un second facteur n'entre qu'avec une clé SSH.

**Gestionnaire SQL**
- Le panel s'y connecte avec l'utilisateur de la base, jamais avec le compte qui administre l'hôte : MySQL lui-même interdit d'en sortir.
- Un collaborateur en lecture seule travaille dans une transaction que MySQL tient en lecture seule, en plus du contrôle des instructions.
- Durée, volume et nombre de requêtes simultanées sont bornés. Une requête abandonnée est arrêtée sur le serveur.
- Le journal garde la nature des modifications (`UPDATE`, `DROP`…) et la table, jamais le texte des requêtes.
- Si une base n'accepte qu'une adresse, l'ouvrir dans le gestionnaire autorise aussi celle du panel, pour cette base seulement.

**Sites créés dans le panel**
- Aucun script ne s'exécute dans une page : les textes sont échappés et la politique de contenu l'interdit. Le bloc HTML libre, fermé aux clients par défaut, s'exécute dans un cadre isolé, sans accès au panel.
- Les images sont reconnues à leur contenu ; le SVG est refusé.

**Reste**
- Secrets de la base (SMTP, S3, jetons, bases de données) chiffrés en AES-256-GCM avec `APP_KEY`.
- Webhooks et notifications personnalisées ne peuvent pas viser une adresse privée ; le contrôle se fait à la connexion.
- Politique de contenu stricte, origine vérifiée sur toute écriture, limite de débit par compte et par IP.

## Limites à connaître

- **Le moteur Nexus est jeune.** Il s'appuie sur les mêmes mécanismes du noyau que Docker et ses tests d'évasion passent, mais il n'a ni les années d'usage ni les audits de Docker. Pour héberger des inconnus, dédiez une machine aux nodes, ou gardez Docker si vous préférez un moteur éprouvé.
- **Le moteur tourne en root**, comme celui de Docker : créer des espaces isolés l'exige. L'agent, lui, est sans privilège et ne peut demander au moteur que des serveurs confinés, dans le dossier de données. Avec Docker, l'agent accède au socket Docker, ce qui équivaut à root sur le node.
- **Un serveur isolé n'est pas une machine virtuelle.** Une faille du noyau peut suffire à en sortir : tenez les nodes à jour.
- **Les serveurs sortent librement sur Internet.** Le moteur Nexus leur ferme le réseau privé, pas le reste : un serveur peut envoyer du trafic abusif depuis votre adresse.
- **Avec Docker, le réseau privé reste ouvert.** Un serveur y joint le réseau local du node et les autres conteneurs du même réseau.
- **Le quota disque est contrôlé périodiquement.** Un serveur qui dépasse sa limite est arrêté, mais peut la franchir brièvement. Pour une limite stricte, utilisez les quotas du système de fichiers.
- **Une extension déposée dans `extensions/` a tous les pouvoirs du panel.** Ses permissions limitent l'API fournie et informent l'administrateur ; elles n'isolent pas le code. Celles écrites dans le panel sont isolées.
- **Un mot de passe utilisé en SFTP passe par le node.** L'agent le transmet au panel sans le garder, mais une machine compromise pourrait le lire : préférez une clé SSH. Si la liaison entre le panel et l'agent n'est pas chiffrée, seules les clés sont acceptées.
- **Un site hébergé peut servir à tromper.** Ouvrez la création aux clients en connaissance de cause : *Administration → Sites et publicités* permet d'en bloquer un aussitôt.
- **Le script d'installation d'un egg est du code.** Il tourne en root dans un espace isolé et temporaire, avec accès au réseau.

## Avant d'ouvrir au public

1. HTTPS sur le panel, TLS ou VPN vers chaque agent distant.
2. Port 8443 des nodes joignable par le panel seul ; port 2022 ouvert aux utilisateurs, ou SFTP fermé avec `--sftp-port 0`.
3. Double authentification exigée des administrateurs (*Paramètres → Sécurité*).
4. Configuration du panel et base sauvegardées ailleurs, restauration essayée une fois.
5. Responsable du traitement, contact et durées de conservation renseignés : [rgpd.md](rgpd.md).
