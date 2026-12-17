# ---------------------------------------------------------------------------
# Meridian Weather API (Laravel 11) - multi-stage Docker build
# Stage 1 installs PHP dependencies with Composer, stage 2 is the runtime.
# ---------------------------------------------------------------------------
FROM composer:2 AS vendor
WORKDIR /app
COPY composer.json composer.lock ./
RUN composer install --no-dev --no-scripts --no-interaction --prefer-dist --no-progress --ignore-platform-reqs
COPY . .
# The repo ships a bootstrap cache built on a dev machine (lists dev-only
# packages such as pail/sail). Remove it so Laravel rebuilds it for production.
RUN rm -f bootstrap/cache/*.php \
 && composer dump-autoload --no-dev --optimize --no-scripts

FROM php:8.4-apache
LABEL org.opencontainers.image.title="meridian-backend"

# "apt-get upgrade" pulls the latest Debian security fixes (Trivy gate);
# linux-libc-dev (kernel headers) is only needed to compile extensions, so it is removed.
RUN apt-get update \
 && apt-get upgrade -y \
 && apt-get install -y --no-install-recommends libzip-dev unzip curl \
 && docker-php-ext-install pdo_mysql zip opcache \
 && a2enmod rewrite headers \
 && rm -rf /var/lib/apt/lists/*
RUN dpkg -s linux-libc-dev >/dev/null 2>&1 && apt-get purge -y linux-libc-dev libc6-dev || true

COPY docker/apache.conf /etc/apache2/sites-available/000-default.conf
COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh

WORKDIR /var/www/html
COPY --from=vendor /app /var/www/html

# Linux permissions: only storage/ and bootstrap/cache are writable by the web user.
RUN mkdir -p storage/framework/{cache/data,sessions,views} storage/logs bootstrap/cache \
 && chown -R www-data:www-data storage bootstrap/cache \
 && chmod -R 775 storage bootstrap/cache \
 && chmod +x /usr/local/bin/entrypoint.sh

ENV APP_ENV=production \
    APP_DEBUG=false \
    LOG_CHANNEL=stderr \
    CACHE_STORE=file \
    SESSION_DRIVER=array

EXPOSE 80
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
  CMD curl -fsS http://localhost/up || exit 1

ENTRYPOINT ["entrypoint.sh"]
CMD ["apache2-foreground"]
