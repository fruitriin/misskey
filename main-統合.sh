#!/usr/bin/env fish

# コミットメッセージの書式:
# - コミットメッセージに PR / Issue 番号 (misskey-dev#12345 など) を含めない。
#   push のたびに該当 PR へ参照通知が飛んでしまうため。
# - 参照先は squash_merge の直前にコメントで URL を書いておく。

git fetch origin
git fetch riin

# 統合を始める前に、squash するブランチに push し忘れたコミットがないかを確かめる。
# `squash_merge <remote>/<name>` の各行について、同名のローカルブランチ (<name> または <remote>/<name>) に
# リモートにないコミットがあれば一覧を出して止める (mistems-main を reset する前に止まる)。
# ローカルの方が古いだけ (リモートが先に進んでいる) なら問題ないので止めない。
# party/* のような remote 名で始まらないローカルブランチは対象外。
function check_unpushed_branches
    set -l remotes (command git remote)
    set -l failed 0
    # exit 行より前の、コメントアウトされていない squash_merge 行だけを見る
    for ref in (command sed -n '/^exit$/q; s/^squash_merge[[:space:]]\{1,\}\([^[:space:]#]*\).*/\1/p' (status filename))
        set -l parts (string split -m1 / -- $ref)
        if not contains -- $parts[1] $remotes
            continue
        end
        set -l remote_ref refs/remotes/$ref
        if not command git rev-parse --verify -q $remote_ref >/dev/null
            continue
        end
        for local_ref in refs/heads/$parts[2] refs/heads/$ref
            if not command git rev-parse --verify -q $local_ref >/dev/null
                continue
            end
            set -l ahead (command git rev-list --count $remote_ref..$local_ref)
            if test $ahead -gt 0
                echo "エラー: ローカルの $local_ref に、$ref へ push されていないコミットが $ahead 件あります:" >&2
                command git log --oneline $remote_ref..$local_ref >&2
                set failed 1
            end
        end
    end
    if test $failed -ne 0
        echo "push するか、ローカルブランチを直してから再実行してください。mistems-main は変更していません。スクリプトを終了します。" >&2
        exit 1
    end
end
check_unpushed_branches

git switch mistems-main
git reset origin/develop --hard

# ブランチ存在チェック付き squash merge
# squash_merge <branch> [--base <base>]
#   --base を付けると、<base> の上に積んだ <branch> の固有の変更 (<base>..<branch> の差分) だけを当てる。
#   <base> (release など) は先に統合してあるので、そのまま squash merge すると <base> の変更が「両側の変更」として衝突する
function squash_merge
    set -l branch $argv[1]
    set -l base
    if test (count $argv) -ge 3 -a "$argv[2]" = "--base"
        set base $argv[3]
    end
    for ref in $branch $base
        if not command git rev-parse --verify $ref >/dev/null 2>&1
            echo "エラー: ブランチ '$ref' が見つかりません。スクリプトを終了します。" >&2
            exit 1
        end
    end
    if test -n "$base"
        if not command git merge-base --is-ancestor $base $branch
            echo "エラー: '$branch' が '$base' の上に積まれていません。'$branch' を '$base' に載せ直してください。スクリプトを終了します。" >&2
            exit 1
        end
        # 直前の rerere の git add 直後は index の stat 情報が古い (racy) ことがあり、
        # git apply が「does not match index」でパッチ全体を中止する。先に index を更新しておく
        command git update-index -q --refresh
        # --3way はコンフリクトしたファイルを unmerged にし、rerere も効く
        command git diff --binary $base $branch | command git apply --3way --index
    else
        command git merge --squash $branch
        # merge が内部で実行する git stash create は、並行する git の処理と index.lock を取り合うと
        # 「fatal: stash failed」(exit 128) で失敗する。何も変えずに終わっているので、少し待って 1 回だけやり直す
        if test $status -eq 128 -a (command git ls-files -u | count) -eq 0; and command git diff --cached --quiet
            echo "注意: '$branch' のマージが異常終了したので、2 秒待ってやり直します" >&2
            sleep 2
            command git merge --squash $branch
        end
    end
    set -l merge_status $status
    # NOTE: grep は rg の alias なので使わない (rg -c はマッチ 0 件で無出力になる)
    set -l unmerged (command git ls-files -u | count)
    # merge が失敗したのにコンフリクトが無い = stash failed 等の異常終了。
    # ただし rerere が全コンフリクトを自動解消済み (staged あり) なら正常系として続行する
    if test $merge_status -ne 0 -a $unmerged -eq 0
        if command git diff --cached --quiet
            echo "エラー: ブランチ '$branch' のマージに失敗しました (exit status: $merge_status)。スクリプトを終了します。" >&2
            exit 1
        end
    end
    # CHANGELOG.md は毎回破棄するので、コンフリクト判定の前に解消
    command git checkout HEAD -- CHANGELOG.md 2>/dev/null
    # CHANGELOG.md 以外にコンフリクトがあったらストップ
    # ただしマーカー残存なし = rerere が全て自動解決済みなので、ステージして続行する
    # (rerere は解決してもステージしないため git add が必要)
    if command git status --porcelain | command grep -q "^U"
        set -l conflicted (command git ls-files -u | command awk '{print $4}' | command sort -u)
        if command grep -q '^<<<<<<<' $conflicted
            echo "コンフリクトが発生しました ($branch)。手動で解決してください。"
            echo "解決が完了したら 'Y' を入力してください（それ以外は終了します）: "
            read -l response
            if test "$response" != "Y"
                echo "スクリプトを終了します。"
                exit 1
            end
        else
            echo "rerere により自動解決済み ($branch): $conflicted"
            command git add -- $conflicted
        end
    end
end


git switch mistems-main
git reset origin/develop --hard


squash_merge riin/add-claude-github-actions-1762310148415
# MISTEMS は CLAUDE.md を規約にしていて、上流の AGENTS.md / CONTRIBUTING.md は使わない。
# 上流がこれらを更新すると「こちらは削除・上流は変更」の衝突になり、squash_merge が上流の版を残してしまうので、ここで必ず消す
git rm -q --ignore-unmatch -- AGENTS.md CONTRIBUTING.md
git commit -a -m "Add Claude Code GitHub Workflow(Issue, PRでClaudeが反応), mistems skill"


squash_merge riin/channelIndex
git commit -a -m "チャンネルだいたいぜんぶみる" # フォローとお気に入りの説明を統合

squash_merge riin/mkNoteExtend
git commit -a -m "MkNote拡張（チャンネルRenoteどこからきてどこへいくのか）"

# ノートに表示されているリアクションにホバーしたときに出るやつ MkReactionsViewer.details.vue
squash_merge riin/emojiDetailDialog
git commit -a -m "MkReactionViewer拡張（よみがなさっと見る）" # ここまで2025.10.0 おわり

# ピッカーの入力補助機能拡張
# MkEmojiPicker.vue と packages/frontend/src/custom-emojis.ts で カタカナをひらがなに寄せる
# NOTE: feat/emoji-search-more-and-and は emojiPickKanaConv の上に積んだブランチで、emojiPickKanaConv の変更をすべて含む。
#       2 行に分けて squash すると、積んだ側の squash で emojiPickKanaConv の変更が「両側の変更」として衝突するので、積んだブランチ 1 本で取り込む。
#       emojiPickKanaConv を直したら、feat/emoji-search-more-and-and をその上に rebase し直してから統合すること。
squash_merge riin/feat/emoji-search-more-and-and
git commit -a -m "絵文字検索ひらカナ大統一 (大文字・全角も区別しない) + 絵文字の入力補助とピッカーで追加読み込みと AND 検索"

# ピッカーのリストから選ぶ方の機能
# packages/frontend/src/components/MkEmojiPicker.section.vue
squash_merge riin/emojiChotMiel
git commit -a -m "絵文字ちょっと見えてほしい"

# ノートのハッシュタグの右クリックのメニューから、そのハッシュタグをワードミュート・ハードワードミュートする
# 2026-11-12 hashtag-mutable (2026-10-23 に MFM 描画の共通化と衝突して除外) を、createMfmRenderer に合わせて作り直した。計画書: docs/2026-11-12-ハッシュタグをメニューからミュート.md
squash_merge riin/feat/hashtag-mute-menu
git commit -a -m "feat(frontend): ノートのハッシュタグの右クリックのメニューから、そのハッシュタグをミュートできるように"

# 検索を本文のみと 本文+CWにできるように
squash_merge riin/search-enhance
git commit -a -m "ノート検索の強化"

squash_merge riin/index-optimize
git commit -a -m "ノート検索のインデックス大改造"


squash_merge riin/MkNoteDetailed-loadReplies
git commit -a -m "MkNoteDetailedで返信を読み込む"

squash_merge kakkokari-gtyih/fix-stream-indicator
git commit -a -m "WSが再開したらサーバー切断メッセージを閉じる"

# https://github.com/MisskeyIO/misskey/issues/462
# 中身のないリノートは確認しない (弾くとリノート数と通知が欠けるため。2026-12-15)
squash_merge riin/block-mentions-from-unfamiliar
git commit -a -m "無名のユーザーからの通知を拒否する"


squash_merge riin/annoy-logs-goneto-debuglevel
git commit -a -m "正常系ログをデバッグレベルに落とす"

