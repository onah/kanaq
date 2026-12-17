# 前提・背景

- 開発環境はmacだが、通常良く利用する業務マシンはWindows
- 業務マシンは通常操作（エディタ、ブラウズ、オフィス操作）には十分なスペックを備えているが開発はしていない
  - ディスクが潤沢に利用できず、開発系作業は、別途Linuxでコード確認などを行うことが多い
  - 今回はいったん対象から外して良い
- Windwosだがターミナルも効率よく利用したい
- ファイラーやyaziを活用しているが、検索やfzf,zoxideによるディレクトリ移動の後、日本語モードになっているのが煩わしい
- エディタはこれまでvscodeやgvimを利用しているが、コンソール上のnvimに移れる可能性を探っている（軽さ優先）
- AI系ツールは現状Github Copilot(vscode)が主流だが、claude codeに移行する予定がある。
  - M365Copilotやその他AIブラウザ経由のAIチャットも活用
- cdの移動やfzf, zoxideを十分に活用したいが、フォルダは日本語フォルダが多いため、migemo検索がしたい
- bookmark もfzf類似インターフェースに流す感じで選択されたURLを開くようなものが望ましいが、URLだけでなくタイトルやタグなど（日本語含む）でも検索したい

# 設計方針

- fzfのインターフェースと類似したmigemo検索ができるツールが望ましいのではないか
- cdの移動やzoxide類似の移動が、日本語フォルダでもmigemo検索ができるようなツール
- bookmark管理もインターフェース部分は同じツールに任せ、インプットとアウトプットを加工するツール

# 決定事項（2026-10-12）

## 名前

- プロジェクト名: **kanaq**（kana + query。日本語の文字列をアルファベット（ローマ字）で問い合わせる道具）
- 実行ファイル
  - `kanaq`: migemo 系を1つに統合し、サブコマンドで分ける（`filter` / `walk` / `complete`）
  - `kanaq-bm`: ブックマーク（タイトル取得で HTTP/TLS が必要になり重いため別 exe）
- 普段打つ短い名前は、シェル側のエイリアスで付ける（yazi の `y`、zoxide の `z` と同じ考え方）
- データの保存場所: `ProjectDirs::from("com", "onah", "kanaq")`（既存の `com.onah.bookmark_launcher` から移し替える）
- リポジトリ: 新規作成はせず、今のリポジトリを作り変えて名前を変える（履歴を残す）

## 対象環境

- Windows（非力な VPC）が主対象。PowerShell は 5.1 と 7 の両方に対応する
- PowerShell 側は薄くし（fzf を起動して結果を受け取るだけ）、データの処理は Rust 側に寄せる
- キー入力ごとの負荷を小さく保つ（候補の読みは事前に作成して使い回す）

## 構成

```
kanaq/
├── Cargo.toml           workspace
├── crates/
│   ├── migemo-core/     ライブラリ: 読み・検索・辞書の読み込みとキャッシュ
│   ├── kanaq/           exe: filter / walk / complete
│   └── kanaq-bm/        exe: list / open / add
├── shell/
│   ├── powershell/      1つのモジュール (.psm1)
│   ├── zsh/
│   └── fish/
└── docs/
```

## 移行手順（各ステップを1コミット）

1. TUI（`bookmark_launcher`）の撤去。撤去前の状態にタグ `tui-final` を付ける
2. 辞書の場所の決定とキャッシュの読み込みを `migemo-core` に移す（重複の解消）
3. `crates/` と `shell/` への移動（ファイルの移動のみ）
4. `migemo-fzf` と `migemo-complete` を `kanaq` のサブコマンドに統合する
5. 名前の変更（リポジトリ名、データの保存場所の移し替え）

# 進捗（2026-10-12 時点）

上の「決定事項」は決めた当時の記録として残し、実際の状態はこの節にまとめる。

## 完了したこと

- 移行手順 1〜5 はすべて完了
  - TUI は撤去済み（最終状態はタグ `tui-final`）
  - リポジトリ名は `onah/kanaq`、データの保存場所は `com.onah.kanaq`
