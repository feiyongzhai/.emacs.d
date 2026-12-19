;;; fei-mdispatch.el --- 通用 minibuffer 命令分派 -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; `fei/mdispatch' 提供一个通用的 minibuffer 命令入口：
;; 在 minibuffer 里输入「键 + 空格」来执行对应的命令。
;;
;; 默认映射：
;;   b + 空格  ->  switch-to-buffer （切换 buffer）
;;   f + 空格  ->  find-file         （打开文件）
;;
;; 通过 `fei/mdispatch-commands' 自定义，例如：
;;   (push '("g" . counsel-rg) fei/mdispatch-commands)
;;
;; 入口默认绑定在 M-s SPC。

;;; Code:

(defvar fei/mdispatch-commands
  '(("b" . switch-to-buffer)
    ("f" . find-file))
  "Alist mapping a key string to the command it runs in `fei/mdispatch'.")

(defun fei/mdispatch--keymap ()
  "Keymap used while reading the dispatch key in `fei/mdispatch'.
Sets SPC to exit the minibuffer so the key is immediately acted on."
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map minibuffer-local-map)
    (define-key map (kbd "SPC") #'exit-minibuffer)
    map))

(defun fei/mdispatch--prompt ()
  "Prompt string for `fei/mdispatch'."
  (format "命令 [%s]: " (mapconcat #'car fei/mdispatch-commands " ")))

(defun fei/mdispatch ()
  "Read a key followed by SPC and run the matching command.
The mapping is `fei/mdispatch-commands' (an alist of (KEY . COMMAND))."
  (interactive)
  (require 'subr-x)
  (let* ((input (read-from-minibuffer (fei/mdispatch--prompt) nil (fei/mdispatch--keymap)))
         (key (string-trim input))
         (cmd (cdr (assoc key fei/mdispatch-commands))))
    (if cmd
        (call-interactively cmd)
      (user-error "未定义的命令: %s" input))))

(global-set-key (kbd "M-s SPC") #'fei/mdispatch)

(provide 'fei-mdispatch)
;;; fei-mdispatch.el ends here
