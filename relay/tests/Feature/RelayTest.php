<?php

namespace Tests\Feature;

use App\Events\FrameReady;
use App\Events\StatusChanged;
use App\Models\Printer;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Event;
use Illuminate\Testing\TestResponse;
use Tests\TestCase;

class RelayTest extends TestCase
{
    use RefreshDatabase;

    private const JPEG = "\xFF\xD8\xFF\xE0picture\xFF\xD9";

    private string $agent;

    private string $viewer;

    protected function setUp(): void
    {
        parent::setUp();
        Event::fake([StatusChanged::class, FrameReady::class]);
        config(['relay.setup_key' => 'secret']);
        $tokens = $this->postJson('/api/printers', ['name' => 'CC2'], ['X-Setup-Key' => 'secret'])->assertCreated();
        $this->agent = $tokens['agent_token'];
        $this->viewer = $tokens['viewer_token'];
    }

    protected function tearDown(): void
    {
        Printer::all()->each->delete();
        parent::tearDown();
    }

    private function send(string $method, string $path, string $token, array $data = []): TestResponse
    {
        $this->app['auth']->forgetGuards();

        return $this->json($method, "/api/$path", $data, ['Authorization' => "Bearer $token"]);
    }

    private function sendFrame(string $body): TestResponse
    {
        $this->app['auth']->forgetGuards();

        return $this->call('POST', '/api/agent/frame', server: [
            'HTTP_AUTHORIZATION' => "Bearer {$this->agent}", 'CONTENT_TYPE' => 'image/jpeg',
        ], content: $body);
    }

    private function sendStatus(int $progress = 10): TestResponse
    {
        return $this->send('POST', 'agent/status', $this->agent, ['name' => 'CC2', 'status' => ['progress' => $progress]]);
    }

    public function test_registration_needs_the_setup_key(): void
    {
        $this->postJson('/api/printers', ['name' => 'X'], ['X-Setup-Key' => 'wrong'])->assertForbidden();
        $this->postJson('/api/printers', ['name' => 'X'])->assertForbidden();
        config(['relay.setup_key' => null]);
        $this->postJson('/api/printers', ['name' => 'X'], ['X-Setup-Key' => ''])->assertStatus(503);
    }

    public function test_tokens_are_not_interchangeable(): void
    {
        $this->send('POST', 'viewer/watch', $this->agent)->assertUnauthorized();
        $this->send('POST', 'agent/status', $this->viewer, ['name' => 'X', 'status' => ['a' => 1]])->assertUnauthorized();
        $this->get('/api/viewer/frame')->assertUnauthorized();
        $this->assertDatabaseMissing('printers', ['agent_token' => $this->agent]);
    }

    public function test_status_reaches_the_phone_and_is_broadcast_only_when_it_changes(): void
    {
        $this->send('POST', 'viewer/watch', $this->viewer)->assertJson(['online' => false, 'status' => null]);
        $this->sendStatus();
        $this->sendStatus();
        Event::assertDispatchedTimes(StatusChanged::class, 1);
        $this->sendStatus(11);
        Event::assertDispatchedTimes(StatusChanged::class, 2);
        $this->send('POST', 'viewer/watch', $this->viewer)->assertJson(['online' => true, 'status' => ['progress' => 11]]);

        $this->travel(30)->seconds();
        $this->send('POST', 'viewer/watch', $this->viewer)->assertJson(['online' => false]);
    }

    public function test_the_mac_learns_when_a_phone_watches(): void
    {
        $this->sendStatus()->assertExactJson(['watching' => false]);
        $this->send('POST', 'viewer/watch', $this->viewer);
        $this->sendStatus()->assertExactJson(['watching' => true]);
        $this->travel(30)->seconds();
        $this->sendStatus()->assertExactJson(['watching' => false]);
    }

    public function test_frames_are_stored_and_served(): void
    {
        $this->send('GET', 'viewer/frame', $this->viewer)->assertNotFound();
        $this->sendFrame('<html>')->assertUnprocessable();
        $this->sendFrame(self::JPEG)->assertOk();
        Event::assertDispatchedTimes(FrameReady::class, 1);
        $response = $this->send('GET', 'viewer/frame', $this->viewer)->assertOk()->assertHeader('Content-Type', 'image/jpeg');
        $this->assertSame(self::JPEG, $response->baseResponse->getFile()->getContent());
    }

    public function test_a_new_pairing_code_locks_out_old_phones(): void
    {
        $oldChannel = $this->send('POST', 'viewer/watch', $this->viewer)['socket']['channel'];
        $new = $this->send('POST', 'agent/pairing', $this->agent)->assertOk()['viewer_token'];
        $this->send('POST', 'viewer/watch', $this->viewer)->assertUnauthorized();
        $this->assertNotSame($oldChannel, $this->send('POST', 'viewer/watch', $new)->assertOk()['socket']['channel']);
    }

    public function test_a_phone_may_only_join_its_own_channel(): void
    {
        config(['broadcasting.default' => 'reverb', 'broadcasting.connections.reverb.key' => 'k', 'broadcasting.connections.reverb.secret' => 's', 'broadcasting.connections.reverb.app_id' => 'a']);
        require base_path('routes/channels.php');
        $channel = $this->send('POST', 'viewer/watch', $this->viewer)['socket']['channel'];
        $this->send('POST', 'broadcasting/auth', $this->viewer, ['socket_id' => '1.1', 'channel_name' => $channel])->assertOk()->assertJsonStructure(['auth']);
        $this->send('POST', 'broadcasting/auth', $this->viewer, ['socket_id' => '1.1', 'channel_name' => 'private-printer.other'])->assertForbidden();
    }

    public function test_disconnecting_removes_everything(): void
    {
        $this->sendFrame(self::JPEG);
        $path = Printer::sole()->framePath();
        $this->assertFileExists($path);
        $this->send('DELETE', 'agent', $this->agent)->assertNoContent();
        $this->assertFileDoesNotExist($path);
        $this->assertDatabaseCount('printers', 0);
    }
}
