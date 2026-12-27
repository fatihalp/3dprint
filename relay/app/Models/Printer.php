<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Concerns\HasUlids;
use Illuminate\Foundation\Auth\User as Authenticatable;
use Illuminate\Support\Facades\File;
use Illuminate\Support\Str;

/**
 * One printer, published by one Mac (the agent) and followed by phones (the viewers).
 * Only hashes of the two tokens are stored.
 */
class Printer extends Authenticatable
{
    use HasUlids;

    private const ONLINE_SECONDS = 20;

    private const WATCH_SECONDS = 20;

    protected $guarded = [];

    protected $hidden = ['agent_token', 'viewer_token'];

    protected function casts(): array
    {
        return [
            'status' => 'array',
            'seen_at' => 'datetime',
            'watched_until' => 'datetime',
            'frame_version' => 'integer',
        ];
    }

    public static function newToken(): string
    {
        return Str::random(48);
    }

    public static function findByToken(string $column, ?string $token): ?self
    {
        return $token ? self::firstWhere($column, hash('sha256', $token)) : null;
    }

    public function isOnline(): bool
    {
        return $this->seen_at?->gt(now()->subSeconds(self::ONLINE_SECONDS)) ?? false;
    }

    public function isWatched(): bool
    {
        return $this->watched_until?->isFuture() ?? false;
    }

    public function markWatched(): void
    {
        $this->update(['watched_until' => now()->addSeconds(self::WATCH_SECONDS)]);
    }

    /** Part of the channel name comes from the viewer token, so old phones lose the channel when it changes. */
    public function channelKey(): string
    {
        return $this->id.'-'.substr($this->viewer_token, 0, 16);
    }

    public function framePath(): string
    {
        return storage_path("app/private/frames/{$this->id}.jpg");
    }

    public function storeFrame(string $jpeg): void
    {
        File::ensureDirectoryExists(dirname($this->framePath()));
        File::replace($this->framePath(), $jpeg);
        $this->update(['frame_version' => (int) (microtime(true) * 1000), 'seen_at' => now()]);
    }

    /** What a phone needs to draw its screen. */
    public function state(): array
    {
        return [
            'name' => $this->name,
            'online' => $this->isOnline(),
            'seen_at' => $this->seen_at?->toIso8601ZuluString(),
            'status' => $this->status,
            'frame' => $this->frame_version,
        ];
    }

    protected static function booted(): void
    {
        static::deleted(fn (self $printer) => File::delete($printer->framePath()));
    }
}
