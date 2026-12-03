/*
 * SPDX-FileCopyrightText: syuilo and misskey-project
 * SPDX-License-Identifier: AGPL-3.0-only
 */

import { isCustomEmojiImagePath, isLocalCustomEmojiName, normalizeCustomEmojiName } from '@@/js/emoji-name.js';
import { getProxiedImageUrl, getStaticImageUrl } from '@/utility/media-proxy.js';
import { customEmojisMap } from '@/custom-emojis.js';
import { prefer } from '@/preferences.js';

/**
 * MkCustomEmoji が <img> に使う URL を返す。
 * 先読みと実際の表示で URL がずれるとキャッシュが効かないので、組み立ては必ずここを通す。
 */
export function getCustomEmojiDisplayUrl(rawUrl: string, opts: { isLocal: boolean; useOriginalSize?: boolean }): string {
	const proxied =
		(isCustomEmojiImagePath(rawUrl) || (opts.useOriginalSize && opts.isLocal))
			? rawUrl
			: getProxiedImageUrl(
				rawUrl,
				opts.useOriginalSize ? undefined : 'emoji',
				false,
				true,
			);
	return prefer.s.disableShowingAnimatedImages
		? getStaticImageUrl(proxied)
		: proxied;
}

// 読み込んだ画像をメモリ上に残しておくため、参照を持ち続ける
const preloaded = new Map<string, HTMLImageElement>();
const PRELOAD_LIMIT = 100;

/**
 * ローカルのカスタム絵文字 (`:name:`) の画像を、ピッカーを開く前に読み込んでおく。
 * Unicode 絵文字やリモートの絵文字は対象外。
 */
export function preloadCustomEmojiImages(keys: string[]): void {
	const urls: string[] = [];
	for (const key of keys) {
		if (!key.startsWith(':') || !key.endsWith(':')) continue;
		const name = normalizeCustomEmojiName(key);
		if (!isLocalCustomEmojiName(name, null)) continue;
		const emoji = customEmojisMap.get(name);
		if (emoji == null) continue;
		urls.push(getCustomEmojiDisplayUrl(emoji.url, { isLocal: true }));
	}

	const run = () => {
		const wanted = new Set(urls.slice(0, PRELOAD_LIMIT));
		for (const url of preloaded.keys()) {
			if (!wanted.has(url)) preloaded.delete(url);
		}
		for (const url of wanted) {
			if (preloaded.has(url)) continue;
			const img = new Image();
			img.decoding = 'async';
			img.src = url;
			preloaded.set(url, img);
		}
	};

	if (typeof window.requestIdleCallback === 'function') {
		window.requestIdleCallback(run, { timeout: 5000 });
	} else {
		window.setTimeout(run, 1000);
	}
}
