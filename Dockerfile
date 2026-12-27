# OpenClaw for Altare Docker Apps (always on, fixed https://<name>.go.altare.global).
# Pinned to a release so a broken "latest" never takes the bot down.
# To upgrade: change OPENCLAW_VERSION, push, and the workflow publishes a new image.
ARG OPENCLAW_VERSION=2026.12.21
FROM ghcr.io/openclaw/openclaw:${OPENCLAW_VERSION}

USER root
COPY --chmod=0755 altare-start.sh /opt/altare/altare-start.sh
ENV OPENCLAW_DATA=/data \
    OPENCLAW_STATE_DIR=/data/.openclaw \
    OPENCLAW_WORKSPACE_DIR=/data/workspace \
    OPENCLAW_GATEWAY_PORT=18789
EXPOSE 18789
# Altare keeps /data (set it as the app's "Data folder") across restarts and redeploys,
# so the WhatsApp link, memory, sessions and settings survive.
ENTRYPOINT ["tini", "-s", "--", "/opt/altare/altare-start.sh"]
