;;; fei-file-stats.el --- 按天统计 ~/.emacs.d 下文件的打开次数 -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; 统计 ~/.emacs.d（`fei-file-stats-root'）下每个文件被打开的次数，按天记录。
;;
;; 数据保存到 `fei-file-stats-file'（默认 ~/.emacs.d/fei-file-stats.eld，
;; 已加入 .gitignore）。结构：
;;   (:days (("2026-12-23" ("init.el" . 5) ("early-init.el" . 2)) ...)
;;    :last (("init.el" . "2026-12-23 21:30:05") ...))
;;
;; 通过 advice `find-file-noselect' 计数：每次 find-file / dired 打开等
;; 都会计入（同一 buffer 反复 find-file 也算一次）。
;;
;; 查看统计：M-x fei-file-stats-show
;;   → 用 tabulated-list-mode（类似 ibuffer）显示每个文件：
;;     文件 | 今日 | 总计 | 最近访问
;; mode-line 上也会显示总打开次数（📁N）。
;;
;; 清空统计：M-x fei-file-stats-reset

;;; Code:

(require 'subr-x)
(require 'tabulated-list)

(defgroup fei-file-stats nil
  "按天统计 ~/.emacs.d 文件打开次数。"
  :group 'convenience)

(defface fei-file-stats-bar-face
  '((t :inherit success :weight bold))
  "Face for the bar chart in the detail view."
  :group 'fei-file-stats)

(defcustom fei-file-stats-root (file-name-as-directory (expand-file-name user-emacs-directory))
  "只统计这个目录下的文件。"
  :type 'directory
  :group 'fei-file-stats)

(defcustom fei-file-stats-file (expand-file-name "fei-file-stats.eld" user-emacs-directory)
  "统计数据存储文件。"
  :type 'file
  :group 'fei-file-stats)

(defvar fei-file-stats--days nil
  "按天的统计：alist of (DATE . ((RELATIVE-FILE . COUNT) ...))。")

(defvar fei-file-stats--last nil
  "每个文件最近一次打开的时间：alist of (RELATIVE-FILE . TIME-STRING)。")

(defvar fei-file-stats--total 0
  "全部打开次数。")

;;;;;;;;;;;;;;;; 读写 ;;;;;;;;;;;;;;;;

(defun fei-file-stats--compute-total ()
  "根据 `fei-file-stats--days' 计算总打开次数。"
  (let ((sum 0))
    (dolist (day fei-file-stats--days sum)
      (dolist (cell (cdr day))
        (setq sum (+ sum (cdr cell)))))))

(defun fei-file-stats--load ()
  "从 `fei-file-stats-file' 读取统计数据。"
  (when (file-readable-p fei-file-stats-file)
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents fei-file-stats-file)
          (let ((data (read (current-buffer))))
            (cond
             ;; 新格式：plist (:days ... :last ...)
             ((and (listp data) (keywordp (car data)))
              (setq fei-file-stats--days (plist-get data :days)
                    fei-file-stats--last (plist-get data :last)))
             ;; 旧格式：((DATE . ((FILE . COUNT) ...)) ...)
             ((listp data)
              (setq fei-file-stats--days data
                    fei-file-stats--last nil)))))
      (error nil)))
  (setq fei-file-stats--total (fei-file-stats--compute-total)))

(defun fei-file-stats--save ()
  "把统计数据写到 `fei-file-stats-file'。"
  (let ((dir (file-name-directory fei-file-stats-file)))
    (when (and dir (not (file-directory-p dir)))
      (make-directory dir t)))
  (with-temp-file fei-file-stats-file
    (prin1 (list :days fei-file-stats--days
                 :last fei-file-stats--last)
           (current-buffer))))

;;;;;;;;;;;;;;;; 记录 ;;;;;;;;;;;;;;;;

