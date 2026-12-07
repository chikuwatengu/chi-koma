;;; chi-multiline-prompt.el --- 長いプロンプトを自動で2段表示にするコマンド -*- lexical-binding: t; -*-

;; Author: chi
;; Version: 1.1.0
;; Keywords: convenience, minibuffer
;; Package-Requires: ((emacs "27.1"))

;;; Commentary:
;; ちいこま（ちいさくてかわいいコマンド）シリーズ。
;; completing-read のプロンプトが指定文字数を超えた場合に自動で2段表示へ整形し、
;; 入力行を「ﾁｲ(・∀・)ｺﾏ!! : 」だけにすることで長いパスや質問文の視認性を高めます。

;;; Code:

;; 設定変数: 2段表示に切り替える文字数のしきい値（0 なら常に2段表示）
(defvar chi/multiline-prompt-threshold 0
  "プロンプトがこの文字数を超えた場合に2段表示へ切り替えるしきい値。
0 を指定すると、長さに関わらず常に2段表示になる。")

;; 切り替え用コマンド（実行するとミニバッファで文字数を入力できる）
(defun chi/set-multiline-prompt-threshold (threshold)
  "プロンプトを2段表示にする文字数のしきい値 THRESHOLD を設定する（0で常に有効）。"
  (interactive
   (list (read-number
          (format "ﾁｲ(・∀・)ｺﾏ!! 2段表示にする文字数 (現在: %d, 0で常に有効): "
                  chi/multiline-prompt-threshold)
          chi/multiline-prompt-threshold)))
  (setq chi/multiline-prompt-threshold threshold)
  (message "プロンプト2段表示: %s"
           (if (<= threshold 0)
               "常に有効 (0文字以上)"
             (format "%d文字以上で有効" threshold))))

;; プロンプト整形の本処理
(defun chi/format-long-prompt-advice (orig-fun prompt &rest args)
  (let ((new-prompt
         (if (and (stringp prompt)
                  (> (length prompt) chi/multiline-prompt-threshold))
             (concat (string-trim prompt) "\nﾁｲ(・∀・)ｺﾏ!! : ")
           prompt)))
    (apply orig-fun new-prompt args)))

(advice-add 'completing-read :around #'chi/format-long-prompt-advice)

(provide 'chi-multiline-prompt)
;;; chi-multiline-prompt.el ends here
