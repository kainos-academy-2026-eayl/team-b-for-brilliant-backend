FROM node:22-bookworm-slim

# Unpinned on purpose: the base image tracks Debian security updates, so exact apt versions would break builds.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates openssl curl \
    && apt-get install -y --only-upgrade --no-install-recommends \
    util-linux mount libmount1 libsmartcols1 bsdutils libblkid1 libuuid1 zlib1g libzstd1 \
    libpam0g libpam-modules libpam-modules-bin libpam-runtime \
    libc6 libc-bin \
    passwd login \
    && rm -rf /var/lib/apt/lists/*

RUN npm install --global --no-audit --no-fund npm@11.21.3

WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci

COPY dist ./dist
COPY prisma.config.ts ./
COPY prisma ./prisma
COPY public ./public
# Prisma's optional peer dependency can retain TypeScript, but dist is already built.
# npm is only needed to install dependencies; removing it drops its bundled packages (e.g. tar).
RUN npm prune --omit=dev \
    && rm -f node_modules/@typescript/typescript-*/lib/tsc \
    && rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx

ENV NODE_ENV=production
ENV PORT=3000

EXPOSE 3000

CMD ["node", "dist/index.js"]
