<?php

declare(strict_types=1);

// keel_durable (keel-nextcloud#17): the bootstrap. It registers the
// listener that makes a written file durable before the answer.

namespace OCA\KeelDurable\AppInfo;

use OCA\KeelDurable\Listener\SyncListener;
use OCP\AppFramework\App;
use OCP\AppFramework\Bootstrap\IBootContext;
use OCP\AppFramework\Bootstrap\IBootstrap;
use OCP\AppFramework\Bootstrap\IRegistrationContext;
use OCP\Files\Events\Node\NodeWrittenEvent;

class Application extends App implements IBootstrap {
	public const APP_ID = 'keel_durable';

	public function __construct() {
		parent::__construct(self::APP_ID);
	}

	public function register(IRegistrationContext $context): void {
		// NodeWrittenEvent comes after each write of a file: a new file and
		// a changed one, a simple PUT (after the rename of the .part file)
		// and the assembly of a chunked upload. The dispatch is synchronous,
		// in the request, so the listener runs before the answer.
		$context->registerEventListener(NodeWrittenEvent::class, SyncListener::class);
	}

	public function boot(IBootContext $context): void {
	}
}