squash_merge riin/fix/notification-unread-count
git commit -a -m "通知の残カウントバグを直す"

# -------------------------------------
# squash_merge riin/mkPages
# git commit -a -m "MkPagesエディター拡張"
# riin/mkdraggable-animation
# git commit -a -m "MkDraggable アニメーションとスマホ対応"

# 2026-11-13 最新 develop から作り直した (mkPages + mkdraggable-animation)。作り直したら、上に積んだ feat/pages-mfm-format-menu と feat/announcement-groups も載せ直す
squash_merge riin/release/mkPages-mkDraggable
git commit -a -m "MkPagesエディター拡張/ドラッグアンドドロップのスマホ拡張とアニメーション"

# MkPages のテキストブロックで、$MFM ボタンから $ の補完と同じ MFM 関数のメニュー ($[rotate 回転] の形) を開き、選択範囲を $[タグ ] で囲む (旧 claude/issue-26-20260510-1119 + variant/issue-26-20260510-1119)
# release/mkPages-mkDraggable の上に積んだブランチ (テキストブロックのツールバーが release にあるため)。release を作り直したら、このブランチも載せ直す
squash_merge riin/feat/pages-mfm-format-menu --base riin/release/mkPages-mkDraggable
git commit -a -m "feat(frontend): MkPages のテキストブロックで、\$MFM ボタンから MFM 関数のメニューを開き、選択範囲を囲めるように"
# --------------------------------------



squash_merge riin/fix/fanout-timeline
git commit -a -m "FTTLの歯抜けバグ修正"


# ふぁぼったー + タイムマシン + タイムラインの歯抜けマーカー
# release/FavstarTimemachineGapMarker = release/FavstarAndTimemachine (ふぁぼったー・タイムマシンの 2 コミット) に
#   feat/timeline-gap-marker (その上に歯抜けマーカーを積んだブランチ) を merge した統合用 release。
#   歯抜けマーカーのコードが依存するのはタイムマシンだけだが、タイムマシンのコミットが MkNote.vue などで
#   ふぁぼったーの変更と混ざっているため、ふぁぼったーごと土台にしている。
#   ふぁぼったー・タイムマシンを直したら release/FavstarAndTimemachine → feat/timeline-gap-marker の順に積み直し、
#   この release を作り直すこと (rebuild-release-branch スキル)。
#   歯抜けマーカーは実験的機能 (設定 > その他 > 実験的機能 > タイムラインの切断中追加読み込み) で、既定はオフ
# https://github.com/fruitriin/misskey/pull/54
squash_merge riin/release/FavstarTimemachineGapMarker
git commit -a -m "タイムマシンとふぁぼった + タイムラインの切断中追加読み込み (歯抜けマーカー、実験的機能)"



squash_merge riin/fix-textfile-encode
git commit -a -m "添付ファイルのエンコーディングがSJISになるバグの修正"




# MkPostFormの宛先にチャンネルを追加, 翻訳を追加 swap-CW
# チャンネルの既読を同期, registory-item endpointを追加 router.definition, main-boot
# 追加, MkHelp, 投稿フォームでセンシティブワードを警告・ハイライト表示
# チャンネル連合 (channel.federationPolicy: none / public) も、このブランチに含めて統合する
#   (投稿フォームのチャンネル宛先と、チャンネル投稿の公開範囲・連合の決め方が絡むため。2026-11-12 に feat/channel-federation を混ぜた)
squash_merge  riin/mkPostFormExtend # チャンネル既読の同期を統合
git commit -a -m "投稿機能周の拡張"


# RSS の取得を安全にする (失敗した URL を 10 分は取りに行かない、ウィジェットが読み込み中のまま止まらない、取り直しは分で設定・最小 45 分・既定 180 分。ja-JP.yml あり)
# 2026-11-12 safe-rss (本家の fetch-rss の安全化と衝突して除外) を、目的から作り直した。計画書: docs/2026-11-12-RSSの取得を安全にする.md
squash_merge riin/fix/rss-fetch-safety
git commit -a -m "fix: RSS の取得を安全にする (失敗した URL を何度も取りに行かず、ウィジェットが読み込み中のまま止まらないように)"

# コンフリクトの修正が必要
#squash_merge riin/readble-message-ratelimitservice
#git commit -a -m "BRIEF_REQUEST_INTERVAL を人間に意味のあるメッセージにする"


#  #17533
squash_merge riin/fix/error-page-unhandled
git commit -a -m "fix(frontend): エラー画面で操作不能になることがあるのを修正"


#--------------------
#
# squash_merge  riin/mkdraggable-animation
# git commit -a -m "fix(frontend): スマホでのドラッグアンドドロップ修正"


squash_merge riin/clips
git commit -a -m "enhance: clipへのノート登録レートリミットを 20->100へ緩和"


squash_merge kakkokari-gtyih/fix-signout
git commit -a -m "fix(frontend): すべてのアカウントからログアウトされる問題を修正"

# https://github.com/fruitriin/misskey/pull/50
squash_merge riin/claude/2fa-register-key-auth-error-w3c1m5
git commit -a -m "fix(backend): パスワードレス+TOTP併用時のサインインをパスワード経由ではTOTPに統一"

# https://github.com/fruitriin/misskey/pull/49
# 2026-10-24 に fix-emojipicker-movebug-arrivenote (viewport の interactive-widget=resizes-content) を取り込んだ。両方そろわないと Android でピッカーが新着でずれる
squash_merge riin/fix/emoji-picker-resize-when-arrive-new-note
git commit -a -m "fix: 絵文字ピッカーを開いた後に背景更新やキーボード表示中の新着で動かないようにする"

squash_merge riin/claude/awesome-volta-vljoz9
git commit -a -m "fix(frontend): 接続切断Tipがモーダル表示中にクリックできない問題を修正"

# 2026-12-02: 上流 (https://github.com/misskey-dev/misskey/pull/18204) は、フォルダーを移ったときに選択を消すのを「編集モードのファイルだけ」にした
#   (選択モードではフォルダーをまたいで選べるよう残す)。MISTEMS は、ほかのフォルダーで選んだものが見えないまま操作できてしまうのを避けるため、
#   モードを問わずファイル・フォルダー・ルートの選択を消す方針を続ける。MkDrive.vue の watch(folder) が衝突するので、drive 側で解消する (rerere に記録済み)
#   フォルダーをまたいだ選択を残すなら、選択中のすべての項目が画面で確かめられるようにするのが条件
squash_merge riin/drive
git commit -a -m "fix(frontend): ドライブの選択状態持ち越しバグの修正"

squash_merge riin/fix/resync-charts-timeout
git commit -a -m "fix(backend): resyncCharts が statement timeout で失敗する問題を修正"

# unhandled rejection の leak 元 URL を特定する診断パッチ (本修正は URL 特定後)
squash_merge riin/fix/http-request-abort-timer
git commit -a -m "debug(backend): node-fetch の AbortError に request.url を含める診断パッチ"

# フォロー数が多いユーザーのホームタイムライン DB フォールバックが
# キャッシュ非ウォーム時に数秒〜十秒級の遅延を起こす問題の高速化 (LATERAL 方式)
# NOTE: buildQuery の引数の withCollectedChannelNotes? は、mkPostFormExtend (チャンネル連合) と合わせたときのためのもの (2026-11-13)。上流に出すときは外す
squash_merge riin/fix/timeline-dbfallback-lateral
git commit -a -m "perf(backend): フォロー数が多いユーザーのホームタイムライン DB フォールバックを高速化"

# FileServerService の errorHandler は /files/:key (drive) と /proxy/:url* (画像プロキシ) で
# 共有されているが、エラーログに発生元リクエストの情報が無く追跡できなかった問題の改善
# (MISTEMS 限定運用、upstream には出さない)
squash_merge riin/fix/file-server-error-log-context
git commit -a -m "fix(backend): FileServerService のエラーログにリクエスト情報を追加"

# System/UserWebhookDeliverProcessorService が同名ロガー('webhook')を使っていて
# ログの出自(system/user どちらか)が判別できず、System 側のエラーログにも
# webhookId が無かった問題の改善 (MISTEMS 限定運用、upstream には出さない)
squash_merge riin/fix/webhook-log-context
git commit -a -m "fix(backend): webhook 配送処理のロガーを system/user で区別し、失敗ログに webhookId を追加"

# X 埋め込み展開時、ダークテーマだと color-scheme 不一致で iframe の透過背景が白く描画される問題
# NOTE: ローカルブランチ (worktree: misskey-worktrees/fix-x-embed-color-scheme)。riin へ push したら riin/ プレフィックスに読み替えること
squash_merge fix-x-embed-color-scheme
git commit -a -m "fix(frontend): ダークテーマ時にX (Twitter) ポスト展開でカード周囲の余白が白く表示される問題を修正"

# [上流マージ済み・統合除外 2026-09-24] リモートノート掃除ジョブのカーソル永続化
# 本家 develop に misskey-dev#17957 として同等機能がマージされたため、MISTEMS 側のブランチは不要になった。
# 復帰条件: 本家実装が revert された場合のみ再検討
# squash_merge riin/perf/clean-remote-notes-cursor
# git commit -a -m "enhance(backend): cleanRemoteNotes のカーソルを Redis に永続化し前回の続きから再開するように"

