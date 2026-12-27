<?php

use App\Http\Controllers\AgentController;
use App\Http\Controllers\RegistrationController;
use App\Http\Controllers\ViewerController;
use Illuminate\Support\Facades\Route;

Route::post('printers', [RegistrationController::class, 'store'])->middleware('throttle:10,1');

Route::prefix('agent')->middleware('auth:agent')->controller(AgentController::class)->group(function () {
    Route::post('status', 'status');
    Route::post('frame', 'frame');
    Route::post('pairing', 'pairing');
    Route::delete('/', 'destroy');
});

Route::prefix('viewer')->middleware('auth:viewer')->controller(ViewerController::class)->group(function () {
    Route::post('watch', 'watch');
    Route::get('frame', 'frame');
});
