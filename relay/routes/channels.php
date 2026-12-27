<?php

use App\Models\Printer;
use Illuminate\Support\Facades\Broadcast;

Broadcast::channel(
    'printer.{key}',
    fn (Printer $printer, string $key) => hash_equals($printer->channelKey(), $key),
    ['guards' => ['viewer']],
);
