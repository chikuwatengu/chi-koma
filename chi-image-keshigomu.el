;;; chi-nuritsubushi-image.el --- 画像の一部を矩形で塗りつぶして元ファイルを書き換える -*- lexical-binding: t; -*-

;; Author: chi
;; Version: 0.1.0-alpha
;; Keywords: multimedia, convenience
;; Package-Requires: ((emacs "27.1"))

;;; Commentary:
;; ちいこま（ちいさくてかわいいコマンド）シリーズ。
;; image-mode や軽量メモ画像上でドラッグまたは2点クリックで範囲を指定し、
;; 外部ツール（ImageMagick / libvips）を使って元の画像ファイルを直接塗りつぶします。

;;; Code:

(require 'cl-lib)

(defgroup chi/nuritsubushi-image nil
  "画像の一部を矩形で塗りつぶして元ファイルを書き換える設定。"
  :group 'multimedia)

;; バージョン設定
(defconst chi/nuritsubushi-image-version "0.1.0-alpha"
  "Current version of `chi-nuritsubushi-image'.")

;;;###autoload
(defun chi/nuritsubushi-image-version ()
  "Display the current version of `chi-nuritsubushi-image'."
  (interactive)
  (message "ﾁｲ(・∀・)ｺﾏ!! : chi-nuritsubushi-image v%s" chi/nuritsubushi-image-version))

(defcustom chi/nuritsubushi-image-rgb "255 255 255"
  "画像を塗りつぶす際のデフォルト色（R G B のスペース区切り文字列）。"
  :type 'string
  :group 'chi/nuritsubushi-image)

(defvar-local chi--nuritsubushi-backups nil
  "現在の画像バッファで作成されたバックアップファイルのパス一覧。")

(defun chi--nuritsubushi-msg-cancel ()
  "キャンセル時の統一メッセージを出力する。"
  (message "┏( .-. ┏ ) ┓ : 塗りつぶしをキャンセルしました"))

(defun chi--nuritsubushi-target-file ()
  "対象となる元画像ファイルのパスを返す（軽量メモバッファにも対応）。"
  (let ((file (or (bound-and-true-p chi--original-image-file)
                  (buffer-file-name))))
    (if (and file
             (not (file-directory-p file))
             (derived-mode-p 'image-mode)
             (string-match-p "\\.\\(?:jpe?g\\|png\\|webp\\|gif\\|bmp\\)\\'"
                             (downcase file)))
        file
      (message "ミ(◕‿‿◕｡)彡 : 画像ファイルではありません")
      nil)))

;; ロードマップ（今後の拡張候補）:
;; 3. GraphicsMagick (gm convert / gm identify)
;; 4. Python + Pillow (python3 + PIL.ImageDraw)
(defun chi--nuritsubushi-detect-backend ()
  "利用可能な画像処理バックエンドを優先順（ImageMagick -> libvips）で返す。"
  (cond
   ((executable-find "magick") 'magick)
   ((and (executable-find "convert") (executable-find "identify")) 'im6)
   ((and (executable-find "vips") (executable-find "vipsheader")) 'vips)
   (t nil)))

(defun chi--nuritsubushi-get-dimensions (file backend)
  "FILE の元画像の幅と高さを (WIDTH . HEIGHT) のコンスセルで返す。"
  (let ((qfile (shell-quote-argument (expand-file-name file)))
        (fmt "%w %h"))
    (pcase backend
      ('magick
       (let* ((cmd (format "magick identify -format '%s' %s" fmt qfile))
              (parts (split-string (shell-command-to-string cmd))))
         (cons (string-to-number (car parts))
               (string-to-number (cadr parts)))))
      ('im6
       (let* ((cmd (format "identify -format '%s' %s" fmt qfile))
              (parts (split-string (shell-command-to-string cmd))))
         (cons (string-to-number (car parts))
               (string-to-number (cadr parts)))))
      ('vips
       (let* ((w-cmd (format "vipsheader -f width %s" qfile))
              (h-cmd (format "vipsheader -f height %s" qfile))
              (w (string-to-number (shell-command-to-string w-cmd)))
              (h (string-to-number (shell-command-to-string h-cmd))))
         (cons w h))))))

(defun chi--nuritsubushi-execute-fill (src out x y w h rgb backend)
  "SRC の (X, Y) から幅 W・高さ H の矩形を RGB で塗りつぶし OUT へ書き出す。"
  (let ((exit-code
         (pcase backend
           ((or 'magick 'im6)
            (let ((cmd (if (eq backend 'magick) "magick" "convert"))
                  (color-str (format "rgb(%s)" (string-replace " " "," rgb)))
                  (rect-str (format "rectangle %d,%d %d,%d" x y (+ x w) (+ y h))))
              (call-process cmd nil nil nil
                            src "-fill" color-str "-draw" rect-str out)))
           ('vips
            (call-process "vips" nil nil nil
                          "draw_rect" src out rgb
                          (number-to-string x)
                          (number-to-string y)
                          (number-to-string w)
                          (number-to-string h)
                          "--fill" "true")))))
    (zerop exit-code)))

(defun chi--nuritsubushi-rendered-size ()
  "現在画面に描画されている画像のピクセルサイズ (WIDTH . HEIGHT) を返す。"
  (when-let* ((img (image-get-display-property)))
    (image-display-size img t)))

(defun chi--nuritsubushi-event-xy (ev)
  "マウスイベント EV から画像オブジェクト上の相対座標 (X . Y) を取得する。"
  (when (consp ev)
    (let* ((end-pos (and (fboundp 'event-end) (event-end ev)))
           (start-pos (event-start ev))
           (xy-end (and (listp end-pos) (posn-object-x-y end-pos)))
           (xy-start (and (listp start-pos) (posn-object-x-y start-pos))))
      (cond
       ((and (consp xy-end) (numberp (car xy-end)) (numberp (cdr xy-end)))
        xy-end)
       ((and (consp xy-start) (numberp (car xy-start)) (numberp (cdr xy-start)))
        xy-start)
       (t nil)))))

(defun chi--nuritsubushi-make-preview-image (data-uri disp-w disp-h x0 y0 x1 y1)
  "DATA-URI を背景にし、DISP-W x DISP-H 上に仮矩形と対角線を描いた SVG 画像を返す。"
  (let* ((rx (min x0 x1))
         (ry (min y0 y1))
         (rw (max 1 (abs (- x1 x0))))
         (rh (max 1 (abs (- y1 y0))))
         (ns (concat "http://" "www.w3.org" "/2000/svg"))
         (xlink (concat "http://" "www.w3.org" "/1999/xlink"))
         (svg (concat
               (format "\x3csvg xmlns='%s' xmlns:xlink='%s' width='%d' height='%d'\x3e"
                       ns xlink disp-w disp-h)
               (format "\x3cimage href='%s' xlink:href='%s' x='0' y='0' width='%d' height='%d' preserveAspectRatio='none'/\x3e"
                       data-uri data-uri disp-w disp-h)
               (format "\x3crect x='%d' y='%d' width='%d' height='%d' " rx ry rw rh)
               "fill='#ff3333' fill-opacity='0.25' stroke='#ff0000' stroke-width='2'/\x3e"
               (format "\x3cline x1='%d' y1='%d' x2='%d' y2='%d' " x0 y0 x1 y1)
               "stroke='#0066ff' stroke-width='1.5' stroke-dasharray='4,3'/\x3e"
               "\x3c/svg\x3e")))
    (create-image svg 'svg t :width disp-w :height disp-h)))

(defun chi--nuritsubushi-read-rect (disp-w disp-h)
  "2点クリックまたはドラッグで表示画像上の矩形と実描画サイズを返す。
戻り値は (X0 Y0 X1 Y1 ACTUAL-W ACTUAL-H) のリスト。キャンセル時は nil。"
  (let* ((view-file (buffer-file-name))
         (ext (downcase (or (file-name-extension view-file) "jpeg")))
         (mime (if (string= ext "jpg") "image/jpeg" (concat "image/" ext)))
         (b64 (with-temp-buffer
                (set-buffer-multibyte nil)
                (insert-file-contents-literally view-file)
                (base64-encode-string (buffer-string) t)))
         (data-uri (format "data:%s;base64,%s" mime b64))
         (ov nil)
         (svg-w disp-w)
         (svg-h disp-h)
         (actual-w disp-w)
         (actual-h disp-h)
         (p0 nil)
         (p1 nil)
         (done nil)
         (cancelled nil))
    (unwind-protect
        (track-mouse
          (while (and (not p0) (not cancelled))
            (let* ((msg "ﾁｲ(・∀・)ｺﾏ!! : ドラッグ、または1点目をクリック (q/C-g: ｷｬﾝｾﾙ)")
                   (ev (read-event msg))
                   (etype (event-basic-type ev))
                   (mods (event-modifiers ev)))
              (cond
               ((or (eq ev ?q) (eq ev ?\C-g))
                (setq cancelled t))
               ((and (eq etype 'mouse-1) (memq 'down mods))
                (let ((xy (chi--nuritsubushi-event-xy ev)))
                  (if xy
                      (setq p0 xy)
                    (message "ミ(◕‿‿◕｡)彡 : 画像の上をクリックしてください")))))))
          ;; 初回オーバーレイ生成時に実描画サイズを測り、SVG指定サイズを自動補正する
          (when (and p0 (not cancelled))
            (let* ((probe (chi--nuritsubushi-make-preview-image
                           data-uri disp-w disp-h 0 0 0 0))
                   (psize (image-display-size probe t))
                   (pw (float (car psize)))
                   (ph (float (cdr psize))))
              (when (and (> pw 0) (> ph 0))
                (setq svg-w (max 1 (round (* disp-w (/ (float disp-w) pw)))))
                (setq svg-h (max 1 (round (* disp-h (/ (float disp-h) ph)))))))
            (setq ov (make-overlay (point-min) (point-max)))
            (overlay-put ov 'priority most-positive-fixnum))
          (let ((dragging t)
                (cur p0))
            (while (and (not done) (not cancelled))
              (when (and ov p0 cur data-uri)
                (let* ((sx (/ (float svg-w) (float disp-w)))
                       (sy (/ (float svg-h) (float disp-h)))
                       (svg-img (chi--nuritsubushi-make-preview-image
                                 data-uri svg-w svg-h
                                 (round (* (car p0) sx))
                                 (round (* (cdr p0) sy))
                                 (round (* (car cur) sx))
                                 (round (* (cdr cur) sy))))
                       (rsize (image-display-size svg-img t)))
                  (setq actual-w disp-w)
                  (setq actual-h disp-h)
                  (overlay-put ov 'display svg-img)
                  (set-window-vscroll (selected-window) 0)))
              (let* ((prompt (if dragging
                                 "ﾁｲ(・∀・)ｺﾏ!! : ドラッグして離すか、2点目をクリック (q: ｷｬﾝｾﾙ)"
                               "ﾁｲ(・∀・)ｺﾏ!! : 2点目をクリックしてください (q: ｷｬﾝｾﾙ)"))
                     (ev (read-event prompt))
                     (etype (event-basic-type ev))
                     (mods (event-modifiers ev)))
                (cond
                 ((or (eq ev ?q) (eq ev ?\C-g))
                  (setq cancelled t))
                 ((mouse-movement-p ev)
                  (let ((xy (chi--nuritsubushi-event-xy ev)))
                    (when xy
                      (setq cur xy))))
                 ((and (memq etype '(mouse-1 drag-mouse-1))
                       (not (memq 'down mods)))
                  (let ((xy (or (chi--nuritsubushi-event-xy ev) cur)))
                    (if (and dragging
                             (or (>= (abs (- (car xy) (car p0))) 5)
                                 (>= (abs (- (cdr xy) (cdr p0))) 5)))
                        (progn
                          (setq p1 xy)
                          (setq done t))
                      (setq dragging nil))))
                 ((and (not dragging) (eq etype 'mouse-1) (memq 'down mods))
                  (let ((xy (chi--nuritsubushi-event-xy ev)))
                    (when xy
                      (setq p1 xy)
                      (setq done t)))))))))
      (when ov
        (delete-overlay ov)))
    (if (or cancelled (not p0) (not p1))
        nil
      (list (min (car p0) (car p1))
            (min (cdr p0) (cdr p1))
            (max (car p0) (car p1))
            (max (cdr p0) (cdr p1))
            actual-w
            actual-h))))

(defun chi--nuritsubushi-make-backup (orig-file)
  "ORIG-FILE の連番バックアップを同ディレクトリに作成し、パスを返す。"
  (let* ((dir (file-name-directory orig-file))
         (base (file-name-base orig-file))
         (ext (or (file-name-extension orig-file) "jpg"))
         (ts (format-time-string "%Y%m%d-%H%M%S"))
         (seq (1+ (length chi--nuritsubushi-backups)))
         (bak-name (format "%s.chi-bak-%s-%02d.%s" base ts seq ext))
         (bak-path (expand-file-name bak-name dir)))
    (copy-file orig-file bak-path t t)
    (push bak-path chi--nuritsubushi-backups)
    bak-path))

(defun chi--nuritsubushi-cleanup-backups ()
  "バッファ削除時に、作成されたバックアップファイルを削除するか対話確認する。"
  (let ((existing (cl-remove-if-not #'file-exists-p chi--nuritsubushi-backups)))
    (when existing
      (let ((q (format "ﾁｲ(・∀・)ｺﾏ!! : バックアップ（%d個）を削除しますか？ "
                       (length existing))))
        (if (y-or-n-p q)
            (progn
              (dolist (f existing)
                (ignore-errors (delete-file f)))
              (message "ﾁｲ(・∀・)ｺﾏ!! : バックアップを %d 個削除しました" (length existing)))
          (message "ﾁｲ(・∀・)ｺﾏ!! : バックアップを %d 個残しました" (length existing)))))))

(defun chi--nuritsubushi-reload-current-buffer (orig-file)
  "バッファを切り替えずに ORIG-FILE の最新内容を表示へ反映する。"
  (let ((tmp-file (bound-and-true-p chi--temp-image-file)))
    (when (and tmp-file (file-exists-p tmp-file))
      (let ((w (if (boundp 'chi/shrink-image-default-width)
                   chi/shrink-image-default-width
                 250)))
        (if (executable-find "vipsthumbnail")
            (call-process "vipsthumbnail" nil nil nil
                          orig-file "-s" (format "%d" w)
                          "-o" (format "%s[Q=60]" tmp-file))
          (call-process "convert" nil nil nil
                        orig-file "-resize" (format "%dx" w)
                        "-quality" "60" tmp-file))))
    (clear-image-cache)
    (revert-buffer t t t)))

(defun chi--nuritsubushi-apply (src-file backend disp-w disp-h rect rgb)
  "RECT の座標を元画像サイズへ換算して塗りつぶしプレビューを表示し、確認後に SRC-FILE を更新する。
やり直し（n）が選ばれた場合は 'retry を返す。"
  (let* ((orig-size (chi--nuritsubushi-get-dimensions src-file backend))
         (orig-w (car orig-size))
         (orig-h (cdr orig-size))
         (sx (/ (float orig-w) (float disp-w)))
         (sy (/ (float orig-h) (float disp-h)))
         (x0 (max 0 (min orig-w (round (* (nth 0 rect) sx)))))
         (y0 (max 0 (min orig-h (round (* (nth 1 rect) sy)))))
         (x1 (max 0 (min orig-w (round (* (nth 2 rect) sx)))))
         (y1 (max 0 (min orig-h (round (* (nth 3 rect) sy)))))
         (w (max 1 (- x1 x0)))
         (h (max 1 (- y1 y0)))
         (ext (or (file-name-extension src-file) "jpg"))
         (tmp-out (make-temp-file "chi-nuritsubushi-" nil (concat "." ext)))
         (preview-ov nil)
         (was-skk (bound-and-true-p skk-mode))
         (result nil))
    (unwind-protect
        (if (not (chi--nuritsubushi-execute-fill src-file tmp-out x0 y0 w h rgb backend))
            (message "ミ(◕‿‿◕｡)彡 : 画像の塗りつぶし処理に失敗しました")
          ;; 選択時と1pxも狂わない同じSVGラッパー＆自動サイズ補正で塗りつぶし結果を表示
          (let* ((mime (if (string= (downcase ext) "jpg")
                           "image/jpeg"
                         (concat "image/" (downcase ext))))
                 (b64 (with-temp-buffer
                        (set-buffer-multibyte nil)
                        (insert-file-contents-literally tmp-out)
                        (base64-encode-string (buffer-string) t)))
                 (data-uri (format "data:%s;base64,%s" mime b64))
                 (probe (chi--nuritsubushi-make-preview-image
                         data-uri disp-w disp-h 0 0 0 0))
                 (psize (image-display-size probe t))
                 (pw (float (car psize)))
                 (ph (float (cdr psize)))
                 (svg-w (if (> pw 0)
                            (max 1 (round (* disp-w (/ (float disp-w) pw))))
                          disp-w))
                 (svg-h (if (> ph 0)
                            (max 1 (round (* disp-h (/ (float disp-h) ph))))
                          disp-h))
                 (preview-img (chi--nuritsubushi-make-preview-image
                               data-uri svg-w svg-h 0 0 0 0)))
            (setq preview-ov (make-overlay (point-min) (point-max)))
            (overlay-put preview-ov 'priority most-positive-fixnum)
            (overlay-put preview-ov 'display preview-img)
            (set-window-vscroll (selected-window) 0)
            (redisplay t))
          (when was-skk
            (skk-mode -1))
          (let* ((prompt (format "ﾁｲ(・∀・)ｺﾏ!! : この塗りつぶし（%dx%d）でいいですか？ (y:決定 / n:やり直し / c:ｷｬﾝｾﾙ) "
                                 w h))
                 (choice (condition-case nil
                             (read-char-choice prompt '(?y ?n ?c))
                           (quit ?c))))
            (when preview-ov
              (delete-overlay preview-ov)
              (setq preview-ov nil))
            (cond
             ((eq choice ?y)
              (chi--nuritsubushi-make-backup src-file)
              (add-hook 'kill-buffer-hook #'chi--nuritsubushi-cleanup-backups nil t)
              (rename-file tmp-out src-file t)
              (chi--nuritsubushi-reload-current-buffer src-file)
              (message "ﾁｲ(・∀・)ｺﾏ!! : 元画像を塗りつぶしました（%s / %dx%d）"
                       backend w h)
              (setq result 'ok))
             ((eq choice ?n)
              (setq result 'retry))
             (t
              (chi--nuritsubushi-msg-cancel)
              (setq result 'cancel)))))
      (when preview-ov
        (delete-overlay preview-ov))
      (when (and was-skk (fboundp 'skk-mode) (not (bound-and-true-p skk-mode)))
        (skk-mode 1))
      (when (file-exists-p tmp-out)
        (ignore-errors (delete-file tmp-out))))
    result))

;;;###autoload
(defun chi/nuritsubushi-image (&optional arg)
  "表示中の画像の指定範囲（ドラッグまたは2点クリック）を塗りつぶし、元ファイルを直接書き換える。
単体の image-mode でも、chi-shrink-image の軽量メモモードでも動作する。
前置引数（C-u）付きで塗りつぶし色（R G B）を一時的に指定できる。"
  (interactive "P")
  (let ((src-file (chi--nuritsubushi-target-file))
        (backend (chi--nuritsubushi-detect-backend)))
    (cond
     ((not src-file) nil)
     ((not backend)
      (message "ミ(◕‿‿◕｡)彡 : ImageMagick または libvips が見つかりません"))
     (t
      (let ((rgb (if arg
                     (read-string "ﾁｲ(・∀・)ｺﾏ!! : 塗りつぶし色 (R G B): "
                                  chi/nuritsubushi-image-rgb)
                   chi/nuritsubushi-image-rgb))
            (looping t))
        (while looping
          (setq looping nil)
          (let ((rendered-size (chi--nuritsubushi-rendered-size)))
            (if (not rendered-size)
                (message "ミ(◕‿‿◕｡)彡 : 表示中の画像サイズを取得できませんでした")
              (let* ((disp-w (round (car rendered-size)))
                     (disp-h (round (cdr rendered-size)))
                     (res (chi--nuritsubushi-read-rect disp-w disp-h)))
                (if (not res)
                    (chi--nuritsubushi-msg-cancel)
                  (let ((rect (cl-subseq res 0 4))
                        (actual-w (nth 4 res))
                        (actual-h (nth 5 res)))
                    (when (eq (chi--nuritsubushi-apply
                               src-file backend actual-w actual-h rect rgb)
                              'retry)
                      (setq looping t)))))))))))))

(provide 'chi-nuritsubushi-image)
;;; chi-nuritsubushi-image.el ends here
