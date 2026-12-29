const MINUTE = 60_000;
const DAY = 1440 * MINUTE;

/** @param {import('../../apps/api/src/services/extensions.ts').NexusExtensionApi} nexus */
export default function activate(nexus) {
  const tag = nexus.settings.tag.trim().toLowerCase();
  const patience = Math.max(15, nexus.settings.idleMinutes) * MINUTE;
  const { cpuPercent, trafficKb } = nexus.settings;

  nexus.every(5, async () => {
    const now = Date.now();
    const before = (await nexus.storage.get('watch')) ?? {};
    const watch = {};
    const asleep = [];
    for (const server of await nexus.servers.list()) {
      if (server.state !== 'running' || server.suspended || !server.stats) continue;
      if (tag && !server.description.toLowerCase().includes(tag)) continue;
      const { rxBytes, cpuPercent: cpu, uptimeMs } = server.stats;
      const last = before[server.id];
      const minutes = last ? Math.max(1, (now - last.at) / MINUTE) : 0;
      // Le compteur repart de zéro à chaque démarrage : une mesure plus basse n'est pas du trafic négatif.
      const received = last && rxBytes >= last.rx ? (rxBytes - last.rx) / 1024 / minutes : Infinity;
      const idle = cpu < cpuPercent && received < trafficKb;
      const since = idle ? (last?.since ?? now) : null;
      if (since && now - since >= patience && uptimeMs >= patience) asleep.push(server);
      else watch[server.id] = { at: now, rx: rxBytes, since };
    }
    await nexus.storage.set('watch', watch);
    for (const server of asleep) {
      try {
        await nexus.servers.power(server.id, 'stop');
        nexus.log.info(`${server.name} mis en veille`);
        await nexus.storage.update('history', (history) => [{ name: server.name, at: now }, ...(history ?? [])].slice(0, 200));
      } catch (error) {
        nexus.log.warn({ err: error }, `${server.name} n’a pas pu être mis en veille`);
      }
    }
  });

  nexus.widget('asleep', async () => {
    const history = ((await nexus.storage.get('history')) ?? []).filter((entry) => entry.at > Date.now() - DAY);
    const waiting = Object.values((await nexus.storage.get('watch')) ?? {}).filter((entry) => entry.since).length;
    return {
      items: [
        { label: 'Mis en veille depuis 24 h', value: history.length, tone: history.length > 0 ? 'ok' : 'neutral' },
        { label: 'Inactifs en ce moment', value: waiting },
      ],
      text: history.length > 0 ? `Dernier : ${history[0].name}` : null,
    };
  });
}
