---
name: rebase-to-develop
description: ブランチを最新の origin/develop からの派生に作り直す。mistems-main ベースのブランチ（他機能が混入）を develop 派生に切り出す場合と、古い develop ベースのブランチを最新 develop にリベースする場合の両方に対応する。"/rebase-to-develop"、"develop に乗せ直す"、"develop 派生に"、"rebase して"、"ブランチを最新にしたい" 等の発話で起動する。
---

# rebase-to-develop

ブランチを最新の `origin/develop` からのクリーンな派生に作り直すスキル。そのブランチ固有の変更だけを含み、オーナーがいつでも本家 misskey へ PR を出せる状態に保つことが目的。本家への PR は AI の側から出さず、提案もしない (CLAUDE.md の禁止事項 7)。

## 入力

```
/rebase-to-develop riin/claude/awesome-volta-vljoz9
/rebase-to-develop riin/fix/some-old-branch
```

ブランチ名を引数で指定する。worktree が存在すればそこで作業し、なければ一時 worktree を作成する。

## ケース判定

`git fetch origin` で最新を取得した後、ブランチの状態を自動判定する。

```bash
git merge-base <branch> origin/develop
git merge-base <branch> mistems-main
git log origin/develop..<branch> --oneline
```

| ケース | 判定条件 | 操作 |
|--------|----------|------|
| A. mistems-main ベース | mistems-main との merge-base が develop との merge-base より新しい、または固有コミットに他の MISTEMS 機能のコミットメッセージが混在 | 差分方式 |
| B. 古い develop ベース | develop から派生しているが merge-base が古い | rebase 方式 |
| B'. B でコンフリクト頻発 | rebase 中に 2 回以上コンフリクトが発生 | 圧縮して再 rebase |

判定に自信がない場合はユーザーに確認する。

## ケース A: 差分方式（mistems-main ベース → develop 派生）

mistems-main 上に積まれたブランチから固有の変更だけを取り出して、develop から作った一時 worktree に当てる。`develop-review-pr` スキルの手順 2・3 と同じ方式である。

`git stash` は使わない。stash はコミット済みの変更を退避しないので、`git reset --hard` と組み合わせると固有の変更が消える。stash は全 worktree で共有されるので、別のセッションの変更を取り出すおそれもある。

### 手順

1. **固有の変更をすべてコミットして riin に push しておく** — ブランチの worktree に未コミットの変更があれば、先にコミットする。手順 3 の差分は `riin/<branch>` から取るので、push していない変更は含まれない
2. **バックアップと起点の確認** — 起点は、件名が `Version updated to:` の最新のコミットである。それより前のコミットは、他の MISTEMS 機能である
   ```bash
   git fetch riin <branch>
   git rev-parse riin/<branch>   # push 前の SHA として記録する
   git branch backup/<名前>-<YYYYMMDD> riin/<branch>
   git log --format='%H %s' origin/develop..riin/<branch> | grep -m1 'Version updated to:'   # 起点
   git log --oneline <起点>..riin/<branch>   # 固有のコミットだけが並ぶこと
   ```
   起点が見つからないときや、固有でないコミットが混ざるときは、先へ進まずユーザーに確認する
3. **一時 worktree に差分を当てる**
   ```bash
   git worktree add --detach <一時 worktree> origin/develop
   git diff --binary <起点> riin/<branch> > <scratchpad>/<名前>.diff
   git -C <一時 worktree> -c rerere.enabled=false apply --3way --index <scratchpad>/<名前>.diff
   ```
4. **結果判定**
   - コンフリクトなし → 変更ファイルの確認（後述）をして `git -c rerere.enabled=false commit` でコミットし、force push (ユーザーの承認は不要)。push は `git push riin HEAD:refs/heads/<branch> --force-with-lease=<branch>:<push 前の SHA>`
   - コンフリクトあり → コンフリクト分析へ（後述）。ours が develop、theirs が機能の側である

### 変更ファイルの確認

次の 2 つの一覧を比べる。

```bash
git diff --name-only <起点> riin/<branch>
git -C <一時 worktree> diff --cached --name-only origin/develop
```

2 つ目にしかないファイルがあれば、他の変更が混ざっている。1 つ目にしかないファイルは、同じ変更が develop に既に入っている場合だけ問題ない。説明のつかない違いがあれば、push せずにユーザーに報告する。

## ケース B: rebase 方式（古い develop ベース → 最新 develop）

develop から派生しているが、ベースが古いブランチを最新 develop にリベースする。

### 手順

1. **操作前のコミットハッシュを記録**
2. **固有コミット数を確認**
   ```bash
   git log origin/develop..<branch> --oneline | wc -l
   ```
3. **rebase 実行**
   ```bash
   git rebase origin/develop
   ```
4. **結果判定**
   - 成功 → force push (ユーザーの承認は不要)
   - コンフリクト 1 回 → 通常のコンフリクト解決フローへ
   - コンフリクト 2 回以上 → ケース B' へ遷移

## ケース B': 圧縮して再 rebase

複数コミットがあるブランチで rebase 中にコンフリクトが繰り返し発生する場合、コミットを 1 つに圧縮してから再 rebase する。コンフリクト解決が 1 回で済むようになる。

