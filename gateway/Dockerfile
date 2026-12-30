FROM node:22-bookworm-slim AS web
WORKDIR /src
COPY web/package*.json ./
RUN npm ci --no-audit --no-fund
COPY web/ .
RUN npm run build

FROM node:22-bookworm-slim AS server
WORKDIR /src
COPY gateway/package*.json ./
RUN npm ci --no-audit --no-fund
COPY gateway/ .
RUN npm run build && npm prune --omit=dev --no-audit --no-fund

FROM node:22-bookworm-slim
ENV NODE_ENV=production
WORKDIR /app/gateway
COPY --from=server /src/node_modules ./node_modules
COPY --from=server /src/dist ./dist
COPY --from=web /src/dist /app/web/dist
USER node
EXPOSE 8080
CMD ["node","dist/main.js"]