(defun fei-file-stats--record-file (file)
  "记录 FILE 被打开一次（在 `fei-file-stats-root' 下才记）。"
  (when (and (stringp file) (not (file-directory-p file)))
    (let* ((full (expand-file-name file))
           (root (file-name-as-directory (expand-file-name fei-file-stats-root)))
           (stats-file (expand-file-name fei-file-stats-file)))
      (when (and (string-prefix-p root full)
                 (not (string= full stats-file)))
        (let* ((rel (string-remove-prefix root full))
               (date (format-time-string "%F"))
               (day (assoc date fei-file-stats--days))
               (cell (and day (assoc rel (cdr day))))
               (time (format-time-string "%Y-%m-%d %H:%M:%S")))
          (cond
           (cell (setcdr cell (1+ (cdr cell))))
           (day  (setcdr day (cons (cons rel 1) (cdr day))))
           (t    (push (cons date (list (cons rel 1))) fei-file-stats--days)))
          (let ((lcell (assoc rel fei-file-stats--last)))
            (if lcell
                (setcdr lcell time)
              (push (cons rel time) fei-file-stats--last)))
          (setq fei-file-stats--total (1+ fei-file-stats--total))
          (fei-file-stats--save))))))

(defun fei-file-stats--after-find-file-noselect (filename &rest _)
  "advice for `find-file-noselect': record FILENAME if under root."
  (ignore-errors (fei-file-stats--record-file filename)))

(advice-add 'find-file-noselect :after #'fei-file-stats--after-find-file-noselect)

;;;;;;;;;;;;;;;; 统计数据的计算 ;;;;;;;;;;;;;;;;

(defun fei-file-stats--file-totals ()
  "汇总所有日期，返回 alist of (FILE . TOTAL-COUNT)。"
  (let (acc)
    (dolist (day fei-file-stats--days)
      (dolist (cell (cdr day))
        (let ((e (assoc (car cell) acc)))
          (if e
              (setcdr e (+ (cdr e) (cdr cell)))
            (push (cons (car cell) (cdr cell)) acc)))))
    acc))

(defun fei-file-stats--today-counts ()
  "返回今天每个文件的打开次数 alist of (FILE . COUNT)。"
  (let ((day (assoc (format-time-string "%F") fei-file-stats--days)))
    (copy-sequence (cdr day))))

;;;;;;;;;;;;;;;; tabulated-list 视图 ;;;;;;;;;;;;;;;;

(defun fei-file-stats--sort-numeric (n)
  "Return a tabulated-list sorter comparing column N numerically."
  (lambda (a b)
    (< (string-to-number (aref (cadr a) n))
       (string-to-number (aref (cadr b) n)))))

(defun fei-file-stats--entries ()
  "Build `tabulated-list-entries' from current stats."
  (let ((totals (fei-file-stats--file-totals))
        (today (fei-file-stats--today-counts)))
    (mapcar (lambda (cell)
              (let* ((file (car cell))
                     (total (cdr cell))
                     (today-n (or (cdr (assoc file today)) 0))
                     (last (or (cdr (assoc file fei-file-stats--last)) "-")))
                (list file
                      (vector file
                              (number-to-string today-n)
                              (number-to-string total)
                              last))))
            totals)))

(defun fei-file-stats--refresh ()
  "Recompute `tabulated-list-entries'."
  (setq tabulated-list-entries (fei-file-stats--entries)))

