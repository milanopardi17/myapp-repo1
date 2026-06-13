# syntax=docker/dockerfile:1

FROM node:22-bullseye-slim AS deps
WORKDIR /app
# Build-time args for Prisma (provide a valid fallback when service env isn't available)
ARG DATABASE_URL="postgresql://user:password@localhost:5432/db?schema=public"
ARG DIRECT_URL="postgresql://user:password@localhost:5432/db"
# Expose build-time args as environment variables so prisma.config.ts can read them
ENV DATABASE_URL=${DATABASE_URL}
ENV DIRECT_URL=${DIRECT_URL}
COPY package.json package-lock.json ./
COPY prisma ./prisma
RUN if [ -f package-lock.json ]; then npm ci --omit=dev; else npm install --omit=dev; fi

FROM node:22-bullseye-slim AS build
WORKDIR /app
# Build-time args for Prisma (provide a valid fallback when service env isn't available)
ARG DATABASE_URL="postgresql://user:password@localhost:5432/db?schema=public"
ARG DIRECT_URL="postgresql://user:password@localhost:5432/db"
# Expose build-time args as environment variables so prisma.config.ts can read them
ENV DATABASE_URL=${DATABASE_URL}
ENV DIRECT_URL=${DIRECT_URL}
COPY package.json package-lock.json ./
COPY prisma ./prisma
# Skip postinstall to avoid Prisma generation at build time
RUN if [ -f package-lock.json ]; then npm ci --ignore-scripts; else npm install --ignore-scripts; fi
COPY . .
# Run Prisma generate if schema is present; fallback URL prevents PrismaConfigEnvError.
RUN if [ -f ./prisma/schema.prisma ]; then \
      npx prisma generate --schema=./prisma/schema.prisma; \
    else \
      echo 'Skipping Prisma generate: prisma/schema.prisma not found'; \
    fi && npm run build

FROM node:22-bullseye-slim AS runner
WORKDIR /app
ARG DATABASE_URL="postgresql://user:password@localhost:5432/db?schema=public"
ARG DIRECT_URL="postgresql://user:password@localhost:5432/db"
# Carry build-time defaults through as image ENV defaults (can be overridden at runtime)
ENV DATABASE_URL=${DATABASE_URL}
ENV DIRECT_URL=${DIRECT_URL}
ENV NODE_ENV=production
ENV PORT=4001
RUN addgroup --system app && adduser --system --ingroup app app
## Instead of copying node_modules from a prior stage (which can fail on some builders),
## install production dependencies directly in the runner stage. This is slower but
## more reliable across different build environments.
COPY package.json package-lock.json prisma.config.ts ./
RUN if [ -f package-lock.json ]; then npm ci --omit=dev; else npm install --omit=dev; fi
COPY --from=build /app/node_modules/.prisma ./node_modules/.prisma
COPY --from=build /app/dist ./dist
COPY prisma ./prisma
COPY server ./server
COPY public ./public
RUN mkdir -p uploads && chown -R app:app /app
USER app
EXPOSE 4001
HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=3 CMD /bin/sh -c "node -e \"(async ()=>{try{const res=await fetch('http://127.0.0.1:'+ (process.env.PORT || 4001) + '/health');process.exit(res.ok?0:1)}catch(e){process.exit(1)}})()\""
CMD ["node","server/api-server.js"]
