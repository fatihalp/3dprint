# 3D Print Relay

Passes the printer's status and camera from the Mac app to phones, so neither side needs a fixed IP address or an open port. Laravel with [Reverb](https://reverb.laravel.com); the only data kept is one row and the latest picture per printer.

## Install with Docker

Needs a server with a domain that points to it, and ports 80 and 443. HTTPS certificates are created automatically.

```bash
cp .env.example .env
docker compose build
docker compose run --rm --no-deps app php artisan key:generate --show   # put it in .env as APP_KEY
docker compose up -d
```

Also fill in `RELAY_DOMAIN`, `RELAY_SETUP_KEY`, `REVERB_APP_KEY` and `REVERB_APP_SECRET` in `.env` before the last step (`openssl rand -hex 16` gives a good value).

## Install without Docker

PHP 8.3 or later on any Laravel host:

```bash
composer install --no-dev
cp .env.example .env && php artisan key:generate   # then fill in .env
touch database/database.sqlite && php artisan migrate --force
php artisan reverb:start                           # keep running with a process manager
```

Point the web server at `public/` and forward `/app` to Reverb with WebSocket upgrade headers, for example in nginx:

```nginx
location /app {
    proxy_pass http://127.0.0.1:8080;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "Upgrade";
}
```

## Try it on the local network

In `.env` set `APP_ENV=local` and `RELAY_SOCKET_URL=ws://<Mac's IP>:8080`, `REVERB_SERVER_HOST=0.0.0.0`, then run `php artisan serve --host 0.0.0.0` and `php artisan reverb:start`. In the Mac app enter `http://<Mac's IP>:8000`.

## How it works

| Who | Request | Purpose |
| --- | --- | --- |
| Mac | `POST /api/printers` | Registers with `RELAY_SETUP_KEY`, gets an agent token and a viewer token |
| Mac | `POST /api/agent/status` | Every 3 seconds. The answer says whether a phone is watching |
| Mac | `POST /api/agent/frame` | A JPEG, sent only while a phone is watching |
| Mac | `POST /api/agent/pairing`, `DELETE /api/agent` | New code for phones, or remove the printer |
| Phone | `POST /api/viewer/watch` | Every 10 seconds: full state, and "I am watching" for the next 20 seconds |
| Phone | `GET /api/viewer/frame` | The latest picture |
| Phone | Reverb, private channel | `status` and `frame` events the moment something changes |

Pictures are fetched over HTTPS and only announced over the socket. When the socket is down the phone keeps working with regular requests. Phones can only read; tokens are stored as hashes.

## Tests

```bash
php artisan test
```
