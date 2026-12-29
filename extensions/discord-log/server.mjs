const WEBHOOK = /^https:\/\/(?:(?:canary|ptb)\.)?discord(?:app)?\.com\/api\/webhooks\/\d+\/[\w-]+$/;
const COLORS = { info: 0x7cc0ea, success: 0x6fcf97, warning: 0xf0b64a, critical: 0xf27168 };
const QUIET = ['server.started', 'server.stopped', 'server.installed'];
const EVENTS = [
  'server.crashed', 'server.install_failed', 'monitor.cpu', 'monitor.memory', 'monitor.disk', 'backup.failed', 'schedule.failed',
  'node.offline', 'node.online', 'service.down', 'service.up', 'update.available',
];

/** @param {import('../../apps/api/src/services/extensions.ts').NexusExtensionApi} nexus */
export default function activate(nexus) {
  const { webhookUrl, roleId, activity } = nexus.settings;
  if (!webhookUrl) {
    nexus.log.warn('Renseignez l’adresse du webhook dans les réglages.');
    return;
  }
  if (!WEBHOOK.test(webhookUrl)) throw new Error('L’adresse du webhook n’est pas une adresse Discord');
  const role = /^\d{15,22}$/.test(roleId) ? roleId : null;

  for (const name of [...EVENTS, ...(activity ? QUIET : [])]) {
    nexus.on(name, (event) => {
      const mention = role && event.severity === 'critical';
      return nexus.http.post(webhookUrl, {
        content: mention ? `<@&${role}>` : undefined,
        allowed_mentions: mention ? { roles: [role] } : { parse: [] },
        embeds: [{ title: event.title.slice(0, 256), description: event.body.slice(0, 2000), color: COLORS[event.severity], timestamp: new Date().toISOString() }],
      });
    });
  }
}
