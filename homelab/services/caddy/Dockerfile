# Build Caddy with plugins
# - Cloudflare DNS-01 ACME validation
# - Fetch Cloudflare IP ranges for trusted proxies
# - CrowdSec HTTP bouncer and AppSec handler to block malicious traffic
# Plugins are pinned like images: bump a version on purpose, then rebuild.
# Check what a running build has with: docker exec caddy caddy list-modules --versions

ARG CADDY_VERSION=2.11.9

FROM caddy:${CADDY_VERSION}-builder AS builder

RUN xcaddy build \
    --with github.com/caddy-dns/cloudflare@v0.2.4 \
    --with github.com/WeidiDeng/caddy-cloudflare-ip@v0.0.0-20231130002422-f53b62aa13cb \
    --with github.com/hslatman/caddy-crowdsec-bouncer/http@v0.15.1

FROM caddy:${CADDY_VERSION}

COPY --from=builder /usr/bin/caddy /usr/bin/caddy