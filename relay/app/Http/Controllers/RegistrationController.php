<?php

namespace App\Http\Controllers;

use App\Models\Printer;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class RegistrationController extends Controller
{
    public function store(Request $request): JsonResponse
    {
        $key = (string) config('relay.setup_key');
        abort_if($key === '', 503, 'RELAY_SETUP_KEY is not set on the server.');
        abort_unless(hash_equals($key, (string) $request->header('X-Setup-Key')), 403, 'Wrong setup key.');

        $name = $request->validate(['name' => 'required|string|max:100'])['name'];
        $agent = Printer::newToken();
        $viewer = Printer::newToken();
        Printer::create([
            'name' => $name,
            'agent_token' => hash('sha256', $agent),
            'viewer_token' => hash('sha256', $viewer),
        ]);

        return response()->json(['agent_token' => $agent, 'viewer_token' => $viewer], 201);
    }
}
