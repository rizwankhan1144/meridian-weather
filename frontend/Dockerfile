# ---------------------------------------------------------------------------
# Meridian Weather frontend (React 19 + Vite) - multi-stage Docker build
# Stage 1 compiles the static bundle, stage 2 serves it with Nginx.
# ---------------------------------------------------------------------------
FROM node:22-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY . .
# The browser calls the API on the same origin (/api); Nginx proxies it.
ARG VITE_API_URL=/api
ENV VITE_API_URL=${VITE_API_URL}
RUN npm run build

FROM nginx:stable-alpine
LABEL org.opencontainers.image.title="meridian-frontend"
# Latest Alpine security fixes (Trivy gate)
RUN apk upgrade --no-cache
COPY nginx.conf /etc/nginx/templates/default.conf.template
COPY --from=build /app/dist /usr/share/nginx/html
# Address of the Laravel API (docker-compose service / Kubernetes Service name)
ENV BACKEND_URL=http://backend:80
EXPOSE 80
HEALTHCHECK --interval=30s --timeout=5s --retries=3 CMD wget -qO- http://localhost/healthz || exit 1
