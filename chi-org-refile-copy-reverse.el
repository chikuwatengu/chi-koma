;;; chi-org-refile-copy-reverse.el --- リファイル先頭コピー＆ちいこまプロンプト表示 -*- lexical-binding: t; -*-

;; Author: chi
;; Version: 0.5.0
;; Keywords: outlines, convenience, org
;; Package-Requires: ((emacs "27.1"))

;;; Commentary:
;; ちいこま（ちいさくてかわいいコマンド）シリーズ。
;;
;; 1. 元の見出しを残したまま、リファイル先見出しの一番上（先頭）へコピーする
;;    `chi/org-refile-copy-reverse' を提供します。
;; 2. リファイル操作時のミニバッファプロンプトに「ﾁｲ(・∀・)ｺﾏ!! : ...」を表示し、
;;    逆順（reverse）実行時は「Reverse refile...」「Reverse copy...」と
;;    現在の動作モードを一目で分かりやすく表示します。
;;
;; プロンプト表示の適用範囲は `chi/org-refile-prompt-style' で3段階から選択できます。
;;   - 'self-only : このコマンド実行時のみ変更（デフォルト・標準の挙動に影響なし）
;;   - 'all       : 通常の refile / copy / goto / reverse を含むすべてのリファイル操作で変更
;;   - 'none      : 一切変更しない（可能ではあるんですけど、ちいこまがさみしがるとは思います´・ω・`）

;;; Code:

(require 'org)
(require 'org-refile)

(defgroup chi/org-refile-copy-reverse nil
  "リファイル先頭コピーとちいこまプロンプト表示の設定。"
  :group 'org-refile)

(defcustom chi/org-refile-prompt-style 'self-only
  "リファイル操作時のプロンプトを「ﾁｲ(・∀・)ｺﾏ!! : ...」に変更する範囲。
- `self-only': `chi/org-refile-copy-reverse' 実行時のみ変更する（デフォルト）。
- `all'      : `org-refile'、`org-refile-copy'、`org-refile-goto'、`org-refile-reverse' など、
               すべてのリファイル操作で変更する。
- `none'     : 一切変更しない（可能ではあるんですけど、ちいこまがさみしがるとは思います´・ω・`）。"
  :type '(choice
          (const :tag "このコマンド（chi/org-refile-copy-reverse）のみ変更する（推奨）" self-only)
          (const :tag "すべてのリファイル操作（refile / copy / goto / reverse）で変更する" all)
          (const :tag "一切変更しない（ちいこまがさみしがります´・ω・`）" none))
  :group 'chi/org-refile-copy-reverse)

;; 内部変数: chi/org-refile-copy-reverse 実行中であることを示すフラグ
(defvar chi--in-refile-copy-reverse nil
  "非 nil の場合、現在 `chi/org-refile-copy-reverse' を実行中であることを示す。")

;; 内部ヘルパー: 完了時の統一メッセージ出力
(defun chi--msg-refile-copy-done ()
  "リファイル先頭コピーの完了メッセージを統一顔文字で表示する。"
  (message "ﾁｲ(・∀・)ｺﾏ!! : リファイル先の先頭にコピーしました"))

;; 内部ヘルパー: 現在の設定と実行状況に応じてプロンプトを書き換えるか判定する
(defun chi--should-rewrite-refile-prompt-p ()
  "プロンプトを書き換えるべき状況なら非 nil を返す。"
  (pcase chi/org-refile-prompt-style
    ('all t)
    ('self-only (and (bound-and-true-p org-reverse-note-order)
                     chi--in-refile-copy-reverse))
    (_ nil)))

;; 内部ヘルパー: 条件を満たす場合のみプロンプトの文字列を書き換えるアドバイス関数
(defun chi--org-refile-prompt-advice (orig-fn prompt &rest args)
  "リファイル実行時、設定に応じて PROMPT を「ﾁｲ(・∀・)ｺﾏ!! : ...」に差し替える。"
  (let* ((string-p (stringp prompt))
         (reverse-p (and string-p
                         (bound-and-true-p org-reverse-note-order)
                         (not (string-prefix-p "Goto" prompt))))
         (new-prompt
          (if (and string-p
                   (chi--should-rewrite-refile-prompt-p))
              (if reverse-p
                  (cond
                   ((string-prefix-p "Refile " prompt)
                    (concat "ﾁｲ(・∀・)ｺﾏ!! : Reverse refile " (substring prompt 7)))
                   ((string-prefix-p "Copy " prompt)
                    (concat "ﾁｲ(・∀・)ｺﾏ!! : Reverse copy " (substring prompt 5)))
                   (t
                    (concat "ﾁｲ(・∀・)ｺﾏ!! : Reverse " prompt)))
                (concat "ﾁｲ(・∀・)ｺﾏ!! : " prompt))
            prompt)))
    (apply orig-fn new-prompt args)))

;; org-refile-get-location にアドバイスを適用
(advice-add 'org-refile-get-location :around #'chi--org-refile-prompt-advice)

;; パッケージアンロード時にアドバイスを綺麗に取り外すクリーンアップ関数
(defun chi-org-refile-copy-reverse-unload-function ()
  "パッケージのアンロード時にアドバイスを解除する。"
  (advice-remove 'org-refile-get-location #'chi--org-refile-prompt-advice)
  nil)

;;;###autoload
(defun chi/org-refile-copy-reverse ()
  "元の見出しを残したまま、リファイル先の先頭（一番上）にコピーする。
標準の `org-refile-copy' 実行時に `org-reverse-note-order' を一時的に有効化する。"
  (interactive)
  (if (derived-mode-p 'org-mode)
      (let ((org-reverse-note-order t)
            (chi--in-refile-copy-reverse t))
        (org-refile-copy)
        (chi--msg-refile-copy-done))
    (message "ミ(◕‿‿◕｡)彡 : org-mode バッファではありません")))

(provide 'chi-org-refile-copy-reverse)
;;; chi-org-refile-copy-reverse.el ends here
