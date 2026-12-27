<?php

namespace App\Http\Controllers;

use App\Events\FrameReady;
use App\Events\StatusChanged;
use App\Models\Printer;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Http\Response;

/** Requests from the Mac next to the printer. Every answer tells whether a phone is watching right now. */
class AgentController extends Controller
{
    private const MAX_FRAME_BYTES = 3 * 1024 * 1024;

    private const MAX_STATUS_BYTES = 32 * 1024;

    public function status(Request $request): JsonResponse
    {
        abort_if(strlen($request->getContent()) > self::MAX_STATUS_BYTES, 413);
        $data = $request->validate(['name' => 'required|string|max:100', 'status' => 'required|array']);

        $printer = $this->printer($request);
        $wasOnline = $printer->isOnline();
        $printer->fill($data);
        $changed = $printer->isDirty(['name', 'status']) || ! $wasOnline;
        $printer->seen_at = now();
        $printer->save();
        if ($changed) {
            StatusChanged::dispatch($printer);
        }

        return $this->answer($printer);
    }

    public function frame(Request $request): JsonResponse
    {
        $jpeg = $request->getContent();
        abort_if(strlen($jpeg) > self::MAX_FRAME_BYTES, 413);
        abort_unless(str_starts_with($jpeg, "\xFF\xD8\xFF"), 422, 'The picture must be a JPEG.');

        $printer = $this->printer($request);
        $printer->storeFrame($jpeg);
        FrameReady::dispatch($printer);

        return $this->answer($printer);
    }

    /** A new pairing code. Phones paired with the old one lose access. */
    public function pairing(Request $request): JsonResponse
    {
        $token = Printer::newToken();
        $this->printer($request)->update(['viewer_token' => hash('sha256', $token)]);

        return response()->json(['viewer_token' => $token]);
    }

    public function destroy(Request $request): Response
    {
        $this->printer($request)->delete();

        return response()->noContent();
    }

    private function printer(Request $request): Printer
    {
        return $request->user('agent');
    }

    private function answer(Printer $printer): JsonResponse
    {
        return response()->json(['watching' => $printer->isWatched()]);
    }
}
