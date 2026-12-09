/*
 * SPDX-FileCopyrightText: syuilo and misskey-project
 * SPDX-License-Identifier: AGPL-3.0-only
 */

import { reactive } from 'vue';
import type * as Misskey from 'misskey-js';

/**
 * アンテナを読み終えてから、サーバーの未読の判定を信用しない時間。
 * 既読の時刻 (lastUsedAt) はアンテナのノートを取得したときに非同期で保存されるので、
 * 読み終えた直後に一覧を取り直すと、まだ古い時刻で判定された「未読」が返ることがある。
 */
export const ANTENNA_READ_GRACE_MS = 30 * 1000;

// 画面に出ているアンテナ (アンテナのページとデッキのカラム)。同じアンテナを複数の場所で開くことがあるので数える
const viewingCounts = reactive(new Map<string, number>());

// この端末でアンテナを最後に読んだ時刻
const lastReadAts = reactive(new Map<string, number>());

export function shouldShowAntennaUnread(params: {
	hasUnreadNote: boolean;
	isViewing: boolean;
	lastReadAt: number | null;
	now: number;
}): boolean {
	if (!params.hasUnreadNote) return false;
	// 開いている間にストリームで届いたノートは、読んでいるものとして扱う
	if (params.isViewing) return false;
	// 時計が戻ったときも、読み終えた直後として扱う
	if (params.lastReadAt != null && params.now - params.lastReadAt < ANTENNA_READ_GRACE_MS) return false;
	return true;
}

/**
 * アンテナの未読の印を出すかを返す。サーバーの hasUnreadNote に、この端末で開いている・読み終えた直後であることを加味する
 */
export function hasUnreadAntennaNote(antenna: Pick<Misskey.entities.Antenna, 'id' | 'hasUnreadNote'>, now = Date.now()): boolean {
	return shouldShowAntennaUnread({
		hasUnreadNote: antenna.hasUnreadNote,
		isViewing: (viewingCounts.get(antenna.id) ?? 0) > 0,
		lastReadAt: lastReadAts.get(antenna.id) ?? null,
		now,
	});
}

export function recordAntennaRead(antennaId: string, now = Date.now()): void {
	lastReadAts.set(antennaId, now);
}

export function startViewingAntenna(antennaId: string, now = Date.now()): void {
	viewingCounts.set(antennaId, (viewingCounts.get(antennaId) ?? 0) + 1);
	recordAntennaRead(antennaId, now);
}

export function stopViewingAntenna(antennaId: string, now = Date.now()): void {
	const count = (viewingCounts.get(antennaId) ?? 0) - 1;
	if (count > 0) {
		viewingCounts.set(antennaId, count);
	} else {
		viewingCounts.delete(antennaId);
	}
	recordAntennaRead(antennaId, now);
}
