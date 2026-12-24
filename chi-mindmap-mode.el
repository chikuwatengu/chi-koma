;;; chi-mindmap-mode.el --- Org-mode とマインドマップの双方向同期 -*- lexical-binding: t; -*-

;; Author: chikuwatengu
;; Version: 0.1.0-alpha
;; Keywords: outlines, convenience, org, mindmap
;; Package-Requires: ((emacs "29.1") (chi-core "0.1.0"))

;;; Commentary:
;; ちいこま（ちいさくてかわいいコマンド）シリーズ。
;; Org-mode (.org) と外部マインドマップ（Freeplane .mm 等）を双方向同期します。
;; - サイドカーJSON方式（本体 .org を汚さない）とインライン方式の切替対応
;; - Emacsバッファ上の透明テキストプロパティによるリアルタイムUUID追跡
;; - 3-way差分・座標衝突検知および外部編集時の未解決ノード救済ウィザード
;; - サマリー(:SUMMARY:)・囲み(:MM_CLOUD:)・接続線・Org-roamリンク連携
;; - Cinnamon (X11) / 各種タイル型WMの自動ウィンドウ分割配置

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'json)
(require 'xml)
(require 'org)
(require 'org-element)
(require 'chi-core)

;; chi-core 側の 1キー確認関数への安全ブリッジ
(unless (fboundp 'chi/prompt-choice)
  (defun chi/prompt-choice (prompt choices)
    "PROMPT を表示し、CHOICES に含まれる1キー入力を返す。"
    (let ((full-prompt (format "ﾁｲ(・∀・)ｺﾏ!! : %s " prompt)))
      (condition-case nil
          (read-char-choice full-prompt choices)
        (quit ?c)))))

(defgroup chi/mindmap nil
  "Org-mode とマインドマップツールの双方向同期設定。"
  :group 'org
  :prefix "chi/mindmap-")

(defconst chi/mindmap-version "0.1.0-alpha"
  "Current version of `chi-mindmap-mode'.")

;;;###autoload
(defun chi/mindmap-version ()
  "Display the current version of `chi-mindmap-mode'."
  (interactive)
  (chi/msg "chi-mindmap-mode v%s" chi/mindmap-version))

;;; カスタマイズ変数

(defcustom chi/mindmap-backend 'freeplane
  "使用するマインドマップのバックエンド種別（将来拡張用）。"
  :type '(choice (const :tag "Freeplane (.mm)" freeplane))
  :group 'chi/mindmap)

(defcustom chi/mindmap-freeplane-command
  '("flatpak" "run" "org.freeplane.App")
  "Freeplane を起動するコマンドと引数のリスト。
PATH 上に `freeplane` がある場合は自動でそちらもフォールバック候補にする。"
  :type '(repeat string)
  :group 'chi/mindmap)

(defcustom chi/mindmap-storage-mode 'sidecar
  "レイアウト・装飾データの保存モード。
- `sidecar': 本体 .org を汚さず、サイドカーJSONファイルにすべて保存する。
- `inline' : 本体 .org の :PROPERTIES: や :SUMMARY: タグに直接書き込む。
- `hybrid' : 座標と接続線はサイドカーへ、サマリーと囲みは .org に書く。"
  :type '(choice (const :tag "サイドカー方式（本体クリーン）" sidecar)
                 (const :tag "インライン方式（1ファイル完結）" inline)
                 (const :tag "ハイブリッド方式（構造装飾のみOrg）" hybrid))
  :group 'chi/mindmap)

(defcustom chi/mindmap-sidecar-suffix ".mm-layout.json"
  "サイドカーファイルの拡張子サフィックス。"
  :type 'string
  :group 'chi/mindmap)

(defcustom chi/mindmap-sync-on-save t
  "非 nil の場合、`chi-mindmap-mode-mode' 有効バッファの保存時に自動同期する。"
  :type 'boolean
  :group 'chi/mindmap)

(defcustom chi/mindmap-detect-layout-conflict t
  "非 nil の場合、テキストだけでなく座標変更の衝突も検知して確認を求める。"
  :type 'boolean
  :group 'chi/mindmap)

(defcustom chi/mindmap-wm-type 'cinnamon
  "ウィンドウ自動分割に使用するウィンドウマネージャ種別。"
  :type '(choice (const :tag "Linux Mint Cinnamon (X11)" cinnamon)
                 (const :tag "Sway (Wayland)" sway)
                 (const :tag "i3 (X11)" i3)
                 (const :tag "Hyprland (Wayland)" hyprland)
                 (const :tag "bspwm (X11)" bspwm)
                 (const :tag "カスタム関数フック" custom)
                 (const :tag "自動配置しない" nil))
  :group 'chi/mindmap)

(defcustom chi/mindmap-custom-wm-function nil
  "`chi/mindmap-wm-type' が `custom' のときに呼ばれるレイアウト調整関数。"
  :type '(choice (const nil) function)
  :group 'chi/mindmap)

(defcustom chi/mindmap-auto-convert-roam-links t
  "非 nil の場合、Org-roam の id: リンクや file: リンクを他 .mm へ相互変換する。"
  :type 'boolean
  :group 'chi/mindmap)

;;; 内部変数・バッファローカル状態

(defvar-local chi/mindmap--syncing nil
  "同期処理の多重実行（無限ループ）を防ぐための再入防止フラグ。")

(defvar-local chi/mindmap--file-watcher nil
  "対応する .mm ファイルの変更を監視する `file-notify' ハンドル。")

;;; ファイルパス・ファイル先頭オプション解決

(defun chi/mindmap--get-buffer-option (keyword default)
  "バッファ先頭の `#+KEYWORD: VALUE' を取得し、なければ DEFAULT を返す。"
  (save-excursion
    (goto-char (point-min))
    (let ((re (format "^#\\+%s:[ \t]*\\([^\r\n]+\\)" (regexp-quote keyword))))
      (if (re-search-forward re (min (point-max) 4096) t)
          (intern (string-trim (match-string-no-properties 1)))
        default))))

(defun chi/mindmap--effective-storage-mode ()
  "現在バッファに適用されるストレージモードを返す。"
  (chi/mindmap--get-buffer-option "CHI_MM_STORAGE_MODE" chi/mindmap-storage-mode))

(defun chi/mindmap--effective-wm-type ()
  "現在バッファに適用される WM 種別を返す。"
  (chi/mindmap--get-buffer-option "CHI_MM_WM" chi/mindmap-wm-type))

(defun chi/mindmap--org-file (&optional buf)
  "BUF（または現在バッファ）に対応する元の .org ファイルパスを返す。
間接バッファ（indirect buffer）の場合はベースバッファから取得する。"
  (let ((b (or buf (current-buffer))))
    (buffer-file-name (or (buffer-base-buffer b) b))))

(defun chi/mindmap--mm-file (&optional org-file)
  "ORG-FILE に対応する .mm ファイルパスを返す。"
  (let ((base (or org-file (chi/mindmap--org-file))))
    (when base
      (concat (file-name-sans-extension base) ".mm"))))

(defun chi/mindmap--sidecar-file (&optional org-file)
  "ORG-FILE に対応するサイドカーJSONファイルパスを返す。"
  (let ((base (or org-file (chi/mindmap--org-file))))
    (when base
      (concat base chi/mindmap-sidecar-suffix))))

;;; 透明テキストプロパティによる UUID 生成・追跡

(defun chi/mindmap--generate-uuid ()
  "一意の内部ノード UUID 文字列を生成する。"
  (format "chi-%s-%04x"
          (format-time-string "%Y%m%d%H%M%S")
          (random 65535)))

(defun chi/mindmap--attach-uuid-to-heading (beg end uuid)
  "バッファ内の見出し範囲 BEG..END に見えない UUID プロパティを付与する。"
  (with-silent-modifications
    (put-text-property beg end 'chi-mm-uuid uuid)))

(defun chi/mindmap--read-uuid-at-heading (beg end)
  "見出し範囲 BEG..END から透明プロパティの UUID を取得する。"
  (text-property-any beg end 'chi-mm-uuid nil)
  (or (get-text-property beg 'chi-mm-uuid)
      (let ((pos (next-single-property-change beg 'chi-mm-uuid nil end)))
        (and pos (< pos end) (get-text-property pos 'chi-mm-uuid)))))

;;; サイドカー JSON の読み書き

;;; サイドカー JSON の読み書き（libjansson 優先・json.el 自動フォールバック）

(defun chi/mindmap--load-sidecar (org-file)
  "ORG-FILE のサイドカーJSONを読み込み、ハッシュテーブルを返す。"
  (let ((sc-file (chi/mindmap--sidecar-file org-file)))
    (if (and sc-file (file-readable-p sc-file))
        (with-temp-buffer
          (insert-file-contents sc-file)
          (condition-case nil
              (if (fboundp 'json-parse-string)
                  (json-parse-string (buffer-string)
                                     :object-type 'hash-table
                                     :array-type 'list)
                (goto-char (point-min))
                (let ((json-object-type 'hash-table)
                      (json-array-type 'list)
                      (json-key-type 'string))
                  (json-read)))
            (error (make-hash-table :test 'equal))))
      (make-hash-table :test 'equal))))

(defun chi/mindmap--save-sidecar (org-file data-ht)
  "DATA-HT を ORG-FILE のサイドカーJSONへ整形して書き出す。"
  (let ((sc-file (chi/mindmap--sidecar-file org-file)))
    (when sc-file
      (with-temp-buffer
        (if (fboundp 'json-serialize)
            (progn
              (insert (json-serialize data-ht))
              (json-pretty-print-buffer))
          (let ((json-encoding-pretty-print t))
            (insert (json-encode data-ht))))
        (write-region (point-min) (point-max) sc-file nil 'silent)))))

;;; #+title: 取得ヘルパー

(defun chi/mindmap--get-org-title ()
  "マインドマップのルートノード名を優先順位に従って取得する。
1. `#+CHI_MM_TITLE:'（明示的なマップ専用タイトル）
2. `#+title:'（通常の Org タイトル）
3. ファイル名（ベース名）"
  (save-excursion
    (goto-char (point-min))
    (let ((limit (min (point-max) 2048)))
      (cond
       ((re-search-forward "^#\\+CHI_MM_TITLE:[ \t]*\\([^\r\n]+\\)" limit t)
        (string-trim (match-string-no-properties 1)))
       ((progn (goto-char (point-min))
               (re-search-forward "^#\\+title:[ \t]*\\([^\r\n]+\\)" limit t))
        (string-trim (match-string-no-properties 1)))
       (t
        (file-name-base (or (chi/mindmap--org-file) "Map")))))))

;;; Org バッファのパースと構造抽出

(defun chi/mindmap--parse-org-buffer ()
  "現在の Org バッファから見出しノード情報のリストを抽出する。"
  (let ((nodes nil))
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward "^\\(\\*+\\)[ \t]+\\(.*\\)$" nil t)
        (let* ((stars (match-string-no-properties 1))
               (raw-title (match-string-no-properties 2))
               (level (length stars))
               (beg (line-beginning-position))
               (end (line-end-position))
               (prop-uuid (chi/mindmap--read-uuid-at-heading beg end))
               (org-id (org-entry-get beg "ID"))
               (cloud (org-entry-get beg "MM_CLOUD"))
               (tags (org-get-tags beg t))
               (summary-p (or (member "SUMMARY" tags)
                              (string= (org-entry-get beg "MM_SUMMARY") "t")))
               (clean-title (replace-regexp-in-string
                             "[ \t]+:[[:alnum:]_@#%:]+:[ \t]*$" "" raw-title))
               (body-beg (save-excursion
                           (forward-line 1)
                           (when (looking-at "^[ \t]*:PROPERTIES:")
                             (re-search-forward "^[ \t]*:END:[ \t]*\n?" nil t))
                           (point)))
               (body-end (save-excursion
                           (goto-char body-beg)
                           (if (re-search-forward "^\\*+[ \t]+" nil t)
                               (line-beginning-position)
                             (point-max))))
               (body (string-trim
                      (buffer-substring-no-properties body-beg body-end)))
               (roam-link (when (string-match
                                 "\\[\\[\\(id:[^]]+\\|file:[^]]+\\.org\\)\\]"
                                 clean-title)
                            (match-string 1 clean-title))))
          (push (list :uuid (or org-id prop-uuid)
                      :title clean-title
                      :level level
                      :beg beg
                      :end end
                      :body body
                      :summary summary-p
                      :cloud cloud
                      :roam-link roam-link
                      :org-id org-id)
                nodes))))
    (nreverse nodes)))

;;; Org-roam / 外部マップリンク変換

(defun chi/mindmap--org-link-to-mm (link)
  "Org の id: または file: リンクを対応する .mm パスへ変換する。"
  (when (and chi/mindmap-auto-convert-roam-links link)
    (cond
     ((string-prefix-p "file:" link)
      (concat (file-name-sans-extension (substring link 5)) ".mm"))
     ((and (string-prefix-p "id:" link)
           (fboundp 'org-roam-id-find))
      (let ((loc (ignore-errors (org-roam-id-find (substring link 3)))))
        (when (and loc (car loc))
          (concat (file-name-sans-extension
                   (file-relative-name (car loc)))
                  ".mm"))))
     (t nil))))

(defun chi/mindmap--mm-link-to-org (mm-link)
  "Freeplane の .mm リンクを Org リンク形式へ逆変換する。"
  (when (and chi/mindmap-auto-convert-roam-links mm-link
             (string-suffix-p ".mm" mm-link))
    (let ((org-path (concat (file-name-sans-extension mm-link) ".org")))
      (when (file-exists-p org-path)
        (format "file:%s" org-path)))))

;;; Freeplane (.mm) XML パース

(defun chi/mindmap--parse-mm-file (mm-file)
  "MM-FILE を解析し、ノード情報のフラットリストを返す。"
  (when (and mm-file (file-readable-p mm-file))
    (with-temp-buffer
      (insert-file-contents mm-file)
      (let* ((dom (libxml-parse-xml-region (point-min) (point-max)))
             (map-node (if (eq (xml-node-name dom) 'map)
                           dom
                         (car (xml-get-children dom 'map))))
             (root (car (xml-get-children map-node 'node)))
             (result nil))
        (cl-labels
            ((walk (node level)
               (when (eq (xml-node-name node) 'node)
                 (let* ((attrs (xml-node-attributes node))
                        (mm-id (alist-get 'ID attrs))
                        (text (or (alist-get 'TEXT attrs) ""))
                        (pos (alist-get 'POSITION attrs))
                        (hgap (alist-get 'HGAP_QUANTITY attrs))
                        (vshift (alist-get 'VSHIFT_QUANTITY attrs))
                        (link (alist-get 'LINK attrs))
                        (cloud-node (car (xml-get-children node 'cloud)))
                        (cloud-color
                         (and cloud-node
                              (or (alist-get 'COLOR (xml-node-attributes cloud-node))
                                  "t")))
                        (arrows (xml-get-children node 'arrowlink))
                        (icons (mapcar (lambda (ic)
                                         (alist-get 'BUILTIN (xml-node-attributes ic)))
                                       (xml-get-children node 'icon)))
                        (hooks (xml-get-children node 'hook))
                        (summary-p
                         (cl-some (lambda (hk)
                                    (string= (alist-get 'NAME (xml-node-attributes hk))
                                             "SummaryNode"))
                                  hooks))
                        (note-text ""))
                   (dolist (rc (xml-get-children node 'richcontent))
                     (when (string= (alist-get 'TYPE (xml-node-attributes rc)) "NOTE")
                       (setq note-text
                             (string-trim
                              (mapconcat #'identity (xml-node-children rc) "")))))
                   (push (list :mm-id mm-id
                               :title text
                               :level level
                               :position pos
                               :hgap hgap
                               :vshift vshift
                               :link link
                               :cloud cloud-color
                               :arrows arrows
                               :icons icons
                               :summary summary-p
                               :body note-text)
                         result))
                 (dolist (child (xml-get-children node 'node))
                   (walk child (1+ level))))))
          (when root
            (walk root 0)))
        (nreverse result)))))

;;; Freeplane (.mm) XML 生成

(defun chi/mindmap--escape-xml (str)
  "STR 内の XML 特殊文字をエスケープする。"
  (if (not (stringp str))
      ""
    (let ((s str))
      (setq s (replace-regexp-in-string "&" "&amp;" s t t))
      (setq s (replace-regexp-in-string "<" "&lt;" s t t))
      (setq s (replace-regexp-in-string ">" "&gt;" s t t))
      (setq s (replace-regexp-in-string "\"" "&quot;" s t t))
      s)))

(defun chi/mindmap--build-mm-xml (nodes layout-map)
  "NODES リストと LAYOUT-MAP から Freeplane 互換 XML 文字列を生成する。"
  (let ((lines (list "<map version=\"freeplane 1.11.5\">")))
    (cl-labels
        ((emit-tree (remaining current-level)
           (while (and remaining
                       (= (plist-get (car remaining) :level) current-level))
             (let* ((nd (pop remaining))
                    (uuid (plist-get nd :uuid))
                    (title (chi/mindmap--escape-xml (plist-get nd :title)))
                    (body (plist-get nd :body))
                    (summary-p (plist-get nd :summary))
                    (saved (and layout-map (gethash uuid layout-map)))
                    (pos (and saved (gethash "position" saved)))
                    (hgap (and saved (gethash "hgap" saved)))
                    (vshift (and saved (gethash "vshift" saved)))
                    (cloud (or (plist-get nd :cloud)
                               (and saved (gethash "cloud" saved))))
                    (mm-link (chi/mindmap--org-link-to-mm
                              (plist-get nd :roam-link)))
                    (attr-str
                     (concat
                      (format " ID=\"%s\"" (chi/mindmap--escape-xml uuid))
                      (format " TEXT=\"%s\"" title)
                      (if pos (format " POSITION=\"%s\"" pos) "")
                      (if hgap (format " HGAP_QUANTITY=\"%s\"" hgap) "")
                      (if vshift (format " VSHIFT_QUANTITY=\"%s\"" vshift) "")
                      (if mm-link
                          (format " LINK=\"%s\"" (chi/mindmap--escape-xml mm-link))
                        ""))))
               (push (format "<node%s>" attr-str) lines)
               (when summary-p
                 (push "<hook NAME=\"SummaryNode\"/>" lines))
               (when cloud
                 (if (string-prefix-p "#" cloud)
                     (push (format "<cloud COLOR=\"%s\"/>" cloud) lines)
                   (push "<cloud/>" lines)))
               (when (and body (not (string-empty-p body)))
                 (push "<richcontent TYPE=\"NOTE\">" lines)
                 (push (chi/mindmap--escape-xml body) lines)
                 (push "</richcontent>" lines))
               (when (and remaining
                          (> (plist-get (car remaining) :level) current-level))
                 (setq remaining (emit-tree remaining (1+ current-level))))
               (push "</node>" lines)))
           remaining))
      (let ((root-title (chi/mindmap--escape-xml (chi/mindmap--get-org-title))))
        (push (format "<node ID=\"ID_ROOT\" TEXT=\"%s\">" root-title) lines)
        (when nodes
          (emit-tree nodes (plist-get (car nodes) :level)))
        (push "</node>" lines)))
    (push "</map>" lines)
    (string-join (nreverse lines) "\n")))

;;; UUID解決・外部編集時の未解決ノード救済ウィザード

(defun chi/mindmap--reconcile-nodes (org-nodes sidecar)
  "ORG-NODES に UUID を割り当て、未解決ノードがあれば対話救済ウィザードを動かす。"
  (let* ((snap-list (gethash "snapshot" sidecar))
         (layouts (or (gethash "layouts" sidecar)
                      (make-hash-table :test 'equal)))
         (used-uuids (make-hash-table :test 'equal))
         (resolved nil))
    (dolist (nd org-nodes)
      (let ((uid (plist-get nd :uuid)))
        (when (and uid (gethash uid layouts))
          (puthash uid t used-uuids))))
    ;; 1パス目: 既存UUIDまたはタイトル完全一致（未使用）の自動照合
    (dolist (nd org-nodes)
      (let ((uid (plist-get nd :uuid))
            (title (plist-get nd :title)))
        (unless uid
          (let ((matched (cl-find-if
                          (lambda (s)
                            (and (string= (gethash "title" s) title)
                                 (not (gethash (gethash "uuid" s) used-uuids))))
                          snap-list)))
            (when matched
              (setq uid (gethash "uuid" matched))
              (puthash uid t used-uuids)
              (plist-put nd :uuid uid))))
        (push nd resolved)))
    (setq resolved (nreverse resolved))
    ;; 2パス目: それでも未解決のノードと、消えた旧ノードの救済ウィザード
    (let ((orphans (cl-remove-if
                    (lambda (s) (gethash (gethash "uuid" s) used-uuids))
                    snap-list)))
      (dolist (nd resolved)
        (unless (plist-get nd :uuid)
          (let ((new-uid nil))
            (when orphans
              (let* ((cands (append
                             (mapcar (lambda (o)
                                       (format "%s  [旧UUID:%s]"
                                               (gethash "title" o)
                                               (gethash "uuid" o)))
                                     orphans)
                             '("（該当なし：新規ブランチとして作成）")))
                     (prompt (format "新規見出し「%s」の移動元を選んでください: "
                                     (plist-get nd :title)))
                     (choice (completing-read prompt cands nil t)))
                (when (string-match "\\[旧UUID:\\([^]]+\\)\\]" choice)
                  (setq new-uid (match-string 1 choice))
                  (setq orphans
                        (cl-remove-if
                         (lambda (o) (string= (gethash "uuid" o) new-uid))
                         orphans)))))
            (unless new-uid
              (setq new-uid (chi/mindmap--generate-uuid)))
            (plist-put nd :uuid new-uid)
            (puthash new-uid t used-uuids))))
      ;; 行き場を失った旧レイアウトデータの処分確認
      (dolist (orph orphans)
        (let* ((ouid (gethash "uuid" orph))
               (otitle (gethash "title" orph))
               (act (chi/prompt-choice
                     (format "旧ノード「%s」の座標データを削除しますか？ (y:削除 / n:アーカイブ保持 / c:保持)"
                             otitle)
                     '(?y ?n ?c))))
          (when (eq act ?y)
            (remhash ouid layouts)))))
    ;; バッファ上の透明プロパティに最新UUIDを再装着
    (dolist (nd resolved)
      (chi/mindmap--attach-uuid-to-heading
       (plist-get nd :beg) (plist-get nd :end) (plist-get nd :uuid)))
    resolved))

(defun chi/mindmap--extract-layout-from-mm (mm-nodes)
  "MM-NODES から UUID をキーとした座標・装飾ハッシュテーブルを構築する。"
  (let ((ht (make-hash-table :test 'equal)))
    (dolist (nd mm-nodes)
      (let ((id (plist-get nd :mm-id))
            (entry (make-hash-table :test 'equal)))
        (when id
          (when-let ((p (plist-get nd :position))) (puthash "position" p entry))
          (when-let ((h (plist-get nd :hgap))) (puthash "hgap" h entry))
          (when-let ((v (plist-get nd :vshift))) (puthash "vshift" v entry))
          (when-let ((c (plist-get nd :cloud))) (puthash "cloud" c entry))
          (when-let ((ic (plist-get nd :icons))) (puthash "icons" ic entry))
          (puthash id entry ht))))
    ht))

;;; 3-way 衝突検知と双方向同期エンジン

(defun chi/mindmap--snapshot-hash (nodes)
  "NODES リストから変更検知用の簡易ダイジェスト文字列を生成する。"
  (secure-hash 'sha256
               (prin1-to-string
                (mapcar (lambda (n)
                          (list (plist-get n :uuid)
                                (plist-get n :title)
                                (plist-get n :level)
                                (plist-get n :body)
                                (plist-get n :summary)
                                (plist-get n :cloud)))
                        nodes))))

(defun chi/mindmap--layout-hash (layout-ht)
  "LAYOUT-HT から座標・装飾変更検知用のダイジェスト文字列を生成する。"
  (if (not (hash-table-p layout-ht))
      ""
    (let ((pairs nil))
      (maphash (lambda (k v)
                 (push (list k
                             (gethash "position" v)
                             (gethash "hgap" v)
                             (gethash "vshift" v)
                             (gethash "cloud" v))
                       pairs))
               layout-ht)
      (secure-hash 'sha256
                   (prin1-to-string
                    (sort pairs (lambda (a b) (string< (car a) (car b)))))))))

(defun chi/mindmap--write-mm-to-org (mm-nodes mode)
  "MM-NODES の内容を現在の Org バッファへ MODE に従って書き戻す。"
  (let ((inhibit-read-only t)
        (chi/mindmap--syncing t)
        (lines nil))
    (dolist (nd mm-nodes)
      (let* ((lv (max 1 (1+ (plist-get nd :level))))
             (stars (make-string lv ?*))
             (title (plist-get nd :title))
             (summary-p (plist-get nd :summary))
             (cloud (plist-get nd :cloud))
             (pos (plist-get nd :position))
             (hgap (plist-get nd :hgap))
             (vshift (plist-get nd :vshift))
             (mm-link (chi/mindmap--mm-link-to-org (plist-get nd :link)))
             (body (plist-get nd :body))
             (tag-str (if (and summary-p (memq mode '(inline hybrid)))
                          " :SUMMARY:"
                        "")))
        (push (format "%s %s%s" stars title tag-str) lines)
        (when (or (eq mode 'inline)
                  (and (eq mode 'hybrid) cloud))
          (push ":PROPERTIES:" lines)
          (when (eq mode 'inline)
            (push (format ":ID: %s" (plist-get nd :mm-id)) lines)
            (when pos (push (format ":MM_POSITION: %s" pos) lines))
            (when hgap (push (format ":MM_HGAP: %s" hgap) lines))
            (when vshift (push (format ":MM_VSHIFT: %s" vshift) lines)))
          (when cloud
            (push (format ":MM_CLOUD: %s" cloud) lines))
          (push ":END:" lines))
        (when mm-link
          (push (format "[[%s]]" mm-link) lines))
        (when (and body (not (string-empty-p body)))
          (push body lines))))
    (erase-buffer)
    (insert (string-join (nreverse lines) "\n") "\n")
    (save-buffer)))

(defun chi/mindmap--update-sidecar-state (org-file org-nodes layout-ht)
  "最新の ORG-NODES と LAYOUT-HT をサイドカーJSONへ保存する。"
  (let ((sc (make-hash-table :test 'equal))
        (snap-vec
         (mapcar (lambda (nd)
                   (let ((h (make-hash-table :test 'equal)))
                     (puthash "uuid" (plist-get nd :uuid) h)
                     (puthash "title" (plist-get nd :title) h)
                     (puthash "level" (plist-get nd :level) h)
                     h))
                 org-nodes)))
    (puthash "snapshot" snap-vec sc)
    (puthash "layouts" layout-ht sc)
    (puthash "base_org_hash" (chi/mindmap--snapshot-hash org-nodes) sc)
    (puthash "base_layout_hash" (chi/mindmap--layout-hash layout-ht) sc)
    (chi/mindmap--save-sidecar org-file sc)))

;;;###autoload
(defun chi/mindmap-sync (&optional force-direction)
  "現在の Org バッファと対応するマインドマップを双方向同期する。
FORCE-DIRECTION に `to-mm' または `to-org' を渡すと衝突確認をスキップして強制反映する。"
  (interactive)
  (when (and (derived-mode-p 'org-mode)
             (chi/mindmap--org-file)
             (not chi/mindmap--syncing))
    (let* ((chi/mindmap--syncing t)
           (org-file (chi/mindmap--org-file))
           (mm-file (chi/mindmap--mm-file org-file))
           (mode (chi/mindmap--effective-storage-mode))
           (sidecar (chi/mindmap--load-sidecar org-file))
           (base-org-hash (gethash "base_org_hash" sidecar))
           (base-lay-hash (gethash "base_layout_hash" sidecar))
           (saved-layouts (or (gethash "layouts" sidecar)
                              (make-hash-table :test 'equal)))
           (org-nodes (chi/mindmap--reconcile-nodes
                       (chi/mindmap--parse-org-buffer) sidecar))
           (cur-org-hash (chi/mindmap--snapshot-hash org-nodes))
           (mm-nodes (chi/mindmap--parse-mm-file mm-file))
           (mm-layouts (if mm-nodes
                           (chi/mindmap--extract-layout-from-mm mm-nodes)
                         saved-layouts))
           (cur-lay-hash (chi/mindmap--layout-hash mm-layouts))
           (org-changed (and base-org-hash (not (string= base-org-hash cur-org-hash))))
           (lay-changed (and chi/mindmap-detect-layout-conflict
                             base-lay-hash
                             (not (string= base-lay-hash cur-lay-hash))))
           (direction force-direction))
      ;; 3-way 衝突判定
      (unless direction
        (cond
         ((and org-changed lay-changed)
          (let ((choice (chi/prompt-choice
                         "Orgとマインドマップの両方に変更があります (y:Org優先 / n:マップ優先 / c:中止)"
                         '(?y ?n ?c))))
            (setq direction (cond ((eq choice ?y) 'to-mm)
                                  ((eq choice ?n) 'to-org)
                                  (t 'cancel)))))
         (org-changed (setq direction 'to-mm))
         ((and mm-nodes lay-changed) (setq direction 'to-org))
         ((not (file-exists-p mm-file)) (setq direction 'to-mm))
         (t (setq direction 'to-mm))))
      ;; 同期実行
      (cond
       ((eq direction 'cancel)
        (chi/msg-cancel "マインドマップ同期"))
              ((eq direction 'to-mm)
        (let ((xml-str (chi/mindmap--build-mm-xml org-nodes mm-layouts))
              (tmp-file (concat mm-file ".tmp")))
          (with-temp-buffer
            (insert xml-str "\n")
            (write-region (point-min) (point-max) tmp-file nil 'silent))
          (rename-file tmp-file mm-file t))
        (chi/mindmap--update-sidecar-state org-file org-nodes mm-layouts)
        (chi/msg "マインドマップへ同期しました → %s" (file-name-nondirectory mm-file)))
       ((eq direction 'to-org)
        (chi/mindmap--write-mm-to-org mm-nodes mode)
        (let ((new-org-nodes (chi/mindmap--reconcile-nodes
                              (chi/mindmap--parse-org-buffer) sidecar)))
          (chi/mindmap--update-sidecar-state org-file new-org-nodes mm-layouts))
        (chi/msg "マインドマップの変更を Org へ反映しました"))))))

;;; ウィンドウマネージャ自動レイアウト（Cinnamon / タイル型WM対応）

(defun chi/mindmap--arrange-windows ()
  "Cinnamon (X11) 等で、Emacs を左半分・Freeplane を右半分へ確実に並べる。"
  (let ((wm (chi/mindmap--effective-wm-type)))
    (pcase wm
            ('cinnamon
       (when (executable-find "wmctrl")
         (let* ((sw (display-pixel-width))
                (sh (- (display-pixel-height) 40))
                (half (/ sw 2)))
           ;; 1. Emacs を左半分へ配置
           (call-process "wmctrl" nil nil nil "-r" ":ACTIVE:"
                         "-b" "remove,maximized_vert,maximized_horz")
           (call-process "wmctrl" nil nil nil "-r" ":ACTIVE:"
                         "-e" (format "0,0,0,%d,%d" half sh))
           ;; 2. Freeplane のウィンドウIDを探して右半分へ配置（最大5回リトライ）
           (let ((tries 0))
             (cl-labels
                 ((place-fp ()
                    (setq tries (1+ tries))
                    (let* ((out (shell-command-to-string "wmctrl -l"))
                           (win-id
                            (cl-loop for line in (split-string out "\n" t)
                                     when (string-match-p "Freeplane" line)
                                     return (car (split-string line)))))
                      (if win-id
                          (progn
                            (call-process "wmctrl" nil nil nil "-i" "-r" win-id
                                          "-b" "remove,maximized_vert,maximized_horz")
                            (call-process "wmctrl" nil nil nil "-i" "-r" win-id
                                          "-e" (format "0,%d,0,%d,%d" half half sh)))
                        (when (< tries 5)
                          (run-at-time 0.8 nil #'place-fp))))))
               (run-at-time 0.8 nil #'place-fp))))))

      ('sway
       (when (executable-find "swaymsg")
         (call-process "swaymsg" nil nil nil "split" "horizontal")))
      ('i3
       (when (executable-find "i3-msg")
         (call-process "i3-msg" nil nil nil "split" "horizontal")))
      ('hyprland
       (when (executable-find "hyprctl")
         (call-process "hyprctl" nil nil nil "dispatch" "layoutmsg" "preselect" "r")))
      ('bspwm
       (when (executable-find "bspc")
         (call-process "bspc" nil nil nil "node" "-p" "east")))
      ('custom
       (when (functionp chi/mindmap-custom-wm-function)
         (funcall chi/mindmap-custom-wm-function)))
      (_ nil))))

;;; 起動・ファイル監視・マイナーモード

(defun chi/mindmap--launch-freeplane (mm-file)
  "MM-FILE を Freeplane で開く。"
  (let* ((cmd-list (if (executable-find "freeplane")
                       (list "freeplane" mm-file)
                     (append chi/mindmap-freeplane-command (list mm-file))))
         (prog (car cmd-list))
         (args (cdr cmd-list)))
    (apply #'start-process "chi-mindmap-app" nil prog args)))

;;;###autoload
(defun chi/mindmap-open ()
  "現在の Org バッファをマインドマップへ同期し、WM レイアウトを整えて開く。"
  (interactive)
  (if (not (and (derived-mode-p 'org-mode) (chi/mindmap--org-file)))
      (chi/msg-warn "保存済みの org-mode バッファで実行してください")
    (chi/mindmap-sync 'to-mm)
    (chi/mindmap--arrange-windows)
    (let ((mm-file (chi/mindmap--mm-file)))
      (pcase chi/mindmap-backend
        ('freeplane (chi/mindmap--launch-freeplane mm-file))
        (_ (chi/msg-warn "未対応のバックエンドです: %s" chi/mindmap-backend))))
    (chi-mindmap-mode-mode 1)))

(defun chi/mindmap--on-after-save ()
  "保存フックから自動同期を実行する。"
  (when (and chi/mindmap-sync-on-save
             (not chi/mindmap--syncing))
    (chi/mindmap-sync)))

;;;###autoload
(define-minor-mode chi-mindmap-mode-mode
  "Org-mode とマインドマップの自動双方向同期マイナーモード。"
  :lighter " ﾁｲMM"
  :group 'chi/mindmap
  (if chi-mindmap-mode-mode
      (progn
        (let* ((sc (chi/mindmap--load-sidecar (chi/mindmap--org-file)))
               (nodes (chi/mindmap--parse-org-buffer)))
          (chi/mindmap--reconcile-nodes nodes sc))
        (add-hook 'after-save-hook #'chi/mindmap--on-after-save nil t))
    (remove-hook 'after-save-hook #'chi/mindmap--on-after-save t)))

;;;###autoload
(defun chi/mindmap-help ()
  "同期仕様と Freeplane 装飾の扱いについてヘルプバッファを表示する。"
  (interactive)
  (with-help-window "*chi-mindmap-mode-help*"
    (princ "🐾 ちいこまマインドマップ同期 (chi-mindmap-mode) ガイド\n\n")
    (princ "1. ストレージモード (#+CHI_MM_STORAGE_MODE: sidecar / inline / hybrid)\n")
    (princ "   - sidecar: 本体 .org を一切汚さず、座標・装飾を JSON に保存\n")
    (princ "   - inline : 見出しの :PROPERTIES: や :SUMMARY: タグに直接記述\n")
    (princ "   - hybrid : 座標は JSON、サマリーと囲みは .org に記述\n\n")
    (princ "2. Org 側の特殊記法\n")
    (princ "   - サマリー見出し: 並列見出しに :SUMMARY: タグを付与\n")
    (princ "   - グループの囲み: プロパティに :MM_CLOUD: t (または #ffcccc) を記述\n")
    (princ "   - 外部マップリンク: [[id:...]] や [[file:other.org]] を自動変換\n\n")
    (princ "3. 注意が必要な操作\n")
    (princ "   - Freeplane への直接ペースト画像（Base64埋め込み）は Org 側で\n")
    (princ "     表現できないため、外部ファイルリンクでの配置を推奨します。\n")))

(provide 'chi-mindmap-mode)
;;; chi-mindmap-mode.el ends here
