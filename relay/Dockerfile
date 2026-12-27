FROM dunglas/frankenphp:php8.4

RUN install-php-extensions pcntl opcache zip
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

WORKDIR /app
COPY . .
RUN composer install --no-dev --optimize-autoloader --no-interaction
COPY Caddyfile /etc/frankenphp/Caddyfile
