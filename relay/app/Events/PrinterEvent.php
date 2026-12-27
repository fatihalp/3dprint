<?php

namespace App\Events;

use App\Models\Printer;
use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;
use Illuminate\Contracts\Broadcasting\ShouldRescue;
use Illuminate\Foundation\Events\Dispatchable;

/** Sent straight to Reverb. When Reverb is down the request still succeeds and phones fall back to polling. */
abstract class PrinterEvent implements ShouldBroadcastNow, ShouldRescue
{
    use Dispatchable;

    public function __construct(protected Printer $printer) {}

    public function broadcastOn(): PrivateChannel
    {
        return new PrivateChannel('printer.'.$this->printer->channelKey());
    }

    abstract public function broadcastAs(): string;

    abstract public function broadcastWith(): array;
}
