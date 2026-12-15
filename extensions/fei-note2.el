;; ==================== 配置变量 ====================  -*- lexical-binding: t; -*-
(defvar my-daily-file-directory "~/daily-notes/"
  "存放每日笔记文件的目录。")

(defvar my-daily-file-separator ""
  "话题分隔符，使用Emacs原生的分页符。")

;; ==================== 核心函数 ====================
(defun my-daily-filename ()
  "生成基于当天时间戳的文件名。"
  (expand-file-name
   (format "%s.txt" (format-time-string "%Y-%m-%d"))
   my-daily-file-directory))

(defun my-daily-file-has-content-p (&optional buffer)
  "检查文件是否包含非空白字符。"
  (let ((buf (or buffer (current-buffer))))
    (when (buffer-live-p buf)
      (with-current-buffer buf
        (save-excursion
          (goto-char (point-min))
          (re-search-forward "[^[:space:]\n\r]" nil t))))))

(defun my-open-daily-file ()
  "打开当日文件并跳转到末尾准备输入。"
  (interactive)
  (let ((filename (my-daily-filename)))
    ;; 确保目录存在
    (make-directory my-daily-file-directory t)
    ;; 打开文件
    (find-file filename)
    ;; 总是跳转到文件末尾准备输入
    (goto-char (point-max))
    ;; 如果文件是新建的，插入简单的日期头
    (when (zerop (buffer-size))
      (insert ";; " (format-time-string "%Y-%m-%d") "\n"))
    (message "📝 已打开当日笔记文件: %s" (file-name-nondirectory filename))))

(defun my-new-topic ()
  "开始一个新的话题。插入分隔符并调整显示。"
  (interactive)
  ;; 检查是否是当日笔记文件
  (unless (string-equal (buffer-file-name) (my-daily-filename))
    (error "该命令只能在当日笔记文件中使用"))
  
  ;; 插入分隔符和空行
  (goto-char (point-max))
  (insert "\n" my-daily-file-separator "\n\n")
  
  ;; 调整显示：让历史内容只显示最后两行
  (let ((previous-point (point)))
    ;; 向前移动3行（分隔符+空行+最后一行内容）
    (forward-line -3)
    (recenter-top-bottom 0)  ; 将当前行置于窗口顶部
    (goto-char previous-point))
  
  (message "✨ 新话题已开始，请开始输入..."))

(defun my-handle-daily-file-on-exit ()
  "在Emacs退出时处理当日文件。"
  (let ((filename (my-daily-filename))
        (buffer (find-buffer-visiting (my-daily-filename))))
    (when (and buffer (buffer-live-p buffer))
      (with-current-buffer buffer
        (cond
         ;; 有非空白内容：自动保存
         ((my-daily-file-has-content-p)
          (save-buffer)
          (message "💾 笔记已自动保存: %s" (file-name-nondirectory filename)))
         
         ;; 只有空白字符：不保存，删除文件
         (t
          (set-buffer-modified-p nil)  ; 避免保存提示
          (when (file-exists-p filename)
            (delete-file filename))
          (message "🗑️  空笔记文件已删除")))))))

;; ==================== 快捷键绑定 ====================
(defun my-setup-daily-notes-keys ()
  "设置每日笔记的快捷键。"
  (when (string-equal (buffer-file-name) (my-daily-filename))
    (local-set-key (kbd "C-c C-n") #'my-new-topic)
    (local-set-key (kbd "C-c C-t") #'my-new-topic)))

;; ==================== 钩子设置 ====================
;; 启动时自动打开当日文件
(add-hook 'after-init-hook #'my-open-daily-file)

;; 退出时自动处理文件
(add-hook 'kill-emacs-hook #'my-handle-daily-file-on-exit)

;; 为笔记文件设置专门的快捷键
(add-hook 'find-file-hook #'my-setup-daily-notes-keys)
