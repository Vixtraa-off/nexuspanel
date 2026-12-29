# API

La référence complète est générée depuis le code : `https://<panel>/api/docs`, ou `/api/docs/json` au format OpenAPI.

## Authentification

Créez une clé dans *Compte → Clés d'API*. Elle ne s'affiche qu'une fois.

```bash
curl -H "Authorization: Bearer nxs_…" https://panel.exemple.fr/api/v1/servers
```

Une clé agit au nom de son propriétaire, dans la limite des droits cochés.

## Conventions

- Corps et réponses en JSON, dates en ISO 8601 UTC, tailles en Mo dans les limites et en octets dans les mesures.
- Listes paginées : `?page=1&pageSize=25`.
- Débit : 600 requêtes par minute et par clé, réglable. Au-delà, code 429 avec l'en-tête `Retry-After`.
- Erreurs :

```json
{ "error": { "code": "validation", "message": "name : requis", "details": [], "requestId": "req-1" } }
```

| Statut | Sens |
| --- | --- |
| 400 | requête invalide, détail par champ |
| 401 / 403 | non authentifié / droit manquant |
| 404 | inconnu, ou serveur auquel vous n'avez pas accès |
| 409 | conflit avec l'état actuel |
| 503 | node injoignable ou maintenance |

## Exemples

Redémarrer un serveur :

```bash
curl -X POST -H "Authorization: Bearer nxs_…" -H "Content-Type: application/json" -d '{"action":"restart"}' https://panel.exemple.fr/api/v1/servers/<id>/power
```

Régler plusieurs serveurs d'un node d'un coup, comme la Régie (`0` : sans limite) :

```bash
curl -X POST -H "Authorization: Bearer nxs_…" -H "Content-Type: application/json" -d '{"levels":[{"serverId":"<id>","memoryMb":4096,"cpuPercent":200,"running":true}]}' https://panel.exemple.fr/api/v1/admin/nodes/<id>/mix
```

Réponse 200 : appliqué. Réponse 202 : des serveurs doivent d'abord s'arrêter ; suivez `job` dans `GET /admin/nodes/<id>/mixer`, `null` une fois terminé. Si un réglage est impossible, rien n'est modifié et la réponse est 409.

Un programme qui réserve sa RAM au démarrage, comme Java, refuse une baisse à chaud : ajoutez `"restart":true` pour le redémarrer avec la nouvelle limite.

Lancer une scène chaque vendredi à 18 h (`{"schedule":null}` retire la programmation) :

```bash
curl -X PUT -H "Authorization: Bearer nxs_…" -H "Content-Type: application/json" -d '{"schedule":{"cron":"0 18 * * 5","timezone":"Europe/Paris","restart":true}}' https://panel.exemple.fr/api/v1/admin/scenes/<id>/schedule
```

### Relier un outil de facturation

Donnez votre propre référence au client et au serveur avec `externalId` : vous les retrouvez ensuite sans stocker nos identifiants. Sans `nodeId`, le panel place le serveur sur le node le plus disponible, au besoin dans une zone avec `location`.

| Étape | Requête |
| --- | --- |
| Créer le client | `POST /admin/users` avec `externalId`, et `quota` s'il crée ses serveurs lui-même |
| Livrer le serveur | `POST /admin/servers` avec `ownerId`, `eggId`, `limits`, `featureLimits` et `externalId` |
| Retrouver un serveur | `GET /admin/servers?externalId=…` |
| Suspendre ou rétablir, 200 au plus | `POST /admin/servers/bulk` avec `ids`, `suspended` et `reason` |
| Résilier | `DELETE /admin/servers/<id>` |

Une action groupée répond toujours 200, avec le résultat de chaque serveur :

```json
{ "results": [{ "id": "…", "ok": true }, { "id": "…", "ok": false, "error": "Serveur introuvable" }] }
```

### Fichiers en nombre

Pour de gros transferts, préférez SFTP : `GET /servers/<id>/sftp` donne l'hôte, le port, l'identifiant et l'empreinte à vérifier.

### Bases de données

Le gestionnaire SQL passe par l'API. `GET /databases` liste les bases accessibles, puis :

```bash
curl -X POST -H "Authorization: Bearer nxs_…" -H "Content-Type: application/json" -d '{"sql":"SELECT COUNT(*) FROM joueurs"}' https://panel.exemple.fr/api/v1/databases/<id>/query
```

`GET /databases/<id>/export` rend une sauvegarde `.sql` ; `POST /databases/<id>/import` en exécute une, en corps brut `application/octet-stream` (`?gzip=true` pour un `.sql.gz`). Une requête en erreur répond 200, avec le message et sa ligne dans `error`. Un résultat s'arrête à 1000 lignes, une exécution à une minute.

### Performances

| Étape | Requête |
| --- | --- |
| Lire les conseils et les réglages proposés | `GET /servers/<id>/performance` |
| Changer les réglages Java | `PATCH /servers/<id>/performance` avec `mode` : `auto`, `max` ou `off` |
| Alléger des réglages du jeu | `POST /servers/<id>/performance/settings` avec `ids`, pris dans `settings` |
| Ajouter des eggs du catalogue | `POST /admin/eggs/catalogue` avec `names` |

Tout s'applique au prochain démarrage.

### État des services

Si la page est publiée, `GET /status` la renvoie en JSON et `GET /status/feed` au format Atom, sans authentification.

### Console

Suivre la console, en Node.js :

```js
import WebSocket from 'ws';

const socket = new WebSocket('wss://panel.exemple.fr/api/v1/servers/<id>/console', {
  headers: { authorization: 'Bearer nxs_…' },
});
socket.on('message', (data) => {
  const message = JSON.parse(data);
  if (message.type === 'history' || message.type === 'lines') process.stdout.write(`${message.lines.join('\n')}\n`);
});
socket.on('open', () => socket.send(JSON.stringify({ type: 'command', command: 'list' })));
```

## Webhooks

*Administration → Webhooks* envoie un `POST` JSON à chaque événement choisi, avec six essais espacés en cas d'échec :

```json
{
  "event": "server.crashed",
  "label": "Serveur planté",
  "severity": "critical",
  "title": "…",
  "body": "…",
  "serverId": "…",
  "nodeId": null,
  "url": "https://panel.exemple.fr/servers/…",
  "sentAt": "2026-01-01T12:00:00.000Z"
}
```

Vérifiez la signature sur le corps **brut**, avec le secret affiché à la création :

```js
import { createHmac, timingSafeEqual } from 'node:crypto';

function isAuthentic(rawBody, header, secret) {
  const expected = Buffer.from(`sha256=${createHmac('sha256', secret).update(rawBody).digest('hex')}`);
  const received = Buffer.from(header ?? '');
  return expected.length === received.length && timingSafeEqual(expected, received);
}
```

L'en-tête est `x-nexus-signature-256`. Répondez en 2xx en moins de 10 secondes. L'adresse doit être publique.
