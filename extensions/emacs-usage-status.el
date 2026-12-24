;;; emacs-usage-status.el --- 统计文件打开次数与 Emacs 使用情况  -*- lexical-binding: t; -*-

;; Author: z00856612
;; Version: 0.2.0
;; Package-Requires: ((emacs "27.1"))
;; Keywords: convenience, files

;;; Commentary:

;; 本插件记录两类数据：
;;
;; 1. `emacs-usage-status-root'（默认为 `user-emacs-directory'，即
;;    ~/.emacs.d/）下文件被打开的频次，按天聚合；
;; 2. Emacs 自身的启动次数、累计使用时间（退出时间 - 启动时间），
;;    以及最早一次启动时间和最晚一次退出时间。
;;
;; 多实例：每次启动/退出都会重新读取磁盘数据并合并；使用时间按实例累加。
;; 文件打开次数先记为增量，保存时再与磁盘上的最新数据合并。
;;
;; 统计数据保存在 `emacs-usage-status-file'（默认为
;; ~/.emacs.d/emacs-usage-status.eld）。
;; 若从旧包 file-usage-stats 升级，会自动读取旧数据文件
;; ~/.emacs.d/file-usage-stats.eld 中的文件打开次数。
;;
;; 使用方式：
;;
;;   (require 'emacs-usage-status)
;;   M-x emacs-usage-status-show
;;
;; 统计界面为 `tabulated-list-mode'：
;;   v     在“按文件”“按天”“概览”三个视图之间循环切换
;;   RET   查看当前条目的明细（文件的历史每日次数 / 某天的文件次数）
;;   g     重新读取并刷新
;;   S     按当前列排序（tabulated-list 自带）
;;
;; 在明细缓冲区中：
;;   o     打开对应的真实文件（仅文件明细）
;;   g     刷新明细
;;   q     关闭

;;; Code:

(defgroup emacs-usage-status nil
  "统计 .emacs.d 下文件打开次数与 Emacs 使用情况。"
  :group 'convenience
  :prefix "emacs-usage-status-")

