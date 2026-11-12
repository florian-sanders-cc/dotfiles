# Supply a reviewed Node 24+ Debian bookworm image BY DIGEST. No floating
# default and no guessed MCR alpha tag. See README.md for explicit preparation.
ARG BASE_IMAGE
FROM ${BASE_IMAGE}
ARG BASE_IMAGE
RUN node -e 'if (!/@sha256:[a-f0-9]{64}$/.test(process.argv[1])) throw Error("BASE_IMAGE must be pinned by digest")' "$BASE_IMAGE"

ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright \
    PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 \
    HOME=/tmp/pw-home
COPY playwright-core /opt/playwright-core
COPY server-entry.cjs /opt/server-entry.cjs
# cli.js and browsers.json are copied from the Nix CLI's locked dependency;
# no npm install, npx, latest package or independently selected PW version.
RUN node /opt/playwright-core/cli.js install --with-deps chromium firefox webkit \
    && apt-get update && apt-get install -y --no-install-recommends libnss3-tools \
    && rm -rf /var/lib/apt/lists/* \
    && chmod -R a+rX /ms-playwright /opt/playwright-core
ARG PLAYWRIGHT_VERSION
ARG BROWSERS_SHA256
RUN test "$(node -p 'require("/opt/playwright-core/package.json").version')" = "$PLAYWRIGHT_VERSION" \
    && echo "$BROWSERS_SHA256  /opt/playwright-core/browsers.json" | sha256sum --check --status
LABEL org.local.pw-server.playwright-version=$PLAYWRIGHT_VERSION \
      org.local.pw-server.browsers-sha256=$BROWSERS_SHA256
ENTRYPOINT ["node", "/opt/server-entry.cjs"]