- `kanaq complete`（シェルの Tab 補完）を zsh の既定の動きに寄せた
  - 先頭一致を優先し、なければ部分一致
  - `.` で始まる名前は、入力が `.` で始まるときだけ候補にする
  - 読みで一致した候補に文字の共通部分がないとき（`te` → `test/` と `テスト/`）に、入力を消さない
- 検索の規則の改善（詳細は `docs/migemo_ja.md` の 6-4）
  - 数字と記号は1文字をそのまま読みとして扱う（`202610_te` → `202610_テスト`）
  - 読めない末尾に母音を含む入力はローマ字とみなさない（`github` が「定義」に一致しない）
- 単語をまたぐ検索（2026-12-14、詳細は `docs/migemo_ja.md` の 6-6）
  - スペースで区切った各語がすべて一致すれば採用する（`this pen` → `This Is A Pen`）
  - ASCII 部分だけ、fzf のようなあいまい一致を許す（`TIPen` → `This Is A Pen`）。連続一致より下に並べる
  - あいまい一致は `kanaq filter` のみ。日本語の読みには適用しない（誤ヒットが増えるため）。Tab 補完は無効
- `kanaq annotate`（2026-12-17）：各行に読みのローマ字を2列目として付け足す。照合は fzf の通常の検索に任せる（下の「fzf の通常検索との統合」）
- `kanaq-cd`：引数で検索語を渡せる（`j keihi`）。候補が1件なら fzf を開かずに移動する
- zsh への組み込み（2026-12-17）：fzf 標準の Ctrl-T / Alt-C と zoxide（`kanaq-z` / `kanaq-zi`）。下の「zsh への組み込み」
- PowerShell への組み込みと `kanaq walk`（2026-12-17）：下の同名の節。実機では未確認
- `kanaq-bm`（ブックマーク）：`list` / `path` / `open` / `add` / `remove` とシェル連携（`bm` / `bme`）
- 自動テスト：`cargo test` に加え、疑似端末で zsh を動かす `tests/zsh-completion.zsh` と `tests/zsh-bookmarks.zsh`

## 現在の構成

```
kanaq/
├── crates/
│   ├── migemo-core/     ライブラリ: 読み・検索・辞書の読み込みとキャッシュ・データの保存場所
│   ├── kanaq/           exe: filter / complete / annotate / walk
│   └── kanaq-bm/        exe: list / path / open / add / remove
├── shell/
│   ├── powershell/      kanaq-cd.ps1 / kanaq-bm.ps1 / kanaq-fzf.ps1 / kanaq-z.ps1 / cd-completion.ps1（モジュール化は未実施）
│   ├── zsh/             kanaq-cd.zsh / kanaq-bm.zsh / kanaq-fzf.zsh / kanaq-z.zsh / _cd / _kanaq_files
│   └── fish/            cd.fish
├── tests/               zsh-completion.zsh / zsh-bookmarks.zsh / zsh-fzf.zsh
└── docs/
```

## kanaq-bm の設計

- 画面と検索は fzf と `kanaq filter` に任せ、`kanaq-bm` はデータの出し入れだけを行う
- データは `bookmarks.toml`。旧 TUI の形式をそのまま読める
  - 各項目の `type` 欄は残す（今はブックマークだけに対応。将来ほかの種類を足せるように）
  - タグは省略可。設定は `add --tag` で行う
- 編集（名前やタグの変更、並べ替え）は、エディタでファイルを直接開いて行う（`bme`）
  - `kanaq-bm` による更新は変える値だけを書き換えるので、手書きのコメントや書式は残る
  - 保存は一時ファイルに書いてから置き換える（途中で止まっても壊れない）
- `add` で `--title` を省くと、ページのタイトルを取得する
  - 文字コードはヘッダー → `<meta charset>` → UTF-8 の順に判断する（Shift_JIS のページにも対応）
  - 取得に失敗したらドメイン名をタイトルにする
