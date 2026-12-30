# Trois images : api (API, service de tâches et migrations), web (interface et proxy), agent (node).
# Elles reprennent la version compilée que « install/release.sh » a dépliée dans build/.
FROM node:22-alpine AS api
ENV NODE_ENV=production EXTENSIONS_DIR=/extensions
WORKDIR /app
COPY build/api ./
USER node
EXPOSE 3000
CMD ["node", "dist/main.js"]

FROM nginxinc/nginx-unprivileged:stable-alpine AS web
ENV NEXUS_TRUSTED_PROXY=127.0.0.1 NEXUS_PANEL_URL=http://127.0.0.1:8080
COPY docker/nginx.conf /etc/nginx/templates/default.conf.template
COPY docker/redirect.conf /etc/nginx/templates/redirect.conf.template
COPY docker/headers.conf /etc/nginx/headers.conf
COPY build/web /usr/share/nginx/html
EXPOSE 8080

FROM node:22-alpine AS agent
# Le dépôt Alpine par défaut est parfois injoignable depuis un VPS : d'autres miroirs prennent le relais.
RUN set -- coreutils gzip tar unzip; \
  apk add --no-cache "$@" && exit 0; \
  release="v$(cut -d. -f1,2 /etc/alpine-release)"; \
  for mirror in mirrors.edge.kernel.org mirror.leaseweb.com uk.alpinelinux.org; do \
    echo "Nouvel essai avec $mirror"; \
    apk add --no-cache --repositories-file /dev/null --repository "https://$mirror/alpine/$release/main" "$@" && exit 0; \
  done; \
  exit 1
ENV NODE_ENV=production
WORKDIR /app
COPY build/agent ./
USER node
EXPOSE 8443 2022
HEALTHCHECK --interval=15s --timeout=3s --start-period=10s \
  CMD node -e "require('net').connect(process.env.NEXUS_AGENT_PORT||8443).on('connect',()=>process.exit(0)).on('error',()=>process.exit(1))"
CMD ["node", "dist/main.js"]
