;;; chi-external-open.el --- PDF・画像を外部アプリで開き直すコマンド -*- lexical-binding: t; -*-

;; Author: chi
;; Version: 1.1.0
;; Keywords: multimedia, convenience, files
;; Package-Requires: ((emacs "27.1"))

;;; Commentary:
;; ちいこま（ちいさくてかわいいコマンド）シリーズ。
;; 現在開いているPDFや画像ファイル（chi-shrink-image の軽量メモモード中の元画像を含む）を、
;; 外部のビューアや画像編集ソフトで素早く開き直します。
;; 前置引数（C-u）付きで実行すると、mailcap や .desktop、登録済み AppImage から候補を選択でき、
;; 選んだソフトがセッション中のデフォルトに自動更新されます。

;;; Code:

;; ============================================================================
;; ちいこま（chi/external-open） - PDF・画像を外部アプリで開き直すコマンド
;; ============================================================================

(require 'mailcap)

(defgroup chi/external-open nil
  "PDFや画像ファイルを外部アプリケーションで開き直す設定。"
  :group 'convenience)

(defcustom chi/external-pdf-viewer "okular"
  "PDFファイルをプレフィックスなしで起動するデフォルトの外部ソフト。"
  :type 'string
  :group 'chi/external-open)

(defcustom chi/external-image-viewer "drawing"
  "画像ファイルをプレフィックスなしで起動するデフォルトの外部ソフト。"
  :type 'string
  :group 'chi/external-open)

(defcustom chi/external-pdf-fallbacks
  '("okular" "evince" "acroread" "pdfarranger" "chrome" "firefox" "xdg-open" "open")
  "PDF用の追加・予備外部ソフトのリスト（コマンド名またはAppImage等のフルパス）。"
  :type '(repeat string)
  :group 'chi/external-open)

(defcustom chi/external-image-fallbacks
  '("drawing" "gimp" "krita" "pinta" "gwenview" "feh" "nsxiv" "eog" "ristretto" "xdg-open" "open")
  "画像用の追加・予備外部ソフトのリスト（コマンド名またはAppImage等のフルパス）。"
  :type '(repeat string)
  :group 'chi/external-open)

;; 内部ヘルパー: コマンド名 または フルパスの実行可能ファイル（AppImage等）か判定
(defun chi--external-executable-p (cmd)
  "CMD が PATH 上のコマンド、または実行可能なファイルパスであれば非 nil を返す。"
  (and (stringp cmd)
       (not (string-empty-p cmd))
       (or (executable-find cmd)
           (and (file-exists-p cmd)
                (not (file-directory-p cmd))
                (file-executable-p cmd)))))

;; 内部ヘルパー: 対象ファイルパスと種別（pdf / image）を取得する
(defun chi--get-external-target ()
  "現在のコンテキストから対象ファイルの (絶対パス . 種別) を返す。
軽量メモモード中の場合は、一時ファイルではなく元の高画質ファイルパスを優先する。"
  (let ((file (cond
               ((derived-mode-p 'dired-mode)
                (ignore-errors (dired-get-file-for-visit)))
               ((bound-and-true-p chi--original-image-file)
                chi--original-image-file)
               (t
                (buffer-file-name)))))
    (when (and file (not (file-directory-p file)))
      (let ((lower (downcase file)))
        (cond
         ((string-match-p "\\.pdf\\'" lower)
          (cons (expand-file-name file) 'pdf))
         ((string-match-p "\\.\\(?:jpe?g\\|png\\|webp\\|gif\\)\\'" lower)
          (cons (expand-file-name file) 'image)))))))

;; 内部ヘルパー: システムの mailcap と .desktop とカスタム予備リストから候補を取得する
(defun chi--get-external-candidates (type)
  "TYPE（'pdf または 'image）を開ける外部アプリ候補のリストを返す。"
  (let ((mime-pattern (if (eq type 'pdf) "\\`application/pdf\\'" "\\`image/"))
        (fallbacks (if (eq type 'pdf)
                       chi/external-pdf-fallbacks
                     chi/external-image-fallbacks))
        candidates)
    ;; 1. 予備リスト（コマンド名 / AppImageフルパス）で実行可能なものを先頭へ
    (dolist (fb fallbacks)
      (when (and (chi--external-executable-p fb)
                 (not (member fb candidates)))
        (setq candidates (append candidates (list fb)))))
    ;; 2. Emacs標準の mailcap から取得
    (mailcap-parse-mailcaps)
    (dolist (mime-entry mailcap-mime-data)
      (when (string-match-p mime-pattern (car mime-entry))
        (dolist (entry (cdr mime-entry))
          (let ((viewer (cdr (assoc 'viewer entry))))
            (when (stringp viewer)
              (let ((cmd (car (split-string viewer))))
                (unless (or (string-empty-p cmd) (member cmd candidates))
                  (setq candidates (append candidates (list cmd))))))))))
    ;; 3. Linux の .desktop ファイルから対象 MimeType を持つアプリの実行コマンドを抽出
    (dolist (dir '("/usr/share/applications" "~/.local/share/applications"))
      (let ((expanded-dir (expand-file-name dir)))
        (when (file-directory-p expanded-dir)
          (dolist (file (directory-files expanded-dir t "\\.desktop\\'"))
            (with-temp-buffer
              (insert-file-contents file)
              (when (re-search-forward (concat "^MimeType=.*" (if (eq type 'pdf) "application/pdf" "image/")) nil t)
                (goto-char (point-min))
                (when (re-search-forward "^Exec=\\([^ \t\n]+\\)" nil t)
                  (let ((cmd (file-name-nondirectory (match-string 1))))
                    (unless (or (string-empty-p cmd) (member cmd candidates))
                      (setq candidates (append candidates (list cmd))))))))))))
    candidates))

;;;###autoload
(defun chi/open-in-external (&optional prefix)
  "現在のPDFまたは画像ファイル（軽量メモモードの元画像含む）を外部アプリで開く。
前置引数（C-u）を付けて実行すると候補から選択でき、選んだソフトがセッション中のデフォルトになる。"
  (interactive "P")
  (let ((target (chi--get-external-target)))
    (if (not target)
        (message "ミ(◕‿‿◕｡)彡 : 対象のPDFまたは画像ファイルではありません")
      (let* ((file-path (car target))
             (type (cdr target))
             (viewer-var (if (eq type 'pdf)
                             'chi/external-pdf-viewer
                           'chi/external-image-viewer))
             (default-app (symbol-value viewer-var))
             (program
              (if prefix
                  (let* ((collection (chi--get-external-candidates type))
                         (input (completing-read
                                 (format "ﾁｲ(・∀・)ｺﾏ!! : 開くソフトを指定 (現在ﾃﾞﾌｫﾙﾄ: %s): " default-app)
                                 collection nil nil nil nil default-app))
                         (chosen (if (string-empty-p input) default-app input)))
                    ;; init.el は書き換えず、現在のセッション中のデフォルトだけ更新
                    (unless (string= chosen default-app)
                      (set viewer-var chosen))
                    chosen)
                default-app)))
        (if (string= program "cmd")
            (start-process "chi-external-app" nil "cmd" "/c" "start" "" file-path)
          (start-process "chi-external-app" nil program file-path))
        (message "ﾁｲ(・∀・)ｺﾏ!! : %s で開きました%s → %s"
                 (file-name-nondirectory program)
                 (if (and prefix (not (string= program default-app))) "（ﾃﾞﾌｫﾙﾄ更新）" "")
                 (file-name-nondirectory file-path))))))

;;;###autoload
(defun chi/external-add-fallback ()
  "外部オープン候補にコマンド名または AppImage ファイルを一時登録する（永続化は init.org 等に記述）。"
  (interactive)
  (condition-case nil
      (let* ((type-choice (read-char-choice
                           "ﾁｲ(・∀・)ｺﾏ!! : どちらの候補に追加しますか？ (p:PDF用 / i:画像用 / c:ｷｬﾝｾﾙ) "
                           '(?p ?i ?c))))
        (when (eq type-choice ?c)
          (signal 'quit nil))
        (let* ((input-choice (read-char-choice
                              "ﾁｲ(・∀・)ｺﾏ!! : 登録方法を選んでください (n:コマンド名入力 / f:AppImage等のファイル選択 / c:ｷｬﾝｾﾙ) "
                              '(?n ?f ?c))))
          (when (eq input-choice ?c)
            (signal 'quit nil))
          (let* ((is-pdf (eq type-choice ?p))
                 (var-sym (if is-pdf 'chi/external-pdf-fallbacks 'chi/external-image-fallbacks))
                 (label (if is-pdf "PDF用" "画像用"))
                 (current-list (symbol-value var-sym))
                 (cmd (if (eq input-choice ?f)
                          (expand-file-name
                           (read-file-name (format "ﾁｲ(・∀・)ｺﾏ!! : %sに登録する AppImage/実行ファイルを選択: " label)
                                           "~/" nil t))
                        (string-trim
                         (read-string (format "ﾁｲ(・∀・)ｺﾏ!! : %sに追加するコマンド名を入力: " label))))))
            (cond
             ((string-empty-p cmd)
              (message "ミ(◕‿‿◕｡)彡 : 入力が空のため中止しました"))
             ((member cmd current-list)
              (message "ﾁｲ(・∀・)ｺﾏ!! : 「%s」はすでに%sリストに登録されています" (file-name-nondirectory cmd) label))
             (t
              (set var-sym (cons cmd current-list))
              (message "ﾁｲ(・∀・)ｺﾏ!! : %sリストに「%s」を追加しました！"
                       label (file-name-nondirectory cmd)))))))
    (quit
     (message "┏( .-. ┏ ) ┓ : 登録をキャンセルしました"))))

;;;###autoload
(defun chi/external-remove-fallback ()
  "外部オープン候補から登録済みのソフトを削除する。"
  (interactive)
  (condition-case nil
      (let* ((choice (read-char-choice
                      "ﾁｲ(・∀・)ｺﾏ!! : どちらの候補から削除しますか？ (p:PDF用 / i:画像用 / c:ｷｬﾝｾﾙ) "
                      '(?p ?i ?c))))
        (when (eq choice ?c)
          (signal 'quit nil))
        (let* ((is-pdf (eq choice ?p))
               (var-sym (if is-pdf 'chi/external-pdf-fallbacks 'chi/external-image-fallbacks))
               (label (if is-pdf "PDF用" "画像用"))
               (current-list (symbol-value var-sym)))
          (if (null current-list)
              (message "ミ(◕‿‿◕｡)彡 : %sリストは空です" label)
            (let ((target (completing-read
                           (format "ﾁｲ(・∀・)ｺﾏ!! : %sから削除するソフトを選択: " label)
                           current-list nil t)))
              (set var-sym (delete target (copy-sequence current-list)))
              (message "ﾁｲ(・∀・)ｺﾏ!! : %sリストから「%s」を削除しました！"
                       label (file-name-nondirectory target))))))
    (quit
     (message "┏( .-. ┏ ) ┓ : 削除をキャンセルしました"))))

(provide 'chi-external-open)
;;; chi-external-open.el ends here
