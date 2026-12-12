# ちいこま 〜ちいさくてかわいいコマンド集〜 (`chi-koma`)

```text
ﾁｲ(・∀・)ｺﾏ!! : ちいさくてかわいい Emacs コマンド集
```

**ちいこま（chi-koma）** は、日々の Emacs 生活の「ちょっとした不便」を気持ちよく解決するための、ちいさくてかわいい独立型 Elisp コマンドシリーズです。

* **1ファイル1機能のシンプル設計**：欲しいコマンドだけを選んで導入できます。
* **設定ファイルを汚さない**：`custom-set-variables` による自動書き込みは行わず、設定は自分の `init.el` でクリーンに管理できます。
* **統一された対話 UI**：確認画面はすべて `(y:決定 / n:やり直し・次へ / c:ｷｬﾝｾﾙ)` の 1 キー即反応で操作できます。

---

## 📦 収録コマンド一覧

| ファイル名 | 概要 | 主な用途 |
| :--- | :--- | :--- |
| **`chi-shrink-image.el`** | **軽量メモ画像ビューア & Orgリンクコピー** | 高解像度 JPG を極限まで軽量化して隣のウィンドウに常駐表示。元画像への Org リンクもワンキーでコピー。 |
| **`chi-external-open.el`** | **PDF・画像の外部アプリ起動** | 閲覧中の PDF や画像（軽量メモモード中の元画像を含む）を外部ビューアや編集ソフトで即座に開き直す。 |
| **`chi-multiline-prompt.el`** | **長いプロンプトの自動2段表示** | `completing-read` の長い質問文やパスを2段表示に整形し、入力行をスッキリ見やすくする。 |
| **`chi-org-refile-copy-reverse.el`** | **Org-Refileのリバースコピー＆逆順プロンプト表示** | 元の見出しを残したまま、リファイル先見出しの一番上（先頭）へコピー。逆順実行時のプロンプト表示も分かりやすくする。 |
| **`chi-kill-ring-mode.el`** | **独立型・並び替え＆ピン留め対応クリップボード** | 純正 `kill-ring` と干渉しない第2のクリップボード。`dired` 風の複数選択並び替え、流れていかないピン留め、直接編集、期間ローテーション保存に対応。 |

---

## ✨ 各コマンドの特徴と使い方

### 1. `chi-shrink-image.el`（軽量メモ画像ビューア）
わたしは普段、使い捨てのメモ用紙などに書いたメモをスマホで撮影して、Org-Modeのバッファの横にそのメモ画像のバッファを並べて見ながらテキスト化しています。画像はだいたいJPGで保存しています。しかしEmacsはJPGのファイル開くだけでキー操作などがなんか重くなるので、このコマンドで軽量化しています。`image-mode`のキーバインドはだいたい空いているので、ワンストロークのキーでバインドしています。実行すると、どのくらいメモリが解放されたかをミニバッファで報告してくれますので、心も軽くなります。また、なんとなく思いついてメモ用紙になぐり書きしたキャラクターイラストなど（オリジナル妖怪など）は、画像ファイルのまま残しておいて、Org-Roamでそのキャラ（オリジナル妖怪など）のノードを作ってリンクを貼り、自分専用のキャラ図鑑（『Xanadu』というゲームのマニュアルに巻末付録のような形で掲載されていた、「モンスターマニュアル」というマニュアル中マニュアルみたいな感じ、と書けばお分かりになっていただけるかもしれません）みたいにしているんですが、その画像ファイルリンクを作るためにいちいちDiredに戻らなくていいように、ファイルリンクのコピー機能もつけました。

#### 具体的な挙動
Emacs で数MB〜数十MBの高解像度 JPG をそのまま開くとメモリを大量消費しますが、外部ツール（`vipsthumbnail` または ImageMagick の `convert`）を使って軽量な一時画像へ縮小し、ウィンドウサイズにフィットさせて表示します。バッファを閉じると一時ファイルも自動削除されます。

* **依存ツール**：`libvips`（`vipsthumbnail` 推奨・爆速）または `ImageMagick`（`convert`）
* **コマンド**：
  * `chi/shrink-current-image-buffer`：現在開いている画像バッファを軽量メモモードに差し替え
  * `chi/dired-open-shrunk-image`：Dired 上から元画像を一度もメモリに読み込まず直接軽量オープン
  * `chi/copy-original-image-org-link`：軽量表示中の画像から、**元の高画質ファイルへの Org リンク**をコピー
    * 引数なし：`[[file:/full/path/to/image.jpg]]`（絶対パス）
    * `C-u` 付き：`[[file:../rel/path/to/image.jpg]]`（基準バッファを選べる相対パス・3行表示 UI 対応）

