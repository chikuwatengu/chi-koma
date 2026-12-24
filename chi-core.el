;;; chi-core.el --- ちいこまシリーズ共通基盤ライブラリ -*- lexical-binding: t; -*-

;; Author: chikuwatengu
;; Version: 0.1.0-alpha
;; Keywords: convenience, extensions
;; Package-Requires: ((emacs "29.1"))

;;; Commentary:
;; ちいこま（ちいさくてかわいいコマンド）シリーズの共通コアモジュール。
;; 統一された顔文字メッセージ出力、1キー確認プロンプト、SKKの一時制御などを提供します。

;;; Code:

(require 'cl-lib)

(defgroup chi-core nil
  "ちいこまシリーズ共通設定。"
  :group 'convenience
  :prefix "chi/")

(defconst chi/core-version "0.1.0-alpha"
  "Current version of `chi-core'.")

;;;###autoload
(defun chi/core-version ()
  "Display the current version of `chi-core'."
  (interactive)
  (message "ﾁｲ(・∀・)ｺﾏ!! : chi-core v%s" chi/core-version))

;;; メッセージ出力ヘルパー

(defun chi/msg (fmt &rest args)
  "通常の通知メッセージを統一フォーマットで表示する。"
  (apply #'message (concat "ﾁｲ(・∀・)ｺﾏ!! : " fmt) args))

(defun chi/msg-warn (fmt &rest args)
  "警告・注意メッセージを統一フォーマットで表示する。"
  (apply #'message (concat "ミ(◕‿‿◕｡)彡 : " fmt) args))

(defun chi/msg-cancel (&optional action)
  "ACTION のキャンセルメッセージを統一顔文字で表示する。"
  (if action
      (message "┏( .-. ┏ ) ┓ : %sをキャンセルしました" action)
    (message "┏( .-. ┏ ) ┓ : キャンセルしました")))

;;; SKK一時制御マクロ

(defmacro chi/with-skk-suspended (&rest body)
  "1キー入力プロンプトの間だけ `skk-mode' を一時停止し、終了後に復元して BODY を実行する。"
  (declare (indent 0) (debug t))
  (let ((was-skk (make-symbol "was-skk")))
    `(let ((,was-skk (bound-and-true-p skk-mode)))
       (unwind-protect
           (progn
             (when (and ,was-skk (fboundp 'skk-mode))
               (skk-mode -1))
             ,@body)
         (when (and ,was-skk (fboundp 'skk-mode) (not (bound-and-true-p skk-mode)))
           (skk-mode 1))))))

;;; 統一1キー対話UI

(defun chi/read-choice (prompt &optional choices)
  "PROMPT を表示し、CHOICES（デフォルトは y / n / c）から1キー即反応で文字を返す。
`c` または `C-g` が押された場合は `quit' シグナルを発生させる。"
  (let ((allowed (or choices '(?y ?n ?c)))
        (full-prompt (if (string-prefix-p "ﾁｲ(・∀・)ｺﾏ!!" prompt)
                         prompt
                       (concat "ﾁｲ(・∀・)ｺﾏ!! : " prompt))))
    (chi/with-skk-suspended
      (condition-case nil
          (let ((ch (read-char-choice full-prompt allowed)))
            (if (eq ch ?c)
                (signal 'quit nil)
              ch))
        (quit (signal 'quit nil))))))

(defun chi/confirm-ync (question &optional yes-label no-label)
  "QUESTION に対し (y:決定 / n:やり直し / c:ｷｬﾝｾﾙ) で確認する。
`y' なら t、`n' なら nil を返し、`c' / `C-g' なら `quit' を発生させる。"
  (let* ((y-txt (or yes-label "決定"))
         (n-txt (or no-label "やり直し"))
         (prompt (format "%s (y:%s / n:%s / c:ｷｬﾝｾﾙ) " question y-txt n-txt)))
    (eq (chi/read-choice prompt '(?y ?n ?c)) ?y)))

(provide 'chi-core)
;;; chi-core.el ends here