(define-derived-mode fei-file-stats-mode tabulated-list-mode "FeiFileStats"
  "Major mode for 文件打开统计。"
  (setq tabulated-list-format
        (vector (list "文件" 45 t)
                (list "今日" 8 (fei-file-stats--sort-numeric 1))
                (list "总计" 8 (fei-file-stats--sort-numeric 2))
                (list "最近访问" 20 t)))
  (setq tabulated-list-padding 2)
  (setq tabulated-list-sort-key '("总计" . t))
  (tabulated-list-init-header)
  (add-hook 'tabulated-list-revert-hook #'fei-file-stats--refresh nil t))

(define-key fei-file-stats-mode-map (kbd "RET") #'fei-file-stats-show-detail)

;;;;;;;;;;;;;;;; 单个文件的按天详情 ;;;;;;;;;;;;;;;;

(defvar-local fei-file-stats--detail-file nil
  "当前详情 buffer 对应的文件（相对路径）。")

(defun fei-file-stats--detail-entries ()
  "Build entries for the detail view of `fei-file-stats--detail-file'."
  (let ((file fei-file-stats--detail-file))
    (delq nil
          (mapcar (lambda (day)
                    (let ((cell (assoc file (cdr day))))
                      (when cell
                        (let ((n (cdr cell)))
                          (list (car day)
                                (vector (car day)
                                        (number-to-string n)
                                        (propertize (make-string n ?■)
                                                    'face 'fei-file-stats-bar-face)))))))
                  fei-file-stats--days))))

(defun fei-file-stats--detail-refresh ()
  "Recompute `tabulated-list-entries' for the detail view."
  (setq tabulated-list-entries (fei-file-stats--detail-entries)))

(defun fei-file-stats--file-total (file)
  "FILE 的总打开次数。"
  (let ((sum 0))
    (dolist (day fei-file-stats--days sum)
      (let ((cell (assoc file (cdr day))))
        (when cell (setq sum (+ sum (cdr cell))))))))

(define-derived-mode fei-file-stats-detail-mode tabulated-list-mode "FeiFileStatsDetail"
  "Major mode for 单个文件的按天打开次数。"
  (setq tabulated-list-format
        (vector (list "日期" 14 t)
                (list "次数" 8 (fei-file-stats--sort-numeric 1))
                (list "图形" 30 nil)))
  (setq tabulated-list-padding 2)
  (setq tabulated-list-sort-key '("日期" . t))
  (tabulated-list-init-header)
  (add-hook 'tabulated-list-revert-hook #'fei-file-stats--detail-refresh nil t))

(defun fei-file-stats-show-detail ()
  "查看当前行文件的按天打开次数。"
  (interactive)
  (let ((file (tabulated-list-get-id)))
    (unless (stringp file)
      (user-error "当前位置没有文件"))
    (let ((buf (get-buffer-create (format "*Fei File Stats: %s*" file))))
      (with-current-buffer buf
        (fei-file-stats-detail-mode)
        (setq-local fei-file-stats--detail-file file)
        (setq-local mode-line-process
                    (format " 总计 %d 次 · 最近 %s "
                            (fei-file-stats--file-total file)
                            (or (cdr (assoc file fei-file-stats--last)) "-")))
        (fei-file-stats--detail-refresh)
        (tabulated-list-print))
      (pop-to-buffer buf))))

(defun fei-file-stats-show ()
  "用 tabulated-list 样式显示文件打开次数统计。"
  (interactive)
  (let ((buf (get-buffer-create "*Fei File Stats*")))
    (with-current-buffer buf
      (fei-file-stats-mode)
      (fei-file-stats--refresh)
      (tabulated-list-print))
    ;; 用 pop-to-buffer 选中窗口，否则 doom-modeline 视其为非活动窗口，
    ;; 会隐藏 time 等 segment。
    (pop-to-buffer buf)))

;;;;;;;;;;;;;;;; mode-line 总次数 ;;;;;;;;;;;;;;;;

(defun fei-file-stats--today-total ()
  "今天的总打开次数。"
  (let ((day (assoc (format-time-string "%F") fei-file-stats--days))
        (sum 0))
    (when day
      (dolist (cell (cdr day) sum)
        (setq sum (+ sum (cdr cell)))))
    sum))

(defun fei-file-stats--month-total ()
  "本月的总打开次数。"
  (let ((prefix (format-time-string "%Y-%m"))
        (sum 0))
    (dolist (day fei-file-stats--days sum)
      (when (string-prefix-p prefix (car day))
        (dolist (cell (cdr day))
          (setq sum (+ sum (cdr cell))))))))

(defun fei-file-stats--mode-line-string ()
  "Mode line string: 普通 buffer 显示今天总次数；统计 buffer 显示今日+本月。"
  (if (eq major-mode 'fei-file-stats-mode)
      (format " 今日 %d 次 · 本月 %d 次"
              (fei-file-stats--today-total)
              (fei-file-stats--month-total))
    (format " 📁%d" (fei-file-stats--today-total))))

(unless (member '(:eval (fei-file-stats--mode-line-string)) global-mode-string)
  (setq global-mode-string
        (append global-mode-string '((:eval (fei-file-stats--mode-line-string))))))

;;;;;;;;;;;;;;;; 清空 ;;;;;;;;;;;;;;;;

(defun fei-file-stats-reset ()
  "清空统计数据。"
  (interactive)
  (when (yes-or-no-p "清空所有文件打开统计? ")
    (setq fei-file-stats--days nil
          fei-file-stats--last nil
          fei-file-stats--total 0)
    (fei-file-stats--save)
    (message "文件打开统计已清空")))

;;; 加载数据
(fei-file-stats--load)

(global-set-key (kbd "C-c f s") #'fei-file-stats-show)

(provide 'fei-file-stats)
;;; fei-file-stats.el ends here
