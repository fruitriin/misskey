/*
 * SPDX-FileCopyrightText: syuilo and misskey-project
 * SPDX-License-Identifier: AGPL-3.0-only
 */

import * as Misskey from 'misskey-js';
import { defineAsyncComponent, ref, shallowRef, watch } from 'vue';
import type { Ref, ShallowRef } from 'vue';
import { popup } from '@/os.js';
import { prefer } from '@/preferences.js';

/**
 * リアクションピッカー。起動時に一度だけ作り、開くときは表示を切り替えるだけにする。
 * 開くたびに作り直すと、カスタム絵文字が多いサーバーで開くまでに待たされるため。
 */
class ReactionPicker {
	private anchorElement: ShallowRef<HTMLElement | null> = shallowRef(null);
	private manualShowing = ref(false);
	private targetNote: Ref<Misskey.entities.Note | null> = ref(null);
	private onChosen?: (reaction: string) => void;
	private onClosed?: () => void;

	constructor() {
		// nop
	}

	public init() {
		const reactionsRef = ref<string[]>([]);

		watch([prefer.r.emojiPaletteForReaction, prefer.r.emojiPalettes], ([newId, newPalettes]) => {
			reactionsRef.value = newId == null ? newPalettes[0].emojis : newPalettes.find(palette => palette.id === newId)?.emojis ?? [];
		}, {
			immediate: true,
		});

		popup(defineAsyncComponent(() => import('@/components/MkEmojiPickerDialog.vue')), {
			anchorElement: this.anchorElement,
			pinnedEmojis: reactionsRef,
			asReactionPicker: true,
			targetNote: this.targetNote,
			manualShowing: this.manualShowing,
		}, {
			done: (reaction: string) => {
				if (this.onChosen) this.onChosen(reaction);
			},
			close: () => {
				this.manualShowing.value = false;
			},
			closed: () => {
				this.anchorElement.value = null;
				if (this.onClosed) this.onClosed();
			},
		});
	}

	public show(
		anchorElement: HTMLElement | null,
		targetNote: Misskey.entities.Note | null,
		onChosen?: (reaction: string) => void,
		onClosed?: () => void,
	) {
		this.anchorElement.value = anchorElement;
		this.targetNote.value = targetNote;
		this.manualShowing.value = true;
		this.onChosen = onChosen;
		this.onClosed = onClosed;
	}
}

export const reactionPicker = new ReactionPicker();
