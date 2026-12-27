<?php

namespace App\Events;

/** Carries the version only. The picture itself is too large for a socket message and is fetched over HTTPS. */
class FrameReady extends PrinterEvent
{
    public function broadcastAs(): string
    {
        return 'frame';
    }

    public function broadcastWith(): array
    {
        return ['frame' => $this->printer->frame_version];
    }
}