### 手順

1. **rebase を中止**
   ```bash
   git rebase --abort
   ```
2. **コミットを 1 つに圧縮**
   ```bash
   git reset --soft $(git merge-base HEAD origin/develop)
   git commit -m "<元のコミットメッセージを要約>"
   ```
3. **再 rebase**
   ```bash
   git rebase origin/develop
   ```
4. **結果判定**
   - 成功 → force push (ユーザーの承認は不要)
   - コンフリクトあり → 今度は 1 回だけなので通常のコンフリクト解決フローへ

## コンフリクト分析

コンフリクトが発生した場合、以下の情報を報告する:

1. **コンフリクトしたファイル一覧**
2. **原因の推定** — `main-統合.sh` の squash_merge エントリを参照し、コンフリクトしたファイルを変更している他のブランチを特定する
   ```bash
   # 各 squash_merge ブランチについて
   git diff origin/develop..<other-branch> --name-only | grep <conflicted-file>
   ```
3. **選択肢の提示**
   - 手動でコンフリクトを解決して続行
   - コンフリクト元のブランチに統合する（基本概念が既存 MISTEMS の拡張である場合）
   - 中止して元のコミットハッシュに復元

## 特殊ケース

### 統合ブランチ (mistems-main) の作り直しで riin/release/* がコンフリクトした場合

mistems-main を最新 origin/develop から作り直す（main-統合.sh の実行・再実行に相当する）過程で `riin/release/*` ブランチの squash merge がコンフリクトしたら、その場しのぎで解決して終わりにせず **rebuild-release-branch スキル** を呼び出して release ブランチ自体を再構成する。

### 上流が大きく破壊的な変更を加えていた場合

rebase 対象ブランチが変更しているファイル・機能を、上流 (origin/develop) が削除・別実装への置き換えなどで大きく書き換えていた場合（例: MkImgPreviewDialog → MkLightbox 化）、その場でコンフリクトを解決し続けない。**そのブランチはスキップ（統合から除外）し、ユーザーとペアで統廃合の方針を決める**。

- main-統合.sh の該当エントリはコメントアウトし、理由と復帰条件をコメントで残す
- ローカルの rebase 途中成果は作り直しの素材として残してよい（push はしない）

## force push

riin の自分のブランチへの force push は、ユーザーの承認なしに行ってよい (CLAUDE.md の「force push」)。そのかわり、次のことを守る。

- push 前の SHA を記録し、`git branch backup/<名前>-<YYYYMMDD> riin/<branch>` でバックアップの ref を作る
- push 後の報告に、push 前の SHA、バックアップの ref、新しい SHA を書く (`git reset --hard <SHA>` で戻せる)

push の前に、riin と systems の develop を origin/develop にそろえる。手順は `develop-review-pr` スキルの手順 1 と同じで、どちらも fast-forward だけで済むことを確かめてから push する。

```bash
git push riin origin/develop:refs/heads/develop
git push systems origin/develop:refs/heads/develop
git push riin <branch> --force-with-lease
```

`--force-with-lease` を使い、他者の push を上書きしないようにする。

develop を先にそろえるのは、mistems/mistems のショーケース PR の差分を正しく保つためである。PR の差分の起点は base と head の merge-base で、head への push のときに取り直される。機能ブランチを先に push すると、systems の develop がまだ古いので、差分に上流のコミットが混ざる。

## 後処理

- 既存の PR がある場合は PR 番号とリンクを報告する。riin のレビュー用 PR と、mistems/mistems のショーケース PR (`gh pr list -R mistems/mistems --head <branch>`) の両方を確かめる
- 一時 worktree を使った場合は削除する
- mistems-readme メンテナンスの要否を判定する（下記）

### mistems-readme メンテナンスの要否

この作業の過程で `main-統合.sh` を変更したかを確認する。変更の典型例:

- ブランチ名の変更・作り直しに伴う squash_merge エントリの書き換え
- 統合から外したエントリのコメントアウト（「上流が大きく破壊的な変更を加えていた場合」）
- NOTE・コンフリクト解消方針コメントの追記

| main-統合.sh | 対応 |
|------|------|
| 変更あり | mistems-readme ブランチの README（変更点リスト・埋め込みスクリプト）が乖離するため、**mistems-readme スキル** を続けて実行するかユーザーに確認する |
| 変更なし | 何もしない（README は main-統合.sh にのみ追随する） |

続けて実行しない場合（複数ブランチをまとめて rebase している途中など）は、引き継ぎに「mistems-readme 未実行」と 1 行残す。

## スキル修正時の反映

このスキルを修正したら、**claudeImplement worktree** (`misskey-worktrees/claudeImplement`、ブランチ `add-claude-github-actions-1762310148415`) の同ファイルにも反映してコミットし、riin へ push する。mistems-main は統合のたびに origin/develop へ reset されるため、統合ブランチ側の `.claude/` 変更はコミットしても次回統合で消える（スキルの本籍はこのブランチで、main-統合.sh 経由で mistems-main に取り込まれる）。

## 経験の記録
（実行時に任意で追記）