# [上流マージ済み・統合除外 2026-09-24] クリーナーのタイムアウト耐性
# 上記 #17957 にタイムアウト耐性も含まれているため同時に除外
# squash_merge riin/fix/clean-remote-notes-delete-timeout
# git commit -a -m "fix(backend): リモートノートクリーナーのタイムアウト耐性を強化 (minId/idWindow/DELETE)"


# ---- 仮氏パーティ (misskey-dev の kakkokari-gtyih PR 取り込み) ----
# NOTE: ブランチはローカル party/* として整備済。riin へ push したら riin/ プレフィックスに読み替えること
# 詳細は 仮氏パーティ.md を参照

# iPhone PWA で音が鳴らないのを解消する必要がある
# https://github.com/misskey-dev/misskey/pull/16974
# squash_merge party/16974-multitab-sound
# git commit -a -m "複数タブでMisskeyを開いている場合、そのうちの一つだけでサウンドを再生するように"

# https://github.com/misskey-dev/misskey/pull/17770
squash_merge party/17770-reversi-timer
git commit -a -m "リバーシの制限時間がバックグラウンドで遅れる問題を修正"

# https://github.com/misskey-dev/misskey/pull/17158
squash_merge party/17158-htl-onboarding
git commit -a -m "ホームタイムラインが空のとき「みつける」やローカルに誘導するように"

# https://github.com/misskey-dev/misskey/pull/15049
squash_merge party/15049-announce-reset-reads
git commit -a -m "お知らせの既読をリセットできるように"

# https://github.com/misskey-dev/misskey/pull/17474
#squash_merge party/17474-drafts-menu
#git commit -a -m "投稿フォームの下書き・予約投稿メニューを整理"

# https://github.com/misskey-dev/misskey/pull/14933
squash_merge party/14933-bsky-embed
git commit -a -m "blueskyの投稿埋め込み表示に対応"

# https://github.com/misskey-dev/misskey/pull/16891
#squash_merge party/16891-follow-search
#git commit -a -m "フォロー・フォロワーを検索できるように"

# https://github.com/misskey-dev/misskey/pull/17758
# NOTE: custom-emojis.ts で「絵文字検索ひらカナ大統一」とコンフリクトする。
#       解消方針: PR の新 fetchCustomEmojis を採用し、ひらカナ正規化は setCustomEmojis 内に移設 (rerere 学習済)
# NOTE: perf/emojis-cache は party/17758-emoji-cache の上に積んだブランチで、17758 の変更をすべて含む (2026-11-11)。
#       /api/emojis の一覧を emojis/stats と同じ鍵でキャッシュする (gamelore で 1 回約 7,000 行・累計 10 億行超)。
#       2 行に分けて squash すると 17758 の変更が「両側の変更」として衝突するので、積んだブランチ 1 本で取り込む。
#       party/17758-emoji-cache を更新したら、perf/emojis-cache をその上に rebase し直してから統合すること。
#       perf/emojis-cache の上には feat/api-get-cdn を積んでいる。emojis-cache を更新したら、feat/api-get-cdn も載せ直すこと (2026-12-01)。
squash_merge riin/perf/emojis-cache
git commit -a -m "カスタム絵文字の更新をサーバーに確認してクライアントキャッシュを更新するように (/api/emojis の一覧のキャッシュを含む)"

# ---- 仮氏パーティ ここまで ----


# fix: instance チャートのリクエスト数のカラムを integer に広げる (migration あり。本番は適用済み)
# 2026-11-13 最新 develop へ載せ直した。バッファが増え続ける問題と値の丸めは本家 develop (70506ec9a3「チャートの保持上限に達した場合記録に失敗し続ける問題を修正」) で直ったので、
#   core.ts の try/catch とテストは外した。本家はカラムを広げない方針なので、カラムを広げる migration だけを残す
# NOTE: 2026-09-08 に覚えさせた core.ts の rerere の解消は古い (本家が消した buffer.filter の行を戻してしまう)。core.ts で rerere が効いたら中身を確かめる
squash_merge riin/fix/instance-chart-smallint-overflow
git commit -a -m "fix(backend): instance チャートのリクエスト数のカラムを integer に広げ、smallint の上限で頭打ちにならないように"

pnpm run build-misskey-js-with-types
git commit -a -m "misskey-js autogen 再生成 (仮氏パーティ統合後の整合)"

squash_merge riin/emojiDropUpload
git commit -a -m "feat(frontend): カスタム絵文字管理画面(β)の登録タブにドロップで絵文字を登録できるエリアを追加"

# https://github.com/fruitriin/misskey/pull/56
# NOTE: migration あり (note.userRenoteLock / note.moderationRenoteLock)。新 API (notes/renote-lock/*、admin/notes/renote-lock/*) の misskey-js autogen はブランチに含めてある
squash_merge riin/feat/renote-lock
git commit -a -m "feat: リノートロック (投稿者・モデレーターがノートのリノートと引用を禁止できるように)"

# https://github.com/fruitriin/misskey/pull/57
# NOTE: migration あり (note.lastFetchedAt / note.refetchedCount)。新 API (notes/refetch) の misskey-js autogen はブランチに含めてある
squash_merge riin/feat/remote-note-refetch
git commit -a -m "feat: リモートノートを TTL 付きで再取得し、リモート絵文字の更新を反映する"

# 複数ブランチのフロントエンドを本番に同居させ、管理画面 (/admin/frontend-variants) から切り替えて確認する
# 運用手順: docs/frontend-variants.md / サーバーでは pnpm build の後、再起動の前に FRONTEND_VARIANTS_REMOTE=riin node scripts/build-frontend-variants.mjs を実行する
squash_merge riin/feat/frontend-variants
git commit -a -m "feat: 複数ブランチのフロントエンドを本番に同居させ、管理画面から切り替えられるように"

# サーバーメトリクス (serverStats) の収集が 2 秒ごとに子プロセスを起動し、master の CPU の 5.3% を使っていた問題 (本番 CPU プロファイル 2026-11-08)
# Linux では /proc から直接読み、ウィジェットを見ている人がいないときは収集を止める。計画書: docs/2026-11-08-サーバーメトリクス収集の子プロセス廃止.md
squash_merge riin/perf/server-stats-no-spawn
git commit -a -m "perf(backend): サーバーメトリクスの収集で子プロセスを起動しないようにする"

# 2026-11-12 本家の develop (c08cecea8f「チャット履歴の取得時に必要ない情報の取得が行われていた問題を修正」) に同じ修正が入ったので外した (栄誉の殿堂へ)
## チャットの履歴 (chat/history) の取得で、getOne() に LIMIT が付かず、条件に合うメッセージを全件読んでいた問題 (gamelore の pg_stat_statements で約 7 億行、2026-11-11)
#squash_merge riin/perf/chat-history-limit
#git commit -a -m "perf(backend): チャットの履歴の取得で、1 件だけ読むようにする"

# お知らせのグループ (グループごとのタブ・未読バッジ・タブごとの非通知・表示順の並べ替え。migration あり)
# リノートロックとモデレーションログの種類・ja-JP.yml・misskey-js の autogen が隣り合わせで衝突する。両方を残し、autogen は生成し直す
# 2026-11-13 release/mkPages-mkDraggable の上に積んだ (並べ替えのハンドルが release の MkDraggable の pointerStart を使うため)。release を作り直したら、このブランチも載せ直す
squash_merge riin/feat/announcement-groups --base riin/release/mkPages-mkDraggable
git commit -a -m "feat: お知らせをグループに分けてタブで表示し、グループごとに非通知にできるように"

# 画像メニューに「リンクをコピー」「絵文字として確認」「アバターデコレーションとして確認」を追加し、確認のダイアログはドライブとツールからも開ける (frontend と locale)
squash_merge riin/feat/image-menu-copy-link-emoji-preview
git commit -a -m "feat(frontend): 画像メニューに「リンクをコピー」「絵文字として確認」「アバターデコレーションとして確認」を追加し、手元の画像でも確かめられるようにする"

# ローカルユーザーの凍結・解除で、知り得る全 SharedInbox を求めるために following をテーブルごと読み込み、JS で重複を除いていた問題
# 大きいサーバーでは OOM になる。出典: https://github.com/MisskeyIO/misskey/pull/598 (DISTINCT を DB に任せる考え方を参考にし、一括投入にした)
squash_merge riin/perf/suspend-shared-inbox-distinct
git commit -a -m "perf(backend): 凍結・解除時の SharedInbox の取得で、following を全件読み込まないように"

# /api/stats が note_reaction の全件 COUNT (gamelore で約 4,500 万行) を実行し、毎回 statement timeout で失敗するのでキャッシュも効かなかった問題
# 2026-11-12 に gamelore で Tencent Cloud から繰り返し呼ばれ、DB が詰まって遅延した。pg_class.reltuples の概算で返す。計画書: docs/2026-07-28-statsのリアクション数を概算に.md
squash_merge riin/perf/stats-reaction-count-estimate
git commit -a -m "perf(backend): /api/stats のリアクション数を pg_class.reltuples の概算で返す"

