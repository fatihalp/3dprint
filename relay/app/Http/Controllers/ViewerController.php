<?php

namespace App\Http\Controllers;

use App\Models\Printer;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\BinaryFileResponse;

/** Requests from a paired phone. Read only. */
class ViewerController extends Controller
{
    /** Called every few seconds while the app is open. It keeps the camera streaming and is the fallback for the socket. */
    public function watch(Request $request): JsonResponse
    {
        $printer = $this->printer($request);
        $printer->markWatched();

        return response()->json($printer->state() + [
            'socket' => [
                'key' => config('broadcasting.connections.reverb.key'),
                'url' => config('relay.socket_url'),
                'channel' => 'private-printer.'.$printer->channelKey(),
            ],
        ]);
    }

    public function frame(Request $request): BinaryFileResponse
    {
        $path = $this->printer($request)->framePath();
        abort_unless(is_file($path), 404);

        return response()->file($path, ['Content-Type' => 'image/jpeg', 'Cache-Control' => 'no-store']);
    }

    private function printer(Request $request): Printer
    {
        return $request->user('viewer');
    }
}
