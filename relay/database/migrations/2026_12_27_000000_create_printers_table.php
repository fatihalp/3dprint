<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('printers', function (Blueprint $table) {
            $table->ulid('id')->primary();
            $table->string('name');
            $table->string('agent_token', 64)->unique();
            $table->string('viewer_token', 64)->unique();
            $table->json('status')->nullable();
            $table->timestamp('seen_at')->nullable();
            $table->timestamp('watched_until')->nullable();
            $table->unsignedBigInteger('frame_version')->nullable();
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('printers');
    }
};