# Renote の元のノートが削除されていると、outbox のページ全体と /notes/:id/activity が 500 になる問題 (本家の脱CASCADE削除以降。2026-11-12 の点検で gamelore 44 件/日など)
# 計画書: docs/planning/2026-11-12-outboxのRenote元がないと500になる問題.md (outbox の statement timeout は調査中)
squash_merge riin/fix/outbox-missing-renote
git commit -a -m "fix(backend): Renote の元のノートがないと outbox と /notes/:id/activity が 500 になる問題を修正"

# チャットの履歴 (MkChatHistories) が表示中のタブから 10 秒ごとに chat/history を 2 回呼んでいた問題 (gamelore で 1 接続元が 1 日 7,764 回、2026-11-12)
# リアルタイムモードでは newChatMessage で取り直し、定期取得を 60 秒にする。計画書: docs/2026-11-12-チャットの履歴の定期取得を減らす.md
squash_merge riin/perf/chat-history-polling
git commit -a -m "perf(frontend): チャットの履歴を新着の通知で取り直し、定期取得の間隔を延ばす"

# Threads (facebookexternalua) からの POST /inbox が 401 になる問題 (2026-11-12 の点検で gamelore・favskey とも 1 日 2,000 件弱)
# 原因: 署名の Date のずれをライブラリの既定値 300 秒で弾いていた。Threads は配送が遅れても最初の Date のまま送ってくる。許容幅を前後 1 時間にする
# あわせて、inbox が 401 を返すときに理由を warn で出す (送り元と理由ごとに 10 分に 1 回)
# 計画書: docs/2026-11-12-Threadsからの受信が401になる問題の調査.md / fix/outbox-missing-renote と同じファイル (ActivityPubServerService.ts) を触るが、別の箇所
squash_merge riin/fix/inbox-threads-signature
git commit -a -m "fix(backend): inbox で Date が 5 分を超えて古い署名付きの要求を 401 にしていた問題を修正"

# my/clips で「もっと見る」を押すと同じクリップが出続ける問題。返ってきた件数が上限未満なら末尾と判定する
# 2026-11-12 外した (栄誉の殿堂へ)。本家の develop (1eabb21d69「クリップ一覧APIをページネーションに対応させる」) の API で、
# 最新 develop だけでもクリップが重複せず、末尾で「もっと見る」も消えることを確かめた (違いは末尾で空の要求が 1 回出るだけ)
#squash_merge riin/fix-clips-pagination
#git commit -a -m "fix(frontend): my/clips のページ送りの末尾判定を修正"

# アップロード前の画像の編集に、左右の回転を追加
squash_merge riin/feat/upload-image-rotate
git commit -a -m "feat(frontend): アップロード前の画像の編集に左右の回転を追加"

# DB サーバーの統計 (CPU・メモリ・ディスク・接続数) をウィジェットで見る。閲覧者がいる間だけ読み、管理画面で有効にするまでウィジェットの一覧に出さない。有効にすれば誰でも使える
# migration (DbServerStats) あり。DB サーバー側の収集スクリプトは ops-sub/db-server-stats/ (本番での実機確認待ち)
squash_merge riin/feat/db-stats-widget
git commit -a -m "feat: DB サーバーの統計を見るウィジェットを追加"

# 通知の画面を表示した時点で既読にし、バッジをサーバーの未読の状態にそろえる。
# バッジは readAllNotifications イベントでしか消えず、ストリームが切れている間に既読にするとイベントを取りこぼす、
# ページのキャッシュ (KeepAlive) から戻ると取得そのものが行われない、のどちらかで通知のタブへ移ってもバッジが残っていた。
# backend は i/notifications(-grouped) の markAsRead で既読にし終えてから応答する。既読にするのは「すべて」のタブだけ
squash_merge riin/fix/notification-badge-on-display
git commit -a -m "fix: 通知の画面を表示した時点で既読にし、バッジをサーバーの未読の状態にそろえる"

# 通知の時刻のメニュー (その時刻をタイムマシンで見る・通知を消す。通知を消す API notifications/delete を追加)
# 通知の時刻のクリック・右クリック、ノートとして出る通知 (メンション・返信・引用) はノートの時刻のメニューから出す。iOS は時刻の長押し
# release/FavstarTimemachineGapMarker の上に積んだブランチ (ノートの時刻のメニューとタイムマシンを使うため)。release を作り直したら、このブランチも載せ直す
# packages/frontend/src/utility/is-ios.ts は feat/hashtag-mute-menu と同じ中身で置いている (同じ内容の追加なので統合でぶつからない)。どちらかで変えたら、もう片方もそろえる
# MkNoteHeader.vue の iOS の長押しの処理は、feat/hashtag-mute-menu の MkHashtag.vue からの写し (ブランチの依存をなくすため共通化していない)
squash_merge riin/feat/notification-context-menu --base riin/release/FavstarTimemachineGapMarker
git commit -a -m "feat: 通知の時刻のメニューから、その時刻をタイムマシンで見たり、通知を消したりできるように"

# Play・プラグイン・ウィジェットのセーブデータを、設定の「その他」のスイッチで複数のデバイスで同期する (アカウントのレジストリ client/aiscriptStorage に領域ごとに置き、新しく保存したほうを採る)
# 設定のプロファイルのファイルへのエクスポート・インポートにもセーブデータを含める。設定のバックアップ画面に「バックアップは同期ではない」旨の説明を足す
squash_merge riin/feat/preferences-aiscript-storage
git commit -a -m "feat(frontend): Play・プラグイン・ウィジェットのセーブデータを、複数のデバイスで同期できるように"

# アンテナの新着に未読の印を付け、休止中のアンテナに「休止中」を表示する (上流で TODO のままの Antenna.hasUnreadNote を実装)
# 既読の時刻は antenna.lastUsedAt (antennas/notes を呼ぶたびに更新される) を使い、Redis のアンテナのタイムラインの最新のノートと比べる。migration なし
squash_merge riin/feat/antenna-unread-badge
git commit -a -m "feat: アンテナの新着に未読の印を付け、休止中のアンテナを表示する"

# ユーザーの選択 (MkUserSelectDialog) で、サーバーを指定しないときはローカルのユーザーを先に並べる。
# ローカルだけの検索と全体の検索を並べて行い、片方が失敗しても、もう片方の結果を出す。自分を除いてから件数をそろえる
squash_merge riin/feat/user-picker-local-first
git commit -a -m "enhance(frontend): ユーザーの選択でサーバーを指定しないときは、ローカルのユーザーを先に並べる"

# 絵文字ピッカーを開くときの待ち時間を減らす (カスタム絵文字とカテゴリが多いサーバーで、カテゴリの欄ごとに全件を走査していた問題)
# カテゴリごとの絵文字キーを custom-emojis.ts で一度だけ作ってキャッシュする
# リアクションピッカーの常駐と、押せない絵文字の判定の関数化は、上流の「絵文字ピッカーのインスタンスを使い回す」変更 (2026-12-04) が同じことをしたので外した
# 残りは、開くたびに作られる投稿フォームなどの絵文字ピッカーに効く
squash_merge riin/emoji-picker-resident
git commit -a -m "perf(frontend): 絵文字ピッカーのカテゴリごとの絵文字の一覧を、開くたびに作らないように"

# API の GET 対応と CDN キャッシュ (meta・stats・emojis・チャートなど、閲覧者によって結果が変わらない API を Web から GET で呼ぶ)
# perf/emojis-cache の上に積んだブランチ (絵文字の取得処理が emojis-cache のものなので)。emojis-cache を作り直したら、このブランチも載せ直す
# ほかのブランチの差分がこの変更の上に当たらないよう、最後に置く
# allowGet を足したブランチを統合したら、packages/frontend/src/utility/misskey-api-get.ts の一覧にも足す (足さないとフロントの unit test が落ちる)
squash_merge riin/feat/api-get-cdn --base riin/perf/emojis-cache
git commit -a -m "feat: 閲覧者によって結果が変わらない API を GET で呼び、CDN にキャッシュさせる"

# 本番で確認するフロントエンド variant の一覧。下の台帳の [統合待ち（要チェック）] から、frontend だけを変えるブランチを選ぶ。
# branch は riin (fruitriin/misskey) 上のブランチ名。mode を省略すると、この時点の HEAD に squash merge してビルドする。
# backend の変更を含むブランチは、本番の backend に反映されないので variant では正しく確認できない (コメントアウトして理由を残す)。
echo '# main-統合.sh が生成する。直接編集せず main-統合.sh を直すこと。
# (2026-11-12 clips-pagination・pages-mfm-toolbar・uploader-drag-handle は統合に入れた、または入っていたので外した)' > frontend-variants.yml
git commit -a -m "フロントエンド variant の一覧を更新"

# MISTEMS 独自の lint (packages/frontend/eslint.mistems.config.js)。開発と本番ビルドで挙動が変わる書き方などを検出する。
# 違反があれば、持ち込んだブランチと直し方を表示して止める (バージョンの更新とタグ打ちの前に止める)。
# mistems-main 上では直さず、表示されたブランチで直して push し、統合を最初からやり直すこと
if not node scripts/mistems-lint.mjs
    echo "エラー: MISTEMS lint に違反があります。上に表示したブランチで直して push し、main-統合.sh を最初から実行し直してください。スクリプトを終了します。" >&2
    exit 1
end

