# Extensions

Une extension réagit aux événements du panel, ajoute des routes à l'API et des widgets aux tableaux de bord.

Il y en a deux sortes :

| | Écrite dans le panel | Déposée sur la machine |
| --- | --- | --- |
| Où | *Administration → Extensions → Créer* | dossier `extensions/` |
| Exécution | isolée : ni fichiers, ni réseau, ni Node.js, seulement l'API décrite ici | dans le panel, **avec tous ses pouvoirs** |
| Permissions | imposées | informatives |

N'installez dans le dossier `extensions/` que du code relu ou de confiance.

## Fournies

Toutes sont désactivées au départ : ouvrez *Administration → Extensions*, lisez les permissions demandées, réglez, activez.

| Extension | Rôle |
| --- | --- |
| Journal des plantages | compte les plantages et peut les signaler à une adresse externe |
| Journal Discord | publie pannes, plantages et échecs dans un salon, avec mention d'un rôle si c'est grave |
| Veille automatique | arrête les serveurs que personne n'utilise |
| Annonces en jeu | fait défiler vos messages ou publicités dans le chat Minecraft |
| Garde-mémoire | redémarre un serveur dont la RAM reste saturée, en prévenant les joueurs |
| Podium | montre les serveurs les plus gourmands |

## Créer depuis le panel

L'éditeur part d'un modèle, vérifie la fiche et le code à l'enregistrement, et affiche le journal de l'extension. Le code est du JavaScript sans `import` : tout passe par `nexus`. Une extension qui tourne trop longtemps ou consomme trop de mémoire est arrêtée sans gêner le panel. Pour la partager, exportez-la, puis importez-la dans un autre panel.

Si une mise à jour demande de nouvelles permissions, l'extension s'arrête jusqu'à votre accord.

## Écrire sur la machine

```
extensions/mon-extension/
  manifest.json
  server.mjs
```

Le dossier porte l'`id` de l'extension. [`crash-journal`](../extensions/crash-journal) est un exemple complet.

### manifest.json

| Champ | Contenu |
| --- | --- |
| `id` | minuscules, chiffres et tirets |
| `name`, `description`, `author` | textes affichés |
| `version` | `1.2.3` |
| `api` | version du contrat, aujourd'hui `1` |
| `permissions` | voir plus bas |
| `events` | événements écoutés, par exemple `server.crashed` ; la liste est dans l'éditeur d'extensions du panel |
| `settings` | réglages `{ key, label, description, type, default }`, de type `text`, `secret`, `number` ou `boolean` |
| `widgets` | `{ id, title, placement }`, avec `placement` à `dashboard` ou `admin` |

| Permission | Donne accès à |
| --- | --- |
| `servers.read` | `nexus.servers.list` |
| `servers.power` | `nexus.servers.power` |
| `servers.command` | `nexus.servers.command` |
| `http.send` | `nexus.http.post` |

### server.mjs

```js
export default function activate(nexus) {
  nexus.on('server.crashed', async (event) => {
    await nexus.storage.update('total', (total) => (total ?? 0) + 1);
    nexus.log.info({ serverId: event.serverId }, 'plantage compté');
  });

  nexus.widget('total', async () => ({ items: [{ label: 'Plantages', value: (await nexus.storage.get('total')) ?? 0, tone: 'warn' }] }));

  nexus.route('GET', '/total', { permission: 'admin.servers.read' }, async () => ({ total: (await nexus.storage.get('total')) ?? 0 }));

  return () => {
    // Facultatif : appelé à l'arrêt, pour libérer minuteries et connexions.
  };
}
```

- `nexus.settings` contient les réglages, secrets déchiffrés. Les modifier recharge l'extension.
- `nexus.storage` garde du JSON en base : `get`, `set`, `delete`, et `update` pour modifier sans perte lors d'accès simultanés.
- Les routes répondent sous `/api/v1/ext/<id>/…`. La permission est obligatoire : un droit du panel, ou `authenticated`. Le gestionnaire reçoit `{ user, query, body }`.
- `user.serverIds()` et `user.requireServer(id, permission)` limitent une réponse à ce que l'appelant peut voir. À vous de vous en servir.
- `nexus.every(minutes, tâche)` répète une tâche, exécutée une seule fois même avec plusieurs services de tâches.
- `nexus.http.post(url, corps, en-têtes)` refuse les adresses privées.
- Un événement en erreur est rejoué, trois essais au plus : évitez les effets en double.
- L'extension est chargée par l'API et par le service de tâches. Partagez l'état avec `nexus.storage`, jamais dans une variable.
- Un widget renvoie `items` (`label`, `value`, `tone`), `text` ou `link` : l'interface l'affiche, l'extension n'injecte ni HTML ni script.
