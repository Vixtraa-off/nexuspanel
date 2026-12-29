const gigabytes = (value) => `${(value / 1024 ** 3).toLocaleString('fr-FR', { maximumFractionDigits: 1 })} Go`;

/** @param {import('../../apps/api/src/services/extensions.ts').NexusExtensionApi} nexus */
export default function activate(nexus) {
  const places = Math.min(10, Math.max(1, nexus.settings.places));
  const top = (servers, read) => servers.filter((server) => server.state === 'running' && server.stats).sort((a, b) => read(b.stats) - read(a.stats)).slice(0, places);
  const all = { label: 'Tous les serveurs', to: '/admin/servers' };

  nexus.widget('cpu', async () => {
    const leaders = top(await nexus.servers.list(), (stats) => stats.cpuPercent);
    if (leaders.length === 0) return { text: 'Aucun serveur en marche.', link: all };
    return {
      items: leaders.map(({ name, stats, limits }) => ({ label: name, value: `${Math.round(stats.cpuPercent)} %`, tone: limits.cpuPercent > 0 && stats.cpuPercent > limits.cpuPercent * 0.9 ? 'warn' : 'neutral' })),
      link: all,
    };
  });

  nexus.widget('memory', async () => {
    const servers = await nexus.servers.list();
    const promised = servers.filter((server) => server.state === 'offline').reduce((sum, server) => sum + server.limits.memoryMb, 0) * 1024 * 1024;
    return {
      items: top(servers, (stats) => stats.memoryBytes).map(({ name, stats, limits }) => ({
        label: name,
        value: gigabytes(stats.memoryBytes),
        tone: limits.memoryMb > 0 && stats.memoryBytes > limits.memoryMb * 1024 * 1024 * 0.95 ? 'warn' : 'neutral',
      })),
      text: `${gigabytes(promised)} réservés à des serveurs éteints.`,
      link: all,
    };
  });
}
