;; 以下代码由DeepSeek直接生成，未做修改  -*- lexical-binding: t; -*-
;; 该段代码的产生过程：https://chat.deepseek.com/share/2pe8gf8gicdwirngtn

;; ==================== 配置变量 ====================
(defvar my-daily-file-directory "/Users/zhaiyongfei/Nutstore Files/org/每日碎碎念"
  "存放每日笔记文件的目录。")

(defvar my-daily-file-separator ""
  "话题分隔符。")

(defvar my-daily-file-header-template ""
  "文件头部模板。")

;; ==================== 核心函数 ====================
(defun my-daily-filename ()
  "生成基于当天时间戳的文件名。"
  (expand-file-name
   (format "%s.md" (format-time-string "%Y-%m"))
   my-daily-file-directory))

(defun my-daily-file-p ()
  "判断当前buffer是否是当日笔记文件。"
  (and (buffer-file-name)
       (string-equal (buffer-file-name) (my-daily-filename))))

(defun my-daily-file-has-content-p (&optional buffer)
  "检查文件是否包含非空白字符。"
  (let ((buf (or buffer (current-buffer))))
    (when (buffer-live-p buf)
      (with-current-buffer buf
        (save-excursion
          (goto-char (point-min))
          (re-search-forward "[^[:space:]\n\r;]" nil t))))))

(defun my-open-daily-file ()
  "打开当日文件并跳转到末尾准备输入。"
  (interactive)
  (let ((filename (my-daily-filename)))
    (make-directory my-daily-file-directory t)
    (find-file filename)
    (goto-char (point-max))
    
    ;; 如果是新文件，插入更友好的头部
    (when (zerop (buffer-size))
      (insert (format my-daily-file-header-template (format-time-string "%Y-%m-%d"))))
    
    ;; 设置专门的模式
    (my-daily-notes-mode)
    (message "📝 今日笔记已就绪，使用 M-s M-n 开始新话题")))

(defun my-new-topic ()
  "开始一个新的话题，优化显示效果。"
  (interactive)
  (unless (my-daily-file-p)
    (error "该命令只能在当日笔记文件中使用"))
  
  (let ((previous-point (point)))
    ;; 跳转到文件末尾
    (goto-char (point-max))
    
    ;; 确保前面有足够的空行
    (unless (bolp) (insert "\n"))
    ;; (insert my-daily-file-separator "\n")
    ;; 插入分隔符和时间戳
    (insert "## New topic @ " (format-time-string "%m-%d %H:%M") "\n")

    ;; (unless (looking-back "\n\n" nil)
    ;;   (insert "\n"))

    ;; 优化显示：滚动到合适位置
    (recenter-top-bottom 0)
    (message "✨ 新话题已开始...")))

(defun my-handle-daily-file-before-exit ()
  "在save-buffers-kill-emacs之前处理当日文件。"
  (let ((filename (my-daily-filename))
        (buffer (find-buffer-visiting (my-daily-filename))))
    (when (and buffer (buffer-live-p buffer))
      (with-current-buffer buffer
        (cond
         ;; 有非空白内容：自动保存并标记为未修改
         ((my-daily-file-has-content-p)
          (save-buffer)
          (set-buffer-modified-p nil)  ; 关键：标记为未修改，避免被save-buffers-kill-emacs询问
          (message "💾 今日笔记已自动保存: %s" (file-name-nondirectory filename)))
         
         ;; 只有空白字符：不保存，删除文件
         (t
          (set-buffer-modified-p nil)  ; 关键：标记为未修改
          (when (file-exists-p filename)
            (delete-file filename))
          (kill-buffer buffer)  ; 杀死buffer，避免被处理
          (message "🗑️  空笔记文件已删除")))))))

;; ==================== 关键修改：使用advice在save-buffers-kill-emacs之前处理 ====================
(defadvice save-buffers-kill-emacs (before my-handle-daily-file-first activate)
  "在save-buffers-kill-emacs执行前先处理当日笔记文件。"
  (my-handle-daily-file-before-exit))

;; 同时也保留kill-emacs-hook的处理，以防直接调用kill-emacs
(add-hook 'kill-emacs-hook #'my-handle-daily-file-before-exit)

;; ==================== 专业模式设置 ====================
(define-derived-mode my-daily-notes-mode markdown-mode "每日笔记"
  "专门用于每日笔记编辑的模式。 继承 `markdown-mode'"
  (setq-local line-spacing 2)  ; 增加行间距
  (setq-local scroll-margin 4) ; 滚动边距
  ;; (visual-line-mode 1)         ; 自动换行
  ;; (auto-fill-mode 1)	       ; 自动按照设定最长行进行换行
  (local-set-key (kbd "M-N") #'markdown-outline-next)
  (local-set-key (kbd "M-P") #'markdown-outline-previous)
  (local-set-key (kbd "M-s M-n") #'my-new-topic)
  (local-set-key (kbd "C-c C-t") #'my-new-topic))

;; ==================== 启动设置 ====================
;; (add-hook 'after-init-hook #'my-open-daily-file)
(global-set-key (kbd "s-<return>") 'my-open-daily-file)

(defun create-empty-file (filename)
  "如果文件不存在，则创建空文件。返回创建状态。暂时没有到"
  (interactive "F文件路径: ")
  (unless (file-exists-p filename)
    ;; 确保目录存在
    (let ((dir (file-name-directory filename)))
      (unless (file-exists-p dir)
        (make-directory dir t)))
    ;; 创建空文件
    (write-region "" nil filename))
  (find-file-noselect filename))

;; ==================== eshell配套 ====================
(defun my-eshell-check-command-and-save-note ()
  "Check if command failed and save as note if it starts with Chinese."
  (when (buffer-substring eshell-last-input-start eshell-last-input-end)
    (let ((input (string-trim (buffer-substring eshell-last-input-start eshell-last-input-end)))
	  (note-file (my-daily-filename)))
      ;; Check if command starts with Chinese character and presumably failed
      (when (and (> (length input) 0)
                 (string-match-p "\\cc" (substring input 0 1))
		 ;; 更好的是希望可以判断上一个命令的输出有没有 command not found 字样
                 eshell-last-command-status)
        (condition-case err
            (progn
	      (find-file-noselect note-file)
	      (with-current-buffer (get-buffer (format "%s.txt" (format-time-string "%Y-%m-%d")))
		;; 避免内容有修改没保存导致内容丢失
		(save-buffer)
		(append-to-file (format "[%s] %s\n"
					(format-time-string "%Y-%m-%d %H:%M:%S")
					input)
				nil note-file)
		(revert-buffer t t))
              (message "📝 已将中文命令保存为笔记: %s" input))
          (error
           (message "保存笔记失败: %s" (error-message-string err))))))))

(add-hook 'eshell-post-command-hook 'my-eshell-check-command-and-save-note)
