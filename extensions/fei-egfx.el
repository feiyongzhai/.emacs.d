;;; fei-egfx.el --- emacs-gfx 相关实验性配置 -*- lexical-binding: t; -*-

;; 实验性质 / 尝鲜 插件（autoload 延迟加载，用到时才加载）

;; 仅登记 load-path，无加载开销
(dolist (dir '("packages/egfx"
               "apps/egfx-browser"
	       "apps/egaf-markdown"
	       "apps/egaf-markdown/lisp"
               "packages/egaf/"
               "apps/egaf-ncm/"
	       "apps/egaf-podcast"
               "apps/egaf-monitor/"
	       "apps/egaf-telegram/"
               "packages/egfx-audio"
               "packages/egfx-wgpu"
               "games/egfx-game"
               "games/egfx-retro"
               "games/egfx-doom"
               "games/egfx-bevy"
               "games/egfx-arcade"))
  (add-to-list 'load-path (expand-file-name dir "/Users/zhaiyongfei/sandbox/repos/emacs-gfx")))

;; 首次调用时才加载对应包（依赖由包内部自行 require）
(autoload 'egfx-browser-open "egfx-browser" nil t)
(autoload 'egfx-arcade "egfx-arcade" nil t)
(autoload 'egaf-ncm "egaf-ncm" nil t)
(autoload 'egaf-podcast "egaf-podcast" nil t)
(autoload 'egaf-monitor "egaf-monitor" nil t)
(autoload 'egaf-markdown-preview-toggle "egaf-markdown" nil t)
(autoload 'egaf-telegram "egaf-telegram" nil t)

;; 自己整的 egaf-markdown
(global-set-key (kbd "M-s M") 'egaf-markdown-preview-toggle)

(with-eval-after-load 'egfx-browser
  (egfx-browser-browse-url-install)
  (setq egfx-browser-chrome-layout 'minimal)

  ;; bugfix: 解决哔哩哔哩直播间网页没有礼物特效和弹幕的问题
  (egfx-browser-userscript-add
   "mediaDevices-polyfill" "*"
   "(function(){try{if(!navigator.mediaDevices){Object.defineProperty(navigator,'mediaDevices',{value:{enumerateDevices:function(){return
 Promise.resolve([]);},getUserMedia:function(){return Promise.reject(new DOMException('NotAllowedError','NotAllowedError'));},getDisplayMedia:function(){return Promise.reject(new
 DOMException('NotAllowedError','NotAllowedError'));}},configurable:true,enumerable:true});}}catch(e){}})();"
   'document-start)

  ;; 恢复 egfx-browser buffer 的 tab-line：上游 5bba9eb 起 egfx-browser-mode
  ;; 会把 buffer-local `tab-line-format' 设为 nil（之后 after-change-major-mode-hook
  ;; 上的 `egfx-browser--disable-modal'（depth 95，buffer-local）还会再设一次），
  ;; 这里在同为 buffer-local 的 after-change-major-mode-hook 上以 depth 100 恢复。
  (defun fei/egfx-browser-restore-tab-line ()
    (when (derived-mode-p 'egfx-browser-mode)
      (setq-local tab-line-format '(:eval (tab-line-format)))))

  (defun fei/egfx-browser-setup-tab-line ()
    (add-hook 'after-change-major-mode-hook
              #'fei/egfx-browser-restore-tab-line 100 t))

  (add-hook 'egfx-browser-mode-hook #'fei/egfx-browser-setup-tab-line)

  )


(global-set-key (kbd "C-c o") 'egfx-browser-open)
(global-set-key (kbd "M-s M-h") 'egfx-browser-open)
(global-set-key (kbd "M-s m") 'egaf-ncm)
(global-set-key (kbd "M-s x") 'egaf-podcast)

;; bs-show: 增加一个只列出 egfx-browser 相关 buffer 的 configuration，
;; 在 bs 选择菜单中按 w 切换。
(with-eval-after-load 'bs
  (defun fei/bs--egfx-browser-buffer-p (buf)
    "Return non-nil if BUF is an egfx-browser buffer."
    (string-match-p "\\`\\*\\(?:Browser\\|egfx-browser\\)" (buffer-name buf)))
  (defun fei/bs--not-egfx-browser-buffer (buf)
    "Return non-nil if BUF is NOT an egfx-browser buffer."
    (not (fei/bs--egfx-browser-buffer-p buf)))
  ;; (NAME must-show-regexp must-show-function dont-show-regexp dont-show-function sort-function)
  (add-to-list 'bs-configurations
               '("egfx-browser" nil nil nil fei/bs--not-egfx-browser-buffer nil))
  (defun fei/bs-egfx-browser-buffers ()
    "在 bs 菜单中切换到只列出 egfx-browser buffer 的 configuration。"
    (interactive)
    (bs-set-configuration "egfx-browser")
    (bs--redisplay t)
    (bs--set-window-height)
    (message "Selected configuration: egfx-browser"))
  (define-key bs-mode-map "w" #'fei/bs-egfx-browser-buffers))

(provide 'fei-egfx)
;;; fei-egfx.el ends here
