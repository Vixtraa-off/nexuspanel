const DAY = 86_400_000;
const MAX_ENTRIES = 2000;

/** @param {import('../../apps/api/src/services/extensions.ts').NexusExtensionApi} nexus */
export default function activate(nexus) {
  const period = Math.max(1, nexus.settings.days) * DAY;

  const recent = async (user) => {
    const allowed = new Set(await user.serverIds());
    const entries = (await nexus.storage.get('crashes')) ?? [];
    return entries.filter((entry) => entry.at > Date.now() - period && allowed.has(entry.serverId));
  };

  nexus.on('server.crashed', async (event) => {
    await nexus.storage.update('crashes', (entries) => [...(entries ?? []), { serverId: event.serverId, at: Date.now() }].slice(-MAX_ENTRIES));
    const { reportUrl, reportToken } = nexus.settings;
    if (!reportUrl) return;
    try {
      await nexus.http.post(reportUrl, { title: event.title, serverId: event.serverId }, reportToken ? { authorization: `Bearer ${reportToken}` } : {});
    } catch (error) {
      nexus.log.warn({ err: error }, 'signalement impossible');
    }
  });

  nexus.widget('crashes', async ({ user }) => {
    const crashes = await recent(user);
    if (crashes.length === 0) return { text: `Aucun plantage sur ${nexus.settings.days} jours.` };
    const names = new Map((await nexus.servers.list()).map((server) => [server.id, server.name]));
    return {
      items: [...Map.groupBy(crashes, (entry) => entry.serverId)]
        .filter(([id]) => names.has(id))
        .sort(([, a], [, b]) => b.length - a.length)
        .slice(0, 5)
        .map(([id, list]) => ({ label: names.get(id), value: list.length, tone: list.length > 3 ? 'bad' : 'warn' })),
    };
  });

  nexus.route('GET', '/crashes', { permission: 'authenticated' }, ({ user }) => recent(user));
}