- `open` は既定のブラウザで開き、開いた回数を数える（`list` の並び順に使う）
  - 環境変数 `KANAQ_BM_OPENER` で開くプログラムを差し替えられる（テストでも使用）
- HTTP と TLS を含むため、`kanaq` 本体とは別の exe にしている（`kanaq` 約 0.8MB、`kanaq-bm` 約 3.9MB）

## fzf の通常検索との統合（2026-12-17）

fzf の通常の動き（ファイルを探しながら、見つかった分から順に表示して絞り込む）を、migemo でも使えるようにする。

- fzf には照合方法を差し替える仕組みがない。`kanaq filter` + `reload` の方式は、先に候補をすべて集める必要があり、キー入力ごとに kanaq を起動し直す
- そこで `kanaq annotate` は、各行に読みのローマ字を2列目として付け足すだけにし、照合は fzf の通常の検索に任せる

```
find . -type d | kanaq annotate |
  fzf --delimiter '\t' --nth 2 --accept-nth 1 --color nth:dim
```

- 読みの列は、元の行のかな・漢字の部分だけをローマ字に置き換えたもの（`経費/2026` → `keihi/2026`）
  - ASCII・記号・辞書にない漢字はそのまま残す。fzf の検索対象を読みの列だけにしても、数字や IME で打った漢字で一致する
  - 綴りはヘボン式（`shi` / `chi` / `tsu` / `fu` / `ji`）。`si` などの別の綴りでは一致しない
- fzf の `--with-nth` で読みの列を隠すと、検索の対象からも外れる。そのため、読みの列は `--color nth:dim` で薄く表示する
- `--accept-nth` が必要なため、fzf 0.60 以降を前提にする
- 入力が途切れたときにだけ出力をまとめて書き出す（探しながら表示できるようにしつつ、書き出しの回数を減らす）
- 元の行はバイト列のまま出力する（UTF-8 でないパスも壊さない）

### `kanaq filter` との使い分け

| | `annotate` + fzf の検索 | `filter` + reload |
|---|---|---|
| 探しながらの表示 | できる | できない（先にすべて探す） |
| キー入力ごとの処理 | 軽い（fzf の検索だけ） | kanaq を毎回起動する |
| 検索の正確さ | fzf のあいまい検索（誤ヒットはやや多い） | migemo の規則どおり（綴りの揺れを吸収、誤ヒットは少ない） |
| 向いている用途 | 配下のファイルやフォルダ全体（Ctrl-T、Alt-C）、zoxide | ブックマーク、Tab 補完、候補の少ない一覧 |

- 誤ヒットはやや増えるが、許容する（2026-12-17 決定）
  - `--exact` を既定にしたり、別の綴りの読みも列に足したりする中間案は採らない
- fzf のような画面を自作し、`filter` の照合で絞り込む案は保留する
  - 自作すれば誤ヒットは減る。一方で、Windows の端末の扱いや fzf の機能の作り直しが重く、一度撤去した TUI（`tui-final`）を作り直すことになる
  - `annotate` を実際に使ってみて、精度が足りないと分かったら改めて検討する（照合は `migemo-core` をそのまま使える）

### zsh への組み込み（2026-12-17）

- `shell/zsh/kanaq-fzf.zsh`：fzf 標準の Ctrl-T / Alt-C はそのまま使い、候補を出すコマンド（`FZF_CTRL_T_COMMAND` / `FZF_ALT_C_COMMAND`）の出力を `kanaq annotate` に通し、`*_OPTS` に読みの列を検索するオプションを足す
  - 利用者が自分のコマンド（`fd` など）を設定していれば、それも `kanaq annotate` に通す。空文字で無効にしている場合は触らない
- `shell/zsh/kanaq-z.zsh`：zoxide の記録（`cd` の監視と頻度の計算）は zoxide に任せ、選び方だけを変える
  - `kanaq-z`：選んだ結果を見せずに移動するため、fzf の完全一致（`--exact`）で照合し、頻度の高い順に最初の一致へ移動する。zoxide と同じく、最後の語はパスの最後の部分（の読み）に含まれる必要がある
  - `kanaq-zi`：fzf のあいまい検索。同点は頻度の高い順。検索語を渡して一致が1件なら fzf を開かない
