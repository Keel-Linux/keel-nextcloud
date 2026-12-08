<?php

declare(strict_types=1);

// keel_durable (keel-nextcloud#17): fsync() of a file and of its directory.
// No class of Nextcloud here, so tests/durable.bats runs it with php alone.

namespace OCA\KeelDurable;

final class Durable {
	/**
	 * fsync() of PATH, then of its directory: Nextcloud writes a .part file
	 * and renames it, and the new name is on the disk only after an fsync()
	 * of the directory. True when both are on the disk.
	 */
	public static function sync(string $path): bool {
		return self::syncOne($path) && self::syncOne(dirname($path));
	}

	private static function syncOne(string $path): bool {
		// fopen() of a directory in mode "r" works on Linux, and fsync()
		// (PHP 8.1) works on a descriptor that is open for reading
		$handle = @fopen($path, 'r');
		if ($handle === false) {
			return false;
		}
		try {
			return fsync($handle);
		} finally {
			fclose($handle);
		}
	}
}
