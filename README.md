# 🐾 ちいこまシリーズ

![NEW](https://shields.io/badge/NEW!!-orange) ### **🔔 「ちいこま消しゴム」が新たな仲間に加わりました！ ﾁｲ(・∀・)ｺﾏ!! 📣**

「ちいさくてかわいいコマンド」をあなたの手元に。 / Tiny & Cute Commands for Emacs!
ﾁｲ(・∀・)ｺﾏ!!
ちいこまシリーズは、日々の Emacs 作業の中で「ここがちょっとだけ面倒くさい」「あと一歩だけかゆいところに手が届いてほしい」という小さなストレスを解消するために生まれた、単機能・独立型の Emacs Lisp コマンド集です。
すべてのファイルは依存関係のない独立した .el ファイルになっているため、気に入ったものだけを 1 つずつ選んで load-path に入れるだけで手軽に導入できます。

## 📦 収録コマンド一覧

ファイル名をクリックすると、それぞれの詳しい特徴と設定例へジャンプします。

| ちいこまネーム | ファイル名 | Version | 概要 | 主な用途 |
| :--- | :--- | :--- | :--- | :--- |
| ちいこま走り書きメモビューワ  | **[chi-shrink-image](#chi-shrink-image)** | `v0.1.2-alpha` | **軽量メモ画像ビューア & Orgリンクコピー** | 高解像度 JPG を極限まで軽量化して隣のウィンドウに常駐表示。元画像への Org リンクもワンキーでコピー。 |
| ちいこま消しゴム | **[chi-image-keshigomu](#chi-image-keshigomu)**  | v0.1.0-alpha | **画像の一部を矩形で塗りつぶし（元画像書き換え）** | Emacs 上でドラッグまたは2点クリックで範囲を選び、外部ソフトを開かずにその場でメモ済みの箇所を白く塗りつぶして消す。 |
| 開け！ちいこま | **[chi-external-open](#chi-external-open)**  | `v0.1.0-alpha` | **PDF・画像の外部アプリ起動** | 閲覧中の PDF や画像（軽量メモモード中の元画像を含む）を外部ビューアや編集ソフトで即座に開き直す。 |
| ちいこまプロンプト | **[chi-multiline-prompt](#chi-multiline-prompt)** | `v1.1.0` | **長いプロンプトの自動2段表示** | `completing-read` の長い質問文やパスを2段表示に整形し、入力行をスッキリ見やすくする。 |
| ちいこまリバースコピー | **[chi-org-refile-copy-reverse](#chi-org-refile-copy-reverse)** | `v0.5.0` | **Org-Refileのリバースコピー＆逆順プロンプト表示** | 元の見出しを残したまま、リファイル先見出しの一番上（先頭）へコピー。逆順実行時のプロンプト表示も分かりやすくする。 |
| ちいこまオブザリング | **[chi-kill-ring-mode](#chi-kill-ring-mode)**| `v0.1.1-alpha` | **独立型・並び替え＆ピン留め対応クリップボード** | 純正 `kill-ring` と干渉しない第2のクリップボード。`dired` 風の複数選択並び替え、流れていかないピン留め、直接編集、期間ローテーション保存に対応。 |

## 🚀 共通のインストール手順

1. リポジトリをクローンするか、使いたい .el ファイルをダウンロードしてロードパスの通ったディレクトリ（例: ~/.emacs.d/user-lisp/）に配置します。
```bash
git clone https://github.com/chikuwatengu/chi-koma ~/.emacs.d/user-lisp/chi-koma
```
2. init.el にロードパスを通し、使いたいコマンドだけを require して設定します。
```elisp
(add-to-list 'load-path "~/.emacs.d/user-lisp/chi-koma")
```

## ✨ 各コマンドの特徴・使い方・設定例


### chi-shrink-image

軽量メモ画像ビューア & Orgリンクコピー（chi-shrink-image.el / v0.1.2-alpha）
スマホやデジカメで撮った数MBの高解像度画像を Emacs でそのまま開いて横に並べながらメモを取っていると、画像キャッシュが膨れ上がって動作が重くなりがちです。そこで、裏で極限まで軽量化した一時画像（幅 250px 等）を生成し、ウィンドウサイズに強制フィットさせて常駐表示するコマンドを作りました。
* 依存ツール：ImageMagick（magick または convert）または libvips（vipsthumbnail）
* 主なコマンド：
	* chi/shrink-current-image-buffer：現在開いている画像を軽量メモモードに差し替える（C-u 付きでプレビューしながら幅を調整可能）
	* chi/dired-open-shrunk-image：Dired 上から元画像を読み込まずに直接軽量メモモードで開く
	* chi/copy-original-image-org-link：元の高画質画像への Org リンク（[[file:...]]）をクリップボードにコピー（C-u 付きで基準バッファを選んだ相対パスコピー）
	* chi/shrink-image-version：現在のバージョンを表示

#### 設定例

```elisp
(require 'chi-shrink-image)
(setq chi/shrink-image-default-width 250) ; 縮小後のデフォルト幅 (px)

(with-eval-after-load 'image-mode
  (define-key image-mode-map (kbd "c") #'chi/shrink-current-image-buffer)
  (define-key image-mode-map (kbd "w") #'chi/copy-original-image-org-link))

(with-eval-after-load 'dired
  (define-key dired-mode-map (kbd "c") #'chi/dired-open-shrunk-image))
```

### chi-image-keshigomu

画像の一部を矩形で塗りつぶし（元画像書き換え）（chi-image-keshigomu.el / v0.1.0-alpha）
chi-external-open で外部のお絵かきソフトを立ち上げてメモ済みの部分を塗りつぶすのも便利ですが、「手書きメモの書き写しが終わった箇所を少しだけ白く塗りつぶしたいだけなのに、外部ソフトが起動するのを待つのがめんどくさい…」ということがよくありました。
そこで、Emacs の画面上から一歩も出ずに、マウスでサッと囲んでその場で元画像を塗りつぶせるコマンドを作りました。
* 依存ツール：ImageMagick（magick または convert + identify 推奨）または libvips（vips + vipsheader）
* 対応フォーマット：JPG / PNG / WebP / GIF / BMP（通常の image-mode でも chi-shrink-image の軽量メモモードでも両方動作します）
* 主なコマンド：
	* chi/image-keshigomu：表示中の画像の上でドラッグまたは2点クリックで範囲を指定し、元画像を直接塗りつぶす
		* 引数なし：デフォルト色（白 "255 255 255"）で塗りつぶし
		* C-u 付き：塗りつぶし色（R G B のスペース区切り）をミニバッファで指定して塗りつぶし
	* chi/image-keshigomu-version：現在のバージョンを表示
* 安心の仕上がりプレビュー＆自動バックアップ：
	* 塗りつぶし確定前に実際の仕上がりプレビューが画面に表示され、(y:決定 / n:やり直し / c:ｷｬﾝｾﾙ) の 1 キー（Enter 不要）で即座に判断できます。
	* 実行ごとに <元ファイル名>.chi-bak-<YYYYMMDD-HHMMSS>-<2桁連番>.<拡張子> 形式でバックアップを自動作成し、画像バッファを閉じるときに「バックアップを削除しますか？」と確認してくれます。

#### 設定例

```elisp
(require 'chi-image-keshigomu)
(setq chi/image-keshigomu-rgb "255 255 255") ; デフォルト塗りつぶし色 (R G B)

(with-eval-after-load 'image-mode
  (define-key image-mode-map (kbd "n") #'chi/image-keshigomu))
```

### chi-external-open

PDF・画像の外部アプリ起動（chi-external-open.el / v1.1.0）
閲覧中の PDF や画像（chi-shrink-image の軽量メモモード中の元画像を含む）を、外部の専用ビューアや編集ソフトで即座に開き直します。

#### 設定例

```elisp
(require 'chi-external-open)
(setq chi/external-pdf-viewer "okular")
(setq chi/external-image-viewer "drawing")

(with-eval-after-load 'image-mode
  (define-key image-mode-map (kbd "E") #'chi/open-in-external))
(with-eval-after-load 'pdf-view
  (define-key pdf-view-mode-map (kbd "E") #'chi/open-in-external))
(with-eval-after-load 'dired
  (define-key dired-mode-map (kbd "E") #'chi/open-in-external))
```

### chi-multiline-prompt

長いプロンプトの自動2段表示（chi-multiline-prompt.el / v1.1.0）
completing-read の長い質問文やファイルパスを自動で2段表示に整形し、入力行をスッキリ見やすく保ちます。

#### 設定例

```elisp
(require 'chi-multiline-prompt)
```

### chi-org-refile-copy-reverse

Org-Refileのリバースコピー＆逆順プロンプト表示（chi-org-refile-copy-reverse.el / v0.5.0）
元の見出しを残したまま、リファイル先見出しの一番上（先頭）へコピーします。逆順実行時のプロンプト表示も分かりやすく整えます。

#### 設定例

```elisp
(require 'chi-org-refile-copy-reverse)
(setq chi/org-refile-prompt-style 'all)
```

### chi-kill-ring-mode

独立型・並び替え＆ピン留め対応クリップボード（chi-kill-ring-mode.el / v0.1.1-alpha）
Emacs 純正の kill-ring と干渉しない第2のクリップボードです。dired 風の複数選択並び替え、流れていかないピン留め、直接編集、期間ローテーション保存に対応しています。

#### 設定例

```elisp
(require 'chi-kill-ring-mode)
(global-set-key (kbd "M-y") #'chi/kill-ring-yank)
(global-set-key (kbd "C-c y") #'chi/kill-ring-browse)
(chi-kill-ring-mode 1)
```

## 📄 ライセンス / License

GNU General Public License v3.0 (GPL-3.0)