- テスト：`tests/zsh-fzf.zsh`（偽の zoxide を使い、利用者の環境に依存しない）

### PowerShell への組み込みと `kanaq walk`（2026-12-17）

- `kanaq walk`：配下のファイルとフォルダを、浅い順（同じ深さでは名前順）に1行ずつ出力する
  - PowerShell で探索すると、非力なマシンでは遅い。また、5.1 には `GetRelativePath` がない。そのため、探索も Rust 側に寄せた
  - `.git` と `node_modules` は既定で除く（`--exclude` で置き換え）。`--dirs` でフォルダだけを出す
  - シンボリックリンクとジャンクションは一覧に出すが、中には入らない（Windows のユーザーフォルダにあるジャンクションでの無限ループを避ける）
  - 出力は 50ms ごとに書き出す（長い探索の途中でも fzf に表示される）
  - mac で約 10.5 万件の探索が約 0.2 秒（`find` は約 0.38 秒）
- `shell/powershell/kanaq-fzf.ps1`：Ctrl+t（パスの挿入）と Alt+c（移動）。`Set-KanaqFzfKeyHandler` で割り当てる
  - fzf には `FZF_DEFAULT_COMMAND` として `kanaq walk | kanaq annotate` を一時的に渡し、fzf に実行させる。プロセス間のパイプが PowerShell を通らないので、5.1 の文字コードの問題と、パイプの遅さを避けられる
  - fzf は `$env:SHELL` があればそれでコマンドを実行する（pwsh だと、引用符で囲んだプログラムのパスを `&` なしで実行できない）。そのため `--with-shell 'cmd /s/c'` で cmd.exe に固定する
- `shell/powershell/kanaq-z.ps1`：zsh 版と同じ `Invoke-KanaqZ` / `Invoke-KanaqZi`。`z -` は PowerShell 7 のみ（5.1 の `Set-Location` は `-` を扱えない）
- `kanaq-cd.ps1` の探索も `kanaq walk` に置き換えた
- PowerShell のスクリプトは、開発環境で動かせないため未確認

# 今後の課題

- **PowerShell 5.1 への対応と Windows 実機での確認**（業務マシンで使う前に必要）
  - PowerShell のスクリプトは、開発環境（mac）に PowerShell がないため、まだ一度も動かしていない
  - 5.1 の文字コードの扱い（外部コマンドへのパイプが ASCII、`Set-Content` が CP932）への対応は済み（実機では未確認）。`GetRelativePath` を使う箇所は `kanaq walk` に置き換えてなくした
  - `kanaq-fzf.ps1` / `kanaq-z.ps1` も含め、実機で動作を確認する
  - `shell/powershell/` のスクリプトを1つのモジュール（`.psm1`）にまとめる
- zsh 側（`kanaq-cd.zsh` / `kanaq-fzf.zsh`）も `find` から `kanaq walk` に替えるか検討する。浅い順に出るので、fzf で近いフォルダが先に見える
- **あいまい検索（fuzzy）と migemo を組み合わせた採点**
  - ASCII だけのあいまい一致は実装済み（上の「単語をまたぐ検索」）。残りは日本語の読みとの組み合わせ
  - 途中を飛ばした入力（`2026te` で `202610_テスト`）に一致させるため。読みに飛び飛びの一致を許すと誤ヒットが増えるので、方法から検討が要る
  - 子音で終わる短い入力（`test` → `te`）が、関係のない名前にも一致しやすい問題を改善するため
- 母音のない文字が続く入力（`abcd`）は、読みの分解が `a` だけに縮み、`a` を含む項目に一致する（以前からの挙動）

# 範囲外・将来の構想

- 独自 IME（Rust 製、Windows 標準 IME の置き換え）：kanaq とは別のプロジェクトとして扱い、
  ここでは進めない。検討の内容は `docs/ime_idea_ja.md`
