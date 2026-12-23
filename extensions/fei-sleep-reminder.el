;;; fei-sleep-reminder.el --- 深夜睡觉提醒弹窗 -*- lexical-binding: t; -*-

;;; Commentary:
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

;;; Code:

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
  "已加载的失信计数 plist：(:active-break N :ignore-break M)。")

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
  "记录一次失信事件。KIND 为符号 `active'（主动取消）或 `ignore'（忽略）。"
  (let* ((counts (fei-sleep-reminder-counts))
         (key (if (eq kind 'active) :active-break :ignore-break))
         (n (1+ (or (plist-get counts key) 0))))
    (setq fei-sleep-reminder--counts (plist-put counts key n))
    (fei-sleep-reminder--save-counts)
    (message "已记录一次「%s」（累计 %d 次）"
             (if (eq kind 'active) "主动失信" "对自己失信") n)))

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

;;; 加载即启动
(fei-sleep-reminder-start)

(provide 'fei-sleep-reminder)
;;; fei-sleep-reminder.el ends here
