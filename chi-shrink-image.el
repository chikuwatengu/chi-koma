;;; chi-shrink-image.el --- 軽量メモ画像ビューア & Orgリンクコピー -*- lexical-binding: t; -*-

;; Author: chi
;; Version: 0.1.2-alpha
;; Keywords: multimedia, convenience, org
;; Package-Requires: ((emacs "27.1"))

;;; Commentary:
;; ちいこま（ちいさくてかわいいコマンド）シリーズ。
;; 高解像度画像を外部ツール（vipsthumbnail / convert）で軽量化してウィンドウにフィット表示し、
;; メモリ消費を極限まで抑えながら元の高画質ファイルへの Org リンクをコピーできます。

;;; Code:

(defgroup chi/shrink-image nil
  "軽量メモ画像ビューアと Org リンクコピーの設定。"
  :group 'multimedia)

;; バージョン設定
(defconst chi/shrink-image-version "0.1.2-alpha"
  "Current version of `chi-shrink-image'.")

;;;###autoload
(defun chi/shrink-image-version ()
  "Display the current version of `chi-shrink-image'."
  (interactive)
  (message "ﾁｲ(・∀・)ｺﾏ!! : chi-shrink-image v%s" chi/shrink-image-version))


(defcustom chi/shrink-image-default-width 250
  "メモ画像を軽量化する際のデフォルトの幅（px）。
前置引数付きでサイズを指定した場合は、セッション中の値がその幅に更新される。"
  :type 'integer
  :group 'chi/shrink-image)

;; バッファローカル変数: 縮小後のバッファが「元の高画質ファイルパス」を覚えておく用
(defvar-local chi--original-image-file nil
  "軽量メモモードのバッファに対応する元の画像ファイルパス。")

;; バッファローカル変数: 一時ファイルのパス保持用
(defvar-local chi--temp-image-file nil
  "軽量メモモードのバッファが参照している一時ファイルのパス。")

;; 内部ヘルパー: キャンセル時の顔文字メッセージを統一フォーマットで出力する
(defun chi--msg-cancel (action)
  "ACTION のキャンセルメッセージを統一顔文字で表示する。"
  (message "┏( .-. ┏ ) ┓ : %sをキャンセルしました" action))

;; 内部ヘルパー: バイト数を読みやすい MB / KB 文字列に換算する
(defun chi--format-bytes (bytes)
  "BYTES（バイト数）を適切な単位（MB または KB）の文字列に変換する。"
  (let ((kb (/ (float bytes) 1024.0)))
    (if (>= kb 1024.0)
        (format "%.1fMB" (/ kb 1024.0))
      (format "%.1fKB" kb))))

;; 内部ヘルパー: バッファ削除時に一時ファイルを安全に掃除する
(defun chi--cleanup-temp-image-file ()
  "バッファ削除時に一時ファイルを掃除する。"
  (when (and chi--temp-image-file
             (file-exists-p chi--temp-image-file))
    (ignore-errors (delete-file chi--temp-image-file))))

;; 内部ヘルパー: 有効な画像ファイルパスを取得（検証とエラーメッセージを1箇所に集約）
(defun chi--get-valid-image-file (&optional from-dired-p)
  "有効な画像ファイルのパスを返す。対象外なら統一メッセージを出して nil を返す。"
  (let ((file (if from-dired-p
                  (ignore-errors (dired-get-file-for-visit))
                (or chi--original-image-file (buffer-file-name)))))
    (if (and file
             (not (file-directory-p file))
             (or from-dired-p (derived-mode-p 'image-mode))
             (string-match-p "\\.\\(?:jpe?g\\|png\\|webp\\|gif\\)\\'" (downcase file)))
        file
      (message "ミ(◕‿‿◕｡)彡 : 画像ファイルではありません")
      nil)))

;; 内部ヘルパー: 一時ファイルを作成してウィンドウぴったりに拡大表示する
(defun chi--render-shrunk-image (src-file width)
  "SRC-FILE を WIDTH px に縮小した一時画像を開き、ウィンドウサイズに確実にフィットさせる。"
  (let ((tmp-file (make-temp-file "chi-memo-" nil ".jpg"))
        (expanded-src (expand-file-name src-file)))
    (if (executable-find "vipsthumbnail")
        (call-process "vipsthumbnail" nil nil nil
                      expanded-src
                      "-s" (format "%d" width)
                      "-o" (format "%s[Q=60]" tmp-file))
      (call-process "convert" nil nil nil
                    expanded-src
                    "-resize" (format "%dx" width)
                    "-quality" "60"
                    tmp-file))
    (let ((image-auto-resize nil))
      (find-file tmp-file))
    (setq-local chi--original-image-file expanded-src)
    (setq-local chi--temp-image-file tmp-file)
    (add-hook 'kill-buffer-hook #'chi--cleanup-temp-image-file nil t)
    (let* ((win (selected-window))
           (img (image-get-display-property))
           (img-size (image-size img t))
           (win-w (window-body-width win t))
           (win-h (window-body-height win t))
           (scale (min (/ (float win-w) (car img-size))
                       (/ (float win-h) (cdr img-size)))))
      (image-transform-set-scale scale))
    tmp-file))

;; 内部ヘルパー: 元バッファの破棄・キャッシュ解放・節約量レポートをまとめて行う
(defun chi--finalize-shrunk-image (orig-buf width before-bytes &optional updated-default-p)
  "ORIG-BUF が画像バッファなら閉じてキャッシュを解放し、節約量を表示する。"
  (when (and (buffer-live-p orig-buf)
             (with-current-buffer orig-buf
               (derived-mode-p 'image-mode)))
    (kill-buffer orig-buf))
  (clear-image-cache)
  (redisplay t)
  (let* ((after-bytes (image-cache-size))
         (saved-bytes (max 0 (- before-bytes after-bytes))))
    (message "軽量メモモード%s（幅 %dpx）: キャッシュメモリ %s → %s（%s 節約！）"
            (if updated-default-p "確定・Emacs終了までﾃﾞﾌｫﾙﾄ更新" "")
             width
             (chi--format-bytes before-bytes)
             (chi--format-bytes after-bytes)
             (chi--format-bytes saved-bytes))))

;; 共通コア処理: 指定された元ファイルパスに対して縮小またはプレビュー調整ループを実行
(defun chi--shrink-image-core (src-file orig-buf &optional arg)
  "SRC-FILE を元に軽量化処理を行う。ORIG-BUF が画像なら完了時に閉じ、キャンセル時は元に戻る。"
  (let ((before-bytes (image-cache-size)))
    (if (not arg)
        (progn
          (chi--render-shrunk-image src-file chi/shrink-image-default-width)
          (chi--finalize-shrunk-image orig-buf chi/shrink-image-default-width before-bytes))
      (let ((preview-buf nil))
        (condition-case nil
            (let ((width (if (numberp arg)
                             arg
                           (read-number "ﾁｲ(・∀・)ｺﾏ!! : 縮小後の幅(px): "
                                        chi/shrink-image-default-width)))
                  (confirmed nil))
              (while (not confirmed)
                (when (buffer-live-p preview-buf)
                  (kill-buffer preview-buf))
                (chi--render-shrunk-image src-file width)
                (setq preview-buf (current-buffer))
                (redisplay t)
                (let* ((prompt (format "ﾁｲ(・∀・)ｺﾏ!! : この画質（幅 %dpx）でいいですか？ (y:決定 / n:幅を変更 / c:ｷｬﾝｾﾙ) "
                                       width))
                       (choice (read-char-choice prompt '(?y ?n ?c))))
                  (cond
                   ((eq choice ?y)
                    (setq confirmed t))
                   ((eq choice ?n)
                    (setq width (read-number "ﾁｲ(・∀・)ｺﾏ!! : 次の幅(px)を入力してください: " width)))
                   ((eq choice ?c)
                    (signal 'quit nil)))))
              (setq chi/shrink-image-default-width width)
              (chi--finalize-shrunk-image orig-buf width before-bytes t))
          (quit
           (when (buffer-live-p preview-buf)
             (kill-buffer preview-buf))
           (when (buffer-live-p orig-buf)
             (switch-to-buffer orig-buf))
           (clear-image-cache)
           (chi--msg-cancel "軽量化")))))))

;; 内部ヘルパー: 基準候補となる「他ウィンドウのファイルバッファ一覧」を取得する
(defun chi--get-candidate-base-buffers ()
  "現在選択中のウィンドウ以外に表示されている、ファイルを持つバッファ一覧を返す。"
  (let ((preferred nil)
        (others nil))
    (dolist (win (window-list))
      (unless (eq win (selected-window))
        (let ((buf (window-buffer win)))
          (with-current-buffer buf
            (when (and buffer-file-name
                       (not (memq buf preferred))
                       (not (memq buf others)))
              (if (derived-mode-p 'org-mode 'text-mode)
                  (push buf preferred)
                (push buf others)))))))
    (append (nreverse preferred) (nreverse others))))

;; 内部ヘルパー: 複数候補がある場合に y/n/c でトグルしながら基準バッファを選択する（3行表示UI）
(defun chi--select-base-dir-interactively (abs-path candidates)
  "CANDIDATES の中から基準にするバッファを選び、そのディレクトリを返す。"
  (cond
   ((null candidates)
    (file-name-directory abs-path))
   ((= (length candidates) 1)
    (file-name-directory (buffer-file-name (car candidates))))
   (t
    (let ((idx 0)
          (len (length candidates))
          (selected-dir nil))
      (while (not selected-dir)
        (let* ((buf (nth idx candidates))
               (dir (file-name-directory (buffer-file-name buf)))
               (rel (file-relative-name abs-path dir))
               (prompt (format "ﾁｲ(・∀・)ｺﾏ!! : 相対パスの基準バッファを選んでください [%d/%d]\n  → [%s]  %s\n  (y:決定 / n:次へ / c:ｷｬﾝｾﾙ) "
                               (1+ idx) len (buffer-name buf) rel))
               (choice (read-char-choice prompt '(?y ?n ?c))))
          (cond
           ((eq choice ?y)
            (setq selected-dir dir))
           ((eq choice ?n)
            (setq idx (mod (1+ idx) len)))
           ((eq choice ?c)
            (signal 'quit nil)))))
      selected-dir))))

;;;###autoload
(defun chi/shrink-current-image-buffer (&optional arg)
  "現在開いている画像を軽量メモ画像に差し替え、小さくてもウィンドウに強制拡大フィットする。"
  (interactive "P")
  (when-let* ((src-file (chi--get-valid-image-file)))
    (chi--shrink-image-core src-file (current-buffer) arg)))

;;;###autoload
(defun chi/dired-open-shrunk-image (&optional arg)
  "Dired上のカーソル位置の画像を、元ファイルを読み込まず直接軽量メモモードで開く。"
  (interactive "P")
  (when-let* ((src-file (chi--get-valid-image-file t)))
    (chi--shrink-image-core src-file (current-buffer) arg)))

;;;###autoload
(defun chi/copy-original-image-org-link (&optional arg)
  "現在表示している画像（軽量メモ含む）の元ファイルへの Org リンクをコピーする。
デフォルトでは絶対パス、前置引数（C-u）付きでは基準バッファを選んだ相対パスでコピーする。"
  (interactive "P")
  (when-let* ((src-file (chi--get-valid-image-file)))
    (condition-case nil
        (let* ((abs-path (expand-file-name src-file))
               (base-dir (when arg
                           (chi--select-base-dir-interactively
                            abs-path
                            (chi--get-candidate-base-buffers))))
               (target-path (if arg
                                (file-relative-name abs-path base-dir)
                              abs-path))
               (mode-label (if arg "相対パス" "絶対パス"))
               (org-link (format "[[file:%s]]" target-path)))
          (kill-new org-link)
          (message "ﾁｲ(・∀・)ｺﾏ!! : %sでコピーしました → %s" mode-label org-link))
      (quit
       (chi--msg-cancel "リンクのコピー")))))

(provide 'chi-shrink-image)
;;; chi-shrink-image.el ends here
