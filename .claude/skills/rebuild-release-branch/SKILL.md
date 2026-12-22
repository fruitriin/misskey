---
name: rebuild-release-branch
description: main-統合.sh 実行中に riin/release/* ブランチがコンフリクトしたとき、統合ブランチ (mistems-main) 上でその場しのぎに解決するのではなく、release ブランチを構成する元の機能ブランチを特定し、rebase-to-develop スキルで各機能ブランチを最新 origin/develop に乗せ直してから release ブランチを再構成して push するスキル。"/rebuild-release-branch"、"releaseブランチを作り直す"、"release のコンフリクトを元ブランチで直す"、"統合で release がコンフリクトした" 等の発話、および main-統合.sh 実行中に riin/release/* の squash merge がコンフリクトした場面で起動する。
---

# rebuild-release-branch

`riin/release/*` ブランチ（複数の機能ブランチを束ねたリリース用ブランチ）が `main-統合.sh` の squash merge でコンフリクトしたとき、**元の機能ブランチ側を修正して push する**スキル。

## なぜ統合ブランチ上で解決してはいけないか

mistems-main 上でコンフリクトを解決すると rerere に記録され次回は自動解決されるが、release ブランチ自体は古い develop ベースのまま残る。すると:

- develop が進むたびに同じ箇所が毎回コンフリクトする（rerere が効かない環境では毎回手作業）
- release ブランチと機能ブランチの内容が乖離していき、どれが正か分からなくなる
- 機能ブランチが古い develop ベースのままになり、いつでも本家に PR を出せる状態を保てない（出すかどうかはオーナーが決める。CLAUDE.md の禁止事項 7）

根本対応は「機能ブランチを最新 develop に rebase → release ブランチを最新 develop から再構成」である。

## 入力

```
/rebuild-release-branch riin/release/FavstarAndTimemachine
```

引数なしで起動された場合は、直前の統合作業でコンフリクトした `riin/release/*` ブランチを対象とする。

## 処理フロー

### 0. 統合の続行と release 作り直しは両方やる

統合中に release がコンフリクトしてこのスキルが起動された場合、「統合をその場で通す」と「release を作り直す」は二者択一ではなく**両方実施する**。

- コンフリクトが rerere で自動解決されている場合（マーカー残存なし・unstaged のまま停止）は、解決内容を検証したうえで `git add` → スクリプト記載のコミットを実行し、当日の統合はそのまま通してよい
- ただしそれで終わりにせず、**必ず手順 1〜6 で release ブランチを作り直す**。作り直さない限り release は古い develop ベースのままなので、次回の統合で同じコンフリクトが再発する
- 統合をやり直すために `git reset --hard` で巻き戻す前に、未コミットの変更（`.claude/` を含む）が無いことを `git status` で確かめる。あれば先にコミットする

### 1. 構成ブランチの特定

release ブランチがどの機能ブランチから構成されているかを以下の順で調べる:

1. **main-統合.sh のコメント** — squash_merge エントリの直前・直後のコメントに構成が書かれていることが多い（例: `# riin/favstar (favstar-rebased を採用・リネーム済) + riin/timemachine`）
2. **マージコミット** — `git log --merges --oneline riin/release/<name>` でマージ元ブランチ名を確認
3. **ブランチ名からの推定** — 例: `FavstarAndTimemachine` → `riin/favstar` + `riin/timemachine`。`git branch -a | rg -i '<キーワード>'` で実在を確認

特定した構成ブランチ一覧をユーザーに提示し、認識が合っているか確認してから先へ進む。

### 2. バックアップ作成

```bash
git branch backup/release-<name>-$(date +%Y%m%d) riin/release/<name>
```

### 3. 機能ブランチを最新 develop に乗せ直す

各構成ブランチについて **rebase-to-develop スキル** を呼び出して最新 `origin/develop` 派生に作り直し、force push まで完了させる（バックアップと報告は rebase-to-develop の「force push」の節に従う）。

構成ブランチのうちコンフリクトの原因になっているものだけでなく、**全構成ブランチを乗せ直す**。一部だけ新しいと release 再構成時に機能ブランチ同士のベース差でまたコンフリクトする。

上流が構成ブランチの変更対象を大きく書き換えていた場合（ファイル削除・別実装への置き換え等）は、rebase-to-develop スキルの「上流が大きく破壊的な変更を加えていた場合」に従い、**そのブランチをスキップしてユーザーとペアで統廃合の方針を決める**（main-統合.sh の該当エントリはコメントアウトし、理由と復帰条件を残す）。

### 4. release ブランチの再構成

最新 develop から作り直し、rebase 済みの機能ブランチを順にマージする:

```bash
git switch -c <一時ブランチ> origin/develop && \
  git merge --no-ff riin/<feature-1> && \
  git merge --no-ff riin/<feature-2>
```

ここで発生するコンフリクトは**機能同士の真のコンフリクト**なので、ここで解決する（例: 両機能が paginator.ts の同じ位置にプロパティを追加 → 両方残す）。解決内容は機能間の統合コミットとして release ブランチに残る。

ブランチの作成とマージは、必ず `&&` でつなぐ。ブランチの作成に失敗したとき（`tmp` と `tmp/xxx` のような名前の衝突など）に、元のブランチ上でマージが実行されるのを防ぐためである。

rerere が過去の解決を適用したときは、次のことを確かめる。

- 両側のほぼ同じ処理が重複していないか。`.vue` は vue-component-reviewer agent でレビューする
- 見覚えのない変更が入っていても、`git log -S <識別子>` で出どころを確かめてから誤りと判断する。確かめずに `git rerere forget` しない
- 統合側で後から当てた修正（vue-tsc 対応など）は、rerere の解決に含まれない。必要なら作り直しに加える
- rerere を使わずに解決したいときは、`git -c rerere.enabled=false` を付けて実行する

### 5. 検証

旧 release と新 release の「develop に対する固有 diff」を比較し、意図しない差分（機能の欠落・余計な混入）がないか確認する:

```bash
git diff $(git merge-base backup/release-<name>-<date> origin/develop) backup/release-<name>-<date> --stat
git diff origin/develop HEAD --stat
```

次のことを確認して報告する:

- ファイル一覧が一致していること（＋コンフリクト解決分の差）
- 同じ 2 つの diff を `--numstat` でも比べ、ファイルごとの行数が大きくずれていないこと。数十行ずれたファイルは、マーカーの混入や解決ミスを疑う
- コンフリクトのマーカーがツリー全体に残っていないこと（`git grep -l '^<<<<<<<' -- packages`）。1 ファイルに複数のコンフリクト領域があることもある
- `pnpm --filter frontend typecheck` が通ること。本家がファイルを削除して置き換えた場合、機能ブランチ側の動的 import はコンフリクトにならずに壊れ、`TS2307 Cannot find module` で初めて分かる

### 6. push と後片付け

`riin/release/*` への force push は、ユーザーの承認なしに行ってよい (CLAUDE.md の「force push」)。手順 2 のバックアップ ref があることを確かめてから実行し、push 前の SHA・バックアップの ref・新しい SHA を手順 5 の検証結果と一緒に報告する。検証で説明のつかない差分が残るときは、push せずにユーザーに報告する:

```bash
git push riin HEAD:refs/heads/release/<name> --force-with-lease
```

push 後:

- mistems-main 側の統合を再実行（またはコンフリクトした squash merge からやり直し）して、コンフリクトが解消されたことを確認する
- rerere に旧解決が残っていて新しいマージ結果と食い違う場合は `git rerere forget <file>` で消す
- 一時ブランチ・古い backup ref の削除はユーザーに確認してから行う

## スキル修正時の反映

このスキルを修正したら、**claudeImplement worktree** (`misskey-worktrees/claudeImplement`、ブランチ `add-claude-github-actions-1762310148415`) の同ファイルにも反映してコミットし、riin へ push する。mistems-main は統合のたびに origin/develop へ reset されるため、統合ブランチ側の `.claude/` 変更はコミットしても次回統合で消える（スキルの本籍はこのブランチで、main-統合.sh 経由で mistems-main に取り込まれる）。

## 経験の記録
（実行時に任意で追記）

- 2026-07-21: `riin/release/FavstarAndTimemachine` が `packages/frontend/src/utility/paginator.ts` でコンフリクト（**本家 develop の itemRemovalDelay (#17708, TransitionGroup 廃止)** と timemachine 側の allowPartial が同位置に追加。当初 FTTL 修正由来と誤記していたが `git log -S itemRemovalDelay` で本家由来と確認済み）。このときは統合ブランチ上で両方残す解決を行い rerere に記録したが、本来はこのスキルの手順で release を再構成すべきケース。
- 2026-07-21: `riin/release/mkPages-mkDraggable` を本スキルの手順で再構成。機能同士の真のコンフリクト（page-editor/common.ts と page-editor.el.text.vue の `dragStartCallback` → `pointerStartCallback` 改名 × mkPages のツールバー追加）は rerere の過去解決が正しく適用された。
- 2026-07-22: FavstarAndTimemachine の paginator.ts コンフリクトが予告通り再発（前日に統合側で解決したのみで release 未再構成だったため）。rerere は自動解決するがファイルをステージしないため、統合スクリプトは「未解決」として停止する。この再発を受けて手順 0（統合続行 + release 再構成の両方を必須化）を追加。
- 2026-07-27: `riin/release/mkPages-mkDraggable` の MkUploaderItems.vue コンフリクト（develop の uploader 大改修 × MkDraggable 化）を統合側で解決後、本スキルの手順で構成ブランチ rebase → release 再構成を実施。同日 `riin/mkPostFormExtend` は上流の書き換わりが大きすぎたため統合からスキップ（あとで作り直す方針、main-統合.sh にコメントアウトで明記）。
