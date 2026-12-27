<?php

namespace App\Providers;

use App\Models\Printer;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    public function boot(): void
    {
        foreach (['agent', 'viewer'] as $role) {
            Auth::viaRequest("$role-token", fn (Request $request) => Printer::findByToken("{$role}_token", $request->bearerToken()));
        }
    }
}
