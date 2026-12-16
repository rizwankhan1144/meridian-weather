#!/bin/sh
set -e
cd /var/www/html

# Laravel reads its settings from environment variables (injected by
# docker-compose or a Kubernetes Secret). An empty .env keeps artisan happy.
[ -f .env ] || touch .env

if [ -z "$APP_KEY" ] || [ -z "$JWT_SECRET" ]; then
  echo "ERROR: APP_KEY and JWT_SECRET must be set" >&2
  exit 1
fi

# Wait for MySQL to accept connections (max ~2 minutes)
if [ -n "$DB_HOST" ]; then
  echo "Waiting for MySQL at $DB_HOST:${DB_PORT:-3306}..."
  i=0
  until php -r 'try { new PDO("mysql:host=".getenv("DB_HOST").";port=".(getenv("DB_PORT") ?: 3306).";dbname=".getenv("DB_DATABASE"), getenv("DB_USERNAME"), getenv("DB_PASSWORD"), [PDO::ATTR_TIMEOUT => 3]); exit(0); } catch (Throwable $e) { exit(1); }'; do
    i=$((i+1)); [ $i -ge 60 ] && { echo "MySQL not reachable" >&2; exit 1; }
    sleep 2
  done
  echo "MySQL is up."
fi

if [ "${RUN_MIGRATIONS:-true}" = "true" ]; then
  php artisan migrate --force --no-interaction
fi

php artisan package:discover --ansi >/dev/null
php artisan config:cache
php artisan route:cache
php artisan view:cache || true
chown -R www-data:www-data storage bootstrap/cache

exec "$@"
