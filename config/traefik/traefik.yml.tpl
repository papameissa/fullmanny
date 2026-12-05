# Traefik static configuration, rendered by scripts/render.py from .env (do not edit generated/traefik.yml)
api:
  dashboard: true

log:
  level: INFO

# Common log format: parsed by CrowdSec's traefik collection
accessLog:
  filePath: /var/log/traefik/access.log
  bufferingSize: 50

entryPoints:
  web:
    address: ":80"
    http:
      redirections:
        entryPoint:
          to: websecure
          scheme: https
  websecure:
    address: ":443"
    asDefault: true
    http:
      tls: ${TLS_BLOCK}

providers:
  docker:
    # Through the read-only socket proxy, never the raw Docker socket
    endpoint: tcp://socket-proxy:2375
    exposedByDefault: false
    network: edge
  file:
    directory: /etc/traefik/dynamic
    watch: true

experimental:
  plugins:
    bouncer:
      moduleName: github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin
      version: ${CROWDSEC_PLUGIN_VERSION}
${ACME_BLOCK}
