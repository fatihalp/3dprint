<?php

namespace App\Events;

class StatusChanged extends PrinterEvent
{
    public function broadcastAs(): string
    {
        return 'status';
    }

    public function broadcastWith(): array
    {
        return $this->printer->state();
    }
}
