/*
 * SPDX-FileCopyrightText: syuilo and misskey-project
 * SPDX-License-Identifier: AGPL-3.0-only
 */

import * as Misskey from 'misskey-js';
import { shallowRef, ref, watch } from 'vue';
import MkEmojiPickerDialog from '@/components/MkEmojiPickerDialog.vue';
import { popup } from '@/os.js';
import { prefer } from '@/preferences.js';
import { store } from '@/store.js';
import { customEmojis } from '@/custom-emojis.js';
import { preloadCustomEmojiImages } from '@/utility/custom-emoji-url.js';

class ReactionPicker {
	private reactionsRef = ref<string[]>([]);

	constructor() {
		// nop
	}

	public init() {
		watch([prefer.r.emojiPaletteForReaction, prefer.r.emojiPalettes], ([newId, newPalettes]) => {
			this.reactionsRef.value = newId == null ? newPalettes[0].emojis : newPalettes.find(palette => palette.id === newId)?.emojis ?? [];
		}, {
			immediate: true,
		});

		// ピッカーを開いた直後に描画するパレットと「最近使用」の画像を、先に読み込んでおく
		// アニメーション画像の設定が変わると URL も変わるので、設定も監視する
		watch([this.reactionsRef, store.r.recentlyUsedEmojis, customEmojis, prefer.r.disableShowingAnimatedImages], ([reactions, recentlyUsed]) => {
			preloadCustomEmojiImages([...reactions, ...recentlyUsed]);
		}, {
			immediate: true,
		});
	}

	public show(
		anchorElement: HTMLElement | null,
		targetNote: Misskey.entities.Note | null,
		onChosen?: (reaction: string) => void,
		onClosed?: () => void,
	) {
		const anchorRef = shallowRef(anchorElement);
		const targetNoteRef = ref(targetNote);

		// defineAsyncComponentはiOS等でユーザーアクティベーションが失われてfocusが効かなくなるため使用不可
		const { dispose } = popup(MkEmojiPickerDialog, {
			anchorElement: anchorRef,
			pinnedEmojis: this.reactionsRef,
			asReactionPicker: true,
			targetNote: targetNoteRef,
		}, {
			done: (reaction: string) => {
				if (onChosen) onChosen(reaction);
			},
			closed: () => {
				if (onClosed) onClosed();
				dispose();
			},
		});
	}
}

export const reactionPicker = new ReactionPicker();
