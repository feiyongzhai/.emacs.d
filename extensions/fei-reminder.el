;;; fei-reminder.el --- 定时提醒与计时器（睡觉 / 久坐 / 阶段计时） -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; 本文件包含三大部分（按功能分块，便于日后拆成独立文件）：
;;   一、睡觉提醒      fei-sleep-reminder-*
;;   二、久坐提醒      fei-sedentary-reminder-*
;;   三、mode-line 阶段计时器  fei-timer-*
;;
;; ---------------------------------------------------------------------
;; 第一部分：睡觉提醒（fei-sleep-reminder）
;; ---------------------------------------------------------------------
;;
;; 到了设定的「该睡觉时间」后，弹一个醒目的大字提醒：
;;
;;     上床睡觉了
;;     对自己守信
;;
;; 默认设置：
;;   fei-sleep-reminder-start  "00:30"  —— 过了这个点开始提醒
;;   fei-sleep-reminder-end    "05:00"  —— 这个点之后不再提醒
;;   每 5 分钟检查一次；弹出后 10 分钟内不重复弹。
;;
;; 弹窗方式：
;;   - GUI：posframe 居中弹窗，约占 70% 屏幕（深红底、金色边框、大字）
;;   - TUI：保存窗口布局后切到全屏提醒 buffer（红底 + 居中大字），
;;          q / 空格 / RET 关闭，或超时后自动恢复
;;
;; 结果记录：
;;   - 主动取消弹窗 → 记一次「主动失信」
;;   - 忽略弹窗（超时自动消失）→ 记一次「对自己失信」
;;   - 直接退出 Emacs → 视为已经去睡，不记录
;;   计数存放在 `fei-sleep-reminder-record-file'，每次提醒时显示累计次数。
;;
;; 手动测试：`M-x fei-sleep-reminder-show'
;; 开关定时器：`fei-sleep-reminder-start' / `fei-sleep-reminder-stop'
;;
;; mode-line 上会显示 `[睡觉 00:30]'，右键（mouse-3）可设置几点开始提醒
;;（`fei-sleep-reminder-set-start'）。
;;
;; 查看历史：`M-x fei-sleep-reminder-status'（按天显示每天失信次数）
;;
;; ── 久坐提醒（fei-sedentary-reminder）────────────────────────────────
;;
;; 「站起来活动」弹窗（GUI posframe / TUI 全屏 buffer）：
;;   - 回答：`y'/SPC/RET = 遵守（站起来了）、`n' = 未遵守；鼠标点击对应按钮也可。
;;     超时未回答 → 记为未遵守。
;;   - 记录：每次回答记一条 (时间 . 遵守/未遵守) 到
;;     `fei-sedentary-reminder-record-file'，弹窗里显示累计次数。
;;   - 手动触发：`M-x fei-sedentary-reminder-show'
;;   - 查看记录：`M-x fei-sedentary-reminder-report'
;;
;; 注意：不再自动跑独立的 25 分钟定时器；这个弹窗现在由
;; fei-timer 的阶段到点（:on-complete remind）来驱动
;;（仍保留 `fei-sedentary-reminder-start'/`-stop' 手动开关）。

;;; Code:

;;; ════════════════════════════════════════════════════════════════
;;; 第一部分：睡觉提醒（fei-sleep-reminder）
;;; ════════════════════════════════════════════════════════════════

