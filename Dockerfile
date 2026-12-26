# syntax=docker/dockerfile:1

# ---- Stage 1: download whitelists (build tools never reach the final image) ----
FROM alpine:3.22 AS whitelists
# hadolint ignore=DL3018
RUN apk add --no-cache curl ca-certificates jq
COPY --chmod=755 scripts/fetch-whitelists.sh /usr/local/bin/fetch-whitelists.sh
RUN /usr/local/bin/fetch-whitelists.sh /out

# ---- Stage 2: avahi2dns ----
# Built from source: the Alpine edge binary lags behind Go and golang.org/x/net
# security fixes. Cross-compiles on the build host, so no QEMU for the Go build.
FROM --platform=$BUILDPLATFORM golang:1.27.5-alpine AS avahi2dns
ARG TARGETOS TARGETARCH TARGETVARIANT
# hadolint ignore=DL3018
RUN apk add --no-cache git
WORKDIR /src
# Release 0.2.1, pinned by commit. Drop the x/net override once upstream requires >= 0.64.0.
RUN git clone --depth 1 --branch 0.2.1 https://github.com/LouisBrunner/avahi2dns . \
    && test "$(git rev-parse HEAD)" = 2b3106a70921d9264b2f9f14298c03f2867970bf \
    && go get golang.org/x/net@v0.64.0 \
    && CGO_ENABLED=0 GOOS="$TARGETOS" GOARCH="$TARGETARCH" GOARM="${TARGETVARIANT#v}" \
       go build -trimpath -ldflags="-s -w" -o /avahi2dns .

# ---- Stage 3: runtime ----
FROM haproxy:3.4-alpine

# Stays root on purpose: dbus-daemon and avahi-daemon need it, and binding ports
# 80/443 needs it on RouterOS, where the unprivileged-port sysctl cannot be set.
# haproxy.cfg drops to the haproxy user right after startup (global: user/group).
# hadolint ignore=DL3002
USER 0

# mDNS on Alpine: musl has no NSS, so nss-mdns cannot work here.
# Instead: avahi-daemon (package `avahi`, needs dbus) answers mDNS, avahi2dns exposes
# it as a plain DNS server on 127.0.0.1:5354, and the HAProxy `resolvers mdns` section
# (haproxy.cfg.template) queries that. avahi-tools provides avahi-resolve for debugging.
# See README.md. Alpine package pins go stale with every security rebuild, so they
# are intentionally not pinned.
# busybox, busybox-binsh and ssl_client are listed with --upgrade to pick up security
# fixes that are newer than the base image (CVE-2026-124747).
# hadolint ignore=DL3018
RUN apk add --no-cache --upgrade busybox busybox-binsh ssl_client \
    ca-certificates openssl curl dbus avahi avahi-tools

# acme.sh: program files live in the image, state (account, keys, DNS token) in /data/acme
ADD --checksum=sha256:86aaff8ad8b4fd1c93a3fd376d2f7a90640d904fd84ccb28fdb60bdd72a1a3a7 \
    https://github.com/acmesh-official/acme.sh/archive/refs/tags/3.1.8.tar.gz /tmp/acme.tar.gz
RUN mkdir -p /usr/local/share/acme.sh \
    && tar -xzf /tmp/acme.tar.gz -C /usr/local/share/acme.sh --strip-components=1 \
    && ln -s /usr/local/share/acme.sh/acme.sh /usr/local/bin/acme.sh \
    && rm /tmp/acme.tar.gz
ENV LE_WORKING_DIR=/usr/local/share/acme.sh LE_CONFIG_HOME=/data/acme
COPY --from=avahi2dns /avahi2dns /usr/local/bin/avahi2dns
COPY --from=whitelists /out/ /etc/haproxy/whitelists/

COPY haproxy.cfg.template /usr/local/etc/haproxy/haproxy.cfg.template
COPY spoe-engine.cnf /etc/haproxy/spoe.d/spoe-engine.cnf
COPY rules.d/ /etc/haproxy/rules.d/
COPY backends.d/ /etc/haproxy/backends.d/
COPY avahi-daemon.conf /etc/avahi/avahi-daemon.conf
COPY --chmod=755 scripts/entrypoint.sh scripts/assemble-config.sh \
    scripts/acme-issue.sh scripts/acme-deploy.sh /usr/local/bin/

# Certificates are NOT part of the image. Mount /etc/haproxy/certs read-write to persist:
#   /etc/haproxy/certs/site.pem  (server cert + key; a temporary self-signed one is
#                                 generated at start-up if missing)
#   /etc/haproxy/certs/ca.crt    (client CA for mTLS; a placeholder that accepts no
#                                 clients is generated if missing)
# Also mountable: /data (acme.sh home), /etc/haproxy/rules.d, /etc/haproxy/backends.d
# (a mount replaces the image defaults). See README.md, "Persistent data and mount points".

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