> **💡 `C-u` での幅調整**：`C-u`（または `C-u [画像の幅（px）`）を付けて実行すると、プレビューを見ながら納得いくまで幅（px）を調整でき、確定した幅が **Emacs 終了までのデフォルト値** になります。init.elを勝手にいじらないようにしている仕様です。Emacs終了までは色々試せるので、ちょうどいい幅が分かったら、init.elの(setq chi/shrink-image-default-width [幅（px）])に書きこんでください。

---

### 2. `chi-external-open.el`（PDF・画像の外部アプリ起動）
わたしは普段、使い捨てのメモ用紙などに書いたメモをスマホで撮影して、Org-Modeのバッファの横にそのメモ画像バッファを表示して転記しています。そのメモ用紙にいっぱいメモが書いてあると、テキスト化するのが途中でめんどくさくなります。そういうときはこのコマンドで外部ソフトを起動し、メモを取った部分を塗り潰して消しておいて、あとでつづきの作業ができるようにしています。

#### 具体的な挙動
`chi-external-open.el`は、現在開いている PDF や画像ファイルを外部のビューアや画像編集ソフトに丸投げして開きます。`chi-shrink-image` で軽量表示中のバッファから実行した場合は、一時ファイルではなく**元の高画質ファイル**を直接外部ソフトに渡します。

* **コマンド**：
  * `chi/open-in-external`：デフォルトの外部ソフトで開く
    * `C-u` 付き：`mailcap`・Linux の `.desktop` ファイル・登録済み AppImage から候補を補完選択（選んだソフトが **Emacs 終了までのデフォルト** に自動更新されます）
  * `chi/external-add-fallback` / `chi/external-remove-fallback`：候補リストにコマンド名や **AppImage ファイル** を対話的に追加・削除

---

### 3. `chi-multiline-prompt.el`（長いプロンプトの2段表示）
わたしの場合だけかもしれませんが、Org-RefileとかOrg-Roam-Node-Findとかをするときに、プロンプトの行がめっちゃ長くなってVerticoなどでの候補が見えなくなることがわりとよくあります。それを解消するために作りました。プロンプトの長さのしきい値の変数は入れたのですが、しきい値をゼロにするとプロンプトの入力位置が常に左端に来るのが気持ちよくて、結局ずっとそうやって使ってます。

#### 具体的な挙動
`completing-read` のプロンプトが長すぎて入力欄が画面端へ押し出されるのを防ぎ、質問文と入力行を2段に分けて表示します。

* **コマンド**：
  * `chi/set-multiline-prompt-threshold`：2段表示に切り替える文字数のしきい値を変更（`0` で常に2段表示）

---

### 4. `chi-org-refile-copy-reverse.el` （Org-Refileのリバースコピー）

普段、わたしは`org-refile`を使う時にはいつも見出しがリファイル先ファイルの先頭に並ぶ`org-refile-reverse`を使っています。だいたいは`inbox.org`というファイルに追記したメモ書きなどを、そのまま別のファイルに移動するために使うことがほとんどで、コピーのほうはたまにしか使わないのですが、`org-refile`の標準コピー版 `org-refile-copy` には `reverse` が存在しないため、このコマンドを作りました。標準の`org-refile`の挙動だと、リバースを実行中かどうかがプロンプトに表示されず、なんか分かりづらいので、リバースの時は`Reverse`の文字を追加して表示させて、一目で分かるようにしています。

#### 具体的な挙動

元の見出しを残したまま、指定したリファイル先見出しの**一番上（先頭）へコピー**します。

* **コマンド**：
  * `chi/org-refile-copy-reverse` ：リファイル先の先頭へコピーする

#### プロンプト表示のカスタマイズ（3段階選択）

ミニバッファに表示される `ﾁｲ(・∀・)ｺﾏ!! : ...` の適用範囲は、`chi/org-refile-prompt-style` で好みに合わせて切り替えられます。

```elisp
;; 1. このコマンド実行時のみ変更する（デフォルト・標準の挙動には影響しません）
(setq chi/org-refile-prompt-style 'self-only)

;; 2. すべてのリファイル操作（refile / copy / goto / reverse）で変更する
(setq chi/org-refile-prompt-style 'all)

;; 3. プロンプトを一切変更しない（Org標準のままにする）
(setq chi/org-refile-prompt-style 'none)
```

※ `'none` を選んで標準のままにすることも可能ではあるんですけど、ちいこまがさみしがるとは思います。´・ω・`

> **💡 `chi-multiline-prompt.el` との併用おすすめ**  
> プロンプトに `ﾁｲ(・∀・)ｺﾏ!! : Reverse copy ...` が入ると1行が長くなりやすいため、同じちいこまシリーズの **`chi-multiline-prompt.el`（長いプロンプトの2段表示）を一緒に入れることをおすすめ**します。  
> （※そうすると、たとえ `'none` を選んでいても入力行に結局ちいこまが現れることになりますが、そこはご愛嬌ということで…！）

