  ;;; chi-kill-ring-mode.el --- Independent, reorderable kill-ring with tiered persistence -*- lexical-binding: t; -*-

  ;; Author: chikuwatengu
  ;; Version: 0.1.1-alpha
  ;; Package-Requires: ((emacs "27.1"))
  ;; Keywords: convenience, kill-ring

  ;;; Commentary:
  ;; An independent kill-ring storage (`chi-kill-ring') with separate pinned items,
  ;; dired-like batch reordering/deletion UI, inline text editing (duplicate or
  ;; overwrite), sticky header/help/pinned panes, minibuffer completion yank,
  ;; tiered overflow archiving, and date-range file rotation.

  ;;; Code:

  (require 'seq)
  (require 'cl-lib)

  (defgroup chi-kill-ring-mode nil
    "Independent, reorderable kill-ring storage."
    :group 'killing
    :prefix "chi/kill-ring-")

  ;;; Customization Variables

  (defcustom chi/kill-ring-max 60
    "Maximum number of active items kept in `chi-kill-ring'."
    :type 'integer
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-archive-threshold nil
    "Threshold count to offload overflow items from `chi-kill-ring' to archive.
  When nil, items beyond `chi/kill-ring-max' are discarded without creating files."
    :type '(choice (const :tag "Disabled (discard overflow)" nil)
                   (integer :tag "Threshold count"))
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-pinned-max 30
    "Maximum number of pinned items kept in `chi-kill-ring-pinned'."
    :type 'integer
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-pinned-archive-threshold nil
    "Threshold count to offload oldest pinned items when exceeding `chi/kill-ring-pinned-max'.
  When nil, adding a new pinned item beyond `chi/kill-ring-pinned-max' is blocked
  with a warning message so pinned items are never silently lost."
    :type '(choice (const :tag "Disabled (block when full)" nil)
                   (integer :tag "Threshold count"))
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-pinned-display-limit 5
    "Maximum number of pinned items shown initially in `chi/kill-ring-browse'.
  When nil, all pinned items are displayed. When exceeded, a collapsible
  \"more...\" indicator is shown (toggleable with TAB)."
    :type '(choice (const :tag "Show all" nil)
                   (integer :tag "Max visible pinned items"))
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-sticky-header t
    "When non-nil, keep the top `ﾁｲ(・∀・)ｺﾏ!!' status line fixed while scrolling."
    :type 'boolean
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-sticky-help nil
    "[Experimental] When non-nil, keep the keybinding help line fixed in header-line.
  Note: Because Emacs `header-line-format' is single-line only, long text may be
  truncated on narrow windows. When nil (default), the help line wraps inside the buffer."
    :type 'boolean
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-sticky-pinned nil
    "[Experimental] When non-nil, display pinned items in a separate fixed top pane.
  Note: Closing with `q' may leave the split window layout depending on your window config."
    :type 'boolean
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-sync-from-kill-ring t
    "When non-nil, newly killed text in built-in `kill-ring' is synced to `chi-kill-ring'."
    :type 'boolean
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-sync-append-to-bottom nil
    "When non-nil, synced items from built-in `kill-ring' are added to the bottom.
  When nil (default), newest items appear at the top."
    :type 'boolean
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-persistence nil
    "How `chi-kill-ring' and `chi-kill-ring-pinned' are persisted across sessions."
    :type '(choice (const :tag "None (Session only)" nil)
                   (const :tag "Via savehist" savehist)
                   (const :tag "Dedicated .eld files (chi-kill-ring-history.eld / chi-kill-ring-pinned.eld)" file)
                   (const :tag "Both savehist and .eld files (chi-kill-ring-history.eld / chi-kill-ring-pinned.eld)" both))
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-directory user-emacs-directory
    "Directory where history, pinned, and archive `.eld' files are saved."
    :type 'directory
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-file-rotation 'monthly
    "Date-range rotation policy for saved `.eld' files.
  - `none': Single static file (e.g. `chi-kill-ring-history.eld').
  - `weekly': Rotated every week (Mon-Sun) with date range in filename.
  - `monthly': Rotated every calendar month with date range in filename.
  - integer: Rotated every N days from Unix epoch."
    :type '(choice (const :tag "No rotation (single file)" none)
                   (const :tag "Weekly (YYYY-MM-DD_YYYY-MM-DD)" weekly)
                   (const :tag "Monthly (YYYY-MM-DD_YYYY-MM-DD)" monthly)
                   (integer :tag "Every N days"))
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-deduplicate t
    "When non-nil, avoid duplicate strings in `chi-kill-ring' and `chi-kill-ring-pinned'."
    :type 'boolean
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-yank-promotes nil
    "When non-nil, yanking a non-pinned item promotes it to the top of `chi-kill-ring'."
    :type 'boolean
    :group 'chi-kill-ring-mode)

  (defcustom chi/kill-ring-flush-idle-delay 15
    "Idle seconds before flushing buffered archive items to disk."
    :type 'number
    :group 'chi-kill-ring-mode)

  ;;; Internal Variables

  (defvar chi-kill-ring nil
    "Active non-pinned kill-ring strings, ordered from newest/top (0) to bottom.")

  (defvar chi-kill-ring-pinned nil
    "Pinned kill-ring strings, kept separately from normal history.")

  (defvar chi/kill-ring--archive-buffer nil
    "Temporary buffer of overflow items waiting to be flushed to disk.")

  (defvar chi/kill-ring--idle-timer nil
    "Idle timer for flushing archive items.")

  ;;; Date Rotation & File Path Helpers

  (defun chi/kill-ring--current-period-range (&optional time)
    "Return (START-STR . END-STR) formatted as YYYY-MM-DD for TIME."
    (let* ((now (or time (current-time)))
           (decoded (decode-time now))
           (day (nth 3 decoded))
           (month (nth 4 decoded))
           (year (nth 5 decoded))
           (dow (nth 6 decoded)))
      (pcase chi/kill-ring-file-rotation
        ('none nil)
        ('monthly
         (let* ((start (encode-time 0 0 0 1 month year))
                (next-month (if (= month 12) 1 (1+ month)))
                (next-year (if (= month 12) (1+ year) year))
                (end (time-subtract (encode-time 0 0 0 1 next-month next-year)
                                    (days-to-time 1))))
           (cons (format-time-string "%Y-%m-%d" start)
                 (format-time-string "%Y-%m-%d" end))))
        ('weekly
         (let* ((offset-from-mon (if (= dow 0) 6 (1- dow)))
                (today-start (encode-time 0 0 0 day month year))
                (start (time-subtract today-start (days-to-time offset-from-mon)))
                (end (time-add start (days-to-time 6))))
           (cons (format-time-string "%Y-%m-%d" start)
                 (format-time-string "%Y-%m-%d" end))))
        ((pred integerp)
         (let* ((days-since-epoch (/ (floor (float-time now)) 86400))
                (period-idx (/ days-since-epoch (max 1 chi/kill-ring-file-rotation)))
                (start-days (* period-idx (max 1 chi/kill-ring-file-rotation)))
                (end-days (+ start-days (max 1 chi/kill-ring-file-rotation) -1))
                (start (seconds-to-time (* start-days 86400)))
                (end (seconds-to-time (* end-days 86400))))
           (cons (format-time-string "%Y-%m-%d" start)
                 (format-time-string "%Y-%m-%d" end))))
        (_ nil))))

  (defun chi/kill-ring--resolve-file (base-name)
    "Resolve full file path for BASE-NAME applying `chi/kill-ring-file-rotation'."
    (let ((range (chi/kill-ring--current-period-range)))
      (expand-file-name
       (if range
           (format "%s_%s_%s.eld" base-name (car range) (cdr range))
         (format "%s.eld" base-name))
       chi/kill-ring-directory)))

  (defun chi/kill-ring--latest-file-for-base (base-name)
    "Find the current or most recent existing `.eld' file matching BASE-NAME."
    (let ((current (chi/kill-ring--resolve-file base-name)))
      (if (file-readable-p current)
          current
        (when (file-directory-p chi/kill-ring-directory)
          (let* ((pattern (concat "^" (regexp-quote base-name) ".*\\.eld$"))
                 (matches (sort (directory-files chi/kill-ring-directory t pattern)
                                #'string>)))
            (car matches))))))

  ;;; Core Data Manipulation

  (defun chi/kill-ring--normalize-string (str)
    "Strip text properties from STR."
    (substring-no-properties str))

  (defun chi/kill-ring--enforce-limits ()
    "Trim `chi-kill-ring' according to `chi/kill-ring-max' and archive threshold."
    (let* ((len (length chi-kill-ring))
           (threshold (or chi/kill-ring-archive-threshold chi/kill-ring-max)))
      (when (> len threshold)
        (let ((keep (seq-take chi-kill-ring chi/kill-ring-max))
              (overflow (seq-drop chi-kill-ring chi/kill-ring-max)))
          (setq chi-kill-ring keep)
          (when chi/kill-ring-archive-threshold
            (setq chi/kill-ring--archive-buffer
                  (append chi/kill-ring--archive-buffer overflow)))))))

  (defun chi/kill-ring-push (str &optional append-to-bottom)
    "Add STR to `chi-kill-ring'.
  Inserts at top by default, or at bottom if APPEND-TO-BOTTOM is non-nil."
    (when (and (stringp str) (not (string-empty-p str)))
      (let ((clean (chi/kill-ring--normalize-string str)))
        (unless (and chi/kill-ring-deduplicate
                     (member clean chi-kill-ring-pinned))
          (if append-to-bottom
              (unless (and chi/kill-ring-deduplicate
                           (member clean chi-kill-ring))
                (setq chi-kill-ring (append chi-kill-ring (list clean))))
            (when chi/kill-ring-deduplicate
              (setq chi-kill-ring (delete clean chi-kill-ring)))
            (push clean chi-kill-ring))
          (chi/kill-ring--enforce-limits)))))

  (defun chi/kill-ring-pin-string (str)
  "Add STR to chi-kill-ring-pinned', respecting chi/kill-ring-pinned-max'."
  (when (and (stringp str) (not (string-empty-p str)))
  (let ((clean (chi/kill-ring--normalize-string str)))
  (when chi/kill-ring-deduplicate
  (setq chi-kill-ring-pinned (delete clean chi-kill-ring-pinned))
  (setq chi-kill-ring (delete clean chi-kill-ring)))
  (let* ((len (length chi-kill-ring-pinned))
  (threshold (or chi/kill-ring-pinned-archive-threshold
  chi/kill-ring-pinned-max)))
  (if (and (>= len chi/kill-ring-pinned-max)
  (null chi/kill-ring-pinned-archive-threshold))
  (progn
  (message "ピン留め上限 (%d件) に達しています。既存のピン留めを解除してください。"
  chi/kill-ring-pinned-max)
  nil)
  (push clean chi-kill-ring-pinned)
  (when (> (length chi-kill-ring-pinned) threshold)
  (let ((keep (seq-take chi-kill-ring-pinned chi/kill-ring-pinned-max))
  (overflow (seq-drop chi-kill-ring-pinned chi/kill-ring-pinned-max)))
  (setq chi-kill-ring-pinned keep)
  (when chi/kill-ring-pinned-archive-threshold
  (setq chi/kill-ring--archive-buffer
  (append chi/kill-ring--archive-buffer overflow)))))
  t)))))
  ;;; Persistence & Archive I/O
  (defun chi/kill-ring--write-list-to-file (list file &optional append)
  "Write LIST of strings as s-expressions to FILE."
  (when list
  (let ((dir (file-name-directory file)))
  (unless (file-exists-p dir)
  (make-directory dir t)))
  (with-temp-buffer
  (let ((print-length nil)
  (print-level nil))
  (dolist (item list)
  (prin1 item (current-buffer))
  (insert "\n")))
  (write-region (point-min) (point-max) file append 'silent))))
  (defun chi/kill-ring--read-list-from-file (file)
  "Read s-expression strings from FILE."
  (when (and file (file-readable-p file))
  (with-temp-buffer
  (insert-file-contents file)
  (goto-char (point-min))
  (let (items)
  (condition-case nil
  (while t
  (let ((obj (read (current-buffer))))
  (when (stringp obj)
  (push obj items))))
  (end-of-file nil))
  (nreverse items)))))
  (defun chi/kill-ring-flush-archive ()
  "Flush buffered overflow items to the dated archive `.eld' file."
  (interactive)
  (when (and (or chi/kill-ring-archive-threshold
  chi/kill-ring-pinned-archive-threshold)
  chi/kill-ring--archive-buffer)
  (chi/kill-ring--write-list-to-file
  chi/kill-ring--archive-buffer
  (chi/kill-ring--resolve-file "chi-kill-ring-archive")
  t)
  (setq chi/kill-ring--archive-buffer nil)))
  (defun chi/kill-ring-save-history ()
  "Save active chi-kill-ring' and chi-kill-ring-pinned' to `.eld' files."
  (interactive)
  (chi/kill-ring-flush-archive)
  (when (memq chi/kill-ring-persistence '(file both))
  (chi/kill-ring--write-list-to-file
  chi-kill-ring
  (chi/kill-ring--resolve-file "chi-kill-ring-history")
  nil)
  (chi/kill-ring--write-list-to-file
  chi-kill-ring-pinned
  (chi/kill-ring--resolve-file "chi-kill-ring-pinned")
  nil)))
  (defun chi/kill-ring-load-history ()
  "Load chi-kill-ring' and chi-kill-ring-pinned' from the latest `.eld' files."
  (interactive)
  (when (memq chi/kill-ring-persistence '(file both))
  (let ((hist-file (chi/kill-ring--latest-file-for-base "chi-kill-ring-history"))
  (pin-file (chi/kill-ring--latest-file-for-base "chi-kill-ring-pinned")))
  (when hist-file
  (setq chi-kill-ring
  (seq-take (chi/kill-ring--read-list-from-file hist-file)
  chi/kill-ring-max)))
  (when pin-file
  (setq chi-kill-ring-pinned
  (seq-take (chi/kill-ring--read-list-from-file pin-file)
  chi/kill-ring-pinned-max))))))
  ;;; Sync Hook
  (defun chi/kill-ring--on-kill-new (string &optional _replace)
  "Advice to sync STRING from kill-new' into chi-kill-ring'."
  (when chi/kill-ring-sync-from-kill-ring
  (chi/kill-ring-push string chi/kill-ring-sync-append-to-bottom)))
  ;;; Minibuffer Completion Yank (`chi/kill-ring-yank')
  (defun chi/kill-ring--format-candidate (str pinned-p idx)
  "Format STR for `completing-read' display."
  (let* ((single-line (replace-regexp-in-string "[\n\r\t]+" " " str))
  (truncated (if (> (length single-line) 100)
  (concat (substring single-line 0 97) "...")
  single-line))
  (prefix (if pinned-p
  (format "[📌%02d] " (1+ idx))
  (format "[%02d]   " (1+ idx)))))
  (propertize (concat prefix truncated) 'chi-kill-ring-raw str 'chi-kill-ring-pinned pinned-p)))
  ;;;###autoload
  (defun chi/kill-ring-yank ()
  "Select an item from chi-kill-ring-pinned' or chi-kill-ring' via minibuffer and yank."
  (interactive)
  (let ((candidates nil)
  (idx 0))
  (dolist (s chi-kill-ring-pinned)
  (push (chi/kill-ring--format-candidate s t idx) candidates)
  (cl-incf idx))
  (setq idx 0)
  (dolist (s chi-kill-ring)
  (push (chi/kill-ring--format-candidate s nil idx) candidates)
  (cl-incf idx))
  (setq candidates (nreverse candidates))
  (if (null candidates)
  (message "chi-kill-ring は空です")
  (let* ((choice (completing-read "Yank from chi-kill-ring: " candidates nil t))
  (matched (car (member choice candidates)))
  (raw (and matched (get-text-property 0 'chi-kill-ring-raw matched)))
  (pinned-p (and matched (get-text-property 0 'chi-kill-ring-pinned matched))))
  (when raw
  (insert raw)
  (when (and chi/kill-ring-yank-promotes (not pinned-p))
  (chi/kill-ring-push raw nil)))))))
  ;;; Inline Item Editor (chi/kill-ring-edit-mode)
  (defvar-local chi/kill-ring--edit-target-key nil)
  (defvar-local chi/kill-ring--edit-overwrite nil)
  (defconst chi/kill-ring--edit-buffer-name "chi-kill-ring-edit")
  (defun chi/kill-ring-edit-commit ()
  "Save edited text back into chi-kill-ring' or chi-kill-ring-pinned' and close editor."
  (interactive)
  (let* ((text (buffer-substring-no-properties (point-min) (point-max)))
  (key chi/kill-ring--edit-target-key)
  (overwrite chi/kill-ring--edit-overwrite)
  (section (car key))
  (idx (cdr key)))
  (if (string-empty-p text)
  (message "空のテキストは保存できません（中止する場合は C-c C-k）")
  (if overwrite
  (if (eq section 'pinned)
  (when (< idx (length chi-kill-ring-pinned))
  (setf (nth idx chi-kill-ring-pinned) text))
  (when (< idx (length chi-kill-ring))
  (setf (nth idx chi-kill-ring) text)))
  (if (eq section 'pinned)
  (chi/kill-ring-pin-string text)
  (chi/kill-ring-push text nil)))
  (kill-buffer (current-buffer))
  (chi/kill-ring--refresh-all-browse-buffers key)
  (message "ﾁｲ(・∀・)ｺﾏ!! : %sしました"
  (if overwrite "上書き更新" "複製して保存")))))
  (defun chi/kill-ring-edit-cancel ()
  "Cancel editing and close the editor buffer."
  (interactive)
  (kill-buffer (current-buffer))
  (message "ﾁｲ(・∀・)ｺﾏ!! : 編集をキャンセルしました"))
  (defvar chi/kill-ring-edit-mode-map
  (let ((map (make-sparse-keymap)))
  (define-key map (kbd "C-c C-c") #'chi/kill-ring-edit-commit)
  (define-key map (kbd "C-c C-k") #'chi/kill-ring-edit-cancel)
  map)
  "Keymap for `chi/kill-ring-edit-mode'.")
  (define-derived-mode chi/kill-ring-edit-mode text-mode "Chi-KR-Edit"
  "Major mode for editing a `chi-kill-ring' item."
  :keymap chi/kill-ring-edit-mode-map
  (setq-local header-line-format
  (propertize
  (format " ﾁｲ(・∀・)ｺﾏ!! : [%s]  C-c C-c: 確定保存 / C-c C-k: キャンセル"
  (if chi/kill-ring--edit-overwrite
  "上書き更新モード (C-u e)"
  "複製して保存モード (e)"))
  'face 'chi/kill-ring-separator-face)))
  ;;; Interactive Browse & Reorder UI (chi/kill-ring-browse)
  (defvar-local chi/kill-ring--browse-origin-window nil)
  (defvar-local chi/kill-ring--browse-origin-buffer nil)
  (defvar-local chi/kill-ring--browse-marks nil
  "Alist mapping (SECTION . INDEX) to mark char (?\* or ?D).")
  (defvar-local chi/kill-ring--browse-pinned-expanded nil
  "Non-nil when all pinned items are expanded beyond chi/kill-ring-pinned-display-limit'.") (defvar-local chi/kill-ring--browse-pane-scope 'all "Which section this browse buffer displays: all', pinned-only', or normal-only'.")
  (defconst chi/kill-ring--browse-buffer-name "chi-kill-ring")
  (defconst chi/kill-ring--browse-pinned-buffer-name "chi-kill-ring-pinned")
(defface chi/kill-ring-header-face
'((t :inherit minibuffer-prompt :weight bold))
"Face for the top `ﾁｲ(・∀・)ｺﾏ!!' status line."
:group 'chi-kill-ring-mode)

  (defface chi/kill-ring-separator-face
  '((t :inherit shadow :weight bold))
  "Face for the `ﾁｲ(・∀・)ｺﾏ!!' separator line."
  :group 'chi-kill-ring-mode)
  (defface chi/kill-ring-pinned-face
  '((t :inherit font-lock-keyword-face :weight bold))
  "Face for pinned item indicators."
  :group 'chi-kill-ring-mode)
  (defface chi/kill-ring-mark-select-face
  '((t :inherit success :weight bold))
  "Face for selection mark (*)."
  :group 'chi-kill-ring-mode)
  (defface chi/kill-ring-mark-delete-face
  '((t :inherit error :weight bold))
  "Face for deletion mark (D)."
  :group 'chi-kill-ring-mode)
  (defface chi/kill-ring-prefix-highlight-face
  '((t :inherit warning :weight bold))
  "Face for highlighting active C-u behavior in status/help lines."
  :group 'chi-kill-ring-mode)
  (defun chi/kill-ring--browse-selected-keys ()
  "Return ordered list of (SECTION . INDEX) marked with ?\* across browse buffers."
  (let ((marks nil)
  (res nil))
  (dolist (bname (list chi/kill-ring--browse-buffer-name
  chi/kill-ring--browse-pinned-buffer-name))
  (when-let ((buf (get-buffer bname)))
  (with-current-buffer buf
  (dolist (m chi/kill-ring--browse-marks)
  (when (eq (cdr m) ?*)
  (push (car m) marks))))))
  (dotimes (i (length chi-kill-ring-pinned))
  (when (member (cons 'pinned i) marks)
  (push (cons 'pinned i) res)))
  (dotimes (i (length chi-kill-ring))
  (when (member (cons 'normal i) marks)
  (push (cons 'normal i) res)))
  (nreverse res)))
  (defun chi/kill-ring--browse-status-string ()
  "Build dynamic status text reflecting marks and prefix argument."
  (let ((has-selected (chi/kill-ring--browse-selected-keys))
        (prefix (or current-prefix-arg prefix-arg)))
    (if prefix
        (propertize
         (if has-selected
             "ﾁｲ(・∀・)ｺﾏ!! : [C-u中 ➔ RET: 区切りなし貼付 / R: ピンも逆順 / e: 上書き編集]"
           "ﾁｲ(・∀・)ｺﾏ!! : [C-u中 ➔ RET: 現在項目貼付 / R: ピンも逆順 / e: 上書き編集]")
         'face 'chi/kill-ring-prefix-highlight-face)
      (propertize
       (if has-selected
           "ﾁｲ(・∀・)ｺﾏ!! : [RET: マーク項目を改行連結して貼付 / e: 複製して編集]"
         "ﾁｲ(・∀・)ｺﾏ!! : [RET: 現在の項目を貼付 / e: 複製して編集]")
       'face 'chi/kill-ring-header-face))))
(defun chi/kill-ring--browse-help-string ()
"Build help line reflecting prefix argument."
(if (or current-prefix-arg prefix-arg)
    (propertize
     "操作(C-u): [n/p]移動 [m]選択 [d]削除 [u]解除 [x]実行 [M-n/p]並替 [t]先頭 [R]ピン含む逆順 [e]上書き編集 [P]ﾋﾟﾝ留め [g]更新 [q]終了"
     'face 'chi/kill-ring-prefix-highlight-face)
  (propertize
   "操作: [n/p]移動 [m]選択 [d]削除 [u]解除 [x]実行 [M-n/p]並替 [t]先頭 [R]逆順 [e]複製編集 [P]ﾋﾟﾝ留め [g]更新 [TAB]展開 [q]終了"
   'face 'shadow)))
  (defun chi/kill-ring--browse-wrap-text (text)
  "Wrap TEXT nicely to fit within the current window width."
  (let ((width (max 40 (- (window-body-width) 4))))
  (with-temp-buffer
  (insert text)
  (let ((fill-column width))
  (fill-region (point-min) (point-max)))
  (buffer-string))))
  (defun chi/kill-ring--browse-apply-sticky-header ()
  "Configure `header-line-format' if sticky header or sticky help is enabled."
  (let ((parts nil))
  (when chi/kill-ring-sticky-header
  (push (chi/kill-ring--browse-status-string) parts))
  (when chi/kill-ring-sticky-help
  (push (chi/kill-ring--browse-help-string) parts))
  (setq-local header-line-format
  (if parts
  (concat " " (string-join (nreverse parts) "  |  "))
  nil))))
  (defun chi/kill-ring--browse-update-header ()
  "Dynamically update status/help lines and keep cursor inside item area."
  (when (eq major-mode 'chi/kill-ring-browse-mode)
  (let ((first-item (car (chi/kill-ring--browse-item-positions))))
  (when (and first-item (< (point) first-item))
  (goto-char first-item)))
  (chi/kill-ring--browse-apply-sticky-header)
  (force-mode-line-update)
  (let ((inhibit-read-only t))
  (save-excursion
  (goto-char (point-min))
  (when (and (not chi/kill-ring-sticky-header)
  (looking-at "^ﾁｲ(・∀・)ｺﾏ!! \[.*\]"))
  (delete-region (point) (line-end-position))
  (insert (chi/kill-ring--browse-status-string)))))))
  (defun chi/kill-ring--browse-render (&optional preserve-key)
  "Render items into the current browse buffer according to `chi/kill-ring--browse-pane-scope'."
  (let ((inhibit-read-only t)
  (target-pos nil)
  (scope chi/kill-ring--browse-pane-scope)
  (pin-total (length chi-kill-ring-pinned))
  (pin-limit (if chi/kill-ring--browse-pinned-expanded
  nil
  chi/kill-ring-pinned-display-limit)))
  (chi/kill-ring--browse-apply-sticky-header)
  (erase-buffer)
  ;; Non-sticky top lines
  (let ((header-start (point)))
  (unless chi/kill-ring-sticky-header
  (insert (chi/kill-ring--browse-status-string) "\n"))
  (unless chi/kill-ring-sticky-help
  (insert (chi/kill-ring--browse-wrap-text (chi/kill-ring--browse-help-string)) "\n"))
  (when (> (point) header-start)
  (add-text-properties header-start (point)
  '(cursor-intangible t read-only t front-sticky (cursor-intangible)))))
  ;; Render Pinned Section
  (when (memq scope '(all pinned-only))
  (let ((visible-pins (if (and pin-limit (> pin-total pin-limit))
  pin-limit
  pin-total)))
  (dotimes (i visible-pins)
  (let* ((key (cons 'pinned i))
  (text (nth i chi-kill-ring-pinned))
  (mark (alist-get key chi/kill-ring--browse-marks nil nil #'equal))
  (start (point)))
  (when (equal key preserve-key)
  (setq target-pos start))
  (insert (chi/kill-ring--browse-format-header 'pinned i mark))
  (insert text "\n")
  (add-text-properties start (point)
  (list 'chi-kr-key key 'chi-kr-text text))))
  (when (and pin-limit (> pin-total pin-limit))
  (let ((hidden-count (- pin-total pin-limit))
  (start (point)))
  (insert (propertize
  (format "ﾁｲ(・∀・)ｺﾏ!! ── ▼ more... 他 %d 件のピン留めを表示 (TAB で展開) ──\n"
  hidden-count)
  'face 'chi/kill-ring-pinned-face))
  (add-text-properties start (point) (list 'chi-kr-more t))))))
  ;; Render Normal History Section
  (when (memq scope '(all normal-only))
  (dotimes (i (length chi-kill-ring))
  (let* ((key (cons 'normal i))
  (text (nth i chi-kill-ring))
  (mark (alist-get key chi/kill-ring--browse-marks nil nil #'equal))
  (start (point)))
  (when (equal key preserve-key)
  (setq target-pos start))
  (insert (chi/kill-ring--browse-format-header 'normal i mark))
  (insert text "\n")
  (add-text-properties start (point)
  (list 'chi-kr-key key 'chi-kr-text text)))))
  (when (or (and (eq scope 'all) (zerop pin-total) (null chi-kill-ring))
  (and (eq scope 'pinned-only) (zerop pin-total))
  (and (eq scope 'normal-only) (null chi-kill-ring)))
  (insert "\n(表示する項目はありません)\n"))
  (goto-char (or target-pos (point-min)))
  (when (and (= (point) (point-min))
  (not (get-text-property (point) 'chi-kr-key)))
  (chi/kill-ring-browse-next 1))))
  (defun chi/kill-ring--refresh-all-browse-buffers (&optional preserve-key)
  "Re-render all active browse buffers (both main and pinned pane if open)."
  (dolist (bname (list chi/kill-ring--browse-buffer-name
  chi/kill-ring--browse-pinned-buffer-name))
  (when-let ((buf (get-buffer bname)))
  (with-current-buffer buf
  (chi/kill-ring--browse-render preserve-key)))))
  (defun chi/kill-ring--browse-format-header (section index mark)
  "Build separator line starting with `ﾁｲ(・∀・)ｺﾏ!!'."
  (let* ((mark-str (cond
  ((eq mark ?*) (propertize " [*選択]" 'face 'chi/kill-ring-mark-select-face))
  ((eq mark ?D) (propertize " [D削除]" 'face 'chi/kill-ring-mark-delete-face))
  (t "")))
  (pin-str (if (eq section 'pinned)
  (propertize (format " 📌#%d" (1+ index)) 'face 'chi/kill-ring-pinned-face)
  (format " #%d" (1+ index)))))
  (concat (propertize "ﾁｲ(・∀・)ｺﾏ!!" 'face 'chi/kill-ring-separator-face)
  pin-str
  mark-str
  (propertize " ────────────────────────────────────────\n"
  'face 'chi/kill-ring-separator-face))))
  (defun chi/kill-ring--browse-current-key ()
  "Return (SECTION . INDEX) at point, or nil."
  (get-text-property (point) 'chi-kr-key))
  (defun chi/kill-ring--browse-item-positions ()
  "Return sorted list of buffer start positions for all visible items."
  (let ((pos (point-min))
  (starts nil)
  (last-key nil))
  (while (< pos (point-max))
  (let ((key (get-text-property pos 'chi-kr-key)))
  (when (and key (not (equal key last-key)))
  (push pos starts))
  (setq last-key key))
  (setq pos (or (next-single-property-change pos 'chi-kr-key) (point-max))))
  (nreverse starts)))
  (defun chi/kill-ring-browse-next (&optional arg)
  "Move cursor to the next item in browse buffer."
  (interactive "p")
  (let* ((count (or arg 1))
  (starts (chi/kill-ring--browse-item-positions))
  (cur (point)))
  (if (< count 0)
  (chi/kill-ring-browse-prev (- count))
  (dotimes (_ count)
  (let ((next (seq-find (lambda (p) (> p cur)) starts)))
  (when next
  (goto-char next)
  (setq cur next)))))))
  (defun chi/kill-ring-browse-prev (&optional arg)
  "Move cursor to the previous item in browse buffer."
  (interactive "p")
  (let* ((count (or arg 1))
  (starts (chi/kill-ring--browse-item-positions))
  (cur (point)))
  (dotimes (_ count)
  (let* ((curr-key (chi/kill-ring--browse-current-key))
  (curr-start (when curr-key
  (seq-find (lambda (p)
  (equal (get-text-property p 'chi-kr-key) curr-key))
  starts)))
  (target-bound (or curr-start cur))
  (prev (car (last (seq-filter (lambda (p) (< p target-bound)) starts)))))
  (when prev
  (goto-char prev)
  (setq cur prev))))))
  (defun chi/kill-ring-browse-edit (&optional overwrite)
  "Edit the current item's text in a dedicated buffer.
  By default, saves the edited result as a duplicated item.
  With prefix arg OVERWRITE (C-u e), updates the item in-place."
  (interactive "P")
  (let ((key (chi/kill-ring--browse-current-key)))
  (if (null key)
  (message "編集する項目にカーソルを合わせてください")
  (let* ((section (car key))
  (idx (cdr key))
  (text (if (eq section 'pinned)
  (nth idx chi-kill-ring-pinned)
  (nth idx chi-kill-ring)))
  (buf (get-buffer-create chi/kill-ring--edit-buffer-name)))
  (with-current-buffer buf
  (erase-buffer)
  (insert text)
  (setq chi/kill-ring--edit-target-key key
  chi/kill-ring--edit-overwrite (and overwrite t))
  (chi/kill-ring-edit-mode)
  (goto-char (point-min)))
  (pop-to-buffer buf)))))
  (defun chi/kill-ring-browse-refresh (&optional _ignore-auto _noconfirm)
  "Refresh all browse buffers to reflect the latest `chi-kill-ring' state."
  (interactive)
  (let ((key (chi/kill-ring--browse-current-key)))
  (chi/kill-ring--refresh-all-browse-buffers key)
  (message "ﾁｲ(・∀・)ｺﾏ!! 一覧を最新状態に更新しました")))
  (defun chi/kill-ring-browse-reverse (&optional include-pinned)
  "Reverse the order of chi-kill-ring'. With prefix arg INCLUDE-PINNED (C-u), also reverse chi-kill-ring-pinned'."
  (interactive "P")
  (setq chi-kill-ring (nreverse chi-kill-ring))
  (when include-pinned
  (setq chi-kill-ring-pinned (nreverse chi-kill-ring-pinned)))
  (setq chi/kill-ring--browse-marks nil)
  (chi/kill-ring--refresh-all-browse-buffers)
  (message "並び順を逆転しました%s" (if include-pinned "（ピン留め含む）" "")))
  (defun chi/kill-ring-browse-toggle-expand ()
  "Toggle expanding or collapsing hidden pinned items."
  (interactive)
  (setq chi/kill-ring--browse-pinned-expanded
  (not chi/kill-ring--browse-pinned-expanded))
  (chi/kill-ring--refresh-all-browse-buffers (chi/kill-ring--browse-current-key)))
  (defun chi/kill-ring-browse-mark ()
  "Mark current item with `*' (select) and move to next."
  (interactive)
  (let ((key (chi/kill-ring--browse-current-key)))
  (when key
  (setf (alist-get key chi/kill-ring--browse-marks nil nil #'equal) ?*)
  (chi/kill-ring--browse-render key)
  (chi/kill-ring-browse-next 1))))
  (defun chi/kill-ring-browse-delete-mark ()
  "Mark current item with `D' (delete) and move to next."
  (interactive)
  (let ((key (chi/kill-ring--browse-current-key)))
  (when key
  (setf (alist-get key chi/kill-ring--browse-marks nil nil #'equal) ?D)
  (chi/kill-ring--browse-render key)
  (chi/kill-ring-browse-next 1))))
  (defun chi/kill-ring-browse-unmark ()
  "Remove mark on current item and move to next."
  (interactive)
  (let ((key (chi/kill-ring--browse-current-key)))
  (when key
  (setq chi/kill-ring--browse-marks
  (assoc-delete-all key chi/kill-ring--browse-marks #'equal))
  (chi/kill-ring--browse-render key)
  (chi/kill-ring-browse-next 1))))
  (defun chi/kill-ring-browse-unmark-all ()
  "Clear all marks across browse buffers."
  (interactive)
  (let ((key (chi/kill-ring--browse-current-key)))
  (dolist (bname (list chi/kill-ring--browse-buffer-name
  chi/kill-ring--browse-pinned-buffer-name))
  (when-let ((buf (get-buffer bname)))
  (with-current-buffer buf
  (setq chi/kill-ring--browse-marks nil))))
  (chi/kill-ring--refresh-all-browse-buffers key)))
  (defun chi/kill-ring-browse-execute-delete ()
  "Delete all items marked with `D'."
  (interactive)
  (let ((pin-del nil)
  (norm-del nil))
  (dolist (bname (list chi/kill-ring--browse-buffer-name
  chi/kill-ring--browse-pinned-buffer-name))
  (when-let ((buf (get-buffer bname)))
  (with-current-buffer buf
  (dolist (entry chi/kill-ring--browse-marks)
  (when (eq (cdr entry) ?D)
  (if (eq (caar entry) 'pinned)
  (push (cdar entry) pin-del)
  (push (cdar entry) norm-del))))
  (setq chi/kill-ring--browse-marks nil))))
  (setq pin-del (delete-dups pin-del))
  (setq norm-del (delete-dups norm-del))
  (if (and (null pin-del) (null norm-del))
  (message "削除マーク (D) が付いた項目がありません")
  (dolist (idx (sort pin-del #'>))
  (setq chi-kill-ring-pinned (seq-remove-at-position chi-kill-ring-pinned idx)))
  (dolist (idx (sort norm-del #'>))
  (setq chi-kill-ring (seq-remove-at-position chi-kill-ring idx)))
  (chi/kill-ring--refresh-all-browse-buffers)
  (message "%d 件削除しました" (+ (length pin-del) (length norm-del))))))
  (defun chi/kill-ring--move-indices (list indices delta)
  "Shift elements at INDICES within LIST by DELTA (-1 for up, +1 for down).
  Returns (NEW-LIST . NEW-INDICES)."
  (let* ((vec (vconcat list))
  (len (length vec))
  (sorted (sort (copy-sequence indices) (if (< delta 0) #'< #'>)))
  (moved-map (make-hash-table :test 'eql)))
  (dolist (idx sorted)
  (let ((target (+ idx delta)))
  (when (and (>= target 0) (< target len)
  (not (gethash target moved-map)))
  (let ((tmp (aref vec target)))
  (aset vec target (aref vec idx))
  (aset vec idx tmp))
  (setq idx target)))
  (puthash idx t moved-map))
  (let (new-indices)
  (maphash (lambda (k _) (push k new-indices)) moved-map)
  (cons (append vec nil) (sort new-indices #'<)))))
  (defun chi/kill-ring--browse-shift (delta)
  "Move marked items (or current item) by DELTA (-1 up, +1 down)."
  (let* ((selected (chi/kill-ring--browse-selected-keys))
  (curr (chi/kill-ring--browse-current-key))
  (targets (or selected (and curr (list curr))))
  (pin-idxs (mapcar #'cdr (seq-filter (lambda (k) (eq (car k) 'pinned)) targets)))
  (norm-idxs (mapcar #'cdr (seq-filter (lambda (k) (eq (car k) 'normal)) targets)))
  (new-marks nil)
  (focus-key curr))
  (dolist (m chi/kill-ring--browse-marks)
  (unless (eq (cdr m) ?*)
  (push m new-marks)))
  (when pin-idxs
  (let ((res (chi/kill-ring--move-indices chi-kill-ring-pinned pin-idxs delta)))
  (setq chi-kill-ring-pinned (car res))
  (when selected
  (dolist (ni (cdr res))
  (push (cons (cons 'pinned ni) ?*) new-marks)))
  (when (eq (car curr) 'pinned)
  (let ((max-idx (max 0 (1- (length chi-kill-ring-pinned)))))
  (setq focus-key (cons 'pinned (max 0 (min max-idx (+ (cdr curr) delta)))))))))
  (when norm-idxs
  (let ((res (chi/kill-ring--move-indices chi-kill-ring norm-idxs delta)))
  (setq chi-kill-ring (car res))
  (when selected
  (dolist (ni (cdr res))
  (push (cons (cons 'normal ni) ?*) new-marks)))
  (when (eq (car curr) 'normal)
  (let ((max-idx (max 0 (1- (length chi-kill-ring)))))
  (setq focus-key (cons 'normal (max 0 (min max-idx (+ (cdr curr) delta)))))))))
  (setq chi/kill-ring--browse-marks new-marks)
  (chi/kill-ring--refresh-all-browse-buffers focus-key)))
  (defun chi/kill-ring-browse-move-up ()
  "Move selected items (or current item) one step up."
  (interactive)
  (chi/kill-ring--browse-shift -1))
  (defun chi/kill-ring-browse-move-down ()
  "Move selected items (or current item) one step down."
  (interactive)
  (chi/kill-ring--browse-shift 1))
  (defun chi/kill-ring-browse-move-to-top ()
  "Move selected items (or current item) to the top of its section."
  (interactive)
  (let* ((selected (chi/kill-ring--browse-selected-keys))
  (curr (chi/kill-ring--browse-current-key))
  (targets (or selected (and curr (list curr)))))
  (when targets
  (dolist (section '(pinned normal))
  (let* ((idxs (sort (mapcar #'cdr (seq-filter (lambda (k) (eq (car k) section)) targets)) #'<))
  (lst (if (eq section 'pinned) chi-kill-ring-pinned chi-kill-ring)))
  (when idxs
  (let ((picked (mapcar (lambda (i) (nth i lst)) idxs))
  (rest nil))
  (dotimes (i (length lst))
  (unless (memq i idxs)
  (push (nth i lst) rest)))
  (let ((updated (append picked (nreverse rest))))
  (if (eq section 'pinned)
  (setq chi-kill-ring-pinned updated)
  (setq chi-kill-ring updated)))))))
  (setq chi/kill-ring--browse-marks nil)
  (chi/kill-ring--refresh-all-browse-buffers (cons (caar targets) 0)))))
  (defun chi/kill-ring-browse-toggle-pin ()
  "Pin or unpin selected items (or current item)."
  (interactive)
  (let* ((selected (chi/kill-ring--browse-selected-keys))
  (curr (chi/kill-ring--browse-current-key))
  (targets (or selected (and curr (list curr)))))
  (when targets
  (let ((to-unpin nil)
  (to-pin nil))
  (dolist (k targets)
  (if (eq (car k) 'pinned)
  (push (nth (cdr k) chi-kill-ring-pinned) to-unpin)
  (push (nth (cdr k) chi-kill-ring) to-pin)))
  (dolist (s (nreverse to-unpin))
  (setq chi-kill-ring-pinned (delete s chi-kill-ring-pinned))
  (chi/kill-ring-push s nil))
  (dolist (s (nreverse to-pin))
  (chi/kill-ring-pin-string s)))
  (setq chi/kill-ring--browse-marks nil)
  (chi/kill-ring--refresh-all-browse-buffers))))
  (defun chi/kill-ring-browse-quit ()
  "Close all `chi-kill-ring' browse windows and return to origin."
  (interactive)
  (let ((win chi/kill-ring--browse-origin-window)
  (buf chi/kill-ring--browse-origin-buffer))
  (dolist (bname (list chi/kill-ring--browse-pinned-buffer-name
  chi/kill-ring--browse-buffer-name))
  (when-let ((b (get-buffer bname)))
  (when-let ((w (get-buffer-window b t)))
  (delete-window w))
  (kill-buffer b)))
  (when (window-live-p win)
  (select-window win))
  (when (buffer-live-p buf)
  (switch-to-buffer buf))))
  (defun chi/kill-ring-browse-yank (&optional no-separator)
  "Yank marked items (or current item) into the original buffer and close browse window.
  When NO-SEPARATOR (prefix arg C-u) is non-nil, concatenate marked items without newlines."
  (interactive "P")
  (let* ((selected (chi/kill-ring--browse-selected-keys))
  (curr (chi/kill-ring--browse-current-key))
  (texts (if selected
  (mapcar (lambda (k)
  (if (eq (car k) 'pinned)
  (nth (cdr k) chi-kill-ring-pinned)
  (nth (cdr k) chi-kill-ring)))
  selected)
  (when curr
  (list (if (eq (car curr) 'pinned)
  (nth (cdr curr) chi-kill-ring-pinned)
  (nth (cdr curr) chi-kill-ring)))))))
  (if (null texts)
  (message "貼り付ける項目がありません")
  (chi/kill-ring-browse-quit)
  (insert (string-join texts (if no-separator "" "\n"))))))
  (defvar chi/kill-ring-browse-mode-map
  (let ((map (make-sparse-keymap)))
  (define-key map (kbd "n") #'chi/kill-ring-browse-next)
  (define-key map (kbd "p") #'chi/kill-ring-browse-prev)
  (define-key map (kbd "m") #'chi/kill-ring-browse-mark)
  (define-key map (kbd "d") #'chi/kill-ring-browse-delete-mark)
  (define-key map (kbd "u") #'chi/kill-ring-browse-unmark)
  (define-key map (kbd "U") #'chi/kill-ring-browse-unmark-all)
  (define-key map (kbd "x") #'chi/kill-ring-browse-execute-delete)
  (define-key map (kbd "M-n") #'chi/kill-ring-browse-move-down)
  (define-key map (kbd "M-p") #'chi/kill-ring-browse-move-up)
  (define-key map (kbd "t") #'chi/kill-ring-browse-move-to-top)
  (define-key map (kbd "R") #'chi/kill-ring-browse-reverse)
  (define-key map (kbd "e") #'chi/kill-ring-browse-edit)
  (define-key map (kbd "P") #'chi/kill-ring-browse-toggle-pin)
  (define-key map (kbd "g") #'chi/kill-ring-browse-refresh)
  (define-key map (kbd "TAB") #'chi/kill-ring-browse-toggle-expand)
  (define-key map (kbd "RET") #'chi/kill-ring-browse-yank)
  (define-key map (kbd "q") #'chi/kill-ring-browse-quit)
  map)
  "Keymap for `chi/kill-ring-browse-mode'.")
  (define-derived-mode chi/kill-ring-browse-mode special-mode "Chi-Kill-Ring"
  "Major mode for browsing, reordering, and yanking `chi-kill-ring' items."
  :keymap chi/kill-ring-browse-mode-map
  (setq buffer-read-only t)
  (setq truncate-lines t)
  (when (bound-and-true-p skk-mode)
  (skk-mode -1))
  (cursor-intangible-mode 1)
  (setq-local revert-buffer-function #'chi/kill-ring-browse-refresh)
  (add-hook 'post-command-hook #'chi/kill-ring--browse-update-header nil t)
  (add-hook 'prefix-command-preserve-state-hook #'chi/kill-ring--browse-update-header nil t))
  ;;;###autoload
  (defun chi/kill-ring-browse ()
  "Open the interactive `chi-kill-ring' browser buffer(s)."
  (interactive)
  (let ((origin-win (selected-window))
  (origin-buf (current-buffer)))
  (if (and chi/kill-ring-sticky-pinned chi-kill-ring-pinned)
  (let* ((main-buf (get-buffer-create chi/kill-ring--browse-buffer-name))
  (pin-buf (get-buffer-create chi/kill-ring--browse-pinned-buffer-name))
  (_ (pop-to-buffer main-buf))
  (main-win (get-buffer-window main-buf))
  (visible-count (if chi/kill-ring-pinned-display-limit
  (min (length chi-kill-ring-pinned)
  chi/kill-ring-pinned-display-limit)
  (length chi-kill-ring-pinned)))
  (desired-lines (+ 3 (* 2 visible-count)))
  (max-pin-lines (max 4 (min (/ (window-total-height main-win) 2)
  desired-lines)))
  (pin-win (split-window main-win max-pin-lines 'above)))
  (with-current-buffer pin-buf
  (chi/kill-ring-browse-mode)
  (setq chi/kill-ring--browse-origin-window origin-win
  chi/kill-ring--browse-origin-buffer origin-buf
  chi/kill-ring--browse-pane-scope 'pinned-only
  chi/kill-ring--browse-marks nil)
  (chi/kill-ring--browse-render)
  (setq-local window-size-fixed 'height))
  (with-current-buffer main-buf
  (chi/kill-ring-browse-mode)
  (setq chi/kill-ring--browse-origin-window origin-win
  chi/kill-ring--browse-origin-buffer origin-buf
  chi/kill-ring--browse-pane-scope 'normal-only
  chi/kill-ring--browse-marks nil)
  (chi/kill-ring--browse-render))
  (set-window-buffer pin-win pin-buf)
  (set-window-buffer main-win main-buf)
  (select-window main-win))
  (let ((buf (get-buffer-create chi/kill-ring--browse-buffer-name)))
  (with-current-buffer buf
  (chi/kill-ring-browse-mode)
  (setq chi/kill-ring--browse-origin-window origin-win
  chi/kill-ring--browse-origin-buffer origin-buf
  chi/kill-ring--browse-pane-scope 'all
  chi/kill-ring--browse-marks nil)
  (chi/kill-ring--browse-render))
  (pop-to-buffer buf)))))
  ;;; Setup & Teardown
  (defun chi/kill-ring--setup-persistence ()
  "Configure persistence hooks and `savehist' integration."
  (when (memq chi/kill-ring-persistence '(savehist both))
  (with-eval-after-load 'savehist
  (add-to-list 'savehist-additional-variables 'chi-kill-ring)
  (add-to-list 'savehist-additional-variables 'chi-kill-ring-pinned)))
  (when (memq chi/kill-ring-persistence '(file both))
  (chi/kill-ring-load-history))
  (add-hook 'kill-emacs-hook #'chi/kill-ring-save-history)
  (unless chi/kill-ring--idle-timer
  (setq chi/kill-ring--idle-timer
  (run-with-idle-timer chi/kill-ring-flush-idle-delay t
  #'chi/kill-ring-flush-archive))))
  ;;;###autoload
  (define-minor-mode chi-kill-ring-mode
  "Global minor mode for `chi-kill-ring' syncing and persistence."
  :global t
  :group 'chi-kill-ring-mode
  (if chi-kill-ring-mode
  (progn
  (advice-add 'kill-new :after #'chi/kill-ring--on-kill-new)
  (chi/kill-ring--setup-persistence))
  (advice-remove 'kill-new #'chi/kill-ring--on-kill-new)
  (remove-hook 'kill-emacs-hook #'chi/kill-ring-save-history)
  (when chi/kill-ring--idle-timer
  (cancel-timer chi/kill-ring--idle-timer)
  (setq chi/kill-ring--idle-timer nil))))
  (provide 'chi-kill-ring-mode)
  ;;; chi-kill-ring-mode.el ends here