(defgroup fei-sleep-reminder nil
  "深夜睡觉提醒。"
  :group 'convenience)

(defcustom fei-sleep-reminder-start "00:30"
  "开始提醒的时间（HH:MM，24 小时制）。
超过这个时间、且早于 `fei-sleep-reminder-end' 时就会弹提醒。"
  :type 'string
  :group 'fei-sleep-reminder)

(defcustom fei-sleep-reminder-end "05:00"
  "停止提醒的时间（HH:MM）。"
  :type 'string
  :group 'fei-sleep-reminder)

(defcustom fei-sleep-reminder-title "上床睡觉了"
  "提醒弹窗的标题。"
  :type 'string
  :group 'fei-sleep-reminder)

(defcustom fei-sleep-reminder-message "对自己守信，说到做到"
  "提醒弹窗下面那行文字。"
  :type 'string
  :group 'fei-sleep-reminder)

(defcustom fei-sleep-reminder-check-interval 300
  "检查间隔（秒）。"
  :type 'integer
  :group 'fei-sleep-reminder)

(defcustom fei-sleep-reminder-repeat-interval 600
  "两次弹窗之间的最小间隔（秒）。"
  :type 'integer
  :group 'fei-sleep-reminder)

(defcustom fei-sleep-reminder-timeout 30
  "弹窗自动消失的时间（秒）。
超时自动消失视为“忽略”，会记一次「对自己失信」。"
  :type 'integer
  :group 'fei-sleep-reminder)

(defcustom fei-sleep-reminder-posframe-scale 0.7
  "GUI posframe 占屏幕的比例（宽高各按这个比例）。"
  :type 'number
  :group 'fei-sleep-reminder)

(defcustom fei-sleep-reminder-show-counts t
  "是否在提醒弹窗里显示累计失信次数。"
  :type 'boolean
  :group 'fei-sleep-reminder)

(defcustom fei-sleep-reminder-record-file
  (expand-file-name "fei-sleep-reminder-record.eld" user-emacs-directory)
  "累计失信次数的存储文件。"
  :type 'file
  :group 'fei-sleep-reminder)

;;;;;;;;;;;;;;;; faces ;;;;;;;;;;;;;;;;

(defface fei-sleep-reminder-title-face
  '((t :height 3.0 :weight semi-bold :foreground "#b71c1c" :background "#fff3cd"))
  "睡觉提醒标题 face（浅色底 + 深红粗体字）。"
  :group 'fei-sleep-reminder)

(defface fei-sleep-reminder-message-face
  '((t :height 1.8 :weight semi-bold :foreground "#37474f" :background "#fff3cd"))
  "睡觉提醒正文 face（浅色底 + 深灰粗体字）。"
  :group 'fei-sleep-reminder)

(defface fei-sleep-reminder-counts-face
  '((t :weight semi-bold :foreground "#8d6e63" :background "#fff3cd"))
  "睡觉提醒里累计次数那行的 face。"
  :group 'fei-sleep-reminder)

;;;;;;;;;;;;;;;; 失信计数 ;;;;;;;;;;;;;;;;

(defvar fei-sleep-reminder--counts nil
  "已加载的失信计数 plist。
格式：(:active-break N :ignore-break M :daily ALIST)。
:daily 是按天记录：((\"2026-12-31\" (active . 1) (ignore . 0)) ...)。")

(defun fei-sleep-reminder-counts ()
  "读取并返回失信计数 plist。"
  (unless fei-sleep-reminder--counts
    (setq fei-sleep-reminder--counts
          (or (and (file-readable-p fei-sleep-reminder-record-file)
                   (ignore-errors
                     (with-temp-buffer
                       (insert-file-contents fei-sleep-reminder-record-file)
                       (read (current-buffer)))))
              (list :active-break 0 :ignore-break 0))))
  fei-sleep-reminder--counts)

(defun fei-sleep-reminder--save-counts ()
  "保存失信计数到 `fei-sleep-reminder-record-file'。"
  (let ((dir (file-name-directory fei-sleep-reminder-record-file)))
    (when (and dir (not (file-directory-p dir)))
      (make-directory dir t)))
  (with-temp-file fei-sleep-reminder-record-file
    (insert (prin1-to-string fei-sleep-reminder--counts))))

(defun fei-sleep-reminder--counts-text ()
  "返回显示累计次数的文字。"
  (let ((c (fei-sleep-reminder-counts)))
    (format "主动失信 %d 次 · 对自己失信 %d 次"
            (plist-get c :active-break)
            (plist-get c :ignore-break))))

(defun fei-sleep-reminder--record (kind)
  "记录一次失信事件。KIND 为符号 `active'（主动取消）或 `ignore'（忽略）。
同时累计总数和当天的次数。"
  (let* ((counts (fei-sleep-reminder-counts))
         (key (if (eq kind 'active) :active-break :ignore-break))
         (n (1+ (or (plist-get counts key) 0)))
         (date (format-time-string "%F"))
         (daily (copy-sequence (plist-get counts :daily)))
         (day (assoc date daily))
         (day-n 1))
    (setq fei-sleep-reminder--counts (plist-put counts key n))
    (if day
        (let ((cell (assoc kind (cdr day))))
          (if cell
              (progn (setq day-n (1+ (cdr cell)))
                     (setcdr cell day-n))
            (setcdr day (cons (cons kind 1) (cdr day)))))
      (setq daily (cons (list date (cons kind 1)) daily)))
    (setq fei-sleep-reminder--counts
          (plist-put fei-sleep-reminder--counts :daily daily))
    (fei-sleep-reminder--save-counts)
    (message "已记录一次「%s」（今天 %d 次，累计 %d 次）"
             (if (eq kind 'active) "主动失信" "对自己失信") day-n n)))

(defun fei-sleep-reminder--daily ()
  "按天的失信记录：((\"日期\" (active . N) (ignore . M)) ...)。"
  (plist-get (fei-sleep-reminder-counts) :daily))

;;;;;;;;;;;;;;;; 失信记录：按天查看（tabulated-list，风格同 emacs-usage-status） ;;;;;;;;;;;;;;;;

(defvar fei-sleep-reminder-status-buffer-name "*Fei Sleep Reminder Status*"
  "`fei-sleep-reminder-status' 的 buffer 名。")

(defun fei-sleep-reminder--number-sorter (column)
  "返回按第 COLUMN 列数值升序比较的函数。"
  (lambda (a b)
    (< (string-to-number (aref (cadr a) column))
       (string-to-number (aref (cadr b) column)))))

(defvar fei-sleep-reminder--status-format
  (vector
   (list "Date" 12 t)
   (list "主动失信" 12 (fei-sleep-reminder--number-sorter 1) :right-align t)
   (list "对自己失信" 12 (fei-sleep-reminder--number-sorter 2) :right-align t)
   (list "合计" 8 (fei-sleep-reminder--number-sorter 3) :right-align t))
  "`fei-sleep-reminder-status-mode' 的 `tabulated-list-format'。")

(defun fei-sleep-reminder--status-entries ()
  "按天失信记录的 `tabulated-list-entries'。"
  (let (entries)
    (dolist (day (fei-sleep-reminder--daily))
      (let* ((date (car day))
             (active (or (cdr (assoc 'active (cdr day))) 0))
             (ignore (or (cdr (assoc 'ignore (cdr day))) 0)))
        (push (list date
                    (vector date
                            (number-to-string active)
                            (number-to-string ignore)
                            (number-to-string (+ active ignore))))
              entries)))
    entries))

(defun fei-sleep-reminder--status-summary-string ()
  "status buffer 模式行上的摘要字符串。"
  (let ((counts (fei-sleep-reminder-counts)))
    (format " 主动失信 %d 次 | 对自己失信 %d 次 | %d 天"
            (or (plist-get counts :active-break) 0)
            (or (plist-get counts :ignore-break) 0)
            (length (fei-sleep-reminder--daily)))))

(defun fei-sleep-reminder--status-render ()
  "刷新 `*Fei Sleep Reminder Status*'。"
  (let ((inhibit-read-only t))
    (setq tabulated-list-format fei-sleep-reminder--status-format)
    (setq tabulated-list-sort-key '("Date" . t))
    (setq tabulated-list-entries (fei-sleep-reminder--status-entries))
    (tabulated-list-init-header)
    (tabulated-list-print t)
    (when (null tabulated-list-entries)
      (goto-char (point-max))
      (insert (propertize "暂无每日失信记录。\n" 'face 'shadow))))
  (setq mode-line-process
        (propertize (fei-sleep-reminder--status-summary-string)
                    'face 'mode-line-emphasis))
  nil)

(defun fei-sleep-reminder--status-revert (&rest _)
  "`tabulated-list-revert-hook' 的实现。"
  (fei-sleep-reminder--status-render))

(define-derived-mode fei-sleep-reminder-status-mode tabulated-list-mode "FeiSleep"
  "查看睡觉提醒的每日失信记录。"
  (setq tabulated-list-padding 2)
  (add-hook 'tabulated-list-revert-hook #'fei-sleep-reminder--status-revert nil t))

(defun fei-sleep-reminder-status ()
  "查看睡觉提醒的历史失信记录（按天统计主动失信 / 对自己失信次数）。"
  (interactive)
  (let ((buffer (get-buffer-create fei-sleep-reminder-status-buffer-name)))
    (with-current-buffer buffer
      (unless (derived-mode-p 'fei-sleep-reminder-status-mode)
        (fei-sleep-reminder-status-mode))
      (fei-sleep-reminder--status-render))
    (pop-to-buffer buffer)))

;;;;;;;;;;;;;;;; 时间窗口判断 ;;;;;;;;;;;;;;;;

(defun fei-sleep-reminder--hhmm-to-minutes (hhmm)
  "把 \"HH:MM\" 字符串转换成当天分钟数。"
  (let ((parts (split-string hhmm ":")))
    (+ (* 60 (string-to-number (or (nth 0 parts) "0")))
       (string-to-number (or (nth 1 parts) "0")))))

(defun fei-sleep-reminder--now-minutes ()
  "返回当前时间的当天分钟数。"
  (let ((time (decode-time)))
    (+ (* 60 (nth 2 time)) (nth 1 time))))

(defun fei-sleep-reminder--in-window-p ()
  "当前是否处于提醒时间窗口内。
支持跨午夜（例如 23:00 -> 05:00）。"
  (let ((now (fei-sleep-reminder--now-minutes))
        (start (fei-sleep-reminder--hhmm-to-minutes fei-sleep-reminder-start))
        (end (fei-sleep-reminder--hhmm-to-minutes fei-sleep-reminder-end)))
    (if (<= start end)
        (and (>= now start) (< now end))
      (or (>= now start) (< now end)))))

;;;;;;;;;;;;;;;; 弹窗内容 ;;;;;;;;;;;;;;;;

(defconst fei-sleep-reminder-buffer-name " *fei-sleep-reminder*")

(defvar fei-sleep-reminder-keymap
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "q") #'fei-sleep-reminder-dismiss)
    (define-key map (kbd "SPC") #'fei-sleep-reminder-dismiss)
    (define-key map (kbd "RET") #'fei-sleep-reminder-dismiss)
    (define-key map [mouse-3] #'fei-sleep-reminder-dismiss)
    map)
  "提醒弹窗里“主动取消”的 keymap（可用于文本属性）。")

;;;;;;;;;;;;;;;; 显示：GUI（posframe，约占 70% 屏幕）

(defun fei-sleep-reminder--posframe-string (width height)
  "生成 posframe 要显示的文字，按 WIDTH/HEIGHT 大体居中。"
  (let* ((title fei-sleep-reminder-title)
         (msg fei-sleep-reminder-message)
         (counts (fei-sleep-reminder--counts-text))
         ;; title face 高度 3.0、message face 高度 1.8，字符宽度也按此放大
         (title-cols (* 3.0 (string-width title)))
         (msg-cols (* 1.8 (string-width msg)))
         (counts-cols (string-width counts))
         (title-pad (max 0 (round (- (/ width 2.0) (/ title-cols 2.0)))))
         (msg-pad (max 0 (round (- (/ width 2.0) (/ msg-cols 2.0)))))
         (counts-pad (max 0 (round (- (/ width 2.0) (/ counts-cols 2.0)))))
         ;; title 3 行 + 空行 1 行 + message 2 行 + counts 1 行 ≈ 7 行
         (top-pad (max 0 (/ (- height 7) 2))))
    (concat
     (make-string top-pad ?\n)
     (make-string title-pad ?\s)
     (propertize title 'face 'fei-sleep-reminder-title-face)
     "\n\n"
     (make-string msg-pad ?\s)
     (propertize msg 'face 'fei-sleep-reminder-message-face)
     "\n"
     (make-string counts-pad ?\s)
     (propertize counts 'face 'fei-sleep-reminder-counts-face))))

(defvar fei-sleep-reminder--parent-frame nil
  "显示提醒前的选中 frame（隐藏后恢复焦点用）。")

(defun fei-sleep-reminder--show-posframe ()
  "用 posframe 在屏幕中央弹出大窗口提醒（GUI），约 70% 屏幕。
- :accept-focus t  允许点击弹窗获得焦点（否则点它没反应）；
- no-focus-on-map t 弹出时不主动抢焦点（用户点它才给焦点）。"
  (let* ((frame (selected-frame))
         (width (max 40 (round (* (frame-width frame) fei-sleep-reminder-posframe-scale))))
         (height (max 12 (round (* (frame-height frame) fei-sleep-reminder-posframe-scale))))
         (string (fei-sleep-reminder--posframe-string width height)))
    (setq fei-sleep-reminder--parent-frame frame)
    ;; 文本属性：点击弹窗（mouse-3）或按键 → 主动取消
    (add-text-properties 0 (length string)
                         '(keymap fei-sleep-reminder-keymap) string)
    (posframe-show fei-sleep-reminder-buffer-name
                   :string string
                   :poshandler #'posframe-poshandler-frame-center
                   :width width
                   :height height
                   :accept-focus t
                   :override-parameters '((no-focus-on-map . t))
                   :background-color "#fff3cd"
                   :foreground-color "#37474f"
                   :internal-border-width 6
                   :internal-border-color "#d29922")
    ;; posframe buffer 里也放一份 local map（不只依赖文本属性）
    (with-current-buffer fei-sleep-reminder-buffer-name
      (use-local-map fei-sleep-reminder-keymap))))


;;;;;;;;;;;;;;;; 显示：TUI（全屏 buffer）;;;;;;;;;;;;;;;;;

(define-derived-mode fei-sleep-reminder-mode special-mode "SleepReminder"
  "睡觉提醒 buffer 的 major mode。"
  (setq-local cursor-type nil)
  (setq-local truncate-lines t)
  (setq-local mode-line-format nil)
  (local-set-key (kbd "q") #'fei-sleep-reminder-dismiss)
  (local-set-key (kbd "SPC") #'fei-sleep-reminder-dismiss)
  (local-set-key (kbd "RET") #'fei-sleep-reminder-dismiss))

(defvar fei-sleep-reminder--saved-window-config nil
  "TUI 显示提醒前的窗口布局。")

(defun fei-sleep-reminder--tui-line (text face width)
  "生成 TUI 的一行：TEXT 水平居中，只有文字带底色（空格无色）。"
  (let ((pad (max 0 (/ (- width (string-width text)) 2))))
    (concat (make-string pad ?\s)
            (propertize text 'face face)
            "\n")))

(defun fei-sleep-reminder--fill-tui ()
  "按当前窗口尺寸，把提醒内容填进提醒 buffer（垂直水平居中）。"
  (let* ((win (selected-window))
         (height (window-body-height win))
         (width (window-body-width win))
         (pad (max 0 (/ (- height 7) 2))))
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert (make-string pad ?\n))
      (insert (fei-sleep-reminder--tui-line fei-sleep-reminder-title
                                            'fei-sleep-reminder-title-face width))
      (insert "\n")
      (insert (fei-sleep-reminder--tui-line fei-sleep-reminder-message
                                            'fei-sleep-reminder-message-face width))
      (when fei-sleep-reminder-show-counts
        (insert (fei-sleep-reminder--tui-line (fei-sleep-reminder--counts-text)
                                              'fei-sleep-reminder-counts-face width)))
      (insert (make-string pad ?\n))
      (goto-char (point-min)))))

(defun fei-sleep-reminder--show-tui ()
  "TUI 显示：保存窗口布局后切到全屏提醒 buffer。"
  (let ((buf (get-buffer-create fei-sleep-reminder-buffer-name)))
    (setq fei-sleep-reminder--saved-window-config (current-window-configuration))
    (with-current-buffer buf
      (fei-sleep-reminder-mode))
    (delete-other-windows)
    (switch-to-buffer buf)
    (fei-sleep-reminder--fill-tui)))

;;;;;;;;;;;;;;;; 显示 / 隐藏 / 记录 ;;;;;;;;;;;;;;;;

(defvar fei-sleep-reminder--showing nil
  "当前是否有提醒正在显示。")

(defvar fei-sleep-reminder--pending-timer nil
  "超时计时器。")

(defun fei-sleep-reminder--hide ()
  "隐藏当前提醒（不记录）。"
  (if (and (display-graphic-p) (fboundp 'posframe-hide))
      (let* ((pf (when (get-buffer fei-sleep-reminder-buffer-name)
                   (with-current-buffer fei-sleep-reminder-buffer-name
                     (bound-and-true-p posframe--frame))))
             (parent fei-sleep-reminder--parent-frame)
             ;; 只有用户点过弹窗（焦点在它身上）时才把焦点还给父 frame；
             ;; 弹窗一直没人管时不要动焦点，避免把 Emacs 抢回前台。
             (focused-p (and (framep pf) (eq (selected-frame) pf))))
        (posframe-hide fei-sleep-reminder-buffer-name)
        (when (and focused-p (frame-live-p parent))
          (select-frame-set-input-focus parent))
        (setq fei-sleep-reminder--parent-frame nil))
    ;; TUI：恢复显示前的窗口布局
    (when (window-configuration-p fei-sleep-reminder--saved-window-config)
      (let ((config fei-sleep-reminder--saved-window-config))
        (setq fei-sleep-reminder--saved-window-config nil)
        (set-window-configuration config)))))

(defun fei-sleep-reminder-dismiss ()
  "主动关闭提醒：记一次「主动失信」。"
  (interactive)
  (when fei-sleep-reminder--showing
    (setq fei-sleep-reminder--showing nil)
    (when (timerp fei-sleep-reminder--pending-timer)
      (cancel-timer fei-sleep-reminder--pending-timer)
      (setq fei-sleep-reminder--pending-timer nil))
    (fei-sleep-reminder--record 'active)
    (fei-sleep-reminder--hide)))

(defun fei-sleep-reminder--on-timeout ()
  "超时没管（忽略）：记一次「对自己失信」，并关闭提醒。"
  (setq fei-sleep-reminder--pending-timer nil)
  (when fei-sleep-reminder--showing
    (setq fei-sleep-reminder--showing nil)
    (fei-sleep-reminder--record 'ignore)
    (fei-sleep-reminder--hide)))

(defun fei-sleep-reminder-show ()
  "立即显示一次睡觉提醒（手动测试用）。"
  (interactive)
  (setq fei-sleep-reminder--showing t)
  (when (timerp fei-sleep-reminder--pending-timer)
    (cancel-timer fei-sleep-reminder--pending-timer))
  (setq fei-sleep-reminder--pending-timer
        (run-with-timer fei-sleep-reminder-timeout nil
                        #'fei-sleep-reminder--on-timeout))
  (if (and (display-graphic-p) (require 'posframe nil t))
      (fei-sleep-reminder--show-posframe)
    (fei-sleep-reminder--show-tui)))

(defvar fei-sleep-reminder--last-shown nil
  "上次弹窗的时间（float-time）。")

(defun fei-sleep-reminder--should-show-p ()
  "现在是否该弹提醒。"
  (and (fei-sleep-reminder--in-window-p)
       (or (null fei-sleep-reminder--last-shown)
           (>= (- (float-time) fei-sleep-reminder--last-shown)
               fei-sleep-reminder-repeat-interval))))

(defun fei-sleep-reminder-check ()
  "检查是否需要提醒睡觉。"
  (interactive)
  (when (fei-sleep-reminder--should-show-p)
    (setq fei-sleep-reminder--last-shown (float-time))
    (fei-sleep-reminder-show)))

;;;;;;;;;;;;;;;; 定时器 ;;;;;;;;;;;;;;;;

(defvar fei-sleep-reminder--timer nil
  "检查定时器。")

(defun fei-sleep-reminder-start ()
  "启动睡觉提醒定时器。"
  (interactive)
  (unless (timerp fei-sleep-reminder--timer)
    (setq fei-sleep-reminder--timer
          (run-with-timer 30 fei-sleep-reminder-check-interval
                          #'fei-sleep-reminder-check)))
  fei-sleep-reminder--timer)

(defun fei-sleep-reminder-stop ()
  "停止睡觉提醒定时器。"
  (interactive)
  (when (timerp fei-sleep-reminder--timer)
    (cancel-timer fei-sleep-reminder--timer)
    (setq fei-sleep-reminder--timer nil)))

;;;;;;;;;;;;;;;; 睡觉提醒：mode-line 显示与设置 ;;;;;;;;;;;;;;;;

(defvar fei-sleep-reminder-mode-line-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-3] #'fei-sleep-reminder-set-start)
    (define-key map [mode-line down-mouse-3] #'ignore)
    map)
  "mode-line 上「睡觉提醒时间」的 keymap（右键设置起始时间）。")

(defun fei-sleep-reminder--normalize-hhmm (str)
  "把用户输入规范成 \"HH:MM\"（24 小时制）；非法则 `user-error'。
支持 \"23:30\"、\"23:30\"、\"9\"（= 09:00）、\"2330\" 等写法。"
  (let* ((s (string-trim (replace-regexp-in-string "：" ":" (or str ""))))
         (hm (and (string-match "\\`\\([0-9]\\{1,2\\}\\):\\([0-9]\\{1,2\\}\\)\\'" s)
                  (cons (string-to-number (match-string 1 s))
                        (string-to-number (match-string 2 s)))))
         (num (and (null hm)
                   (string-match "\\`\\([0-9]\\{1,4\\}\\)\\'" s)
                   (string-to-number (match-string 1 s)))))
    (cond
     (hm (unless (and (<= 0 (car hm) 23) (<= 0 (cdr hm) 59))
           (user-error "时间格式不对（示例：23:30）: %s" str)))
     (num (let ((h (if (>= num 100) (/ num 100) num))
                (m (if (>= num 100) (% num 100) 0)))
            (unless (and (<= 0 h 23) (<= 0 m 59))
              (user-error "时间格式不对（示例：23:30）: %s" str))
            (setq hm (cons h m))))
     (t (user-error "时间格式不对（示例：23:30）: %s" str)))
    (format "%02d:%02d" (car hm) (cdr hm))))

(defun fei-sleep-reminder-set-start (hhmm)
  "设置睡觉提醒的开始时间 HHMM（24 小时制；如 \"23:30\"）。
也会刷新 mode-line 上的显示。"
  (interactive
   (list (fei-sleep-reminder--normalize-hhmm
          (read-string (format "睡觉提醒开始时间（当前 %s）: "
                               fei-sleep-reminder-start)
                       fei-sleep-reminder-start))))
  (setq fei-sleep-reminder-start (fei-sleep-reminder--normalize-hhmm hhmm))
  (force-mode-line-update)
  (message "睡觉提醒开始时间设为 %s（%s 后停止提醒）"
           fei-sleep-reminder-start fei-sleep-reminder-end))

(defun fei-sleep-reminder-mode-line-string ()
  "mode-line 上显示睡觉提醒时间，例如 [睡觉 00:30]。"
  (propertize (format "[睡觉 %s]" fei-sleep-reminder-start)
              'keymap fei-sleep-reminder-mode-line-map
              'mouse-face 'mode-line-highlight
              'help-echo (format "mouse-3: 设置睡觉提醒开始时间（当前 %s，%s 后停止提醒）"
                                 fei-sleep-reminder-start fei-sleep-reminder-end)))

(unless (member '(:eval (fei-sleep-reminder-mode-line-string)) global-mode-string)
  (setq global-mode-string
        (append global-mode-string
                '((:eval (fei-sleep-reminder-mode-line-string))))))

;;; 加载即启动
(fei-sleep-reminder-start)


;;; ════════════════════════════════════════════════════════════════
;;; 第二部分：久坐提醒（fei-sedentary-reminder）
;;; ════════════════════════════════════════════════════════════════

(defgroup fei-sedentary-reminder nil
  "久坐提醒（该站起来活动了）。"
  :group 'convenience)

(defcustom fei-sedentary-reminder-interval 1500
  "久坐提醒的间隔（秒），默认 25 分钟。"
  :type 'integer
  :group 'fei-sedentary-reminder)

(defcustom fei-sedentary-reminder-timeout 60
  "弹窗等待回答的秒数，超时记为「未遵守」。"
  :type 'integer
  :group 'fei-sedentary-reminder)

(defcustom fei-sedentary-reminder-title "站起来活动！"
  "久坐提醒的标题。"
  :type 'string
  :group 'fei-sedentary-reminder)

(defcustom fei-sedentary-reminder-message "久坐一段时间了，起来走一走吧"
  "久坐提醒的正文。"
  :type 'string
  :group 'fei-sedentary-reminder)

(defcustom fei-sedentary-reminder-record-file
  (expand-file-name "fei-sedentary-reminder-record.eld" user-emacs-directory)
  "久坐提醒记录的存储文件。"
  :type 'file
  :group 'fei-sedentary-reminder)

;;;;;;;;;;;;;;;; 久坐提醒 faces ;;;;;;;;;;;;;;;;

(defface fei-sedentary-reminder-title-face
  '((t :height 3.0 :weight semi-bold :foreground "#1b5e20" :background "#e8f5e9"))
  "久坐提醒标题 face。"
  :group 'fei-sedentary-reminder)

(defface fei-sedentary-reminder-message-face
  '((t :height 1.8 :weight semi-bold :foreground "#37474f" :background "#e8f5e9"))
  "久坐提醒正文 face。"
  :group 'fei-sedentary-reminder)

(defface fei-sedentary-reminder-counts-face
  '((t :weight semi-bold :foreground "#5d4037" :background "#e8f5e9"))
  "久坐提醒累计次数 face。"
  :group 'fei-sedentary-reminder)

(defface fei-sedentary-reminder-button-face
  '((t :weight semi-bold :foreground "#ffffff" :background "#2e7d32"))
  "久坐提醒按钮 face。"
  :group 'fei-sedentary-reminder)

;;;;;;;;;;;;;;;; 久坐提醒记录 ;;;;;;;;;;;;;;;;

(defvar fei-sedentary-reminder--records nil
  "记录列表：((TIME-STRING . obeyed|failed) ...)，最新的在前。")

(defun fei-sedentary-reminder--load ()
  "从 `fei-sedentary-reminder-record-file' 读取记录。"
  (when (file-readable-p fei-sedentary-reminder-record-file)
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents fei-sedentary-reminder-record-file)
          (let ((data (read (current-buffer))))
            (when (listp data)
              (setq fei-sedentary-reminder--records data))))
      (error nil))))

(defun fei-sedentary-reminder--save ()
  "保存久坐提醒记录。"
  (let ((dir (file-name-directory fei-sedentary-reminder-record-file)))
    (when (and dir (not (file-directory-p dir)))
      (make-directory dir t)))
  (with-temp-file fei-sedentary-reminder-record-file
    (prin1 fei-sedentary-reminder--records (current-buffer))))

(defun fei-sedentary-reminder-counts ()
  "返回 (OBEYED . FAILED) 次数。"
  (let ((obeyed 0) (failed 0))
    (dolist (rec fei-sedentary-reminder--records (cons obeyed failed))
      (if (eq (cdr rec) 'obeyed)
          (setq obeyed (1+ obeyed))
        (setq failed (1+ failed))))))

(defun fei-sedentary-reminder--counts-text ()
  "返回「遵守 X 次 · 未遵守 Y 次」。"
  (let ((c (fei-sedentary-reminder-counts)))
    (format "遵守 %d 次 · 未遵守 %d 次" (car c) (cdr c))))

(defun fei-sedentary-reminder--record (result)
  "记录一次回答。RESULT 为 obeyed 或 failed。"
  (push (cons (format-time-string "%Y-%m-%d %H:%M:%S") result)
        fei-sedentary-reminder--records)
  (fei-sedentary-reminder--save)
  (message "已记录：%s（%s）"
           (if (eq result 'obeyed) "遵守" "未遵守")
           (fei-sedentary-reminder--counts-text)))

;;;;;;;;;;;;;;;; 久坐提醒：弹窗交互 ;;;;;;;;;;;;;;;;

(defconst fei-sedentary-reminder-buffer-name " *fei-sedentary-reminder*")

(defvar fei-sedentary-reminder-keymap
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "y") #'fei-sedentary-reminder-obey)
    (define-key map (kbd "SPC") #'fei-sedentary-reminder-obey)
    (define-key map (kbd "RET") #'fei-sedentary-reminder-obey)
    (define-key map (kbd "n") #'fei-sedentary-reminder-fail)
    map)
  "久坐提醒弹窗的 keymap。")

(defvar fei-sedentary-reminder--obey-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'fei-sedentary-reminder-obey)
    (define-key map [mouse-3] #'fei-sedentary-reminder-obey)
    map)
  "「站起来了」按钮的 keymap。")

(defvar fei-sedentary-reminder--fail-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'fei-sedentary-reminder-fail)
    (define-key map [mouse-3] #'fei-sedentary-reminder-fail)
    map)
  "「还没」按钮的 keymap。")

(defvar fei-sedentary-reminder--obey-label "站起来了"
  "弹窗「遵守」按钮的文字（可 let-bound 覆盖）。")

(defvar fei-sedentary-reminder--fail-label "还没"
  "弹窗「未遵守」按钮的文字（可 let-bound 覆盖）。")

(defun fei-sedentary-reminder--buttons-string ()
  "返回带鼠标 keymap 的按钮行。"
  (concat
   (propertize (format " [ %s ] " fei-sedentary-reminder--obey-label)
               'face 'fei-sedentary-reminder-button-face
               'keymap fei-sedentary-reminder--obey-map
               'mouse-face 'highlight)
   "   "
   (propertize (format " [ %s ] " fei-sedentary-reminder--fail-label)
               'face 'fei-sedentary-reminder-button-face
               'keymap fei-sedentary-reminder--fail-map
               'mouse-face 'highlight)))

;;;;;;;;;;;;;;;; 久坐提醒：GUI posframe ;;;;;;;;;;;;;;;;

(defun fei-sedentary-reminder--center (line width scale)
  "把 LINE 按 WIDTH 居中（SCALE 是 face 高度放大倍数，影响显示宽度）。"
  (let* ((cols (* scale (string-width (substring-no-properties line))))
         (pad (max 0 (round (- (/ width 2.0) (/ cols 2.0))))))
    (concat (make-string pad ?\s) line)))

(defun fei-sedentary-reminder--posframe-string (width height)
  "生成久坐提醒 posframe 的文字。"
  (let* ((title (propertize fei-sedentary-reminder-title
                            'face 'fei-sedentary-reminder-title-face))
         (message (propertize fei-sedentary-reminder-message
                              'face 'fei-sedentary-reminder-message-face))
         (buttons (fei-sedentary-reminder--buttons-string))
         (counts (propertize (fei-sedentary-reminder--counts-text)
                             'face 'fei-sedentary-reminder-counts-face))
         ;; 3 + 1 + 2 + 1 + 2 = 9 行左右
         (top-pad (max 0 (/ (- height 9) 2))))
    (concat
     (make-string top-pad ?\n)
     (fei-sedentary-reminder--center title width 3.0)
     "\n\n"
     (fei-sedentary-reminder--center message width 1.8)
     "\n\n"
     (fei-sedentary-reminder--center buttons width 1.0)
     "\n"
     (fei-sedentary-reminder--center counts width 1.0))))

(defvar fei-sedentary-reminder--parent-frame nil
  "显示久坐提醒前的选中 frame。")

(defun fei-sedentary-reminder--bring-emacs-to-front ()
  "GUI：把 Emacs 的 frame 提到最前面并取得焦点。
除 raise-frame / select-frame-set-input-focus 外，macOS 上再补两招：
- 若窗口被最小化（iconified）先 `make-frame-visible'；
- 用 `open -a Emacs' 让系统激活 App（处理隐藏 / 其他 Space 时
  select-frame-set-input-focus 不生效的情况）。"
  (when (display-graphic-p)
    (let ((frame (selected-frame)))
      (when (eq (frame-visible-p frame) 'icon)
        (make-frame-visible frame))
      (raise-frame frame)
      (select-frame-set-input-focus frame)
      (when (eq system-type 'darwin)
        (ignore-errors
          (call-process "open" nil 0 nil "-a" "Emacs"))))))

(defun fei-sedentary-reminder--show-posframe ()
  "GUI：posframe 弹窗显示久坐提醒，并让弹窗获得输入焦点。"
  (let* ((frame (selected-frame))
         (width (max 50 (round (* (frame-width frame) fei-sleep-reminder-posframe-scale))))
         (height (max 14 (round (* (frame-height frame) fei-sleep-reminder-posframe-scale))))
         (string (fei-sedentary-reminder--posframe-string width height)))
    (setq fei-sedentary-reminder--parent-frame frame)
    (posframe-show fei-sedentary-reminder-buffer-name
                   :string string
                   :poshandler #'posframe-poshandler-frame-center
                   :width width
                   :height height
                   :accept-focus t
                   :background-color "#e8f5e9"
                   :foreground-color "#37474f"
                   :internal-border-width 6
                   :internal-border-color "#43a047")
    (with-current-buffer fei-sedentary-reminder-buffer-name
      (use-local-map fei-sedentary-reminder-keymap))
    ;; 让弹窗获得键盘输入焦点，便于直接按 y / n
    (let ((pf (with-current-buffer fei-sedentary-reminder-buffer-name
                (bound-and-true-p posframe--frame))))
      (when (framep pf)
        (select-frame-set-input-focus pf)))))

;;;;;;;;;;;;;;;; 久坐提醒：TUI 全屏 buffer ;;;;;;;;;;;;;;;;

(define-derived-mode fei-sedentary-reminder-mode special-mode "SedentaryReminder"
  "久坐提醒 buffer 的 major mode。"
  (setq-local cursor-type nil)
  (setq-local truncate-lines t)
  (setq-local mode-line-format nil)
  (local-set-key (kbd "y") #'fei-sedentary-reminder-obey)
  (local-set-key (kbd "SPC") #'fei-sedentary-reminder-obey)
  (local-set-key (kbd "RET") #'fei-sedentary-reminder-obey)
  (local-set-key (kbd "n") #'fei-sedentary-reminder-fail))

(defvar fei-sedentary-reminder--saved-window-config nil
  "TUI 显示久坐提醒前的窗口布局。")

(defun fei-sedentary-reminder--tui-line (text face width)
  "生成 TUI 一行：TEXT 居中 + face。"
  (let ((pad (max 0 (/ (- width (string-width text)) 2))))
    (concat (make-string pad ?\s)
            (propertize text 'face face)
            "\n")))

(defun fei-sedentary-reminder--fill-tui ()
  "把久坐提醒内容按当前窗口尺寸填入 buffer。"
  (let* ((win (selected-window))
         (height (window-body-height win))
         (width (window-body-width win))
         (pad (max 0 (/ (- height 8) 2))))
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert (make-string pad ?\n))
      (insert (fei-sedentary-reminder--tui-line fei-sedentary-reminder-title
                                                'fei-sedentary-reminder-title-face width))
      (insert "\n")
      (insert (fei-sedentary-reminder--tui-line fei-sedentary-reminder-message
                                                'fei-sedentary-reminder-message-face width))
      (insert "\n")
      (insert (fei-sedentary-reminder--tui-line
               (format "[y] %s    [n] %s"
                       fei-sedentary-reminder--obey-label
                       fei-sedentary-reminder--fail-label)
               'fei-sedentary-reminder-button-face width))
      (insert (fei-sedentary-reminder--tui-line (fei-sedentary-reminder--counts-text)
                                                'fei-sedentary-reminder-counts-face width))
      (insert (make-string pad ?\n))
      (goto-char (point-min)))))

(defun fei-sedentary-reminder--show-tui ()
  "TUI 显示：保存窗口布局后切到全屏提醒 buffer。"
  (let ((buf (get-buffer-create fei-sedentary-reminder-buffer-name)))
    (setq fei-sedentary-reminder--saved-window-config (current-window-configuration))
    (with-current-buffer buf
      (fei-sedentary-reminder-mode))
    (delete-other-windows)
    (switch-to-buffer buf)
    (fei-sedentary-reminder--fill-tui)))

;;;;;;;;;;;;;;;; 久坐提醒：显示 / 隐藏 / 回答 ;;;;;;;;;;;;;;;;

(defvar fei-sedentary-reminder--showing nil
  "当前是否有久坐提醒在显示。")

(defvar fei-sedentary-reminder--pending-timer nil
  "等待回答的超时计时器。")

(defun fei-sedentary-reminder--hide ()
  "隐藏久坐提醒。"
  (if (and (display-graphic-p) (fboundp 'posframe-hide))
      (let* ((pf (when (get-buffer fei-sedentary-reminder-buffer-name)
                   (with-current-buffer fei-sedentary-reminder-buffer-name
                     (bound-and-true-p posframe--frame))))
             (parent fei-sedentary-reminder--parent-frame)
             (focused-p (and (framep pf) (eq (selected-frame) pf))))
        (posframe-hide fei-sedentary-reminder-buffer-name)
        (when (and focused-p (frame-live-p parent))
          (select-frame-set-input-focus parent))
        (setq fei-sedentary-reminder--parent-frame nil))
    ;; TUI：恢复显示前的窗口布局
    (when (window-configuration-p fei-sedentary-reminder--saved-window-config)
      (let ((config fei-sedentary-reminder--saved-window-config))
        (setq fei-sedentary-reminder--saved-window-config nil)
        (set-window-configuration config)))))

(defun fei-sedentary-reminder--answer (result)
  "回答久坐提醒：RESULT 为 obeyed / failed，记录后关闭弹窗。"
  (when fei-sedentary-reminder--showing
    (setq fei-sedentary-reminder--showing nil)
    (when (timerp fei-sedentary-reminder--pending-timer)
      (cancel-timer fei-sedentary-reminder--pending-timer)
      (setq fei-sedentary-reminder--pending-timer nil))
    (fei-sedentary-reminder--record result)
    (fei-sedentary-reminder--hide)))

(defun fei-sedentary-reminder-obey ()
  "回答：站起来了（遵守）。若 fei-timer 正在运行，同时切到下一阶段。"
  (interactive)
  (fei-sedentary-reminder--answer 'obeyed)
  (when (and (boundp 'fei-timer--state) fei-timer--state)
    (fei-timer-next)))

(defun fei-sedentary-reminder-fail ()
  "回答：这次还没站起来（未遵守）。"
  (interactive)
  (fei-sedentary-reminder--answer 'failed))

(defun fei-sedentary-reminder--on-timeout ()
  "超时未回答 → 记为「未遵守」。"
  (setq fei-sedentary-reminder--pending-timer nil)
  (when fei-sedentary-reminder--showing
    (setq fei-sedentary-reminder--showing nil)
    (fei-sedentary-reminder--record 'failed)
    (fei-sedentary-reminder--hide)))

(defun fei-sedentary-reminder-show ()
  "显示久坐提醒。GUI 下会先把 Emacs 带到最前面。"
  (interactive)
  (setq fei-sedentary-reminder--showing t)
  (when (timerp fei-sedentary-reminder--pending-timer)
    (cancel-timer fei-sedentary-reminder--pending-timer))
  (setq fei-sedentary-reminder--pending-timer
        (run-with-timer fei-sedentary-reminder-timeout nil
                        #'fei-sedentary-reminder--on-timeout))
  (when (display-graphic-p)
    (fei-sedentary-reminder--bring-emacs-to-front))
  (if (and (display-graphic-p) (require 'posframe nil t))
      (fei-sedentary-reminder--show-posframe)
    (fei-sedentary-reminder--show-tui)))

;;;;;;;;;;;;;;;; 久坐提醒：定时器 ;;;;;;;;;;;;;;;;

(defvar fei-sedentary-reminder--timer nil
  "久坐提醒定时器。")

(defun fei-sedentary-reminder--restart-timer ()
  "从当前时刻起重新计时 `fei-sedentary-reminder-interval`。"
  (when (timerp fei-sedentary-reminder--timer)
    (cancel-timer fei-sedentary-reminder--timer))
  (setq fei-sedentary-reminder--timer
        (run-with-timer fei-sedentary-reminder-interval
                        fei-sedentary-reminder-interval
                        #'fei-sedentary-reminder-show)))

(defun fei-sedentary-reminder-start ()
  "启动久坐提醒定时器。"
  (interactive)
  (fei-sedentary-reminder--restart-timer))

(defun fei-sedentary-reminder-stop ()
  "停止久坐提醒定时器。"
  (interactive)
  (when (timerp fei-sedentary-reminder--timer)
    (cancel-timer fei-sedentary-reminder--timer)
    (setq fei-sedentary-reminder--timer nil)))

;;;;;;;;;;;;;;;; 久坐提醒：查看记录 ;;;;;;;;;;;;;;;;

(defun fei-sedentary-reminder-report ()
  "显示久坐提醒的记录（时间 + 遵守/未遵守）。"
  (interactive)
  (let ((buf (get-buffer-create "*Fei Sedentary Reminder*")))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "久坐提醒记录 —— %s\n\n" (fei-sedentary-reminder--counts-text)))
        (dolist (rec fei-sedentary-reminder--records)
          (insert (format "%s  %s\n" (car rec)
                          (if (eq (cdr rec) 'obeyed) "遵守" "未遵守")))))
      (special-mode))
    (display-buffer buf)))

;;; 加载即读取记录（不再自动启动独立定时器，改由 fei-timer 的到点驱动弹窗）
(fei-sedentary-reminder--load)


;;; ════════════════════════════════════════════════════════════════
;;; 第三部分：mode-line 阶段计时器（fei-timer）
;;; ════════════════════════════════════════════════════════════════
;;
;; 通用的「阶段计时器」：一个 profile 由若干阶段串成，mode-line 上显示
;; 「当前阶段 + 时间」；可点击按钮或命令切到下一阶段。
;;
;; 内置 profile：
;;   stand-sit  坐下（30 分钟，到点提醒该站起来） → 站起（正计时） → 循环
;;   pomodoro   专注 25 分钟 → 休息 5 分钟 → 循环（到点自动切换）
;;
;; 命令：
;;   M-x fei-timer-start    启动（选 profile / 起始阶段）
;;   M-x fei-timer-next     切到下一阶段（记录当前阶段时长）
;;   M-x fei-timer-switch   切到指定名字的阶段
;;   M-x fei-timer-stop     停止（记录当前阶段时长）
;;   M-x fei-timer-report   查看每天各阶段的累计时长
;;   M-x fei-timer-toggle   启动 / 停止（mode-line 上的 [开始计时]/[停止] 按钮）
;;   M-x fei-timer-set-duration  设置当前阶段时长（也可在 mode-line 上右键时间）
;;   M-x fei-timer-status   查看历史数据（tabulated-list：按天 / 按阶段 / 概览，v 切视图）
;;
;; 到点提醒：message（`fei-timer-remind-message'，轻量）和弹窗
;;（`fei-timer-remind-popup'，加强版，复用久坐提醒那套弹窗）不互斥，可分别开关；
;; stage 里也可用 `:popup nil' 单独关闭该阶段弹窗。

(defgroup fei-timer nil
  "mode-line 阶段计时器（番茄钟 / 站坐计时等）。"
  :group 'convenience)

(defcustom fei-timer-profiles
  '(("stand-sit"
     (:name "坐下" :duration 1800 :on-complete remind)
     (:name "站起" :duration nil))
    ("pomodoro"
     (:name "专注" :duration 1500 :on-complete switch)
     (:name "休息" :duration 300 :on-complete switch)))
  "阶段计时器的 profile 列表。
每个 profile 是 (NAME STAGE...)，每个 STAGE 是 plist：
  :name        阶段名（唯一）
  :duration    目标时长（秒）；nil 表示不限时，只正计时
  :on-complete 到点行为：`switch' 自动切下一阶段，`remind' 只提醒
  :next        下一阶段名；省略则按列表顺序循环
  :next-label  弹窗「遵守」按钮的文字（省略则用下一阶段的名字）
  :popup       可选，nil 则本阶段到点只发 message、不弹窗
  :remind-title / :remind-message  可选，到点弹窗的标题/正文"
  :type '(repeat sexp)
  :group 'fei-timer)

(defcustom fei-timer-record-file
  (expand-file-name "fei-timer-record.eld" user-emacs-directory)
  "阶段计时器记录的存储文件。"
  :type 'file
  :group 'fei-timer)

(defcustom fei-timer-default-profile "stand-sit"
  "点击 mode-line 上的 [开始计时] 时默认启动的 profile。"
  :type 'string
  :group 'fei-timer)

(defcustom fei-timer-remind-message t
  "阶段到点（:on-complete 为 remind）时是否发一条 message（轻量提醒）。
与 `fei-timer-remind-popup' 不互斥，可以同时开或只开其中一个。"
  :type 'boolean
  :group 'fei-timer)

(defcustom fei-timer-remind-popup t
  "阶段到点（:on-complete 为 remind）时是否额外弹窗提醒。
弹窗是 message 之外的「加强版」提醒，二者不互斥。
也可在 stage 的 plist 里用 `:popup nil' 单独关掉该阶段的弹窗。"
  :type 'boolean
  :group 'fei-timer)

(defvar fei-timer--state nil
  "当前状态 plist：(:profile NAME :stage INDEX :start FLOAT :completed BOOL)。")

(defvar fei-timer--last-profile nil
  "上一次启动的 profile 名（`fei-timer-toggle' 复用它直接启动）。")

(defvar fei-timer--records nil
  "按天累计时长：((DATE (STAGE-NAME . SECONDS) ...) ...)。")

(defvar fei-timer--tick-timer nil
  "每秒刷新 mode-line / 检查到点的定时器。")

(defvar fei-timer-mode-line-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-1] #'fei-timer-next)
    (define-key map [mode-line down-mouse-1] #'ignore)
    map)
  "mode-line 上「切换到下一阶段」按钮的 keymap。")

(defvar fei-timer-mode-line-toggle-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-1] #'fei-timer-toggle)
    (define-key map [mode-line down-mouse-1] #'ignore)
    map)
  "mode-line 上「开始 / 停止计时」按钮的 keymap。")

(defvar fei-timer-mode-line-time-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mode-line mouse-3] #'fei-timer-set-duration)
    (define-key map [mode-line down-mouse-3] #'ignore)
    map)
  "mode-line 上「时间」的 keymap（右键设置时长）。")

;;;;;;;;;;;;;;;; fei-timer：内部工具 ;;;;;;;;;;;;;;;;

(defun fei-timer--profile (name)
  "按名字取 profile。"
  (cdr (assoc name fei-timer-profiles)))

(defun fei-timer--stage-index (profile stage-name)
  "STAGE-NAME 在 PROFILE 中的下标，没有则 nil。"
  (let ((i 0) found)
    (while (and profile (not found))
      (when (equal (plist-get (car profile) :name) stage-name)
        (setq found i))
      (setq profile (cdr profile) i (1+ i)))
    found))

(defun fei-timer--current-stage ()
  "当前阶段 plist。"
  (when fei-timer--state
    (nth (plist-get fei-timer--state :stage)
         (fei-timer--profile (plist-get fei-timer--state :profile)))))

(defun fei-timer--next-index (profile idx)
  "PROFILE 中 IDX 的下一阶段下标（按 :next 或顺序循环）。"
  (let* ((stage (nth idx profile))
         (next-name (plist-get stage :next)))
    (if next-name
        (or (fei-timer--stage-index profile next-name) 0)
      (% (1+ idx) (length profile)))))

(defun fei-timer--parse-duration (str)
  "把用户输入解析成秒数。
\"30\" → 30 分钟；\"30:00\" → 30 分 0 秒；\"1:30:00\" → 1 小时 30 分。
空串或 nil 返回 nil（表示不限时）。"
  (when (and (stringp str) (not (string-empty-p (string-trim str))))
    (let* ((trimmed (string-trim str))
           (parts (mapcar #'string-to-number (split-string trimmed ":"))))
      (pcase (length parts)
        (1 (* 60 (car parts)))
        (2 (+ (* 60 (nth 0 parts)) (nth 1 parts)))
        (3 (+ (* 3600 (nth 0 parts)) (* 60 (nth 1 parts)) (nth 2 parts)))
        (_ (user-error "无法解析时长: %s" str))))))

(defun fei-timer--read-duration ()
  "读入新的时长字符串（默认填当前时长）。"
  (let* ((stage (fei-timer--current-stage))
         (dur (and stage (plist-get stage :duration)))
         (init (and dur (fei-timer--format-seconds dur))))
    (read-string (format "%s 时长（如 30 或 30:00，空=不限时）: "
                         (and stage (plist-get stage :name)))
                 init)))

(defun fei-timer--format-seconds (secs)
  "把秒数格式化成 MM:SS / H:MM:SS。"
  (let* ((s (max 0 (round secs)))
         (h (/ s 3600))
         (m (/ (% s 3600) 60))
         (ss (% s 60)))
    (if (> h 0)
        (format "%d:%02d:%02d" h m ss)
      (format "%02d:%02d" m ss))))

;;;;;;;;;;;;;;;; fei-timer：记录 ;;;;;;;;;;;;;;;;

(defun fei-timer--load ()
  "读取 `fei-timer-record-file'。"
  (when (file-readable-p fei-timer-record-file)
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents fei-timer-record-file)
          (let ((data (read (current-buffer))))
            (when (listp data)
              (setq fei-timer--records data))))
      (error nil))))

(defun fei-timer--save ()
  "保存阶段计时器记录。"
  (let ((dir (file-name-directory fei-timer-record-file)))
    (when (and dir (not (file-directory-p dir)))
      (make-directory dir t)))
  (with-temp-file fei-timer-record-file
    (prin1 fei-timer--records (current-buffer))))

(defun fei-timer--record (stage-name seconds)
  "把 STAGE-NAME 的 SECONDS 记到今天。"
  (when (and stage-name (> seconds 0))
    (let* ((date (format-time-string "%F"))
           (day (assoc date fei-timer--records))
           (cell (and day (assoc stage-name (cdr day))))
           (secs (round seconds)))
      (cond
       (cell (setcdr cell (+ (cdr cell) secs)))
       (day  (setcdr day (cons (cons stage-name secs) (cdr day))))
       (t    (push (cons date (list (cons stage-name secs))) fei-timer--records)))
      (fei-timer--save))))

;;;;;;;;;;;;;;;; fei-timer：状态流转 ;;;;;;;;;;;;;;;;

(defun fei-timer--goto (idx)
  "切到当前 profile 的第 IDX 个阶段，并记录当前阶段已过时间。"
  (when fei-timer--state
    (let* ((name (plist-get fei-timer--state :profile))
           (profile (fei-timer--profile name))
           (cur-idx (plist-get fei-timer--state :stage))
           (stage (nth cur-idx profile))
           (elapsed (- (float-time) (plist-get fei-timer--state :start))))
      (when (and stage (> elapsed 0))
        (fei-timer--record (plist-get stage :name) elapsed))
      (setq fei-timer--state
            (list :profile name :stage idx :start (float-time) :completed nil))
      (fei-timer--ensure-tick)
      (force-mode-line-update)
      (message "阶段计时器 → %s" (plist-get (nth idx profile) :name)))))

(defun fei-timer-start (profile-name &optional stage-name)
  "启动阶段计时器。PROFILE-NAME 为 `fei-timer-profiles' 中的名字。"
  (interactive
   (let* ((name (completing-read "计时器 profile: "
                                 (mapcar #'car fei-timer-profiles)))
          (profile (fei-timer--profile name))
          (stage (completing-read "起始阶段: "
                                  (mapcar (lambda (st) (plist-get st :name))
                                          profile))))
     (list name stage)))
  (let ((profile (fei-timer--profile profile-name)))
    (unless profile
      (user-error "没有这个 profile: %s" profile-name))
    (let ((idx (if stage-name (fei-timer--stage-index profile stage-name) 0)))
      (unless idx (user-error "profile 里没有阶段: %s" stage-name))
      (setq fei-timer--last-profile profile-name)
      (setq fei-timer--state
            (list :profile profile-name :stage idx
                  :start (float-time) :completed nil))
      (fei-timer--ensure-tick)
      (force-mode-line-update)
      (message "阶段计时器开始：%s / %s" profile-name
               (plist-get (nth idx profile) :name)))))

(defun fei-timer-next ()
  "切到下一阶段（记录当前阶段已过时间）。"
  (interactive)
  (when fei-timer--state
    (let* ((profile (fei-timer--profile (plist-get fei-timer--state :profile)))
           (idx (plist-get fei-timer--state :stage)))
      (fei-timer--goto (fei-timer--next-index profile idx)))))

(defun fei-timer-switch (stage-name)
  "切到指定名字的阶段。"
  (interactive
   (list (completing-read
          "阶段: "
          (and fei-timer--state
               (mapcar (lambda (st) (plist-get st :name))
                       (fei-timer--profile (plist-get fei-timer--state :profile)))))))
  (when fei-timer--state
    (let* ((profile (fei-timer--profile (plist-get fei-timer--state :profile)))
           (idx (fei-timer--stage-index profile stage-name)))
      (if idx
          (fei-timer--goto idx)
        (user-error "没有阶段: %s" stage-name)))))

(defun fei-timer-stop ()
  "停止阶段计时器（记录当前阶段已过时间）。"
  (interactive)
  (when fei-timer--state
    (let* ((profile (fei-timer--profile (plist-get fei-timer--state :profile)))
           (stage (nth (plist-get fei-timer--state :stage) profile))
           (elapsed (- (float-time) (plist-get fei-timer--state :start))))
      (when (and stage (> elapsed 0))
        (fei-timer--record (plist-get stage :name) elapsed)))
    (setq fei-timer--state nil)
    (fei-timer--stop-tick)
    (force-mode-line-update)
    (message "阶段计时器已停止")))

(defun fei-timer-set-duration (seconds)
  "设置当前阶段的时长 SECONDS（nil 表示不限时），并从头开始计时。
交互式可用 \"30\"（分钟）或 \"30:00\"（分:秒）之类输入。"
  (interactive (list (fei-timer--parse-duration (fei-timer--read-duration))))
  (unless (and fei-timer--state (fei-timer--current-stage))
    (user-error "阶段计时器未启动"))
  (let* ((stage (fei-timer--current-stage))
         (stage-name (plist-get stage :name))
         (elapsed (max 0 (- (float-time) (plist-get fei-timer--state :start)))))
    ;; 把刚过去的时间记到今天的统计里
    (when (> elapsed 0)
      (fei-timer--record stage-name elapsed))
    ;; 改 profile 里这个阶段的 :duration（原地改）
    (plist-put stage :duration seconds)
    ;; 给了时长但阶段没有 :on-complete 时，默认到点提醒（弹窗）
    (when (and seconds (null (plist-get stage :on-complete)))
      (plist-put stage :on-complete 'remind))
    ;; 从头开始计时
    (setq fei-timer--state
          (plist-put fei-timer--state :start (float-time)))
    (setq fei-timer--state
          (plist-put fei-timer--state :completed nil))
    (fei-timer--ensure-tick)
    (force-mode-line-update)
    (message "已把「%s」时长设为 %s" stage-name
             (if seconds (fei-timer--format-seconds seconds) "不限时"))))

(defun fei-timer-toggle ()
  "启动 / 停止阶段计时器。
未启动时用上次用过的 profile（没有则 `fei-timer-default-profile'）从头启动。"
  (interactive)
  (if fei-timer--state
      (fei-timer-stop)
    (fei-timer-start (or fei-timer--last-profile fei-timer-default-profile))))

;;;;;;;;;;;;;;;; fei-timer：每秒 tick 与到点 ;;;;;;;;;;;;;;;;

(defun fei-timer--ensure-tick ()
  "确保每秒 tick 定时器在跑。"
  (unless (timerp fei-timer--tick-timer)
    (setq fei-timer--tick-timer
          (run-with-timer 1 1 #'fei-timer--tick))))

(defun fei-timer--stop-tick ()
  "停掉每秒 tick 定时器。"
  (when (timerp fei-timer--tick-timer)
    (cancel-timer fei-timer--tick-timer)
    (setq fei-timer--tick-timer nil)))

(defun fei-timer--tick ()
  "每秒执行：检查到点 + 刷新 mode-line。"
  (when fei-timer--state
    (fei-timer--check-complete)
    (force-mode-line-update)))

(defun fei-timer--check-complete ()
  "检查当前阶段是否到目标时长，到了就执行 :on-complete。"
  (when (and fei-timer--state (not (plist-get fei-timer--state :completed)))
    (let* ((stage (fei-timer--current-stage))
           (dur (and stage (plist-get stage :duration))))
      (when (and dur (>= (- (float-time) (plist-get fei-timer--state :start)) dur))
        (setq fei-timer--state (plist-put fei-timer--state :completed t))
        (pcase (plist-get stage :on-complete)
          ('switch (fei-timer-next))
          ('remind (fei-timer--remind stage))
          (_ nil))))))

(defun fei-timer--remind (stage)
  "阶段 STAGE 到点的提醒：message（轻量）和可选弹窗，二者不互斥。"
  (when fei-timer-remind-message
    (message "⏰ %s 到时间了%s"
             (plist-get stage :name)
             (let ((nl (plist-get stage :next-label)))
               (if nl (format "（%s）" nl) "")))
    (ding))
  (when (if (plist-member stage :popup)
            (plist-get stage :popup)
          fei-timer-remind-popup)
    (fei-timer--show-reminder-popup)))

(defun fei-timer--show-reminder-popup ()
  "用久坐提醒那套弹窗（posframe / TUI）来显示阶段到点提醒。"
  (when fei-timer--state
    (let* ((stage (fei-timer--current-stage))
           (profile (fei-timer--profile (plist-get fei-timer--state :profile)))
           (idx (plist-get fei-timer--state :stage))
           (next (nth (fei-timer--next-index profile idx) profile)))
      (let ((fei-sedentary-reminder-title
             (or (plist-get stage :remind-title)
                 (format "%s 到时间了" (plist-get stage :name))))
            (fei-sedentary-reminder-message
             (or (plist-get stage :remind-message)
                 (and next (format "该切换到「%s」了" (plist-get next :name)))
                 "到时间了"))
            (fei-sedentary-reminder--obey-label
             (or (plist-get stage :next-label)
                 (and next (plist-get next :name))
                 "好的"))
            (fei-sedentary-reminder--fail-label "稍后"))
        (fei-sedentary-reminder-show)))))

;;;;;;;;;;;;;;;; fei-timer：mode-line 显示 ;;;;;;;;;;;;;;;;

(defun fei-timer--toggle-button ()
  "mode-line 上的「开始 / 停止」按钮。"
  (if fei-timer--state
      (propertize "[停止]"
                  'keymap fei-timer-mode-line-toggle-map
                  'mouse-face 'mode-line-highlight
                  'help-echo "mouse-1: 停止阶段计时器")
    (propertize "[开始计时]"
                'keymap fei-timer-mode-line-toggle-map
                'mouse-face 'mode-line-highlight
                'help-echo "mouse-1: 启动阶段计时器")))

(defun fei-timer-mode-line-string ()
  "mode-line 显示字符串。
计时器没启动时只显示一个 [开始计时] 按钮。"
  (if (and fei-timer--state (fei-timer--current-stage))
      (let* ((stage (fei-timer--current-stage))
             (profile (fei-timer--profile (plist-get fei-timer--state :profile)))
             (idx (plist-get fei-timer--state :stage))
             (dur (plist-get stage :duration))
             (elapsed (max 0 (- (float-time) (plist-get fei-timer--state :start))))
             (time-str
              (if dur
                  (let ((remain (- dur elapsed)))
                    (if (>= remain 0)
                        (fei-timer--format-seconds remain)
                      (concat "+" (fei-timer--format-seconds (- remain)))))
                (fei-timer--format-seconds elapsed)))
             (next-stage (nth (fei-timer--next-index profile idx) profile)))
        (concat
         (propertize (format "[%s]" (plist-get stage :name))
                     'keymap fei-timer-mode-line-map
                     'mouse-face 'mode-line-highlight
                     'help-echo (format "mouse-1: 切换到「%s」"
                                        (and next-stage (plist-get next-stage :name))))
         " "
         (propertize time-str
                     'face 'mode-line-emphasis
                     'keymap fei-timer-mode-line-time-map
                     'mouse-face 'mode-line-highlight
                     'help-echo "mouse-3: 设置当前阶段时长")
         " "
         (fei-timer--toggle-button)))
    (concat " " (fei-timer--toggle-button))))

(unless (member '(:eval (fei-timer-mode-line-string)) global-mode-string)
  (setq global-mode-string
        (append global-mode-string '((:eval (fei-timer-mode-line-string))))))

;;;;;;;;;;;;;;;; fei-timer：查看记录 ;;;;;;;;;;;;;;;;

(defun fei-timer-report ()
  "显示每天各阶段的累计时长。"
  (interactive)
  (let ((buf (get-buffer-create "*Fei Timer*")))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "阶段计时器记录\n\n")
        (if (null fei-timer--records)
            (insert "（暂无记录）\n")
          (dolist (day (sort (copy-sequence fei-timer--records)
                             (lambda (a b) (string> (car a) (car b)))))
            (insert (format "%s\n" (car day)))
            (dolist (cell (cdr day))
              (insert (format "  %-10s %s\n" (car cell)
                              (fei-timer--format-seconds (cdr cell)))))))
        (goto-char (point-min)))
      (special-mode))
    (display-buffer buf)))

(defun fei-timer--duration-to-seconds (str)
  "把 `fei-timer--format-seconds' 的输出解析回秒数；\"-\" 或无效返回 -1。"
  (if (and (stringp str) (string-match-p "\\`[0-9:]+\\'" str))
      (let ((parts (mapcar #'string-to-number (split-string str ":"))))
        (pcase (length parts)
          (1 (car parts))
          (2 (+ (* 60 (nth 0 parts)) (nth 1 parts)))
          (3 (+ (* 3600 (nth 0 parts)) (* 60 (nth 1 parts)) (nth 2 parts)))
          (_ -1)))
    -1))

(defun fei-timer--duration-sorter (column)
  "返回按第 COLUMN 列时长升序比较的函数。"
  (lambda (a b)
    (< (fei-timer--duration-to-seconds (aref (cadr a) column))
       (fei-timer--duration-to-seconds (aref (cadr b) column)))))

(defun fei-timer--number-sorter (column)
  "返回按第 COLUMN 列数值升序比较的函数。"
  (lambda (a b)
    (< (string-to-number (aref (cadr a) column))
       (string-to-number (aref (cadr b) column)))))

(defun fei-timer--all-stage-names ()
  "所有记录里出现过的阶段名（去重）。"
  (let (names)
    (dolist (day fei-timer--records)
      (dolist (cell (cdr day))
        (unless (member (car cell) names)
          (push (car cell) names))))
    (nreverse names)))

(defun fei-timer--day-total (day)
  "DAY 记录的总秒数。"
  (let ((sum 0))
    (dolist (cell (cdr day) sum)
      (setq sum (+ sum (cdr cell))))))

(defun fei-timer--stage-total (stage-name)
  "STAGE-NAME 的 (总秒数 有记录的天数)。"
  (let ((total 0) (days 0))
    (dolist (day fei-timer--records)
      (let ((cell (assoc stage-name (cdr day))))
        (when (and cell (> (cdr cell) 0))
          (setq total (+ total (cdr cell)))
          (setq days (1+ days)))))
    (list total days)))

(defun fei-timer--grand-total ()
  "所有记录的总秒数。"
  (let ((sum 0))
    (dolist (day fei-timer--records sum)
      (setq sum (+ sum (fei-timer--day-total day))))))

;;;;;;;;;;;;;;;; fei-timer：status 界面（tabulated-list，风格同 emacs-usage-status） ;;;;;;;;;;;;;;;;

(defvar fei-timer-status-buffer-name "*Fei Timer Status*"
  "fei-timer-status 的 buffer 名。")

(defvar-local fei-timer--status-view 'days
  "当前视图，`days'、`stages' 或 `overview'。")

(defvar fei-timer--status-overview-format
  (vector
   (list "指标" 24 t)
   (list "值" 60 t))
  "「概览」视图的 `tabulated-list-format'。")

(defvar fei-timer--status-stages-format
  (vector
   (list "阶段" 16 t)
   (list "总计" 12 (fei-timer--duration-sorter 1) :right-align t)
   (list "天数" 8 (fei-timer--number-sorter 2) :right-align t)
   (list "日均" 12 (fei-timer--duration-sorter 3) :right-align t)
   (list "今日" 12 (fei-timer--duration-sorter 4) :right-align t))
  "「按阶段」视图的 `tabulated-list-format'。")

(defun fei-timer--status-days-format (stage-names)
  "生成「按天」视图的 `tabulated-list-format'（列随阶段名动态变化）。"
  (let ((cols (list (list "Date" 12 t)))
        (i 1))
    (dolist (name stage-names)
      (push (list name 12 (fei-timer--duration-sorter i) :right-align t) cols)
      (setq i (1+ i)))
    (push (list "Total" 12 (fei-timer--duration-sorter i) :right-align t) cols)
    (vconcat (nreverse cols))))

(defun fei-timer--status-day-entries (stage-names)
  "「按天」视图的 `tabulated-list-entries'。"
  (let (entries)
    (dolist (day fei-timer--records)
      (let ((cells (list (car day))))
        (dolist (name stage-names)
          (let ((cell (assoc name (cdr day))))
            (push (if cell (fei-timer--format-seconds (cdr cell)) "-")
                  cells)))
        (push (fei-timer--format-seconds (fei-timer--day-total day)) cells)
        (push (list (car day) (vconcat (nreverse cells))) entries)))
    entries))

(defun fei-timer--status-stage-entries ()
  "「按阶段」视图的 `tabulated-list-entries'。"
  (let ((today-rec (assoc (format-time-string "%F") fei-timer--records))
        entries)
    (dolist (name (fei-timer--all-stage-names))
      (let* ((st (fei-timer--stage-total name))
             (total (nth 0 st))
             (n (nth 1 st))
             (tcell (and today-rec (assoc name (cdr today-rec)))))
        (push (list name
                    (vector name
                            (fei-timer--format-seconds total)
                            (number-to-string n)
                            (if (> n 0)
                                (fei-timer--format-seconds (/ total n))
                              "-")
                            (if tcell
                                (fei-timer--format-seconds (cdr tcell))
                              "-")))
              entries)))
    entries))

(defun fei-timer--status-overview-entries ()
  "「概览」视图的 `tabulated-list-entries'。"
  (let* ((today (format-time-string "%F"))
         (today-rec (assoc today fei-timer--records))
         (grand (fei-timer--grand-total))
         (all-days (length fei-timer--records))
         (stage (and fei-timer--state (fei-timer--current-stage)))
         (dur (and stage (plist-get stage :duration)))
         (elapsed (and fei-timer--state
                       (max 0 (- (float-time) (plist-get fei-timer--state :start)))))
         (remain (and dur elapsed (- dur elapsed)))
         (row (lambda (label value)
                (list label (vector label value)))))
    (list
     (funcall row "当前状态"
              (if stage
                  (format "%s / %s"
                          (plist-get fei-timer--state :profile)
                          (plist-get stage :name))
                "未启动"))
     (funcall row "当前阶段已过"
              (if elapsed (fei-timer--format-seconds elapsed) "-"))
     (funcall row "当前阶段目标"
              (cond (dur (fei-timer--format-seconds dur))
                    (stage "不限时")
                    (t "-")))
     (funcall row "当前阶段剩余"
              (if remain
                  (if (>= remain 0)
                      (fei-timer--format-seconds remain)
                    (concat "+" (fei-timer--format-seconds (- remain))))
                "-"))
     (funcall row (format "今日统计 (%s)" today)
              (if today-rec
                  (fei-timer--format-seconds (fei-timer--day-total today-rec))
                "-"))
     (funcall row "累计总计" (fei-timer--format-seconds grand))
     (funcall row "记录天数" (number-to-string all-days))
     (funcall row "日均总计"
              (if (> all-days 0)
                  (fei-timer--format-seconds (/ grand all-days))
                "-"))
     (funcall row "数据文件" (abbreviate-file-name fei-timer-record-file)))))

(defun fei-timer--status-summary-string ()
  "返回 status buffer 模式行上的摘要字符串。"
  (let* ((today-rec (assoc (format-time-string "%F") fei-timer--records))
         (today-total (if today-rec (fei-timer--day-total today-rec) 0)))
    (format " 今日 %s | 累计 %s | %d 天"
            (fei-timer--format-seconds today-total)
            (fei-timer--format-seconds (fei-timer--grand-total))
            (length fei-timer--records))))

(defun fei-timer--status-render ()
  "根据当前视图刷新 `*Fei Timer Status*'。"
  (let* ((stage-names (fei-timer--all-stage-names))
         (inhibit-read-only t))
    (pcase fei-timer--status-view
      ('stages
       (setq tabulated-list-format fei-timer--status-stages-format)
       (setq tabulated-list-sort-key '("总计" . t))
       (setq tabulated-list-entries (fei-timer--status-stage-entries)))
      ('overview
       (setq tabulated-list-format fei-timer--status-overview-format)
       (setq tabulated-list-sort-key nil)
       (setq tabulated-list-entries (fei-timer--status-overview-entries)))
      (_
       (setq fei-timer--status-view 'days)
       (setq tabulated-list-format
             (fei-timer--status-days-format stage-names))
       (setq tabulated-list-sort-key '("Date" . t))
       (setq tabulated-list-entries
             (fei-timer--status-day-entries stage-names))))
    (tabulated-list-init-header)
    (tabulated-list-print t)
    (when (null tabulated-list-entries)
      (goto-char (point-max))
      (insert (propertize
               "暂无统计记录。启动计时器并完成阶段后会自动记录。\n"
               'face 'shadow))))
  (setq mode-line-process
        (propertize (fei-timer--status-summary-string)
                    'face 'mode-line-emphasis))
  nil)

(defun fei-timer--status-revert (&rest _)
  "`tabulated-list-revert-hook' 的实现。"
  (fei-timer--status-render))

(defun fei-timer-status-toggle-view ()
  "在按天、按阶段、概览三个视图之间循环切换。"
  (interactive)
  (setq fei-timer--status-view
        (pcase fei-timer--status-view
          ('days 'stages)
          ('stages 'overview)
          (_ 'days)))
  (fei-timer--status-render))

(defvar fei-timer-status-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map tabulated-list-mode-map)
    (define-key map (kbd "v") #'fei-timer-status-toggle-view)
    map)
  "`fei-timer-status-mode' 的按键映射。")

(define-derived-mode fei-timer-status-mode tabulated-list-mode "FeiTimer"
  "查看阶段计时器的历史数据。

\\{fei-timer-status-mode-map}"
  (setq tabulated-list-padding 2)
  (add-hook 'tabulated-list-revert-hook #'fei-timer--status-revert nil t))

(defun fei-timer-status ()
  "显示阶段计时器的历史数据统计（按天 / 按阶段 / 概览）。"
  (interactive)
  (let ((buffer (get-buffer-create fei-timer-status-buffer-name)))
    (with-current-buffer buffer
      (unless (derived-mode-p 'fei-timer-status-mode)
        (fei-timer-status-mode))
      (fei-timer--status-render))
    (pop-to-buffer buffer)))

;;; 加载即读取记录
(fei-timer--load)

(provide 'fei-reminder)
;;; fei-reminder.el ends here
