/*
 * SPDX-FileCopyrightText: syuilo and misskey-project
 * SPDX-License-Identifier: AGPL-3.0-only
 */

import { describe, test, expect } from 'vitest';
import {
	ANTENNA_READ_GRACE_MS,
	hasUnreadAntennaNote,
	recordAntennaRead,
	shouldShowAntennaUnread,
	startViewingAntenna,
	stopViewingAntenna,
} from '@/utility/antenna-unread.js';

describe('shouldShowAntennaUnread', () => {
	const now = 1_000_000;

	test('サーバーが未読でなければ出さない', () => {
		expect(shouldShowAntennaUnread({ hasUnreadNote: false, isViewing: false, lastReadAt: null, now })).toBe(false);
	});

	test('この端末で読んだことがなければ、サーバーの判定どおりに出す', () => {
		expect(shouldShowAntennaUnread({ hasUnreadNote: true, isViewing: false, lastReadAt: null, now })).toBe(true);
	});

	test('開いている間は出さない', () => {
		expect(shouldShowAntennaUnread({ hasUnreadNote: true, isViewing: true, lastReadAt: null, now })).toBe(false);
	});

	test('読み終えた直後は出さない', () => {
		expect(shouldShowAntennaUnread({ hasUnreadNote: true, isViewing: false, lastReadAt: now - ANTENNA_READ_GRACE_MS + 1, now })).toBe(false);
	});

	test('読み終えてしばらく経ってからの未読は、新しいノートとして出す', () => {
		expect(shouldShowAntennaUnread({ hasUnreadNote: true, isViewing: false, lastReadAt: now - ANTENNA_READ_GRACE_MS, now })).toBe(true);
	});

	test('時計が戻って読んだ時刻が未来になっても、読み終えた直後として扱う', () => {
		expect(shouldShowAntennaUnread({ hasUnreadNote: true, isViewing: false, lastReadAt: now + 60_000, now })).toBe(false);
	});
});

describe('hasUnreadAntennaNote', () => {
	test('開いてから閉じるまでと閉じた直後は出さず、しばらく経てば出す', () => {
		const antenna = { id: 'antenna-a', hasUnreadNote: true };
		const t0 = 2_000_000;

		expect(hasUnreadAntennaNote(antenna, t0)).toBe(true);

		startViewingAntenna(antenna.id, t0);
		expect(hasUnreadAntennaNote(antenna, t0 + ANTENNA_READ_GRACE_MS * 10)).toBe(false);

		stopViewingAntenna(antenna.id, t0 + 1000);
		expect(hasUnreadAntennaNote(antenna, t0 + 1000)).toBe(false);
		expect(hasUnreadAntennaNote(antenna, t0 + 1000 + ANTENNA_READ_GRACE_MS)).toBe(true);
	});

	test('同じアンテナを 2 か所で開いているときは、両方を閉じるまで開いているものとして扱う', () => {
		const antenna = { id: 'antenna-b', hasUnreadNote: true };
		const t0 = 3_000_000;

		startViewingAntenna(antenna.id, t0);
		startViewingAntenna(antenna.id, t0);
		stopViewingAntenna(antenna.id, t0);
		expect(hasUnreadAntennaNote(antenna, t0 + ANTENNA_READ_GRACE_MS * 10)).toBe(false);

		stopViewingAntenna(antenna.id, t0);
		expect(hasUnreadAntennaNote(antenna, t0 + ANTENNA_READ_GRACE_MS * 10)).toBe(true);
	});

	test('既読を記録し直すと、出さない時間が延びる', () => {
		const antenna = { id: 'antenna-c', hasUnreadNote: true };
		const t0 = 4_000_000;

		recordAntennaRead(antenna.id, t0);
		recordAntennaRead(antenna.id, t0 + ANTENNA_READ_GRACE_MS);
		expect(hasUnreadAntennaNote(antenna, t0 + ANTENNA_READ_GRACE_MS + 1)).toBe(false);
	});

	test('ほかのアンテナには影響しない', () => {
		const t0 = 5_000_000;
		startViewingAntenna('antenna-d', t0);
		expect(hasUnreadAntennaNote({ id: 'antenna-e', hasUnreadNote: true }, t0)).toBe(true);
		stopViewingAntenna('antenna-d', t0);
	});
});