### 5. `chi-kill-ring-mode.el`（独立型・並び替え＆ピン留め対応クリップボード）

Emacs 純正の `kill-ring` は普段の編集作業でどんどん押し出されて消えていきますし、`browse-kill-ring` などを使っても「よく使う項目を上に並び替える」「絶対に消えないように固定する」といった管理がなかなかできません。  
そこで、純正の `kill-ring` を無理やり書き換えるのではなく、**「純正の挙動はそのまま尊重しつつ、裏側で安全にストック＆自由自在に整理できる第2のクリップボード」**として作りました。

さらに、ただ履歴を溜めるだけでなく、`dired` のように `m` で複数マークしてまとめて上下に並び替えたり、`C-u` を押した瞬間に画面上の `ﾁｲ(・∀・)ｺﾏ!!` ステータスバーがリアルタイムに変身したりと、使っていて気持ちいい操作感にこだわっています。

#### 具体的な挙動
* **コマンド**：
  * `chi/kill-ring-yank`：ミニバッファ補完（Vertico / Corfu / Migemo 等）からピン留め項目（`📌`）と通常履歴を絞り込んで即座にヤンク
  * `chi/kill-ring-browse`：`ﾁｲ(・∀・)ｺﾏ!!` が見守る専用管理ブラウザを開く
* **専用ブラウザ（`chi/kill-ring-browse`）の主な操作**：
  * `n` / `p`：次 / 前の項目へ移動
  * `m` / `d` / `u` / `U` / `x`：選択マーク (`*`)・削除マーク (`D`)・解除・一括削除実行（`dired` と同じ感覚で操作できます）
  * `M-n` / `M-p` / `t`：項目（`*` 選択時はまとめて）を上下移動・先頭へジャンプ
  * `P` / `TAB`：流れていかない**ピン留め（📌）**のオン／オフ切り替え・折りたたまれたピン留め（`▼ more...`）の展開
  * `R` / `C-u R`：通常履歴の並び順を逆転（`C-u` 付きならピン留めリストも含めて逆転）
  * `e` / `C-u e`：テキストの直接編集モード（`e` は元の履歴を残して**複製保存**、`C-u e` は元の位置で**上書き更新**。編集画面では `C-c C-c` で保存 / `C-c C-k` で中止）
  * `RET` / `C-u RET`：貼り付け（`*` 選択時は**改行連結**、`C-u` 付きなら**区切りなし連結**で一括貼付）
  * `g` / `q`：一覧の最新状態への更新 / ブラウザを閉じて元のバッファへ戻る
* **選べる永続化＆期間ローテーション保存**：
  * デフォルト（`chi/kill-ring-persistence` が `nil`）ではファイルを一切作らないクリーンな設計です。
  * `'savehist`（`savehist` 変数に相乗り）、`'file`（専用 `.eld` ファイルに保存）、`'both`（両方）から選べ、専用ファイルは `chi-kill-ring-history_2026-12-01_2026-12-31.eld` のように期間がファイル名に入るため、古くなったファイルの断捨離も簡単です。
  * 上限（デフォルト60件）を超えた履歴を捨てずにアーカイブファイルへ逃がす「2階層ストレージ（`chi/kill-ring-archive-threshold`）」にも対応しています。

> **⚠️ 仕様上のちょっとした言い訳（Known Quirks & Experimental Features）**  
> * **初期キーバインドは未設定です**：既存の `M-y` や他パッケージと干渉しないよう、パッケージ本体ではキーを割り当てていません。設定例のコメントアウトを外して好みのキーにバインドしてください。  
> * **`chi/kill-ring-sticky-help`（操作ガイドの上部固定）**：Emacs の `header-line-format` が「1行のみ（折り返し不可）」という硬派な仕様のため、`t` にするとウィンドウ幅によっては操作ガイドの右端が見切れます。見切れたときは **Emacs の横幅をグッと広げて眺める** か、デフォルトの `nil`（バッファ内で綺麗に折り返し表示）のままお使いください。すみません……。  
> * **`chi/kill-ring-sticky-pinned`（ピン留め上部ペイン固定）**：実験的機能（デフォルト `nil`）です。`t` にすると画面を上下2ペインに分割してピン留めを常に上部に固定できますが、ウィンドウ構成によっては `q` で閉じたあとも画面分割が残ることがあります。その場合は `C-x 1` 等で優しく元に戻してあげてください。

---
## 🚀 インストールと設定例

リポジトリを任意のディレクトリ（例：`~/.emacs.d/lisp/chi-koma/`）にクローンします。

```bash
git clone https://github.com<your-username>/chi-koma.git ~/.emacs.d/lisp/chi-koma
```

