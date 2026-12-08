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
```

---

## 📄 License

GNU General Public License v3.0 (GPL-3.0)