set MISVER 127
set file_path "package.json"
# JSONからversionを取得 -MISTEMS.XX を追加した新しいバージョンを作成
set current_version (jq -r '.version' $file_path)
set new_version "$current_version-MISTEMS.$MISVER"

# package.jsonのversionを新しいものに書き換え
jq --arg new_version "$new_version" '.version = $new_version' $file_path > tmp.json && mv tmp.json $file_path
npx prettier -w $file_path

# mistems-readme ブランチから README.md をコピー
git show riin/mistems-readme:README.md > README.md

echo "Version updated to: $new_version"
git commit -a -m "Version updated to: $new_version"

# tag が systems に push 済みなら MISVER の上げ忘れなので止める。
# 未 push なら -f で打ち直す (統合やり直し時に手動 git tag -d が不要になる)
if command git ls-remote --tags systems "refs/tags/$new_version" | command grep -q .
    echo "エラー: tag $new_version は既に systems へ push 済みです。MISVER を上げてください。" >&2
    exit 1
end
git tag -a -f "$new_version" -m "MISTEMS.$MISVER"



exit

--------------------------------------------------------
ここから自由帳.md

■ ローカルブランチ台帳 (2026-09-08 棚卸し。コミットが私たち名義のもの)

凡例 (行頭の作業進捗タグ。MISTEMS 軸 → 上流軸の順に併記):
[統合済み]       main-統合.sh で squash_merge 済み (mistems-main に入っている)
[統合待ち（要チェック）]       実装完了だが main-統合.sh に未収載 (統合するかの判断待ち含む)
[上流レビュー中] misskey-dev に PR 提出済み (OPEN)
[上流準備中]     misskey-dev へ提出予定・準備中 (PR 未提出、または DRAFT)
[上流マージ済み] misskey-dev に取り込まれた
[作業中]         実装・計画が進行中
[保留]           コンフリクト等で停止中
[退避]           バックアップ・素材の保管
[残骸]           整理対象
[運用]           常用インフラ (進捗の概念なし)
補足: 行中の [上流#n] は misskey-dev の Issue/PR 番号

◇ 統合・リポジトリ運用
[運用] mistems-main — 統合ブランチ本体 (origin/develop + 全機能 squash)
[運用] mistems-readme — README 配信元 (統合時に git show で取り込む)
[統合済み] add-claude-github-actions-1762310148415 — Claude GitHub Actions + mistems スキル (スキルの本籍)
[上流レビュー中] add-pnpm-permissions — .claude の pnpm パーミッション追加 [上流#17616]

◇ チャンネル・ノート表示
[統合済み] channelIndex — チャンネルだいたいぜんぶみるタブ
[統合済み] mkNoteExtend — チャンネル Renote の出所表示 + リノートティッカー
[統合済み] MkNoteDetailed-loadReplies — ノート詳細で返信を自動読み込み
[統合済み] feat/renote-lock — リノートロック [上流#17554 CLOSED → MISTEMS 向け。2026-10-24 最新 develop へ rebase し、引用リノートにもロックを適用。claude/renote-lock-feature-7J0NA から改名、PR#56]
[統合済み] feat/hashtag-mute-menu — ハッシュタグをメニューからミュート （正規表現で # タグだけに当てる） [2026-11-12 hashtag-mutable を作り直し、main-統合.sh に追加。2026-11-13 動作確認 OK]
[残骸] hashtag-mutable — ↑の作り直し前 (MkA の複製。MFM 描画の共通化と衝突)
[統合済み] fix/rss-fetch-safety — RSS の取得の安全化 (失敗した URL の記憶、ウィジェットのエラー表示、取り直しの間隔の下限)。取り直しの間隔は数値の入力欄、ステータスバーの設定画面にも URL のプレビュー、URL を変えたらすぐ取り直す [2026-11-12 safe-rss を作り直し、main-統合.sh に追加。2026-11-13 設定画面を直して動作確認 OK]
[残骸] safe-rss (safer-rss) — ↑の作り直し前

◇ 絵文字・リアクション
[統合済み] emojiDetailDialog — リアクションビューアに読み仮名など表示
[統合済み] emojiPickKanaConv — 絵文字検索ひらカナ大統一 (2026-10-23 からは feat/emoji-search-more-and-and に含めて統合)
[統合済み] feat/emoji-search-more-and-and — 絵文字の入力補助とピッカーで追加読み込みと AND 検索 (emojiPickKanaConv の上に積んだブランチ)
[統合済み][上流レビュー中] fix/emoji-picker-resize-when-arrive-new-not — ピッカーが新着でぴょこぴょこする問題 [上流#17773]
[残骸] fix-emojipicker-movebug-arrivenote — キーボード表示中にドロワーが新着でずれる問題 (viewport 対応) → 2026-10-24 に fix/emoji-picker-resize-when-arrive-new-note へ吸収

◇ 検索
[統合済み] search-enhance — ノート検索強化 (本文/CW 切替・UI 改善) + PGroonga 計画書
[統合済み] index-optimize — 検索インデックス最適化 (ユーザー・ハッシュタグの前方一致に text_pattern_ops)。2026-11-13 に本番で使われていないインデックス 25 個を消す migration を追加

◇ 投稿フォーム・エディタ・D&D
[統合済み] mkPostformExtend — 投稿フォーム機能拡張 (チャンネル宛先・センシティブ警告・既読同期ほか)。2026-11-12 に最新 develop へ載せ直し、チャンネル連合 (feat/channel-federation) を混ぜた。連合するチャンネルの目印はグローバル TL のアイコン (ti-whirl)。2026-11-13 動作確認 OK
[統合済み] mkPages — ページエディタ narrow タブ切替 (release 経由)
[統合済み] mkdraggable-animation — MkDraggable アニメーション + オートスクロール (release 経由)
[上流レビュー中] mkdraggable-pointerevents — MkDraggable の PointerEvents 対応 [上流#17535]
[統合済み] release/mkPages-mkDraggable, rebuild/mkPages-mkDraggable — ↑の統合用 release

◇ タイムマシン・ふぁぼったー
[統合済み][作業中] timemachine — タイムマシン本体 (release 経由で統合済み)。フィードバック対応計画書で改修中
[統合済み] favstar-rebased — ふぁぼったー (squash 済み、release 経由)
[統合済み] release/FavstarAndTimemachine — ↑2つの release。2026-11-11 に最新 develop へ載せ直し、統合は release/FavstarTimemachineGapMarker 経由になった。2026-11-13 にタイムマシンのツアーの見直し (サンプルのノートで各モードを操作しながら進む) と、ノートの時刻の右クリックメニューの統合をコミットし、feat/timeline-gap-marker → release/FavstarTimemachineGapMarker の順に積み直して push 済み
[統合済み] feat/timeline-gap-marker — スリープや WebSocket の切断でタイムラインに取りこぼした区間を歯抜けマーカーで示し、押すと補給する。実験的機能の設定 (fork PR#54)。2026-11-12 に既定をオンにした。2026-11-13 にマーカーのボタンを「下に読み込む」(上のノートを動かさない)「上に読み込む」(下のノートを動かさない) の 2 つにした。release/FavstarAndTimemachine の上に積んだブランチで、release 経由で統合 [2026-11-11 claude/confident-cerf-49qdy1 (mistems-main 96 派生) から作り直し]
[統合済み] release/FavstarTimemachineGapMarker — release/FavstarAndTimemachine + feat/timeline-gap-marker の統合用 release [2026-11-11 作成、main-統合.sh に追加、次回の統合から入る]

◇ タイムライン (FTT)
[統合済み] fix/fanout-timeline — FTTL 歯抜けバグ修正
[上流レビュー中] fix/fanout-timeline-redis-gap — Redis 中間ギャップを DB フォールバックで補完 [上流#17549]
[上流準備中] fix/fanout-timeline-toggle-purge — FTT トグル時に Redis をパージ [上流#17548 DRAFT]
[退避] preserve/fttl-untilid-fallback — untilId 範囲外 DB フォールバック改造の退避
[統合済み] fix/timeline-dbfallback-lateral — HTL DB フォールバックの LATERAL 高速化

◇ バックエンド運用・ログ (MISTEMS 限定多め)
[統合済み] annoy-logs-goneto-debuglevel — 正常系ログを debug レベルへ
[統合済み] fix/file-server-error-log-context — FileServer エラーログにリクエスト情報
[統合済み] fix/webhook-log-context — webhook ロガーの system/user 区別
[作業中] fix/slow-query-log-context — スロークエリログへのコンテキスト付与 (計画書のみ、実装これから)
[上流マージ済み] fix/page-content-debug-log — PageService の console.log 除去 [上流#17834 MERGED]
[統合済み] fix/http-request-abort-timer — AbortError 診断 + unhandled rejection 修正
[上流レビュー中] fix/inbox-jsonld-unrecoverable — Inbox LD-Signature の不要リトライ抑止 [上流#17615]

◇ DB パフォーマンス・チャート
[上流マージ済み] perf/clean-remote-notes-cursor — cleanRemoteNotes カーソル永続化 → 栄誉の殿堂へ（本家 #17957 で同等機能マージ）
[上流マージ済み] fix/clean-remote-notes-delete-timeout — クリーナーのタイムアウト耐性 → 栄誉の殿堂へ（本家 #17957 に含まれる）
[統合済み] fix/resync-charts-timeout — resyncCharts の statement timeout 修正
[上流レビュー中] fix/resync-charts-statement-timeout — ↑の上流 PR 用切り出し [上流#17778]
[統合済み][上流準備中] fix/instance-chart-smallint-overflow — instance チャート smallint 溢れ修正 [上流Issue#17930・PR これから]
  （fix/instance-chart-requests-overflow は同一コミットの別名）
[統合済み] perf/stats-reaction-count-estimate — /api/stats のリアクション数を reltuples 概算に (2026-11-12 gamelore の遅延の原因。最新 develop へ載せ直し) [2026-11-12 main-統合.sh に追加、次回の統合から入る]
[統合済み][作業中] fix/outbox-missing-renote — Renote の元のノートがないと outbox が 500 になる問題 (outbox の statement timeout は本番の EXPLAIN 待ち) [2026-11-12 main-統合.sh に追加、次回の統合から入る]
[統合済み] fix/inbox-threads-signature — Threads からの POST /inbox が 401 になる問題。署名の Date の許容幅を 300 秒から前後 1 時間に広げ、401 の理由を warn で出す [2026-11-12 main-統合.sh に追加、次回の統合から入る]
[統合済み] feat/db-stats-widget — DB サーバー統計ウィジェット (閲覧者がいる間だけ読む。管理画面で有効にするまで一覧に出さない。有効にすれば誰でも使える。収集は本番 3 台で稼働中 (2026-11-14、peer 認証)) [2026-11-12 claude/review-performance-widget-keMRa から改名、最新 develop へ載せ直し、main-統合.sh に追加]
[統合済み] perf/server-stats-no-spawn — サーバーメトリクス収集で子プロセスを起動しない (/proc 直読み・閲覧者がいないときは停止) [2026-11-08 main-統合.sh に追加、次回の統合から入る]
[上流マージ済み] perf/chat-history-limit — チャットの履歴の取得で getOne() に limit(1) を付け、全件を読まないようにする → 栄誉の殿堂へ (本家 develop c08cecea8f に同じ修正、2026-11-12)
[統合済み] perf/chat-history-polling — チャットの履歴を newChatMessage で取り直し、定期取得を 10 秒から 60 秒に (リアルタイムモード有効時) [2026-11-12 main-統合.sh に追加、次回の統合から入る]
[統合済み] perf/emojis-cache — /api/emojis の一覧を emojis/stats と同じ鍵でメモリにキャッシュ (party/17758-emoji-cache の上に積み、17758 の行を置き換え) [2026-11-11 main-統合.sh に追加、次回の統合から入る]

◇ 通知
[統合済み][上流レビュー中] fix/notification-unread-count — 通知残カウントバグ + 100 件打ち切り [上流#17530]
[退避] claude/issue-26-20260505-0757 — ↑の元となった fork Issue #26 の作業ブランチ
[統合済み] block-mentions-from-unfamiliar — 無名リモートユーザーからのメンション拒否
[統合済み] fix/notification-badge-on-display — 通知の画面を表示した時点で既読にし、バッジをサーバーの未読の状態にそろえる (ストリームの切断中やページのキャッシュから戻ったときにバッジが残る問題) [2026-12-01 main-統合.sh に追加、次回の統合から入る]

◇ 単発 fix
[統合済み][上流準備中] fix-textfile-encode — 添付テキストの文字コード UTF-8 化 [上流#17578 DRAFT]
[統合済み] fix-x-embed-color-scheme — X 埋め込みのダークテーマ白背景修正
[統合済み][上流レビュー中] fix/error-page-unhandled — エラー画面で操作不能 [上流#17533]
[上流レビュー中] error-page-escape — エラーページ HTML エスケープ (上流レビュー対応中)
[統合済み] drive — ドライブ選択状態持ち越しバグ
[統合済み] clips — クリップのレートリミット緩和
[作業中] ririca/instance-origin-decouple — instance_url meta から apiUrl/wsOrigin を導出

◇ 仮氏パーティ (他者 PR の develop 派生 rebuild。取捨は上の仮氏パーティのセクション参照)
[統合済み] party/14933-bsky-embed / 15049-announce-reset-reads / 17158-htl-onboarding / 17758-emoji-cache / 17770-reversi-timer
[保留] party/16891-follow-search / 16974-multitab-sound / 17474-drafts-menu — スクリプト上コメントアウト中
※ party/pr-* は上流 PR の生コピー (コミット他者名義) のため台帳対象外

◇ backup/*
[退避] backup/* — 2026-11-12 にすべて削除した

◇ 残骸候補 (整理対象)
[残骸] blank-image — 名前と無関係にタイムマシン開発の旧作業ブランチ
[残骸] renote-lock — mistems-main の MISTEMS.93 時点スナップショット (機能本体は feat/renote-lock)
[残骸] timeout — mistems-main の MISTEMS.103 時点スナップショット
[残骸] fanout-rebase / loadReplies-rebase / favstar-rebase / favstar-backup-01da813237 / tmp-release-FavstarAndTimemachine — rebase 作業の中間残骸
[残骸] release/mkPostExtendAndTimemachine / releate/clips-and-draggable (typo) — 旧 release 試行
[残骸] hoge / tmp / claudeImplement (同名 worktree の実体は add-claude-github-actions…) / release/mkPages-mkDraggablee — 独自コミットなし
[残骸] riin/ プレフィックス付きローカルブランチ 5 本 (riin/claude/2fa-register-key-auth-error-w3c1m5,
  riin/claude/awesome-volta-vljoz9, riin/claude/gallant-hamilton-1jmatx, riin/drive,
  riin/fix/emoji-picker-resize-when-arrive-new-note) — push/switch 時の事故で出来た残骸
  ※ 注意: rev-parse はローカルの riin/... を remote-tracking より先に解決するため、
     本スクリプトの squash_merge riin/... はこれらを掴む。現状 5 本ともリモートと同一 SHA で
     実害なし (2026-09-08 確認) だが、リモート更新でズレるので早めの削除を推奨


■ riin リモート専用ブランチ (2026-09-08 棚卸し。ローカルに対応ブランチが無いもの。タグは上の凡例と同じ)

◇ 統合・上流
[統合済み] emojiChotMiel — 絵文字ちょっと見えてほしい (ローカル削除済み。統合スクリプトは riin/emojiChotMiel を直接参照)
[上流レビュー中] mkdraggable-sp — MkDraggable タッチイベント追加版 [上流#17534]

◇ 構想・計画・素材
[統合済み] feat/channel-federation — チャンネル連合 (連合モードは none / public の 2 択)。2026-11-12 に mkPostFormExtend に混ぜたので、統合は mkPostFormExtend 経由。直すときは mkPostFormExtend で直す
[統合済み] feat/channel-federation-hashtag — チャンネル連合のハッシュタグ （#連合チャンネル_チャンネル名。ノートのハッシュタグ （AP の tag） と本文の付記に付け、同じハッシュタグのリモートの公開ノートと、ほかのサーバーの同じ名前の連合チャンネルのノートを収蔵する）。2026-11-13 に mkPostFormExtend へ fast-forward で混ぜた。同日、ハッシュタグのページから辿れるよう tag に入れ、付記をハッシュタグだけにした （From と URL をやめた）。チャンネル投稿・連合まわりは今後 mkPostFormExtend 1 本で扱う
[残骸] channel-federation / claude/channel-federation-plan-fqtna3 — ↑の作り直し前 (実装と、enum 方式に改稿した計画書)
[退避] speculative/owner-checksheet — 要オーナー確認事項の一括チェックシート
[退避] speculative/terms-drafts — 利用規約ドラフト (ペルソナ並列レビュー反映)
[退避] speculative/channelindex-hashtags-cleanup — MkChannelIndex の未使用宣言 cleanup 案
[退避] claude/renote-lock-feature-3xf6P — リノートロックの設計書
[退避] claude/checkout-time-machine-VvPem — タイムマシン追加ロジックの unit test 素材

◇ 実装ありだが未統合 (要チェック)
[統合済み] feat/pages-mfm-format-menu — MkPages のテキストブロックで $MFM ボタンから MFM 関数のメニュー （Phase 2。2026-11-12 に ＄ の補完と同じ一覧と ＄[タグ 意味] の表記に直した）。release/mkPages-mkDraggable の上に積んだブランチ [2026-11-12 claude/issue-26-20260510-1119 と variant/issue-26-20260510-1119 から改名して作り直し、main-統合.sh に追加]
[残骸] claude/issue-26-20260510-1119, variant/issue-26-20260510-1119 — ↑の作り直しの素材 (古い mistems-main 派生)
[統合済み（別ブランチ）] claude/misskey-pr-34-continue-5YwvL — 添付ファイル D&D を専用ハンドルからの操作に変更 （fork PR#34 続き）。同じ機能 （専用ハンドルからの並べ替え・reorderItems） が release/mkPages-mkDraggable 経由で mistems-main に入っているので統合しない [2026-11-12 確認。fork PR#41 は OPEN のまま]
[統合済み] feat/remote-note-refetch — リモートノート再取得の改善 [2026-10-24 最新 develop に作り直し、claude/remote-emoji-refetch-2nbU9 から改名、PR#57。旧 PR#35・#55 は close]
[上流マージ済み] fix-clips-pagination — my/clips ページネーション末尾判定の修正 → 栄誉の殿堂へ (本家 develop 1eabb21d69 の API で解決済み、2026-11-12 に統合から外した)
[統合済み] feat/announcement-groups — 2026-11-13 release/mkPages-mkDraggable の上に積み直し、並べ替えのハンドルを pointerStart にした。お知らせのグループ (グループごとのタブ・未読バッジ・非通知・表示順。migration あり) [2026-11-11 main-統合.sh に追加。2026-11-13 表示順をお知らせ全体で 1 つにし、コントロールパネルの一覧の項目をドラッグや矢印で入れ替える形に直した (表示順を振り直す migration を追加)]
[統合済み] feat/image-menu-copy-link-emoji-preview — 画像メニューに「リンクをコピー」「絵文字として確認」「アバターデコレーションとして確認」を追加し、ドライブ・ツールからも手元の画像で確かめられる [2026-11-11 main-統合.sh に追加、2026-12-15 アバターデコレーションと手元の画像に拡張]
[統合済み] perf/suspend-shared-inbox-distinct — 凍結・解除時の SharedInbox の取得で following を全件読み込まない [2026-11-12 main-統合.sh に追加、次回の統合から入る]
[統合済み] feat/upload-image-rotate — アップロード前の画像の編集に左右の回転を追加 [2026-11-12 最新 develop へ rebase、main-統合.sh に追加。2026-11-13 動作確認 OK]
[統合済み] feat/notification-context-menu — 通知の時刻のクリック・右クリック (iOS は長押し) から、その時刻をタイムマシンで見たり、通知を消したりできる。release/FavstarTimemachineGapMarker の上に積んだ [2026-12-01 main-統合.sh に追加、次回の統合から入る]
[統合済み] feat/api-get-cdn — 閲覧者によって結果が変わらない API (meta・stats・emojis・チャート・連合・継続率・ハッシュタグ) を Web から GET で呼び、CDN にキャッシュさせる。perf/emojis-cache の上に積んだ [2026-12-01 main-統合.sh の最後に追加、次回の統合から入る]
[統合済み] feat/preferences-aiscript-storage — Play・プラグイン・ウィジェットのセーブデータを複数のデバイスで同期する (設定の「その他」でオン)。設定のプロファイルのエクスポート・インポートにも含める [2026-12-03 main-統合.sh に追加、次回の統合から入る]
[統合済み] feat/antenna-unread-badge — アンテナの新着に未読の印 (管理画面・選択メニュー) を付け、休止中のアンテナに「休止中」を表示する。アンテナ画面を離れるときにも既読にする [2026-12-03 main-統合.sh に追加]
[作業中] feat/drive-direct-upload — ドライブ直接アップロード (R2 署名付き URL とマルチパート)。API・処理・フロントは実装済み、ブラウザでの確認と R2 の本番手順が残り [2026-11-12 最新 develop へ載せ直し]
[保留] readble-message-ratelimitservice — レートリミットメッセージの可読化 (統合スクリプトでコメントアウト中・要コンフリクト修正)

◇ 吸収済み・置換済み (リモート削除候補)
[残骸] sync-channel-lastread — チャンネル既読同期 → mkPostFormExtend に吸収
[残骸] systems/swap-cw — CW⇔本文入れ替え (prefix 事故名) → mkPostFormExtend に吸収
[残骸] claude/hide-channel-timeline-button-t64Bp — チャンネルで LTL 投稿ボタンを隠す → mkPostFormExtend の設定に発展
[残骸] dragable-attachfile-mkpostform / claude/issue-25-20251122-1244 — 添付ファイル並べ替えの旧版
[残骸] claude/exciting-keller-rkmsvy — 絵文字ピッカー修正の旧版 (統合済み版の前身)
[残骸] claude/fix-database-queries-i0dvC — fix/clean-remote-notes-delete-timeout へ cherry-pick 済み
[残骸] claude/issue-19-20251105-0248 / -0535 — 自動「もっと見る」の試行 (後継の fix/timeline-moreview は本家 misskey-dev#16754 でマージ済み。栄誉の殿堂を参照)
[残骸] claude/issue-21-20251105-0636 / -1607 — タイムマシン初期実装 (現行 timemachine に置換)
[残骸] claude/issue-23-20251121-0356 / -0425 / -20251122-1241 / -1247 — クリップページネーションの試行 (fix-clips-pagination が後継)
[残骸] claude/readme-mistems-main-sync-ac8grd — README 同期の旧作業 (mistems-readme 運用に置換)
[残骸] channel-function-description — チャンネルのフォロー/お気に入り説明 → channelIndex に統合
[残骸] streamIndicator — WS 切断メッセージ自作版 (kakkokari 版を統合済み)
[残骸] customEmojiManager2I-mistems / customEmojiMetakey / emojiUnicordYomiFix — 絵文字管理・ヨミ修正の旧作業 (2025-10)
[残骸] fix-safari-toplevelawait-workaround — Safari toplevel await の一時ワークアラウンド

◇ 2023〜24 年の旧ブランチ (リモート削除候補)
[残骸] chore/be-buildchain / -2 / -3、feat/launch-standalone-frontend、feat/pro-emoji-editor、
       feature/colorize-channel-post-form、feature/default-post-target-detect-from-path、
       feature/emoji-detail-picker-show-more-info、feature/post-channel-everywhere、
       fix/backend-script-start、fix/lint-error-post-form、fix/route-drive-folder (+ -picked)、
       fix/ruby-justify、refactor/develop-local-reload、refactor/notes、story/mkNote

◇ push 事故 (リモート削除候補)
[残骸] riin/claude/2fa-register-key-auth-error-w3c1m5、riin/claude/awesome-volta-vljoz9、
       riin/claude/gallant-hamilton-1jmatx、riin/drive、riin/fix/emoji-picker-resize-when-arrive-new-note
       — サーバー上に "riin/" 二重プレフィックス名で出来たブランチ (ローカルの riin/ 残骸を push した事故)。
       中身は正規ブランチと同じ。`git push riin --delete '<名前>'` で削除可

※ 別名 (ローカル台帳のエントリと同一コミットなので個別掲載しない):
   safe-rss = safer-rss / favstar = favstar-rebased /
   fix/emoji-picker-resize-when-arrive-new-note = ローカル …-new-not /
   mkPostFormExtend = ローカル mkPostformExtend (2026-11-13 にそろえた)

--------------------------------------------------------

■ 栄誉の殿堂
本家の方に入ったのでもう不要
後始末: ここへ移したら、ショーケース PR (systems) とレビュー PR (riin) を閉じ、riin と systems のリモートからブランチを消す。消す前の SHA はここに書き残す
2026-11-13 の後始末: PR を閉じた（systems #78、riin #53・#27）。riin から消したブランチと SHA は
  fix-clips-pagination 9b3b768c2d / perf/clean-remote-notes-cursor ee3a540470 / fix/clean-remote-notes-delete-timeout db5723d5df /
  perf/chat-history-limit 04ae5e8bcd / claude/fix-database-queries-i0dvC 4c776f2bbf (systems には元から無かった)。
  ローカルのブランチと worktree も消した (perf/clean-remote-notes-cursor のローカルは 1c9a315980 で、riin と中身が違っていた)。fix/clips-pagination の検証環境の volume も消した

riin/fix-clips-pagination — my/clips のページ送りの末尾判定の修正
  → 本家 develop 1eabb21d69「クリップ一覧APIをページネーションに対応させる」で clips/list が untilId でページ送りするようになり、
  最新 develop だけで同じクリップが出続ける問題は起きない (2026-11-12 に確認して統合から外した)。


riin/fix/timeline-moreview — タイムライン自動「もっと見る」
  → 本家 misskey-dev#16754「一部のページでもっと見るが自動で行われないバグの修正」で同じ内容がマージ済み。
riin/fix-channel-menu — チャンネルメニューの「新規作成」の遷移先修正
  → 本家 misskey-dev#16816「ヘッダーメニューのチャンネルからチャンネルを新規作成の遷移先修正」で同じ内容がマージ済み。
riin/fix/mkpoll-ReferenceError — MkPoll の集計完了後の挙動と ReferenceError の修正
  → 本家 misskey-dev#16646「MkPollの集計完了後の挙動がおかしいのを修正」で同じ内容がマージ済み。
  上の 3 本は統合待ちのまま残っていたが、2026-10-23 の確認で上流に入っていると判明。リモートブランチは削除済み。
  ローカルに refs/backup/2026-10-23-merged-upstream/ 以下の ref として退避してある。

riin/perf/clean-remote-notes-cursor + riin/fix/clean-remote-notes-delete-timeout
  cleanRemoteNotes のカーソル永続化 + タイムアウト耐性強化。
  → 本家 misskey-dev#17957 (2026-09 develop マージ済み) で同等のカーソル永続化が実装されたため
    MISTEMS.110 で統合から除外 (2026-09-24)。
  復帰条件: 本家 #17957 が revert された場合のみ再検討。

riin/perf/chat-history-limit — チャットの履歴の取得で getOne() に limit(1) を付ける (gamelore で約 7 億行を読んでいた、2026-11-11)
  → 本家 develop のコミット c08cecea8f「チャット履歴の取得時に必要ない情報の取得が行われていた問題を修正」(2026-11-12) で、
    ChatService.ts が同じ内容になった。MISTEMS.118 で統合・デプロイしたが、次の統合から外す (2026-11-12)。

riin/enhance/emoji-grid-keyshortcuts (2025-10-02, "EmojiGrid MacのCommand Keyで操作できるようにする")
→ 1週間後の misskey-dev#16621 (2025-10-09, develop統合済み)
  「[カスタム絵文字beta]MacのCmdキー対応とCtrl/Cmd+Arrowキー対応」が
  Ctrl/Cmd 両対応でより上位互換な形で同一課題を解決したため squash_merge から除外。
  復帰条件: develop 側から #16621 相当の実装が失われた場合のみ再検討。
  （2026-07-31 main-統合.sh 実行時にコンフリクトして判明、リモートブランチは削除済み）


----------------------------------------------------------------

■ CHANGELOG
CHANGELOG 127
- ほかのサーバーの、このサーバーの誰にもフォローされていないユーザーのリノートが届かず、リノート数と通知が欠ける問題を修正

CHANGELOG 126
- 画像メニュー・ドライブ・ツールから、画像を絵文字やアバターデコレーションとして確かめられるようになった
- ヘッダーのチャンネル一覧に色の帯が付き、お気に入りのチャンネルを並び替えられるようになった
- 連合チャンネルの改善
  - ノートの投稿・削除・投票の更新を、仲間のサーバーにも直接配るようになった
  - 仲間のサーバーのハッシュタグのタイムラインを読んで、取りこぼしたノートを取り込むようになった
  - ノートが届いているサーバーを画面に出すようになった
- 開いたアンテナの未読の印が、その場で消えるようになった
- ユーザーのノート一覧で、返信を含めない設定でも他人への返信が表示されることがある問題を修正
- パフォーマンスの改善
  - 絵文字ピッカーを開くときの待ち時間を減らした

CHANGELOG 125
- 通知の時刻をクリック・右クリック (iOS は長押し) したメニューから、その時刻をタイムマシンで見たり、通知を消したりできるようになった
  - ノートの時刻のメニューも、iOS の長押しで出るようになった
- アンテナの一覧で、新着のあるアンテナに未読の印が付き、休止中のアンテナに「休止中」と出るようになった
- Play・プラグイン・ウィジェットのセーブデータを、複数のデバイスで同期できるようになった
  - 設定の「その他」で有効にする。設定のプロファイルのエクスポートにも含める
- ユーザーの選択で、サーバーを指定しないときはこのサーバーのユーザーを先に並べるようになった
- 通知の画面で未読バッジが消えないことがあるのを修正
- ハッシュタグのミュートのメニューが、iOS の長押しでも出るようになった
- パフォーマンスの改善
  - サーバーの情報・カスタム絵文字の一覧・統計・チャートなど、見る人によって結果が変わらない API を GET で呼ぶようにし、CDN にキャッシュさせる
  - 絵文字の一覧のキャッシュが、ほかのプロセスで絵文字が変わったときに古いまま残る問題を修正

CHANGELOG 124
- リモートのノートを取り直した結果が、リロードしなくても画面に出るようになった

CHANGELOG 122
- 連合チャンネルのハッシュタグのページで、同じハッシュタグのチャンネルがすでにあれば、そのチャンネルへ案内するようになった
- DB サーバーのパフォーマンスウィジェットのグラフが時刻に沿って流れ、DB サーバーごとに分けて見られるようになった
- タイムラインの歯抜けマーカーの見た目と動きを調整
  - ボタンを「上の続きからもっと」「下の続きからもっと」の全幅の行にし、1 回の読み込みは 1 ページずつにした
  - 「下の続きからもっと」で、下のノートの位置がずれる問題を修正
  - タイムラインのアニメーションが再生されなくなっていた問題を修正
- iOS でアプリを切り替えて戻ったときに、画面が上へずれたままになる問題をもうちょっと修正
- デッキで開いた絵文字の管理画面で、ドロップエリアにファイルを落とせない問題を修正

CHANGELOG 120
- 連合チャンネル機能の改善
  - チャンネルの「だいたいぜんぶみる」で、連合チャンネルに目印が付き、連合チャンネルだけに絞れるようになった
  - ほかのサーバーの連合チャンネルのハッシュタグから、同じハッシュタグのチャンネルをすぐ作れるようになった
  - 収蔵したノートの末尾にあるチャンネルのハッシュタグを表示しないようにした
  - 連合チャンネルへの投稿は、公開範囲によらず常に連合するようになった
- DB サーバーのパフォーマンスウィジェットを、管理画面で有効にすれば誰でも使えるようにし、英訳を追加

CHANGELOG 119
- 連合チャンネル機能
  - 設定はチャンネルごと
	- 連合が有効になっているチャンネルは全てPublic投稿になります
- タイムマシンのUIを調整、使い方の説明を追加
- アップロード前の画像の編集で、左右に回転できるようになった
- Misskey PagesでMFMの入力ツールバーをちょっと改善
- RSSウィジェット・RSSステータスバーを大幅に改修
- DB サーバーのパフォーマンスウィジェットを追加 (管理画面で有効にすると、誰でも使える)
- お知らせに並び順を持たせられるようになった
- ハッシュタグを右クリックしてミュートするメニューが復活
- パフォーマンスの改善
  - サーバーの統計 (/api/stats) のリアクション数を概算で返す
  - チャットの履歴を新着の通知で取り直すようにし、定期的な取得を減らした
  - ハッシュタグの入力補完が高速になった
	- 使われていないDBのindexを削除
- リノートの元のノートが削除されていると、連合先からの投稿一覧 (outbox) の取得がエラーになる問題を修正
- Threads からの配送が遅れて届くと受け取れない問題を修正

CHANGELOG 118
- パフォーマンスの改善
  - カスタム絵文字の一覧の取得をキャッシュし、絵文字が変わったときだけデータベースから読むように (サーバーの負荷を下げた)

CHANGELOG 117
- タイムラインをもっと見れなくなるバグを修正

CHANGELOG 116
- お知らせのタブグループ化機能追加
- 画像メニューに「リンクをコピー」と「絵文字として確認」を追加
- タイムラインの切断中追加読み込み
- 絵文字の入力補完で、IME の変換中に候補を選べない・候補が消える問題を修正
- リモートのノートを再取得するときに、リアクションの数と付けたユーザーも相手のサーバーから取り込むように (取り消しも反映)
- パフォーマンスの改善
  - サーバーメトリクスの収集で子プロセスを起動しないようにし、サーバーの負荷を下げた
  - チャットの履歴の取得を高速化
  - ドライブの使用量の集計を高速化

CHANGELOG 115
- リノートロック: 投稿者とモデレーターが、ノートのリノートと引用を禁止できるように
- リモートのノートを、古くなったら再取得できるように (リモート絵文字の更新も反映)
- 絵文字の入力補助とピッカーで、候補の追加読み込みと、スペース区切りの AND 検索に対応
- 絵文字ピッカーの検索で、ひらがな・カタカナに加えて、大文字・小文字と全角・半角も区別しないように
- 絵文字ピッカーを開いている間に、新着ノートでピッカーが動く問題を修正 (Android でキーボード表示中のずれも)
- スマホで、投稿フォームの添付ファイルを並べ替えられない問題と、アップロード中の並べ替えハンドルの位置を修正
- 絵文字パレットの設定で、並べ替え中に一番上の行の末尾が振動する問題と、スマホで並べ替えられない問題を修正


CHANGELOG 104
- お知らせの既読をリセットできるように
- 複数タブでMisskeyを開いている場合、そのうちの一つだけでサウンドを再生するように
- ホームタイムラインが空のとき「みつける」やローカルに誘導するように
- リバーシの制限時間がバックグラウンドで遅れる問題を修正
- blueskyの投稿埋め込み表示に対応
- フォロー数が多い(50人以上いる)ユーザーを対象に、タイムライン構築の内部処理を変更（高速化）
- ダークモードで X.com の埋め込みに余白が白く出るのを修正
- メンションのオートコンプリート高速化


CHANGELOG 97
- 検索のINDEX最適化
- ドラッグアンドドロップでウィジェットが設定・削除できなくなったデグレを修正


CHAGELOG 96
- クリップボードからのテキスト添付のエンコードがutf-8になったが表示のときにエンコード指定がない問題の修正
- パスワードレス+TOTP併用時のサインインをパスワード経由ではTOTPに統一
-  絵文字ピッカーを開いた後に背景更新で動かないようにする
- 接続切断Tipをクリックすると後ろに判定が抜けるのを修正
- 投稿フォームでセンシティブワードを警告・ハイライト表示
- ドライブの選択状態をフォルダを越えて持ち越してしまうバグの修正（たぶん）
- MkPagesのプレビューが横幅が足りないとき段落ちするのを修正（タブ化）
- 検索のUIが読みにくかったのが改善
- 検索のUIに期間指定今日と直近３日のショートカットを追加

MISTEMS は個人開発です。現在支援によって生計を支えています
より長く活発な改善を続けるため、よろしければOFUSE等で支援お願いします
https://ofuse.me/memberships/4681 https://ofuse.me/memberships/2610

