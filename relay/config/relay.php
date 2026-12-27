<?php

return [

    // The Mac app needs this key once, to register its printer. Nobody else can use the relay.
    'setup_key' => env('RELAY_SETUP_KEY'),

    // Where phones reach Reverb. Empty: the same address as the API (a proxy forwards /app to Reverb).
    'socket_url' => env('RELAY_SOCKET_URL'),

];
