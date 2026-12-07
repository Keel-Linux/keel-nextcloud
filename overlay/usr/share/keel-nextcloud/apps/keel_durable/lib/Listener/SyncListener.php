<?php

declare(strict_types=1);

// keel_durable (keel-nextcloud#17): the listener. Nextcloud answers 201 to
// an upload before ext4 has written the data. In case C7 of the failure
// campaign of 2026-12-07 the files of the last 27 s before a dead root
// file system were empty after the restart. This listener calls fsync()
// on the file and on its directory before the answer.
//
// Only local storage: on other storage (an object store) getLocalFile()
// downloads a copy, so the listener asks instanceOfStorage() first, which
// looks through the wrappers of the storage (quota, permissions). The
// home storage of a user extends Local.

namespace OCA\KeelDurable\Listener;

use OCA\KeelDurable\Durable;
use OCP\EventDispatcher\Event;
use OCP\EventDispatcher\IEventListener;
use OCP\Files\Events\Node\NodeWrittenEvent;
use OCP\Files\File;
use Psr\Log\LoggerInterface;

/** @template-implements IEventListener<Event> */
class SyncListener implements IEventListener {
	// A class of the server, named as a string: an app must not use it.
	public const LOCAL_STORAGE = 'OC\Files\Storage\Local';

	public function __construct(
		private LoggerInterface $logger,
	) {
	}

	public function handle(Event $event): void {
		if (!($event instanceof NodeWrittenEvent)) {
			return;
		}
		$node = $event->getNode();
		if (!($node instanceof File)) {
			return;
		}
		$storage = $node->getStorage();
		if (!$storage->instanceOfStorage(self::LOCAL_STORAGE)) {
			return;
		}
		$path = $storage->getLocalFile($node->getInternalPath());
		if (!is_string($path) || Durable::sync($path)) {
			return;
		}
		// The client must not get 201 for data that is not on the disk:
		// the exception makes the request fail, and the client sends again.
		$this->logger->error('keel_durable: fsync failed: the upload is not on the disk', [
			'app' => 'keel_durable',
			'path' => $node->getPath(),
		]);
		throw new \RuntimeException('keel_durable: the file is not on the disk: ' . $node->getPath());
	}
}
