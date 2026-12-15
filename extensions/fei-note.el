;; 设计目标：emacs笔记打开就可以写，写完就直接退出。不需要考虑记录的笔记保存到哪里。
;; 目标分解：
;; 1. emacs启动的时候自动打开以当天时间戳命名的文件。文件以天的粒度管理。所有一天的内容全部存到一个文件里
;; 2. 关闭emacs的时候可以自己识别文件是不是空内容，即没有输入或者输入的都是空白字符，如果是，则不保存关闭，如果不是则自动保存退出
;;	+ 放到 kill-emacs-hook 中
;;	+ 需要有一个判断函数：判断函数是否有非空白字符输入。
;; 3. 因为现在笔记是按照天的粒度存储管理的。那么在书写的时候。要保证光标在文本的最后，进来之后就可以直接输入，不要调整光标。
;;	+ 情况一：接着上一次的内容继续输入，直接支持，不需处理。
;;	+ 情况二：开始一个新的话题。需要一个新的 命令/快捷键 快速启用一个新的话题，它需要做两件事：
;;		+ 快速插入一个分隔符，排版上要一眼就可以分开两个内容，复用emacs自身机制插入该字符 
;;		+ 要调整光标和内容的位置，视觉上的设计建议：历史内容只留两行显示。
;;			+ 相关命令1：C-3 C-L
;;			+ 相关命令2: M->
;; 4. 解耦设计。该功能影响的只能是特定的文件名。即 2025-11-3.txt
;;
;; 待施工中……

(defvar fei-today-note nil
  "当天的笔记文件")

(defun fei-note-buffer-has-non-whitespace-p (&optional buffer)
  "判断BUFFER是否包含非空白字符。
如果BUFFER为nil，使用当前buffer。
空白字符包括空格、制表符、换行符等。"
  (with-current-buffer (or buffer (current-buffer))
    (save-excursion
      (goto-char (point-min))
      (re-search-forward "[^[:space:]\n]" nil t))))

(defun fei-note-new-block ()
  "插入一个新的内容块")

(defun fei-note-hook-before-exit ()
  (delete-file (format-time-string
		"/Users/zhaiyongfei/.emacs.d/%Y-%m-%d.md"
		))
  "关闭emacs前要自动做的一些事情")

(defun fei-note-func-after-init ()
  (let ((file (expand-file-name
               (format-time-string
		"/Users/zhaiyongfei/.emacs.d/%Y-%m-%d.md"
		))))
    (unless (file-exists-p file)
      (make-empty-file file 'parents))
    (find-file file))
  "打开emacs后要自动做的一些事情")

(add-hook 'emacs-startup-hook #'fei-note-func-after-init)
(add-hook 'kill-emacs-hook #'fei-note-hook-before-exit)



