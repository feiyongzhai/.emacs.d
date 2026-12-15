;; -*- lexical-binding: t; -*-
(defun my-eshell-check-command-and-save-note ()
  "Check if command failed and save as note if it starts with Chinese."
  (when (buffer-substring eshell-last-input-start eshell-last-input-end)
    (let ((input (string-trim (buffer-substring eshell-last-input-start eshell-last-input-end))))
      ;; Check if command starts with Chinese character and presumably failed
      (when (and (> (length input) 0)
                 (string-match-p "\\cc" (substring input 0 1))
		 ;; 更好的是希望可以判断上一个命令的输出有没有 command not found 字样
                 eshell-last-command-status)
        (condition-case err
            (progn
              (append-to-file (format "[%s] %s\n"
                                      (format-time-string "%Y-%m-%d %H:%M:%S")
                                      input)
                              nil "~/eshell_notes.txt")
              (message "📝 已将中文命令保存为笔记: %s" input))
          (error
           (message "保存笔记失败: %s" (error-message-string err))))))))

(add-hook 'eshell-post-command-hook 'my-eshell-check-command-and-save-note)
