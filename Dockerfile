FROM node:20-alpine

ENV NODE_ENV=production
WORKDIR /app

# Instala apenas dependências de produção (aproveita cache de camadas).
COPY package*.json ./
RUN npm install --omit=dev --no-audit --no-fund && npm cache clean --force

COPY src ./src

# Executa como usuário sem privilégios.
USER node

# O Railway injeta PORT; 3000 é o padrão local.
EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD wget -qO- "http://127.0.0.1:${PORT:-3000}/health" > /dev/null || exit 1

CMD ["node", "src/index.js"]
