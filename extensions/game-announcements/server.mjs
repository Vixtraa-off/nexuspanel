/** @param {import('../../apps/api/src/services/extensions.ts').NexusExtensionApi} nexus */
export default function activate(nexus) {
  const messages = nexus.settings.messages.split('|').map((message) => message.replace(/\s+/g, ' ').trim()).filter(Boolean);
  const tag = nexus.settings.tag.trim().toLowerCase();
  const { command } = nexus.settings;
  if (messages.length === 0) {
    nexus.log.warn('Écrivez au moins un message dans les réglages.');
    return;
  }
  if (!command.includes('{message}')) throw new Error('La commande doit contenir {message}');

  nexus.every(Math.min(1440, Math.max(1, Math.round(nexus.settings.minutes))), async () => {
    const turn = await nexus.storage.update('turn', (current) => ((current ?? -1) + 1) % messages.length);
    const servers = (await nexus.servers.list()).filter((server) => server.state === 'running' && !server.suspended && server.egg.icon === 'pickaxe' && (!tag || server.description.toLowerCase().includes(tag)));
    const results = await Promise.allSettled(servers.map((server) => nexus.servers.command(server.id, command.replace('{message}', () => messages[turn]))));
    const failed = results.filter((result) => result.status === 'rejected').length;
    if (failed > 0) nexus.log.warn(`${failed} serveur(s) n’ont pas reçu l’annonce`);
  });
}