`init.el`に `load-path` を追加し、使いたいコマンドだけを `require` して好みのキーバインドを設定してください。

```elisp
(add-to-list 'load-path "~/.emacs.d/lisp/chi-koma")

;; ----------------------------------------------------------------------------
;; 1. 長いプロンプトの2段表示（chi-multiline-prompt）
;; ----------------------------------------------------------------------------
(require 'chi-multiline-prompt)
(setq chi/multiline-prompt-threshold 40) ; 0 にすると常に2段表示


;; ----------------------------------------------------------------------------
;; 2. 軽量メモ画像ビューア & Orgリンクコピー（chi-shrink-image）
;; ----------------------------------------------------------------------------
(require 'chi-shrink-image)
(setq chi/shrink-image-default-width 250)

(with-eval-after-load 'image-mode
  (define-key image-mode-map (kbd "c") #'chi/shrink-current-image-buffer)
  (define-key image-mode-map (kbd "w") #'chi/copy-original-image-org-link))

(with-eval-after-load 'dired
  (define-key dired-mode-map (kbd "c") #'chi/dired-open-shrunk-image))


;; ----------------------------------------------------------------------------
;; 3. PDF・画像の外部アプリ起動（chi-external-open）
;; ----------------------------------------------------------------------------
(require 'chi-external-open)
(setq chi/external-pdf-viewer "okular")
(setq chi/external-image-viewer "drawing")
;; AppImage 等を最初から候補に入れておきたい場合
;; (add-to-list 'chi/external-image-fallbacks (expand-file-name "~/Applications/Aseprite.AppImage"))

(with-eval-after-load 'image-mode
  (define-key image-mode-map (kbd "E") #'chi/open-in-external))

(with-eval-after-load 'dired
  (define-key dired-mode-map (kbd "E") #'chi/open-in-external))

(with-eval-after-load 'pdf-view
  (define-key pdf-view-mode-map (kbd "E") #'chi/open-in-external))


;; ----------------------------------------------------------------------------
;; 4. Org-Refileのリバースコピー（chi-org-refile-copy-reverse）
;; ----------------------------------------------------------------------------
(require 'chi-org-refile-copy-reverse)
;; プロンプト変更の範囲（'self-only: このコマンドのみ / 'all: 全リファイル / 'none: 変更なし）
(setq chi/org-refile-prompt-style 'self-only)
(with-eval-after-load 'org
  (define-key org-mode-map (kbd "C-c M-w") #'chi/org-refile-copy-reverse))


;; ----------------------------------------------------------------------------
;; 5. 独立型・並び替え＆ピン留め対応クリップボード（chi-kill-ring-mode）
;; ----------------------------------------------------------------------------
(require 'chi-kill-ring-mode)

;; 基本設定（デフォルト値）
(setq chi/kill-ring-max 60)                        ; 通常履歴のオンメモリ最大件数
(setq chi/kill-ring-archive-threshold nil)         ; 超過分のアーカイブ退避しきい値（nil=無効, 60等で有効）
(setq chi/kill-ring-pinned-max 30)                 ; ピン留めの最大件数
(setq chi/kill-ring-pinned-archive-threshold nil)  ; ピン留めのアーカイブ退避しきい値
(setq chi/kill-ring-pinned-display-limit 5)        ; ピン留めの初期表示件数（TABで全件展開）

;; 同期・永続化オプション
(setq chi/kill-ring-sync-from-kill-ring t)         ; Emacs標準のコピー履歴を自動取り込み
(setq chi/kill-ring-sync-append-to-bottom nil)     ; nil=最新を一番上に追加 / t=一番下に追加
(setq chi/kill-ring-persistence nil)               ; nil / 'savehist / 'file / 'both
(setq chi/kill-ring-directory user-emacs-directory)
(setq chi/kill-ring-file-rotation 'monthly)        ; 'none / 'weekly / 'monthly / 日数(整数)

;; スクロール時の固定表示（t / nil）
(setq chi/kill-ring-sticky-header t)               ; ステータスバー「ﾁｲ(・∀・)ｺﾏ!!」を上部に固定
(setq chi/kill-ring-sticky-help nil)               ; [実験的機能] 操作ガイド行を上部に固定
(setq chi/kill-ring-sticky-pinned nil)             ; [実験的機能] ピン留め項目を上部ペインに分割固定

;; キーバインド例（既存キーと干渉しないようデフォルトでは未設定にしています）
;; (global-set-key (kbd "M-y") #'chi/kill-ring-yank)
;; (global-set-key (kbd "C-c y") #'chi/kill-ring-browse)

(chi-kill-ring-mode 1)
```

---

## 📄 License

GNU General Public License v3.0 (GPL-3.0)