(defcustom emacs-usage-status-root
  (file-name-as-directory (expand-file-name user-emacs-directory))
  "需要统计文件打开次数的根目录。"
  :type 'directory)

(defcustom emacs-usage-status-file
  (expand-file-name "emacs-usage-status.eld" user-emacs-directory)
  "统计数据持久化文件。"
  :type 'file)

(defcustom emacs-usage-status-legacy-file
  (expand-file-name "file-usage-stats.eld" user-emacs-directory)
  "旧包 file-usage-stats 的数据文件，用于升级时迁移文件打开次数。"
  :type 'file)

(defcustom emacs-usage-status-save-delay 5
  "记录后延迟多少秒写入磁盘（空闲时执行）。"
  :type 'integer)

(defvar emacs-usage-status--data nil
  "统计数据 plist：(:version 2 :files FILE-DATA :emacs EMACS-DATA)。")

(defvar emacs-usage-status--loaded nil
  "非 nil 表示 `emacs-usage-status--data' 已读取。")

(defvar emacs-usage-status--file-delta nil
  "尚未写入磁盘的文件打开增量：((\"日期\" . ((\"路径\" . 次数) ...)) ...)。")

(defvar emacs-usage-status--save-timer nil
  "待执行的延迟保存定时器。")

(defvar emacs-usage-status--root-cache nil
  "缓存 (ORIGINAL-ROOT . TRUENAME-ROOT)。")

(defvar emacs-usage-status--session-start (float-time)
  "本次 Emacs 实例的启动时间（epoch 秒）。")

(defvar emacs-usage-status--session-recorded nil
  "非 nil 表示本次启动已写入统计。")

(defvar emacs-usage-status--session-ended nil
  "非 nil 表示本次退出已写入统计。")

;;; 通用工具

(defun emacs-usage-status--today ()
  "返回今天的日期字符串。"
  (format-time-string "%Y-%m-%d"))

(defun emacs-usage-status--root-truename ()
  "返回统计根目录的真实路径（带结尾分隔符）。"
  (let ((root (file-name-as-directory (expand-file-name emacs-usage-status-root))))
    (unless (and emacs-usage-status--root-cache
                 (string= (car emacs-usage-status--root-cache) root))
      (setq emacs-usage-status--root-cache
            (cons root (file-name-as-directory (file-truename root)))))
    (cdr emacs-usage-status--root-cache)))

(defun emacs-usage-status--min-time (a b)
  "返回 A、B 中较早的时间，忽略 nil。"
  (cond ((null a) b)
        ((null b) a)
        ((< a b) a)
        (t b)))

(defun emacs-usage-status--max-time (a b)
  "返回 A、B 中较晚的时间，忽略 nil。"
  (cond ((null a) b)
        ((null b) a)
        ((> a b) a)
        (t b)))

(defun emacs-usage-status--format-time (timestamp)
  "把 epoch 秒 TIMESTAMP 格式化为本地时间字符串。"
  (if (numberp timestamp)
      (format-time-string "%Y-%m-%d %H:%M:%S" (seconds-to-time timestamp))
    "-"))

(defun emacs-usage-status--format-duration (seconds)
  "把 SECONDS 格式化为“X 天 X 小时 X 分 X 秒”。"
  (let* ((s (max 0 (round (or seconds 0))))
         (days (/ s 86400))
         (hours (/ (% s 86400) 3600))
         (minutes (/ (% s 3600) 60))
         (secs (% s 60))
         parts)
    (when (> days 0)
      (push (format "%d 天" days) parts))
    (when (or (> hours 0) parts)
      (push (format "%d 小时" hours) parts))
    (when (or (> minutes 0) parts)
      (push (format "%d 分" minutes) parts))
    (push (format "%d 秒" secs) parts)
    (mapconcat #'identity (nreverse parts) " ")))

(defun emacs-usage-status--bump-daily (alist date n)
  "在 ALIST 中把 DATE 对应的计数增加 N，返回新的 alist。"
  (let ((cell (assoc date alist)))
    (if cell
        (setcdr cell (+ (cdr cell) n))
      (push (cons date n) alist)))
  alist)

(defun emacs-usage-status--alist-get (key alist &optional default)
  "用字符串相等比较从 ALIST 中取 KEY 的值。"
  (let ((cell (assoc key alist)))
    (if cell (cdr cell) default)))

;;; 数据读写

(defun emacs-usage-status--empty-data ()
  "返回空的统计数据。"
  (list :version 2 :files nil :emacs nil))

(defun emacs-usage-status--normalize (obj)
  "把从磁盘读到的 OBJ 规范化为新格式 plist。"
  (cond
   ;; 新格式：(emacs-usage-status :version 2 :files ... :emacs ...)
   ((and (listp obj) (eq (car obj) 'emacs-usage-status))
    (let ((plist (cdr obj)))
      (list :version 2
            :files (let ((files (plist-get plist :files)))
                     (if (listp files) files nil))
            :emacs (let ((emacs (plist-get plist :emacs)))
                     (if (listp emacs) emacs nil)))))
   ;; 旧包格式：(file-usage-stats :version 1 :data ...)
   ((and (listp obj) (eq (car obj) 'file-usage-stats))
    (let ((files (plist-get (cdr obj) :data)))
      (list :version 2
            :files (if (listp files) files nil)
            :emacs nil)))
   ;; 直接是文件统计 alist
   ((listp obj)
    (list :version 2 :files obj :emacs nil))
   (t
    (emacs-usage-status--empty-data))))

(defun emacs-usage-status--read-one (file)
  "读取单个数据文件 FILE，失败时返回 nil。"
  (when (and file (file-exists-p file))
    (condition-case err
        (with-temp-buffer
          (insert-file-contents file)
          (goto-char (point-min))
          (read (current-buffer)))
      (error
       (message "emacs-usage-status: 读取 %s 失败: %s" file err)
       nil))))

(defun emacs-usage-status--read-raw ()
  "读取当前统计数据文件；新文件不存在时尝试旧包数据文件。"
  (cond
   ((file-exists-p emacs-usage-status-file)
    (let ((obj (emacs-usage-status--read-one emacs-usage-status-file)))
      (if obj
          (emacs-usage-status--normalize obj)
        (emacs-usage-status--empty-data))))
   ((file-exists-p emacs-usage-status-legacy-file)
    (let ((obj (emacs-usage-status--read-one emacs-usage-status-legacy-file)))
      (if obj
          (emacs-usage-status--normalize obj)
        (emacs-usage-status--empty-data))))
   (t
    (emacs-usage-status--empty-data))))

(defun emacs-usage-status--sorted-files (files)
  "返回用于写入的、按日期和次数排序的文件统计副本。"
  (mapcar
   (lambda (day)
     (cons (car day)
           (sort (copy-sequence (cdr day))
                 (lambda (a b) (> (cdr a) (cdr b))))))
   (sort (copy-sequence files)
         (lambda (a b) (string> (car a) (car b))))))

(defun emacs-usage-status--write-raw (data)
  "把 DATA 原子地写入 `emacs-usage-status-file'。
先写临时文件再改名，避免其它实例读到写了一半的数据。"
  (let* ((dir (file-name-directory emacs-usage-status-file))
         (temp nil))
    (when (and dir (not (file-directory-p dir)))
      (make-directory dir t))
    (setq temp (make-temp-file (expand-file-name ".emacs-usage-status-" dir)))
    (unwind-protect
        (progn
          (with-temp-file temp
            (let ((print-length nil)
                  (print-level nil)
                  (print-circle t))
              (prin1 (list 'emacs-usage-status
                           :version 2
                           :files (emacs-usage-status--sorted-files
                                   (plist-get data :files))
                           :emacs (plist-get data :emacs))
                     (current-buffer))))
          (rename-file temp emacs-usage-status-file t)
          (setq temp nil))
      (when (and temp (file-exists-p temp))
        (ignore-errors (delete-file temp))))))

;;; 多实例安全

(defun emacs-usage-status--lock-directory ()
  "返回锁目录路径。"
  (concat emacs-usage-status-file ".lock"))

(defun emacs-usage-status--with-lock (function)
  "用目录锁串行执行 FUNCTION，尽量降低多实例同时写的冲突。"
  (let ((lock (emacs-usage-status--lock-directory))
        (tries 0)
        got)
    ;; 清理长时间未释放的残留锁
    (let ((attrs (file-attributes lock)))
      (when (and attrs
                 (> (float-time
                     (time-subtract (current-time)
                                    (file-attribute-modification-time attrs)))
                    30))
        (ignore-errors (delete-directory lock))))
    (while (and (not got) (< tries 40))
      (condition-case nil
          (progn
            (make-directory lock)
            (setq got t))
        (error
         (sleep-for 0.05)
         (setq tries (1+ tries)))))
    (unwind-protect
        (funcall function)
      (when got
        (ignore-errors (delete-directory lock))))))

(defun emacs-usage-status--update-data (function)
  "加锁读取磁盘最新数据，交给 FUNCTION 修改，写回并更新缓存。"
  (emacs-usage-status--with-lock
   (lambda ()
     (let* ((data (emacs-usage-status--read-raw))
            (new-data (funcall function data)))
       (emacs-usage-status--write-raw new-data)
       (setq emacs-usage-status--data new-data)
       (setq emacs-usage-status--loaded t)
       new-data))))

(defun emacs-usage-status--merge-delta (data delta)
  "把文件打开增量 DELTA 合并进 DATA，返回新的 DATA。"
  (let ((files (plist-get data :files)))
    (dolist (day delta)
      (let* ((date (car day))
             (target (assoc date files)))
        (unless target
          (setq target (cons date nil))
          (push target files))
        (dolist (cell (cdr day))
          (let ((file-cell (assoc (car cell) (cdr target))))
            (if file-cell
                (setcdr file-cell (+ (cdr file-cell) (cdr cell)))
              (setcdr target
                      (cons (cons (car cell) (cdr cell)) (cdr target))))))))
    (plist-put data :files files)))

(defun emacs-usage-status--flush-file-delta ()
  "把待写入的文件打开增量合并到磁盘数据中。"
  (when emacs-usage-status--file-delta
    (let ((delta emacs-usage-status--file-delta))
      (emacs-usage-status--update-data
       (lambda (data)
         (emacs-usage-status--merge-delta data delta)))
      (setq emacs-usage-status--file-delta nil))))

;;; 启动与退出统计

(defun emacs-usage-status--record-startup ()
  "记录本次 Emacs 启动。"
  (unless emacs-usage-status--session-recorded
    (setq emacs-usage-status--session-recorded t)
    (condition-case err
        (emacs-usage-status--update-data
         (lambda (data)
           (let* ((start emacs-usage-status--session-start)
                  (today (emacs-usage-status--today))
                  (emacs (or (plist-get data :emacs) nil))
                  (count (1+ (or (plist-get emacs :startup-count) 0)))
                  (daily (emacs-usage-status--bump-daily
                          (plist-get emacs :startup-daily) today 1))
                  (earliest (emacs-usage-status--min-time
                             (plist-get emacs :earliest-start) start)))
             (setq emacs (plist-put emacs :startup-count count))
             (setq emacs (plist-put emacs :startup-daily daily))
             (setq emacs (plist-put emacs :earliest-start earliest))
             (plist-put data :emacs emacs))))
      (error
       (message "emacs-usage-status: 记录启动失败: %s" err)))))

(defun emacs-usage-status--record-exit ()
  "记录本次 Emacs 退出及使用时长。"
  (unless emacs-usage-status--session-ended
    (setq emacs-usage-status--session-ended t)
    (let ((now (float-time))
          (elapsed (max 0 (- (float-time) emacs-usage-status--session-start))))
      (condition-case err
          (progn
            (emacs-usage-status--flush-file-delta)
            (emacs-usage-status--update-data
             (lambda (data)
               (let* ((emacs (or (plist-get data :emacs) nil))
                      (total (+ (or (plist-get emacs :usage-seconds) 0)
                                elapsed))
                      (latest (emacs-usage-status--max-time
                               (plist-get emacs :latest-exit) now)))
                 (setq emacs (plist-put emacs :usage-seconds total))
                 (setq emacs (plist-put emacs :latest-exit latest))
                 (plist-put data :emacs emacs)))))
        (error
         (message "emacs-usage-status: 记录退出失败: %s" err))))))

;;; 文件打开统计

(defun emacs-usage-status--inside-root-p (file)
  "判断 FILE 是否位于 `emacs-usage-status-root' 之内。"
  (let* ((root (emacs-usage-status--root-truename))
         (case-fold-search (file-name-case-insensitive-p root)))
    (string-prefix-p root file case-fold-search)))

(defun emacs-usage-status--add-delta (date file n)
  "把 DATE 下 FILE 的打开次数增量 N 记入待保存增量。"
  (let ((day (assoc date emacs-usage-status--file-delta)))
    (unless day
      (setq day (cons date nil))
      (push day emacs-usage-status--file-delta))
    (let ((cell (assoc file (cdr day))))
      (if cell
          (setcdr cell (+ (cdr cell) n))
        (setcdr day (cons (cons file n) (cdr day)))))))

(defun emacs-usage-status--increment (relative)
  "把 RELATIVE 文件今天的打开次数加一。"
  (let* ((date (emacs-usage-status--today))
         (files (plist-get emacs-usage-status--data :files))
         (day (assoc date files)))
    (unless day
      (setq day (cons date nil))
      (push day files))
    (let ((cell (assoc relative (cdr day))))
      (if cell
          (setcdr cell (1+ (cdr cell)))
        (setcdr day (cons (cons relative 1) (cdr day)))))
    (plist-put emacs-usage-status--data :files files)
    (emacs-usage-status--add-delta date relative 1)
    (emacs-usage-status--schedule-save)))

(defun emacs-usage-status--record ()
  "记录当前缓冲区对应的文件被打开一次。"
  (when (and buffer-file-name
             (not (file-remote-p buffer-file-name)))
    (let ((file (file-truename buffer-file-name)))
      (when (and (not (file-directory-p file))
                 (emacs-usage-status--inside-root-p file)
                 (not (string= file
                               (file-truename
                                (expand-file-name
                                 emacs-usage-status-file))))
                 (not (string= file
                               (file-truename
                                (expand-file-name
                                 emacs-usage-status-legacy-file)))))
        (emacs-usage-status--ensure-loaded)
        (emacs-usage-status--increment
         (file-relative-name file (emacs-usage-status--root-truename)))))))

(defun emacs-usage-status--after-find-file-noselect (buffer)
  "`find-file-noselect' 的 :filter-return 建议，记录 BUFFER 对应的文件。"
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (emacs-usage-status--record)))
  buffer)

;;; 保存

(defun emacs-usage-status--schedule-save ()
  "安排一次延迟保存。"
  (unless (timerp emacs-usage-status--save-timer)
    (setq emacs-usage-status--save-timer
          (run-with-idle-timer emacs-usage-status-save-delay
                               nil #'emacs-usage-status-save))))

(defun emacs-usage-status-save ()
  "立即把待写入的文件打开数据合并并写入磁盘。"
  (interactive)
  (when (timerp emacs-usage-status--save-timer)
    (cancel-timer emacs-usage-status--save-timer))
  (setq emacs-usage-status--save-timer nil)
  (when emacs-usage-status--loaded
    (condition-case err
        (emacs-usage-status--flush-file-delta)
      (error
       (message "emacs-usage-status: 保存失败: %s" err))))
  nil)

(defun emacs-usage-status--ensure-loaded ()
  "确保数据已读取。"
  (unless emacs-usage-status--loaded
    (setq emacs-usage-status--data (emacs-usage-status--read-raw))
    (setq emacs-usage-status--loaded t)))

(defun emacs-usage-status--refresh ()
  "从磁盘重新读取数据，并叠加尚未保存的文件打开增量。"
  (setq emacs-usage-status--data
        (let ((data (emacs-usage-status--read-raw)))
          (if emacs-usage-status--file-delta
              (emacs-usage-status--merge-delta
               data emacs-usage-status--file-delta)
            data)))
  (setq emacs-usage-status--loaded t))

;;; 汇总

(defun emacs-usage-status--threshold (days)
  "返回 DAYS 天前（含今天）的日期字符串。"
  (format-time-string "%Y-%m-%d"
                      (time-subtract (current-time) (days-to-time (1- days)))))

(defun emacs-usage-status--summarize ()
  "计算文件打开情况汇总，返回 plist。
包含 :total、:today、:files、:totals、:today-map、:week-map、:last-map。"
  (let ((total 0)
        (today-count 0)
        (today (emacs-usage-status--today))
        (threshold (emacs-usage-status--threshold 7))
        (files (make-hash-table :test #'equal))
        (totals (make-hash-table :test #'equal))
        (today-map (make-hash-table :test #'equal))
        (week-map (make-hash-table :test #'equal))
        (last-map (make-hash-table :test #'equal)))
    (dolist (day (plist-get emacs-usage-status--data :files))
      (let ((date (car day)))
        (dolist (cell (cdr day))
          (let ((file (car cell))
                (n (cdr cell)))
            (puthash file t files)
            (setq total (+ total n))
            (puthash file (+ n (gethash file totals 0)) totals)
            (when (string= date today)
              (setq today-count (+ today-count n))
              (puthash file (+ n (gethash file today-map 0)) today-map))
            (when (not (string< date threshold))
              (puthash file (+ n (gethash file week-map 0)) week-map))
            (unless (and (gethash file last-map)
                         (string< date (gethash file last-map)))
              (puthash file date last-map))))))
    (list :total total
          :today today-count
          :files (hash-table-count files)
          :totals totals
          :today-map today-map
          :week-map week-map
          :last-map last-map)))

(defun emacs-usage-status--file-entries ()
  "构造按文件视图的 `tabulated-list-entries'。"
  (let* ((summary (emacs-usage-status--summarize))
         (totals (plist-get summary :totals))
         (today-map (plist-get summary :today-map))
         (week-map (plist-get summary :week-map))
         (last-map (plist-get summary :last-map))
         (entries nil))
    (maphash
     (lambda (file n)
       (push (list file
                   (vector file
                           (number-to-string n)
                           (number-to-string (gethash file today-map 0))
                           (number-to-string (gethash file week-map 0))
                           (or (gethash file last-map) "-")))
             entries))
     totals)
    entries))

(defun emacs-usage-status--day-entries ()
  "构造按天视图的 `tabulated-list-entries'。"
  (let (entries)
    (dolist (day (plist-get emacs-usage-status--data :files))
      (let ((date (car day))
            (opens 0)
            (files 0)
            (top-file "-")
            (top-count 0))
        (dolist (cell (cdr day))
          (setq files (1+ files))
          (setq opens (+ opens (cdr cell)))
          (when (> (cdr cell) top-count)
            (setq top-count (cdr cell))
            (setq top-file (format "%s (%d)" (car cell) (cdr cell)))))
        (push (list date
                    (vector date
                            (number-to-string opens)
                            (number-to-string files)
                            top-file))
              entries)))
    entries))

(defun emacs-usage-status--overview-entries ()
  "构造概览视图的 `tabulated-list-entries'。"
  (let* ((summary (emacs-usage-status--summarize))
         (emacs (or (plist-get emacs-usage-status--data :emacs) nil))
         (today (emacs-usage-status--today))
         (startups (or (plist-get emacs :startup-count) 0))
         (usage (or (plist-get emacs :usage-seconds) 0))
         (today-startups (emacs-usage-status--alist-get
                          today (plist-get emacs :startup-daily) 0)))
    (list
     (list "Emacs 启动次数"
           (vector "Emacs 启动次数" (number-to-string startups)))
     (list "Emacs 累计使用时间"
           (vector "Emacs 累计使用时间"
                   (emacs-usage-status--format-duration usage)))
     (list "最早启动时间"
           (vector "最早启动时间"
                   (emacs-usage-status--format-time
                    (plist-get emacs :earliest-start))))
     (list "最晚退出时间"
           (vector "最晚退出时间"
                   (emacs-usage-status--format-time
                    (plist-get emacs :latest-exit))))
     (list "今日启动次数"
           (vector "今日启动次数" (number-to-string today-startups)))
     (list "今日文件打开次数"
           (vector "今日文件打开次数"
                   (number-to-string (plist-get summary :today))))
     (list "累计文件打开次数"
           (vector "累计文件打开次数"
                   (number-to-string (plist-get summary :total))))
     (list "涉及文件数"
           (vector "涉及文件数"
                   (number-to-string (plist-get summary :files))))
     (list "本次会话启动时间"
           (vector "本次会话启动时间"
                   (emacs-usage-status--format-time
                    emacs-usage-status--session-start)))
     (list "本次会话已运行"
           (vector "本次会话已运行"
                   (emacs-usage-status--format-duration
                    (- (float-time) emacs-usage-status--session-start))))
     (list "统计范围"
           (vector "统计范围"
                   (abbreviate-file-name emacs-usage-status-root)))
     (list "数据文件"
           (vector "数据文件"
                   (abbreviate-file-name emacs-usage-status-file))))))

(defun emacs-usage-status--summary-string ()
  "返回用于模式行的摘要字符串。"
  (let* ((summary (emacs-usage-status--summarize))
         (emacs (or (plist-get emacs-usage-status--data :emacs) nil))
         (startups (or (plist-get emacs :startup-count) 0))
         (usage (or (plist-get emacs :usage-seconds) 0)))
    (format " 启动 %d 次 | 使用 %s | 今日打开 %d 次"
            startups
            (emacs-usage-status--format-duration usage)
            (plist-get summary :today))))

;;; 统计界面

(defun emacs-usage-status--number-sorter (column)
  "返回按第 COLUMN 列数值升序排列的比较函数。
列值以字符串保存（tabulated-list 只接受字符串或按钮描述），
排序时再转换为数字，避免字典序把 10 排在 9 前面。"
  (lambda (a b)
    (< (string-to-number (aref (cadr a) column))
       (string-to-number (aref (cadr b) column)))))

(defvar emacs-usage-status--files-format
  (vector
   (list "File" 55 t)
   (list "Total" 8 (emacs-usage-status--number-sorter 1) :right-align t)
   (list "Today" 8 (emacs-usage-status--number-sorter 2) :right-align t)
   (list "7 Days" 8 (emacs-usage-status--number-sorter 3) :right-align t)
   (list "Last Opened" 12 t)))

(defvar emacs-usage-status--days-format
  (vector
   (list "Date" 12 t)
   (list "Opens" 8 (emacs-usage-status--number-sorter 1) :right-align t)
   (list "Files" 8 (emacs-usage-status--number-sorter 2) :right-align t)
   (list "Top File" 55 t)))

(defvar emacs-usage-status--overview-format
  (vector
   (list "指标" 24 t)
   (list "值" 60 t)))

(defvar-local emacs-usage-status--view 'files
  "当前视图，`files'、`days' 或 `overview'。")

(defun emacs-usage-status--render ()
  "根据当前视图刷新统计缓冲区。"
  (emacs-usage-status--refresh)
  (let ((inhibit-read-only t))
    (pcase emacs-usage-status--view
      ('days
       (setq tabulated-list-format emacs-usage-status--days-format)
       (setq tabulated-list-sort-key '("Date" . t))
       (setq tabulated-list-entries (emacs-usage-status--day-entries)))
      ('overview
       (setq tabulated-list-format emacs-usage-status--overview-format)
       (setq tabulated-list-sort-key nil)
       (setq tabulated-list-entries (emacs-usage-status--overview-entries)))
      (_
       (setq emacs-usage-status--view 'files)
       (setq tabulated-list-format emacs-usage-status--files-format)
       (setq tabulated-list-sort-key '("Total" . t))
       (setq tabulated-list-entries (emacs-usage-status--file-entries))))
    (tabulated-list-init-header)
    (tabulated-list-print t)
    (when (null tabulated-list-entries)
      (goto-char (point-max))
      (insert (propertize
               "暂无统计数据。打开 .emacs.d 下的文件后会自动记录。\n"
               'face 'shadow))))
  (setq mode-line-process
        (propertize (emacs-usage-status--summary-string)
                    'face 'mode-line-emphasis))
  nil)

(defun emacs-usage-status--revert (&rest _)
  "`tabulated-list-revert-hook' 的实现。"
  (emacs-usage-status--render))

(defun emacs-usage-status-toggle-view ()
  "在按文件、按天、概览三个视图之间循环切换。"
  (interactive)
  (setq emacs-usage-status--view
        (pcase emacs-usage-status--view
          ('files 'days)
          ('days 'overview)
          (_ 'files)))
  (emacs-usage-status--render))

(defvar emacs-usage-status-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map tabulated-list-mode-map)
    (define-key map (kbd "v") #'emacs-usage-status-toggle-view)
    (define-key map (kbd "RET") #'emacs-usage-status-show-detail)
    map)
  "`emacs-usage-status-mode' 的按键映射。")

(define-derived-mode emacs-usage-status-mode tabulated-list-mode "EmacsUsage"
  "查看 .emacs.d 下文件打开次数与 Emacs 使用情况统计。

\\{emacs-usage-status-mode-map}"
  (setq tabulated-list-padding 2)
  (add-hook 'tabulated-list-revert-hook #'emacs-usage-status--revert nil t))

;;; 明细界面

(defvar-local emacs-usage-status--detail-file nil
  "明细缓冲区对应的文件（相对路径），按天明细时为 nil。")

(defvar-local emacs-usage-status--detail-day nil
  "明细缓冲区对应的日期，文件明细时为 nil。")

(defun emacs-usage-status--bar (n max)
  "返回长度为 N/MAX 比例的条形字符串。"
  (make-string (if (> max 0)
                   (max 1 (round (* 30.0 (/ (float n) max))))
                 0)
               ?█))

(defun emacs-usage-status--insert-file-detail ()
  "在当前位置插入文件明细。"
  (let* ((file emacs-usage-status--detail-file)
         (total 0)
         (days nil)
         (max 0))
    (dolist (day (plist-get emacs-usage-status--data :files))
      (let ((cell (assoc file (cdr day))))
        (when cell
          (setq total (+ total (cdr cell)))
          (setq max (max max (cdr cell)))
          (push (cons (car day) (cdr cell)) days))))
    (insert (propertize (format "文件: %s\n" file) 'face 'bold))
    (insert (format "总计: %d 次\n" total))
    (insert (format "记录天数: %d 天\n\n" (length days)))
    (if (null days)
        (insert "暂无记录。\n")
      (insert (propertize (format "%-12s %6s  %s\n" "日期" "次数" "分布")
                          'face 'bold))
      (dolist (day (sort days (lambda (a b) (string> (car a) (car b)))))
        (insert (format "%-12s %6d  %s\n"
                        (car day) (cdr day)
                        (emacs-usage-status--bar (cdr day) max)))))))

(defun emacs-usage-status--insert-day-detail ()
  "在当前位置插入某一天的明细。"
  (let* ((date emacs-usage-status--detail-day)
         (day (assoc date (plist-get emacs-usage-status--data :files)))
         (cells (sort (copy-sequence (cdr day))
                      (lambda (a b) (> (cdr a) (cdr b)))))
         (opens 0)
         (max 0))
    (dolist (cell cells)
      (setq opens (+ opens (cdr cell)))
      (setq max (max max (cdr cell))))
    (insert (propertize (format "日期: %s\n" date) 'face 'bold))
    (insert (format "总打开次数: %d 次\n" opens))
    (insert (format "涉及文件: %d 个\n\n" (length cells)))
    (if (null cells)
        (insert "暂无记录。\n")
      (insert (propertize (format "%-55s %6s  %s\n" "文件" "次数" "分布")
                          'face 'bold))
      (dolist (cell cells)
        (insert (format "%-55s %6d  %s\n"
                        (car cell) (cdr cell)
                        (emacs-usage-status--bar (cdr cell) max)))))))

(defun emacs-usage-status--render-detail ()
  "刷新当前明细缓冲区。"
  (let ((inhibit-read-only t))
    (erase-buffer)
    (cond
     (emacs-usage-status--detail-file
      (emacs-usage-status--insert-file-detail))
     (emacs-usage-status--detail-day
      (emacs-usage-status--insert-day-detail))
     (t
      (insert "没有可显示的明细。\n")))
    (goto-char (point-min))))

(defun emacs-usage-status-detail-refresh ()
  "刷新明细缓冲区。"
  (interactive)
  (emacs-usage-status--refresh)
  (emacs-usage-status--render-detail))

(defun emacs-usage-status-detail-open ()
  "打开当前明细对应的真实文件。"
  (interactive)
  (unless emacs-usage-status--detail-file
    (user-error "当前不是文件明细"))
  (find-file (expand-file-name emacs-usage-status--detail-file
                               (emacs-usage-status--root-truename))))

(defvar emacs-usage-status-detail-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map special-mode-map)
    (define-key map (kbd "g") #'emacs-usage-status-detail-refresh)
    (define-key map (kbd "o") #'emacs-usage-status-detail-open)
    map)
  "`emacs-usage-status-detail-mode' 的按键映射。")

(define-derived-mode emacs-usage-status-detail-mode special-mode "EmacsUsage-Detail"
  "查看文件打开次数统计的明细。

\\{emacs-usage-status-detail-mode-map}")

(defun emacs-usage-status--open-detail (buffer-name file day)
  "打开名为 BUFFER-NAME 的明细缓冲区，展示 FILE 或 DAY。"
  (let ((buffer (get-buffer-create buffer-name)))
    (with-current-buffer buffer
      (emacs-usage-status-detail-mode)
      (setq emacs-usage-status--detail-file file)
      (setq emacs-usage-status--detail-day day)
      (emacs-usage-status--render-detail))
    (display-buffer buffer)))

(defun emacs-usage-status-show-file-detail (file)
  "显示 FILE 的每日打开次数明细。"
  (interactive
   (list (or (and (derived-mode-p 'emacs-usage-status-mode)
                  (eq emacs-usage-status--view 'files)
                  (tabulated-list-get-id))
             (user-error "请把光标放在某个文件条目上"))))
  (emacs-usage-status--open-detail
   (format "*Emacs Usage: %s*" file)
   file nil))

(defun emacs-usage-status-show-day-detail (date)
  "显示 DATE 这一天各文件的打开次数明细。"
  (interactive
   (list (or (and (derived-mode-p 'emacs-usage-status-mode)
                  (eq emacs-usage-status--view 'days)
                  (tabulated-list-get-id))
             (user-error "请把光标放在某个日期条目上"))))
  (emacs-usage-status--open-detail
   (format "*Emacs Usage: %s*" date)
   nil date))

(defun emacs-usage-status-show-detail ()
  "查看当前统计条目的明细。"
  (interactive)
  (pcase emacs-usage-status--view
    ('days (call-interactively #'emacs-usage-status-show-day-detail))
    ('overview (user-error "概览视图没有明细"))
    (_ (call-interactively #'emacs-usage-status-show-file-detail))))

;;;###autoload
(defun emacs-usage-status-show ()
  "显示 .emacs.d 下文件打开次数与 Emacs 使用情况统计。"
  (interactive)
  (emacs-usage-status--ensure-loaded)
  (let ((buffer (get-buffer-create "*Emacs Usage*")))
    (with-current-buffer buffer
      (unless (derived-mode-p 'emacs-usage-status-mode)
        (emacs-usage-status-mode))
      (setq emacs-usage-status--view 'files)
      (emacs-usage-status--render))
    (pop-to-buffer buffer)))

;;; 启用

(unless (advice-member-p #'emacs-usage-status--after-find-file-noselect
                         'find-file-noselect)
  (advice-add 'find-file-noselect :filter-return
              #'emacs-usage-status--after-find-file-noselect))

(add-hook 'kill-emacs-hook #'emacs-usage-status--record-exit)
(add-hook 'kill-emacs-hook #'emacs-usage-status-save)

(emacs-usage-status--record-startup)

(provide 'emacs-usage-status)
;;; emacs-usage-status.el ends here
