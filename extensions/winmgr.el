;;; window-tool-manager.el --- macOS 窗口管理器（基于 window-tool + ivy） -*- lexical-binding: t; -*-

;; 依赖：window-tool (https://github.com/zdennis/window-tool)
;;       ivy / counsel（仅 counsel-window-tool 需要）
;; 权限：需在 系统设置 → 隐私与安全性 → 辅助功能 中授权 Emacs/终端。
;; 入口：M-x window-tool-manager（tabulated-list 界面）
;;       M-x counsel-window-tool（Ivy 补全界面）

(require 'tabulated-list)
(require 'json)
(require 'subr-x)

;;;###autoload
(defgroup window-tool nil
  "基于 window-tool 的 macOS 窗口管理器。"
  :group 'tools)

(defcustom window-tool-executable "window-tool"
  "window-tool 可执行文件路径。
若 `window-tool' 不在 Emacs 的 `exec-path' 中，请填写绝对路径，
例如 \"/opt/homebrew/bin/window-tool\"。"
  :type 'string
  :group 'window-tool)

(defcustom window-tool-hide-dialogs t
  "是否隐藏非标准窗口（对话框、浮窗、弹层等）。"
  :type 'boolean
  :group 'window-tool)

(defcustom window-tool-cache-ttl 2.0
  "list 结果缓存秒数。0 表示不缓存。
缓存可避免 Ivy 或连续操作时重复启动 window-tool 进程。"
  :type 'number
  :group 'window-tool)

;;; ============================================================
;;; 可执行文件路径缓存
;;; GUI Emacs 的 exec-path 通常很长，executable-find 每次遍历有开销，
;;; 缓存一次即可。
;;; ============================================================

(defvar window-tool--resolved-executable nil
  "缓存解析后的 window-tool 路径。")

(defun window-tool--reset-executable-cache ()
  "重置可执行文件路径缓存。改了 `window-tool-executable' 后调用。"
  (interactive)
  (setq window-tool--resolved-executable nil))

(defun window-tool--executable ()
  "返回 window-tool 的绝对路径，首次调用后缓存。
找不到时 user-error。"
  (or window-tool--resolved-executable
      (setq window-tool--resolved-executable
            (or (and (file-executable-p window-tool-executable)
                     (expand-file-name window-tool-executable))
                (executable-find window-tool-executable)
                (user-error "找不到 window-tool: %s" window-tool-executable)))))

;;; ============================================================
;;; 同步 / 异步调用
;;; ============================================================

(defun window-tool--call (args)
  "同步调用 window-tool，参数为 ARGS，返回 stdout 字符串。
用于需要读取输出的操作（list）。
GUI 下 call-process 会阻塞 UI，所以只用于短查询。"
  (with-output-to-string
    (apply #'call-process (window-tool--executable) nil standard-output nil args)))

(defun window-tool--call-async (args &optional sentinel)
  "异步调用 window-tool，立即返回，不阻塞 Emacs。
用于 focus/close 这类不关心输出的操作。
SENTINEL 在进程退出时无参调用。"
  (make-process
   :name "window-tool-async"
   :command (cons (window-tool--executable) args)
   :noquery t
   :buffer nil
   :filter #'ignore
   :sentinel (lambda (proc _event)
               (when (memq (process-status proc) '(exit signal))
                 (when sentinel (funcall sentinel))
                 (delete-process proc)))))

;;; ============================================================
;;; list 解析与缓存
;;; ============================================================

(defvar window-tool--list-cache nil
  "list 结果缓存，元素为窗口哈希表列表。")
(defvar window-tool--list-cache-time 0
  "上次缓存时间（float-time）。")

(defun window-tool--parse-json (json-str)
  "解析 window-tool 的 JSON 输出 JSON-STR，返回哈希表列表。"
  (if (string-empty-p (string-trim json-str))
      nil
    (condition-case err
        (let ((parsed (json-parse-string json-str
                                         :object-type 'hash-table
                                         :array-type 'list)))
          (cond
           ;; :array-type 'list 时顶层数组返回 list，不能用 vectorp 判断
           ((listp parsed)
            (delq nil (mapcar (lambda (x) (and (hash-table-p x) x)) parsed)))
           ((vectorp parsed)
            (delq nil (mapcar (lambda (x) (and (hash-table-p x) x))
                              (append parsed nil))))
           ((hash-table-p parsed)
            (or (gethash "windows" parsed)
                (gethash "data" parsed)
                (gethash "items" parsed)
                (list parsed)))
           (t nil)))
      (error
       (message "window-tool JSON 解析失败: %s" (error-message-string err))
       nil))))

(defun window-tool--list-windows (&optional force)
  "返回窗口哈希表列表。
除非 FORCE 为真或缓存超过 `window-tool-cache-ttl'，否则复用缓存。
缓存避免连续操作时反复启动 window-tool 进程。"
  (let ((now (float-time)))
    (if (and (not force)
             window-tool--list-cache
             (< (- now window-tool--list-cache-time) window-tool-cache-ttl))
        window-tool--list-cache
      (let* ((json-str (window-tool--call '("list" "--json")))
             (json-str (replace-regexp-in-string "^\ufeff" "" (or json-str "")))
             (result (window-tool--parse-json json-str)))
        (setq window-tool--list-cache result
              window-tool--list-cache-time now)
        result))))

(defun window-tool--invalidate-cache ()
  "清空 list 缓存。窗口操作后调用，确保下次拿到最新列表。"
  (setq window-tool--list-cache nil
        window-tool--list-cache-time 0))

;;; ============================================================
;;; 字段提取
;;; ============================================================

(defun window-tool--get (win &rest keys)
  (catch 'found
    (dolist (k keys)
      (let ((v (gethash k win)))
        (when v (throw 'found v))))
    nil))

(defun window-tool--truthy (v)
  "json-parse-string 把 false 转成 :false，需显式排除。"
  (cond
   ((or (null v) (eq v :false) (eq v :json-false)) nil)
   ((or (eq v t) (eq v :true) (eq v :json-true)) t)
   ((and (numberp v) (/= v 0)) t)
   ((and (stringp v) (member (downcase v) '("true" "1" "yes"))) t)
   (t nil)))

(defun window-tool--bool (win &rest keys)
  (window-tool--truthy (apply #'window-tool--get win keys)))

(defun window-tool--window-id (win)
  (let ((v (window-tool--get win "window_id" "id" "wid" "windowId" "number")))
    (cond ((numberp v) v)
          ((stringp v) (string-to-number v))
          (t 0))))

(defun window-tool--window-app (win)
  (let ((v (window-tool--get win "app" "appName" "application"
                             "owner" "ownerName" "app_name")))
    (cond ((stringp v) v) ((null v) "") (t (format "%s" v)))))

(defun window-tool--window-title (win)
  (let ((v (window-tool--get win "title" "name" "windowTitle" "window_name")))
    (cond ((stringp v) v) ((null v) "") (t (format "%s" v)))))

(defun window-tool--window-pid (win)
  (let ((v (window-tool--get win "pid" "processId" "process_id" "PID")))
    (cond ((numberp v) v) ((stringp v) (string-to-number v)) (t 0))))

(defun window-tool--window-subrole (win)
  (let ((v (window-tool--get win "subrole" "role")))
    (if (stringp v) v "")))

(defun window-tool--window-state (win)
  (let ((focused (window-tool--bool win "focused"))
        (minimized (window-tool--bool win "minimized"))
        (onscreen (window-tool--bool win "on_screen" "isOnscreen"
                                     "onscreen" "is_onscreen" "onScreen")))
    (concat (if focused "*" " ")
            (cond (minimized "Min") ((not onscreen) "Off") (t "On")))))

(defun window-tool--filtered-windows (all)
  (if window-tool-hide-dialogs
      (delq nil
            (mapcar
             (lambda (w)
               (let ((sr (window-tool--window-subrole w)))
                 (if (or (string-empty-p sr)
                         (string= sr "AXStandardWindow")
                         (string= sr "AXWindow"))
                     w
                   nil)))
             all))
    all))

;;; ============================================================
;;; tabulated-list 界面
;;; ============================================================

(defface window-tool-hover
  '((t :inherit highlight))
  "鼠标悬停高亮 face。"
  :group 'window-tool)

(defun window-tool--add-mouse-face ()
  (with-silent-modifications
    (save-excursion
      (goto-char (point-min))
      (while (not (eobp))
        (let ((beg (line-beginning-position))
              (end (line-end-position)))
          (when (< beg end)
            (put-text-property beg end 'mouse-face 'window-tool-hover)))
        (forward-line 1)))))

(defun window-tool-refresh (&optional force)
  "刷新 tabulated-list 界面。
FORCE 为真时忽略缓存重新查询。"
  (interactive "P")
  (let* ((all (window-tool--list-windows force))
         (wins (window-tool--filtered-windows all)))
    (setq tabulated-list-entries
          (mapcar
           (lambda (win)
             (let ((id (window-tool--window-id win))
                   (app (window-tool--window-app win))
                   (title (window-tool--window-title win))
                   (pid (window-tool--window-pid win))
                   (state (window-tool--window-state win)))
               (list (number-to-string id)
                     (vector (number-to-string pid) app title state))))
           wins))
    (tabulated-list-print t)
    (window-tool--add-mouse-face)
    (message "window-tool: %d/%d 个窗口" (length wins) (length all))))

(defun window-tool--line-marked-p ()
  (let* ((beg (line-beginning-position))
         (end (min (+ beg tabulated-list-padding) (line-end-position)))
         (s (string-trim (buffer-substring-no-properties beg end))))
    (not (string-empty-p s))))

(defun window-tool-mark () (interactive) (tabulated-list-put-tag "*"))
(defun window-tool-unmark () (interactive) (tabulated-list-put-tag " "))

(defun window-tool-toggle-mark ()
  (interactive)
  (if (window-tool--line-marked-p) (window-tool-unmark) (window-tool-mark)))

(defun window-tool-unmark-all ()
  (interactive)
  (save-excursion
    (goto-char (point-min))
    (while (not (eobp))
      (tabulated-list-put-tag " ")
      (forward-line 1))))

(defvar window-tool-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map tabulated-list-mode-map)
    (define-key map (kbd "1") #'delete-other-windows)
    (define-key map (kbd "g") #'window-tool-refresh)
    (define-key map (kbd "RET") #'window-tool-focus)
    (define-key map (kbd "c") #'window-tool-close-window)
    (define-key map (kbd "q") #'quit-window)
    (define-key map (kbd "m") #'window-tool-mark)
    (define-key map (kbd "u") #'window-tool-unmark)
    (define-key map (kbd "U") #'window-tool-unmark-all)
    (define-key map (kbd "t") #'tabulated-list-toggle-marks)
    (define-key map (kbd "d") #'window-tool-describe)
    map)
  "`window-tool-mode' 的按键映射。")

(define-derived-mode window-tool-mode tabulated-list-mode "WinTool"
  "基于 window-tool 的 macOS 窗口管理器。"
  (setq tabulated-list-format
        [("PID" 8 t) ("App" 20 t) ("Title" 50 t) ("State" 8 t)])
  (setq tabulated-list-padding 2)
  (setq tabulated-list-sort-key '("App" . nil))
  (hl-mode-if-available)
  (add-hook 'tabulated-list-revert-hook #'window-tool-refresh nil t)
  (tabulated-list-init-header))

;; hl-line-mode 在 24.x 之后才有，做兼容
(defun hl-mode-if-available ()
  (when (fboundp 'hl-line-mode) (hl-line-mode 1)))

(defun window-tool--info-at-point ()
  (let ((id (tabulated-list-get-id)))
    (when id
      (let ((entry (assoc id tabulated-list-entries)))
        (when entry
          (let ((v (cadr entry)))
            (list (string-to-number id)
                  (aref v 1) (aref v 2)
                  (string-to-number (aref v 0)))))))))

(defun window-tool--marked-infos ()
  (save-excursion
    (goto-char (point-min))
    (let (infos)
      (while (not (eobp))
        (when (window-tool--line-marked-p)
          (let ((info (window-tool--info-at-point)))
            (when info (push info infos))))
        (forward-line 1))
      (nreverse infos))))

(defun window-tool--targets ()
  (or (window-tool--marked-infos)
      (let ((info (window-tool--info-at-point)))
        (when info (list info)))))

;;; ------------------------------------------------------------
;;; 交互命令（focus/close 走异步）
;;; ------------------------------------------------------------

(defun window-tool-focus ()
  "聚焦目标窗口。异步调用，不阻塞 Emacs。"
  (interactive)
  (let ((infos (window-tool--targets)))
    (if (null infos)
        (message "当前行没有窗口")
      (dolist (info infos)
        (let ((wid (nth 0 info)))
          (when (> wid 0)
            (window-tool--call-async (list "focus" (format "id=%d" wid)))
            (message "已请求聚焦窗口 id=%d" wid)))))))

(defun window-tool-close-window ()
  "关闭目标窗口。异步调用，进程退出后自动刷新 tabulated-list。"
  (interactive)
  (let ((infos (window-tool--targets)))
    (dolist (info infos)
      (let ((wid (nth 0 info))
            (title (nth 2 info)))
        (when (and (> wid 0)
                   (yes-or-no-p (format "关闭窗口 \"%s\" (id=%d)? "
                                        (if (string-empty-p title) "(无标题)" title)
                                        wid)))
          (window-tool--call-async
           (list "close" (format "id=%d" wid))
           ;; 进程退出后清缓存并刷新，让关闭的窗口从列表消失
           (lambda ()
             (window-tool--invalidate-cache)
             (when (buffer-live-p (get-buffer "*WinTool*"))
               (with-current-buffer "*WinTool*"
                 (when (derived-mode-p 'window-tool-mode)
                   (window-tool-refresh t))))))
          (message "已请求关闭窗口 id=%d" wid))))))

(defun window-tool-describe ()
  (interactive)
  (let* ((info (window-tool--info-at-point))
         (wid (nth 0 info)))
    (when (> wid 0)
      (let ((out (or (window-tool--call (list "inspect" (format "id=%d" wid))) "")))
        (with-current-buffer (get-buffer-create "*WinTool Detail*")
          (erase-buffer)
          (insert (format "Window ID: %d\n\n" wid))
          (insert (if (string-empty-p out) "(inspect 无输出，或该子命令不可用)" out))
          (goto-char (point-min))
          (special-mode)
          (display-buffer (current-buffer)))))))

;;; ------------------------------------------------------------
;;; 鼠标事件
;;; ------------------------------------------------------------

(defun window-tool-mouse-focus (event)
  (interactive "e")
  (posn-set-point (event-end event))
  (when (window-tool--info-at-point) (window-tool-focus)))

(defun window-tool-mouse-toggle-mark (event)
  (interactive "e")
  (posn-set-point (event-end event))
  (when (window-tool--info-at-point) (window-tool-toggle-mark)))

(defun window-tool-mouse-menu (event)
  (interactive "e")
  (posn-set-point (event-end event))
  (let ((info (window-tool--info-at-point)))
    (when info
      (let* ((title (format "%s — %s [WID %d]"
                            (nth 1 info)
                            (if (string-empty-p (nth 2 info)) "(无标题)" (nth 2 info))
                            (nth 0 info)))
             (menu (cons title
                         (list (cons "聚焦窗口"     'window-tool-focus)
                               (cons "关闭窗口"     'window-tool-close-window)
                               (cons "查看详情"     'window-tool-describe)
                               (cons "标记/取消标记" 'window-tool-toggle-mark)
                               (cons "刷新"         'window-tool-refresh))))
             (choice (x-popup-menu event menu)))
        (when choice (call-interactively choice))))))

;;; ------------------------------------------------------------
;;; 入口：tabulated-list
;;; ------------------------------------------------------------

;;;###autoload
(defun window-tool-manager ()
  "打开基于 window-tool 的 macOS 窗口管理器。"
  (interactive)
  (unless (eq system-type 'darwin) (user-error "仅适用于 macOS"))
  (window-tool--executable) ; 提前解析，路径错时立即报错
  (with-current-buffer (get-buffer-create "*WinTool*")
    (window-tool-mode)
    (window-tool-refresh t) ; 首次强制刷新
    (pop-to-buffer (current-buffer))))

;;; ============================================================
;;; counsel-window-tool（Ivy 界面）
;;; ============================================================

(defun window-tool--candidates ()
  "为 `counsel-window-tool' 构造候选，带 window-id/title/app 属性。"
  (let* ((all (window-tool--list-windows))
         (wins (window-tool--filtered-windows all)))
    (mapcar
     (lambda (win)
       (let* ((id (window-tool--window-id win))
              (app (window-tool--window-app win))
              (title (window-tool--window-title win))
              (state (window-tool--window-state win))
              (display (format "%-20s %-50s %s"
                               (truncate-string-to-width app 20 nil nil "…")
                               (truncate-string-to-width
                                (if (string-empty-p title) "(无标题)" title)
                                50 nil nil "…")
                               state)))
         (propertize display
                     'window-id id 'window-title title 'window-app app)))
     wins)))

(defun counsel-window-tool-action-focus (cand)
  (let ((id (get-text-property 0 'window-id cand)))
    (when (and id (> id 0))
      (window-tool--call-async (list "focus" (format "id=%d" id)))
      (message "已请求聚焦: %s" cand))))

(defun counsel-window-tool-action-close (cand)
  (let ((id (get-text-property 0 'window-id cand))
        (title (get-text-property 0 'window-title cand)))
    (when (and id (> id 0)
               (yes-or-no-p (format "关闭 \"%s\" (id=%d)? "
                                    (if (string-empty-p title) "(无标题)" title) id)))
      (window-tool--call-async (list "close" (format "id=%d" id))
                               #'window-tool--invalidate-cache)
      (message "已请求关闭: %s" cand))))

(defun counsel-window-tool-action-copy-title (cand)
  (let ((title (get-text-property 0 'window-title cand)))
    (kill-new (or title ""))
    (message "已复制标题: %s" (if (string-empty-p title) "(无标题)" title))))

(defun counsel-window-tool-action-copy-id (cand)
  (let ((id (get-text-property 0 'window-id cand)))
    (when id
      (kill-new (number-to-string id))
      (message "已复制 ID: %d" id))))

(defun counsel-window-tool-action-describe (cand)
  (let ((id (get-text-property 0 'window-id cand)))
    (when (and id (> id 0))
      (let ((out (or (window-tool--call (list "inspect" (format "id=%d" id))) "")))
        (with-current-buffer (get-buffer-create "*WinTool Detail*")
          (erase-buffer)
          (insert (format "Window ID: %d\n\n" id))
          (insert (if (string-empty-p out) "(inspect 无输出)" out))
          (goto-char (point-min))
          (special-mode)
          (display-buffer (current-buffer)))))))

(defvar counsel-window-tool-actions
  '(1
    ("f" counsel-window-tool-action-focus      "focus window")
    ("c" counsel-window-tool-action-close      "close window")
    ("k" counsel-window-tool-action-copy-title "copy title")
    ("i" counsel-window-tool-action-copy-id    "copy window id")
    ("d" counsel-window-tool-action-describe   "describe"))
  "`counsel-window-tool' 的 action 列表。
首元素 1 表示默认 action 是 focus（RET）。")

;;;###autoload
(defun counsel-window-tool ()
  "使用 Ivy 选择并操作 macOS 窗口。
默认 RET 聚焦；M-o 调出关闭、复制标题、复制 ID、查看详情。"
  (interactive)
  (unless (eq system-type 'darwin) (user-error "仅适用于 macOS"))
  (window-tool--executable)
  (require 'ivy)
  (ivy-read "Window: "
            (window-tool--candidates)
            :action counsel-window-tool-actions
            :caller 'counsel-window-tool
            :sort nil))

(provide 'window-tool-manager)
;;; window-tool-manager.el ends here
