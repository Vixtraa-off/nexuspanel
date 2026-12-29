const MINUTE = 60_000;
const WEEK = 7 * 1440 * MINUTE;
const COOLDOWN = 60 * MINUTE;

/** @param {import('../../apps/api/src/services/extensions.ts').NexusExtensionApi} nexus */
export default function activate(nexus) {
  const tag = nexus.settings.tag.trim().toLowerCase();
  const ceiling = Math.min(100, Math.max(50, nexus.settings.percent));
  const patience = Math.max(2, nexus.settings.minutes) * MINUTE;
  const warning = nexus.settings.warning.trim();

  nexus.every(1, async () => {
    const now = Date.now();
    const before = (await nexus.storage.get('watch')) ?? {};
    const watch = {};
    for (const server of await nexus.servers.list()) {
      if (server.state !== 'running' || server.suspended || !server.stats || server.limits.memoryMb === 0) continue;
      if (tag && !server.description.toLowerCase().includes(tag)) continue;
      const last = before[server.id];
      if (last?.restartedAt > now - COOLDOWN) {
        watch[server.id] = last;
        continue;
      }
      const used = (server.stats.memoryBytes / (server.limits.memoryMb * 1024 * 1024)) * 100;
      if (used < ceiling) continue;
      const entry = { since: last?.since ?? now, warned: last?.warned ?? false };
      watch[server.id] = entry;
      try {
        if (warning && !entry.warned && now - entry.since >= patience - MINUTE) {
          entry.warned = true;
          await nexus.servers.command(server.id, warning);
        } else if (now - entry.since >= patience) {
          watch[server.id] = { restartedAt: now };
          await nexus.servers.power(server.id, 'restart');
          nexus.log.info(`${server.name} redémarré : ${Math.round(used)} % de RAM`);
          await nexus.storage.update('history', (history) => [{ name: server.name, at: now }, ...(history ?? [])].slice(0, 200));
        }
      } catch (error) {
        nexus.log.warn({ err: error }, `${server.name} n’a pas pu être traité`);
      }
    }
    await nexus.storage.set('watch', watch);
  });

  nexus.widget('restarts', async () => {
    const history = ((await nexus.storage.get('history')) ?? []).filter((entry) => entry.at > Date.now() - WEEK);
    if (history.length === 0) return { text: 'Aucun redémarrage nécessaire depuis 7 jours.' };
    return {
      items: [...Map.groupBy(history, (entry) => entry.name)]
        .sort(([, a], [, b]) => b.length - a.length)
        .slice(0, 5)
        .map(([name, list]) => ({ label: name, value: list.length, tone: list.length > 3 ? 'bad' : 'warn' })),
      text: 'Redémarrages sur 7 jours. Un serveur qui revient souvent manque de RAM.',
    };
  });
}
