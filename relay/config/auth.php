<?php

return [

    'defaults' => ['guard' => 'viewer', 'passwords' => null],

    // Bearer tokens, see AppServiceProvider: the Mac is the agent, phones are viewers.
    'guards' => [
        'agent' => ['driver' => 'agent-token'],
        'viewer' => ['driver' => 'viewer-token'],
    ],

    'providers' => [],

    'passwords' => [],

];
