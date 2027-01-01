;; -*- lexical-binding: t; -*-


(with-eval-after-load 'package
  (add-to-list 'package-archives '("melpa" . "http://mirrors.ustc.edu.cn/elpa/melpa/")))
(add-to-list 'load-path (expand-file-name "extensions" user-emacs-directory))
(add-to-list 'load-path (expand-file-name "extensions/eee.el/" user-emacs-directory))
(add-to-list 'load-path (expand-file-name "extensions/rimel/" user-emacs-directory))

(load (expand-file-name "extensions/winmgr.el" user-emacs-directory))
;; (load (expand-file-name "extensions/fei-mdispatch.el" user-emacs-directory))


;;;;;;;;;;;;;;;; 界面 UI ;;;;;;;;;;;;;;;;
;; (frame-height)
;; (frame-width)
;; (set-frame-size nil 115 63)
;; (frame-position)
;; (set-frame-position nil 930 379)

;; 激活时 90% 不透明，未激活时 75% 不透明
;; (set-frame-parameter nil 'alpha '(90 . 75))

(select-frame-set-input-focus (selected-frame)) ;启动Emacs时，把Emacs的窗口置于最前面
;; (setq display-time-format " %H:%M %Y-%m-%d")
;; (setq display-time-default-load-average nil) ;不显示time后面的不明数字
(global-set-key (kbd "M--") 'fei/echo-time)
(global-set-key (kbd "M-s M--") 'fei/echo-date)

(setq-default truncate-lines -1)

;; 在终端模式下清除默认背景色，透出 Ghostty 的透明背景
(defun fei/clear-terminal-bg (&optional frame)
  (let ((frame (or frame (selected-frame))))
    (unless (display-graphic-p frame)
      (set-face-background 'default "unspecified-bg" frame))))

;; 启动后以及新建终端 frame（如 emacsclient -t）时自动生效
(add-hook 'window-setup-hook #'fei/clear-terminal-bg)
(add-hook 'after-make-frame-functions #'fei/clear-terminal-bg)
(add-hook 'ef-themes-after-load-theme-hook #'fei/clear-terminal-bg)

;; 笔记：MAC GUI 的 EMACS 的透明背景官方暂未支持，需要折腾

(defun fei/load-deferred-config ()
  "Handle non-critical UI/mode setup after startup."
  (load (expand-file-name "extensions/fei-note3.el" user-emacs-directory))
  (load (expand-file-name "extensions/random-note.el" user-emacs-directory))
  (require 'bookmark)
  (require 'zoxide)
  (require 'searchbox)
  (recentf-mode 1)
  (zoxide-eshell-mode)
  (require 'init-thing-edit)
  (ivy-mode 1)
  (doom-modeline-mode 1)
  (display-time-mode 1)
  (winner-mode 1)
  (require 'dirvish)
  (setq dirvish-use-header-line nil) ; header-line的显示不支持鼠标点击
  (dirvish-override-dired-mode 1)
  (dirvish-side-follow-mode 1)
  (define-key dired-mode-map (kbd "C-i") 'dirvish-layout-switch)

  (require 'server)
  ;; 根据当前 Emacs 类型区分 Server
  (setq server-name (if (display-graphic-p) "gui" "tui"))

  ;; 让当前 Emacs 启动的子进程继承 Server 名称
  (setenv "YAZI_EMACS_SERVER" server-name)

  ;; 启动 Server
  (unless (server-running-p)
    (server-start)))

(run-with-idle-timer 0 nil #'fei/load-deferred-config)

(blink-cursor-mode -1)

(setq auto-revert-interval 0.5)		; 自动加载的时间
(global-auto-revert-mode)		; 自动加载磁盘中的文件变化。
(setq auto-save-visited-interval 0.5)	; 这个配置需要在 `auto-save-visited-mode' 开启前配置
(auto-save-visited-mode)		; 自动报错
(setq inhibit-splash-screen t)		; 删除开屏幕界面
(setq auto-save-default nil)		; 禁用自动保存文件，#.*#文件
(setq make-backup-files nil)		; 禁用备份文件, ~后缀文件
;; (setq create-lockfiles nil)		; 禁用lock文件，.#前缀，有用，避免同时编辑
(setq ns-pop-up-frames nil)		; 强制使用复用当前frame打开新文件

(autoload 'pyim-cregexp-ivy "pyim-cregexp-utils" nil nil)
(with-eval-after-load 'ivy
  (setq ivy-re-builders-alist
	'((t . pyim-cregexp-ivy)))
  ;; make swiper-isearch behave like isearch
  (setq ivy-height-alist '((swiper-isearch . 1)))
  (define-key ivy-minibuffer-map (kbd "<escape>") 'minibuffer-keyboard-quit))


;;;;;;;;;;;;;;;; Bookmarks ;;;;;;;;;;;;;;;;
;; bulit-in `bookmark' support web bookmarks

;; 1. 定义跳转处理器：提取书签中的 URL，并调用浏览器打开
(defun fei/bookmark-jump-browser (bookmark)
  "Jump to a web page bookmark using browse-url."
  (browse-url (bookmark-prop-get bookmark 'location)))

;; 给这个处理器打上类型标签，方便在书签列表中识别
(put 'fei/bookmark-jump-browser 'bookmark-handler-type "Web")

;; 2. 定义一个交互式命令，用于手动添加网页书签
(defun fei/bookmark-set-url (url title)
  "Set a bookmark for URL with TITLE."
  (interactive "sURL: \nsTitle: ")
  (bookmark-store title `((location . ,url)
                          (handler . fei/bookmark-jump-browser))
                  nil))

;; 3. 命令书签：把常跑的交互式命令存成 bookmark，选中即执行
(defun fei/bookmark-jump-command (bookmark)
  "Run the interactive command stored in BOOKMARK."
  (let ((cmd (bookmark-prop-get bookmark 'command)))
    (unless (commandp cmd)
      (user-error "Bookmark has no runnable command: %S" cmd))
    (call-interactively cmd)))

;; 类型标签（书签列表里显示用）
(put 'fei/bookmark-jump-command 'bookmark-handler-type "Command")

(defun fei/bookmark-command-names ()
  "Names of all command bookmarks."
  (let (names)
    (dolist (bmk bookmark-alist (nreverse names))
      (when (eq (bookmark-prop-get bmk 'handler) #'fei/bookmark-jump-command)
        (push (bookmark-name-from-full-record bmk) names)))))

(defun fei/bookmark-set-command (command name)
  "Set a bookmark NAME that runs the interactive COMMAND."
  (interactive
   ;; 注意：Emacs 31 的 `read-extended-command' 的 PROMPT 参数不能随便传
   ;;（必须是 `extended-command-versions' 里的，否则 (funcall nil) 报错），
   ;; 所以这里不传 prompt，用它默认的 "M-x "。
   (let* ((cmd (intern (read-extended-command)))
          (name (read-string (format "书签名（默认 %s）: " cmd)
                             nil nil (symbol-name cmd))))
     (list cmd name)))
  (unless (commandp command)
    (user-error "Not an executable command: %S" command))
  (bookmark-store name `((handler . fei/bookmark-jump-command)
                         (command . ,command))
                  nil)
  (bookmark-save)
  (message "Bookmarked command %s as %S" command name))

(defun fei/bookmark-run-command (name)
  "Prompt for a command bookmark NAME and run it."
  (interactive
   (let ((names (fei/bookmark-command-names)))
     (unless names
       (user-error "No command bookmarks yet (M-x fei/bookmark-set-command)"))
     (list (completing-read "Run command bookmark: " names nil t))))
  (bookmark-jump name))

(with-eval-after-load 'bookmark
  (global-set-key (kbd "M-`") 'bookmark-jump)
  (define-key bookmark-bmenu-mode-map [mouse-2] 'fei/bookmark-bmenu-this-window))

(defun fei/bookmark-bmenu-this-window (event)
  (interactive "e")
  (mouse-set-point event)
  (call-interactively 'bookmark-bmenu-this-window))


;;;;;;;;;;;;;;;; 输入法 ;;;;;;;;;;;;;;;;

(use-package sis			;自动切换输入法，`sis' 在终端下和 `kkp' 插件一起工作有有影响
  ;; :hook
  ;; 为指定的缓冲区启用 /context/ 和 /inline region/ 模式
  ;; (((text-mode prog-mode) . sis-context-mode)
  ;;  ((text-mode prog-mode) . sis-inline-mode))

  :config
  ;; 用于 MacOS
  (sis-ism-lazyman-config

   ;; 英文输入源可能是："ABC"、"US" 或其他
   ;; "com.apple.keylayout.ABC"
   "com.apple.keylayout.ABC"

   ;; 其他语言输入源："rime"、"sogou" 或其他
   ;; "im.rime.inputmethod.Squirrel.Rime"
   "im.rime.inputmethod.Squirrel.Hans"
   ;; "com.tencent.inputmethod.wetype.pinyin"
   ;; "com.sogou.inputmethod.sogou.pinyin"
   ;; "com.apple.inputmethod.SCIM.ITABC"
   )

  ;; 支持多个中文输入源：sis 内部只认 `sis-other-source' 一个 id
  ;;（`sis--normalize-to-lang' 只把 sis-other-source 当 other，其它 source
  ;; 得到 nil → 按前缀键时 for-buffer 存不下、切不回原中文源，光标颜色 /
  ;; respect 等也失效）。这里把多个中文源都伪装成 sis 的 other：
  ;;   sis-do-get：真实 source 在列表里 → 返回 sis-other-source（让 sis 认成
  ;;               other），并记下当前实际在用的是哪个（fei/sis-other-active）
  ;;   sis-do-set：sis 要切 other（传 sis-other-source）→ 实际切到 active 那个
  (defvar fei/sis-other-sources
    (list sis-other-source
          "com.tencent.inputmethod.wetype.pinyin")
    "所有「其它语言」输入源 id 列表；`sis-other-source' 是其中第一个。")
  (defvar fei/sis-other-active sis-other-source
    "当前实际在用的「其它语言」输入源 id。")

  ;; 先让 sis 初始化出自己的 sis-do-get / sis-do-set，再包一层
  (when (fboundp 'sis--init-ism)
    (sis--init-ism))
  (let ((orig-get sis-do-get)
        (orig-set sis-do-set))
    (setq sis-do-get
          (lambda ()
            (let ((src (funcall orig-get)))
              (if (member src fei/sis-other-sources)
                  (progn (setq fei/sis-other-active src)
                         sis-other-source)
                src))))
    (setq sis-do-set
          (lambda (src)
            (funcall orig-set
                     (if (equal src sis-other-source)
                         (if (member fei/sis-other-active fei/sis-other-sources)
                             fei/sis-other-active
                           sis-other-source)
                       src)))))

  (setq sis-prefix-override-keys '("C-c" "C-x" "C-h" "C-r" "M-SPC" "M-o" "M-s"))

  ;; ghostel 的 buffer 名是 "*ghostel*"（以 * 开头），会被 sis 的「特殊 buffer」
  ;; predicate 判为特殊 buffer → `sis--prefix-override-map-enable` 被 buffer-local
  ;; 设为 nil → 在 ghostel 里按 C-x 等前缀键不再自动切英文输入法。
  ;; 把 predicates 最后那条（特殊 buffer 判断）包一层：ghostel-mode 的 buffer 放行。
  (let ((special-buffer-pred (car (last sis-prefix-override-buffer-disable-predicates))))
    (setq sis-prefix-override-buffer-disable-predicates
          (append (butlast sis-prefix-override-buffer-disable-predicates)
                  (list (lambda ()
                          (and (not (derived-mode-p 'ghostel-mode))
                               (funcall special-buffer-pred)))))))

  ;; 启用 /光标颜色/ 模式
  (sis-global-cursor-color-mode t)
  ;; 配置光标颜色
  (setq sis-other-cursor-color "systemOrangeColor")
  ;; 启用 /respect/ 模式
  (sis-global-respect-mode t)
  ;; 为所有缓冲区启用 /context/ 模式
  (sis-global-context-mode t)
  ;; 为所有缓冲区启用 /inline english/ 模式
  ;; (sis-global-inline-mode t)
  )

;;;;;;;;;;;;;;;; rimel ;;;;;;;;;;;;;;;;

(autoload 'rimel-activate "rimel" nil nil)
(autoload 'rimel-convert-string-at-point "rimel-convert" nil t)
(register-input-method "rimel" "Chinese" #'rimel-activate
                       (if (char-displayable-p 12563) (char-to-string 12563) "中")
                       "Rimel - Rime input method via liberime")
(setq default-input-method "rimel")
(global-set-key (kbd "C-,") 'rimel-convert-string-at-point) ;用户心智上，这是一个补救的命令
(global-set-key (kbd "M-s C-,") 'toggle-input-method)

(defun fei/commit-preedit-and-deactivate ()
  "Insert the current rime raw input as-is and turn off the input method."
  (interactive)
  (let ((input (or (liberime-get-input) "")))
    (deactivate-input-method)
    (insert input)))

(with-eval-after-load 'rimel
  ;; 可选：指定输入方案
  (setq rimel-schema "rime_ice")
  (setq rimel-show-candidate 'posframe)
  (setq rimel-posframe-style 'horizontal)
  (setq rimel-candidate-preedit-format "%s\n")
  (setq rimel-candidate-show-preedit t)	;t => 显示 preedit，nil => 不显示 preedit
  (setq rimel-inline-preedit 'nil)

  (global-set-key (kbd "C-i") 'fei/rimel-ui-switch)
  (defun fei/rimel-ui-switch ()
    (interactive)
    (setq rimel-candidate-show-preedit (not rimel-candidate-show-preedit)))

  (setq rimel-keymap
	(cons '("C-i" . fei/rimel-ui-switch)
	      (remove '("<tab>" . "<tab>") rimel-keymap)))
  (add-to-list 'rimel-keymap '("C-," . fei/commit-preedit-and-deactivate))
  (add-to-list 'rimel-keymap '("ESC" . "<escape>"))
  (add-to-list 'rimel-keymap '("C-h" . "C-h"))
  (add-to-list 'rimel-keymap '("M-b" . "C-b"))
  (add-to-list 'rimel-keymap '("M-f" . "C-f"))
  (add-to-list 'rimel-keymap '("C-<backspace>" . "C-<backspace>"))
  (add-to-list 'rimel-keymap '("C-w" . "C-<backspace>"))

  ;; 推荐配置：代码区 + 字母后 + 大写字母
  (setq rimel-disable-predicates
	'(rimel-predicate-prog-in-code-p
          ;; rimel-predicate-after-alphabet-char-p
          ;; rimel-predicate-current-uppercase-letter-p
	  ))

  )


;;;;;;;;;;;;;;;; 常用 ;;;;;;;;;;;;;;;;

(global-set-key (kbd "M-x") 'counsel-M-x)
(global-set-key (kbd "C-h C-k") 'find-function-on-key)


;;;;;;;;;;;;;;;; 编辑相关 ;;;;;;;;;;;;;;;;
(save-place-mode)
(electric-pair-mode)
(delete-selection-mode)			; 选中文本后输入会覆盖
(global-company-mode)			; 和`global-completion-preview-mode'使用一个就可以了
;; (global-completion-preview-mode)
(global-display-line-numbers-mode)
;; (add-hook 'prog-mode-hook 'display-line-numbers-mode)

(global-set-key (kbd "C-c SPC") 'set-mark-command)

(setq duplicate-line-final-position 1)
(global-set-key (kbd "M-L") 'duplicate-dwim)

(add-to-list 'auto-mode-alist '("\\.js\\'" . js2-mode)) ;自带的 `js-mode' 在只有一个大匿名函数的时候，直接没有 imenu 了

;; 搜索定位（延迟到首次 isearch 时才启用 pyim 中文搜索，避免拖慢启动）
;; (with-eval-after-load 'isearch
;;   (pyim-isearch-mode))

(global-set-key (kbd "C-s") 'swiper-isearch)
(global-set-key (kbd "C-r") 'swiper-isearch-backward)
(global-set-key (kbd "C-c k") 'counsel-rg)
(global-set-key (kbd "C-c g") 'counsel-git)

(global-set-key (kbd "s-b") 'eshell)
(global-set-key (kbd "s-B") 'fei/eshell-cd-here)


;; 快速导航
(global-set-key (kbd "M-SPC") 'set-mark-command)

(global-set-key (kbd "M-s M-w") 'iregister-point-or-text-to-register)
(global-set-key (kbd "M-s w") 'iregister-point-or-text-to-register)
(global-set-key (kbd "M-s SPC") 'iregister-point-or-text-to-register)
(global-set-key (kbd "M-s ,") 'iregister-jump-to-next-marker)
(global-set-key (kbd "M-s .") 'iregister-latest-text)

(use-package markdown-mode
  :defer t
  :config
  (define-key markdown-mode-map (kbd "M-N") #'markdown-outline-next)
  (define-key markdown-mode-map (kbd "M-P") #'markdown-outline-previous)
  (define-key markdown-mode-map (kbd "C-<return>") 'fei/markdown-insert-br)

  (defun fei/markdown-insert-br ()
    "在光标处插入 <br/>。"
    (interactive)
    (delete-horizontal-space t)
    (insert "<br/>"))

  (defun fei/markdown-insert-mark ()
    "在选区周围插入 <mark> 标签，或在光标处插入并将光标置于中间。"
    (interactive)
    (if (use-region-p)
	(let ((beg (region-beginning))
              (end (region-end)))
          (save-excursion
            (goto-char end)
            (insert "</mark>")
            (goto-char beg)
            (insert "<mark>")))
      (insert "<mark></mark>")
      (backward-char 7)))

  ;; 在 markdown-mode 中绑定快捷键为 C-c C-s m
  (define-key markdown-mode-map (kbd "C-c C-s m") #'fei/markdown-insert-mark)
  )					;use-package end


;;;;;;;;;;;;;;;; Buffer Window 相关操作 ;;;;;;;;;;;;;;;;
(setq split-width-threshold nil)

(setq tab-line-tabs-function 'tab-line-tabs-fixed-window-buffers)
;; (global-tab-line-mode)
(use-package tab-line
  :ensure nil
  :hook (after-init . global-tab-line-mode)
  :config
  ;; 1. 定义按钮点击的 Keymap
  (defvar my/tab-line-right-close-map nil)
  (setq my/tab-line-right-close-map
        (let ((map (make-sparse-keymap)))
          ;; 鼠标左键：关闭当前 buffer
          (define-key map [tab-line down-mouse-1] #'ignore)
          (define-key map [tab-line mouse-1] #'kill-current-buffer)
          ;; 鼠标右键：打开 recentf-open-files
          (define-key map [tab-line down-mouse-3] #'recentf-open-files)
          (define-key map [tab-line mouse-3] #'ignore)
          map))

  ;; 2. 生成右对齐的按钮（返回一个列表元素）
  (defun my/tab-line-right-close-button ()
    (let* ((btn-text " ✕ ")
           (btn-width (string-width btn-text)))
      (list
       ;; 弹性空白，把按钮推到窗口最右边缘
       (propertize " "
                   'display `(space :align-to (- right ,btn-width))
                   'face 'tab-line)
       ;; 按钮本体
       (propertize btn-text
                   'face 'tab-line-tab-inactive
                   'keymap my/tab-line-right-close-map
                   'mouse-face 'tab-line-highlight
                   'help-echo "左键: 关闭当前 Buffer | 右键: 打开最近文件 (recentf)"))))

  ;; 3. 拦截 tab-line-format，将按钮列表追加到原列表末尾
  (defun my/tab-line-add-right-button (orig-fun &rest args)
    (let ((res (apply orig-fun args)))
      (if (listp res)
          (append res (my/tab-line-right-close-button))
        res)))

  (advice-add 'tab-line-format :around #'my/tab-line-add-right-button))


;; (tab-bar-mode)
;; (tab-bar-history-mode)

(global-set-key (kbd "s-o") 'other-buffer-or-window)
(global-set-key (kbd "s-O") 'mode-line-other-buffer)
(global-set-key (kbd "s-i") 'ibuffer)
(global-set-key (kbd "s-1") 'delete-other-windows)
(global-set-key (kbd "M-s 1") 'delete-other-windows)
(global-set-key (kbd "M-s M-1") 'delete-other-windows)
(global-set-key (kbd "s-2") 'split-window-below)
(global-set-key (kbd "M-s 2") 'split-window-below)
(global-set-key (kbd "M-s 3") 'split-window-right)
(global-set-key (kbd "s-l") 'new-buffer)
(global-set-key (kbd "C-c n") 'new-buffer)
(setq ibuffer-sidebar-width 25)
(global-set-key (kbd "M-s M-i") 'ibuffer-sidebar-jump-to-sidebar)
(global-set-key (kbd "C-x C-b") 'bs-show)
(global-set-key (kbd "M-s b") 'bs-show)
;; (global-set-key (kbd "C-x C-b") 'switch-to-buffer)
;; (global-set-key (kbd "C-x C-b") 'counsel-switch-buffer)

(use-package sidebuf
  :config
  (add-hook 'sidebuf-mode-hook (lambda () (display-line-numbers-mode -1)))
  (global-set-key (kbd "M-s TAB") 'sidebuf-select-window)
  (global-set-key (kbd "M-s M-s") 'sidebuf-select-window)

  (define-key sidebuf-mode-map (kbd ",") 'fei/bs-sidebuf-switch)
  (define-key sidebuf-mode-map (kbd "SPC") 'sidebuf-select)

  (with-eval-after-load 'bs
    (define-key bs-mode-map (kbd ",") 'fei/bs-sidebuf-switch))
  (defun fei/bs-sidebuf-switch ()
    (interactive)
    (let ((win (get-buffer-window sidebuf--buffer-name)))
      (if (eq win (selected-window)) ;这个条件判断为：当前有没有在 sidebuf 的 window 中，有则返回 t
	  (progn (call-interactively 'sidebuf-close)
		 (call-interactively 'bs-show))
	(call-interactively 'bs-kill)
	(call-interactively 'sidebuf-select-window))))
  
  (define-key sidebuf-mode-map [mouse-1] 'fei/sidebuf-mouse-select)
  (defun fei/sidebuf-mouse-select (event)
    (interactive "e")
    (mouse-set-point event)
    (call-interactively 'sidebuf-select))
  )


;;;;;;;;;;;;;;;; Dired ;;;;;;;;;;;;;;;;
(setq delete-by-moving-to-trash t)	; 删除 `dired' 文件进入回收站
(global-set-key (kbd "M-g M-s") 'dirvish-side)

(with-eval-after-load 'dired
  (define-key dired-mode-map (kbd "b") 'dired-up-directory)
  (define-key dired-mode-map (kbd "DEL") 'dired-up-directory)
  (define-key dired-mode-map (kbd "SPC") 'dired-find-file)
  (define-key dired-mode-map [mouse-3] 'fei/dired-mouse-find-file-externally)
  (define-key dired-mode-map [mouse-2] 'dired-mouse-find-file))

(defun fei/dired-mouse-find-file-externally (event)
  (interactive "e")
  (mouse-set-point event)
  (call-interactively 'browse-url-of-dired-file))

(defun new-buffer (new-buffer)
  "refer to `evil-buffer-new'"
  (interactive "P")
  (if new-buffer
      (pop-to-buffer (generate-new-buffer "*new*"))
    (pop-to-buffer "*new*")))

(defun other-buffer-or-window ()
  (interactive)
  (if (one-window-p)
      (mode-line-other-buffer)
    (call-interactively 'other-window)))

(defun fei/echo-time ()
  (interactive)
  (message (format-time-string "%H:%M")))

(defun fei/echo-date ()
  (interactive)
  (message (format-time-string "%Y-%m-%d")))

(defun insert-date ()
  (interactive)
  (insert (format-time-string "%Y-%m-%d")))

(defun insert-time ()
  (interactive)
  (insert (format-time-string "%H:%M")))

(global-set-key [mouse-3] 'occur-mouse-dwim)

(defun occur-mouse-dwim (event)
  "在鼠标处运行 `occur'，智能决定搜索什么。
- 如果 region 处于激活状态（`use-region-p'），使用选中的文本；
- 否则使用鼠标位置的单词（与 `occur-word-at-mouse' 相同）。
默认对选中文本做字面匹配（`regexp-quote'）；带前缀参数时按正则处理。"
  (interactive "e")
  (let* ((use-regexp current-prefix-arg)
         (text (if (use-region-p)
                   (buffer-substring-no-properties
                    (region-beginning) (region-end))
                 (thing-at-mouse event 'symbol)))
         (text (and text (string-trim text))))
    (if (or (null text) (string-empty-p text))
        (user-error "没有选中文本，鼠标位置也没有单词")
      (occur (if use-regexp text (regexp-quote text))))))


(global-set-key (kbd "C-;") 'occur-dwim)

(defun occur-dwim ()
  "在光标处运行 `occur'，智能决定搜索什么。
- 如果 region 处于激活状态（`use-region-p'），使用选中的文本；
- 否则使用光标位置的单词（与 `occur-word-at-mouse' 相同）。
默认对选中文本做字面匹配（`regexp-quote'）；带前缀参数时按正则处理。"
  (interactive)
  (let* ((use-regexp current-prefix-arg)
         (text (if (use-region-p)
                   (buffer-substring-no-properties
                    (region-beginning) (region-end))
                 (thing-at-point 'symbol)))
         (text (and text (string-trim text))))
    (if (or (null text) (string-empty-p text))
        (user-error "没有选中文本，光标位置也没有单词")
      (occur (if use-regexp text (regexp-quote text))))))


;;;;;;;;;;;; 快速启动应用、文件、文件夹、网页 ;;;;;;;;;;;;

(setq counsel-chrome-bm-file "~/Library/Application Support/Microsoft Edge/Default/Bookmarks")
(setq counsel-chrome-bm-default-action #'counsel-chrome-bm--open)
(global-set-key (kbd "C-c b") 'counsel-chrome-bm)
(global-set-key (kbd "s-G") 'counsel-chrome-bm)

;; (require 'eee)	; 非常喜欢的一个插件，有时间一定要研究研究具体的实现
(use-package eee
  :config
  (setq ee-terminal-command "ghostty")
  (global-set-key (kbd "s-y") 'ee-yazi)
  (global-set-key (kbd "C-M-y") 'ee-yazi)
  (global-set-key (kbd "C-c y") 'ee-yazi)
  (global-set-key (kbd "s-r") 'ee-rg)
  (global-set-key (kbd "C-M-g") 'ee-rg)
  (global-set-key (kbd "M-s l") 'ee-line)
  (global-set-key (kbd "M-s M-l") 'ee-line)
  (global-set-key (kbd "M-s M-k") 'ee-rg)
  (global-set-key (kbd "M-s k") 'ee-rg))

(global-set-key (kbd "M-r") 'recentf-open-files)
(global-set-key (kbd "C-c j") 'recentf-open)
(global-set-key (kbd "M-s M-b") 'searchbox-switch-to-buffer)
(global-set-key (kbd "M-s M-g") 'searchbox-search)
(global-set-key (kbd "s-g") 'searchbox-search)

(global-set-key (kbd "<f8>") 'my/random-note)

(global-set-key (kbd "M-0") 'fei/find-init-file)
(global-set-key (kbd "M-1") 'my-open-daily-file)
(global-set-key (kbd "M-2") 'fei/open-emacs-config-directory)
(global-set-key (kbd "M-3") 'fei/open-sanbox-directory)
(global-set-key (kbd "M-4") 'fei/open-blog-directory)

;; 将 Ghostty CLI 目录添加到 Emacs 的 exec-path 变量中
(add-to-list 'exec-path "/Applications/Ghostty.app/Contents/MacOS")

(use-package terminal-here
  :config
  (setq terminal-here-mac-terminal-command 'ghostty)
  ;; (global-set-key (kbd "M-s j") 'terminal-here)
  ;; (global-set-key (kbd "M-s M-j") 'terminal-here)
  )

(use-package ghostel
  :config
  ;; ghostel 会把超出单元格尺寸的 fallback 字形（比如 CJK）按比例缩小到格子里
  ;; （ghostel-glyph-scale-floor 默认 0.0），导致中文显示偏小；设成 1.0 不缩小，
  ;; 中文按自然大小渲染（行高/格宽可能略增）。
  (setq-default ghostel-glyph-scale-floor 1.0)
  (define-key ghostel-semi-char-mode-map (kbd "M-n") 'tab-line-switch-to-next-tab)
  (define-key ghostel-semi-char-mode-map (kbd "M-p") 'tab-line-switch-to-prev-tab)
  (define-key ghostel-semi-char-mode-map (kbd "M-s") nil)
  (define-key ghostel-semi-char-mode-map (kbd "M-`") nil)
  (global-set-key (kbd "M-s M-j") 'ghostel)
  (global-set-key (kbd "M-s j") 'ghostel)
  )

(defun fei/open-sanbox-directory ()
  (interactive)
  (find-file "~/Sandbox"))

(defun fei/open-blog-directory ()
  (interactive)
  (find-file "/Users/zhaiyongfei/Sandbox/repos/feiyongzhai.github.io/"))

(defun fei/open-emacs-config-directory ()
  (interactive)
  (find-file user-emacs-directory))

(defun fei/find-init-file ()
  (interactive)
  (find-file (expand-file-name "init.el" user-emacs-directory)))

;; 应用
;; @REF: https://emacs-china.org/t/leader-vscode/19166/29?u=yongfeizhai
;; @REF: https://emacs-china.org/t/vscode-vscode-emacs/22927/11
(defalias 'code 'open-current-file-with-vscode)
(defun open-current-file-with-vscode ()
  (interactive)
  (let ((line (number-to-string (line-number-at-pos)))
	;; emacs 中的 column 是从 0 开始计数的，vscode 的 column 是从 1 开始计数的
	(column (number-to-string (1+ (current-column)))))
    (start-process "vscode" nil "code" "--goto"
		   (concat (or (buffer-file-name)
			       default-directory)
			   ":" line ":" column))))
;; 用思源笔记打开
(defun siyuan ()
  (interactive)
  (start-process "siyuan" nil "open" "-a" "siyuan"
		 (or (buffer-file-name)
		     (expand-file-name default-directory))))

(defun of ()
  (interactive)
  (start-process "finder" nil "open" (expand-file-name default-directory)))

(defun fei/gui-emacs-running-p ()
  "Return non-nil if a GUI Emacs application is running."
  (with-temp-buffer
    (call-process "lsappinfo" nil t nil
                  "info" "-only" "pid" "-app" "org.gnu.Emacs")
    (string-match-p "[0-9]" (buffer-string))))

(defun oe ()
  "Open the current file or directory in GUI Emacs at point.
In GUI Emacs, always start a new GUI Emacs instance.
In TUI Emacs, reuse a running GUI Emacs when possible."
  (interactive)
  (let* ((file (buffer-file-name))
         (position (when file
                     (format "+%d:%d"
                             (line-number-at-pos)
                             (1+ (current-column))))))
    (cond
     ((display-graphic-p)
      (if file
          (start-process "emacs-gui" nil "open" "-na" "Emacs" "--args"
                         position file)
        (start-process "emacs-gui" nil "open" "-na" "Emacs" (expand-file-name default-directory))))
     (file
      (require 'server)
      (cond
       ((server-running-p "gui")
        (start-process "emacs-gui" nil
                       (or (executable-find "emacsclient")
                           "/Applications/Emacs.app/Contents/MacOS/bin/emacsclient")
                       "-n" "-s" "gui" position file))
       ((fei/gui-emacs-running-p)
        (start-process "emacs-gui" nil "open" "-a" "Emacs" file))
       (t
        (start-process "emacs-gui" nil "open" "-a" "Emacs" "--args"
                       position file))))
     (t
      (start-process "emacs-gui" nil "open" "-a" "Emacs" (expand-file-name default-directory))))))


;;;;;;;;;;;; 区分终端和图形界面的配置 ;;;;;;;;;;;;
(if (display-graphic-p)
    ;; (global-set-key (kbd "C-c m") 'counsel-osx-app)
    (global-set-key (kbd "C-c m") 'counsel-wmctrl)
  ;; 终端环境生效的配置
  (menu-bar-mode -1)
  (global-set-key (kbd "C-c m") 'counsel-window-tool)
  (context-menu-mode -1)
  (xterm-mouse-mode)
  (use-package kkp
    :config
    (global-kkp-mode)
    ;; 终端启用 kitty keyboard protocol 后，按键是 kkp 用 input-decode-map 把
    ;; 转义序列翻译成 Emacs 按键的；而 sis 的 prefix override
    ;;（sis-prefix-override-keys，按 C-x 等前缀键时自动切英文输入法）同样挂在
    ;; input-decode-map 上。Emacs 不会对 input-decode-map 翻译出来的事件再翻译
    ;; 一次，于是终端下 sis 的前缀键切输入法失效。
    ;; 这里在 kkp 翻译出按键后补一次 sis 的处理，效果与 sis 自己的一模一样：
    ;; 保存当前输入源、锁定、切英文，并把 sis--prefix-handle-stage 标记成
    ;; sequence，让 sis 的 post-command 逻辑照常负责之后恢复。
    (defun fei/kkp-sis-prefix-override (keys)
      "kkp 翻译出 KEYS 后，若命中 `sis-prefix-override-keys' 则切英文输入法。"
      (when (and (bound-and-true-p sis-global-respect-mode)
                 (bound-and-true-p sis--prefix-override-map-enable)
                 (not (eq sis--prefix-handle-stage 'sequence))
                 (member (key-description keys) sis-prefix-override-keys))
        (sis--save-to-buffer)
        (setq sis--for-buffer-locked t)
        (sis--set-english)
        (setq sis--prefix-handle-stage 'sequence))
      keys)
    (advice-add 'kkp--translate-terminal-input :filter-return
                #'fei/kkp-sis-prefix-override)))


;;;;;;;;;;;; 博客相关配置 ;;;;;;;;;;;;
(global-set-key (kbd "M-9") #'fei/new-blog-post)

(defun fei/new-blog-post (title)
  "用 TITLE 新建博客文章，文件夹名按当前时间自动生成，并打开生成的 index.md。"
  (interactive "s文章标题: ")
  (let* ((root "/Users/zhaiyongfei/Sandbox/repos/feiyongzhai.github.io/")
         (default-directory root)
         (slug (format-time-string "%Y-%m-%d-%H%M%S"))
         (cmd (format "npm run new -- %s %s"
                      (shell-quote-argument title)
                      (shell-quote-argument slug)))
         (output (shell-command-to-string cmd))
         (file (when (string-match
                      "\\(?:已创建\\|Created\\)[ \t]+\\([^ \t\r\n]+\\)"
                      output)
                 (match-string 1 output))))
    (cond
     (file
      (find-file (expand-file-name file root))
      (goto-char (point-max))
      (message "已创建并打开：%s" file))
     (t
      (message "创建失败，命令输出：\n%s" output)
      nil))))


;; 实验性质的快捷键
(global-set-key (kbd "M-g b") 'bookmark-jump)
(global-set-key (kbd "M-Q") 'auto-fill-mode)
(global-set-key (kbd "M-s n") 'display-line-numbers-mode)

(global-set-key (kbd "M-n") 'tab-line-switch-to-next-tab) ;实测用下来不好用，考虑修改成别的按键
(global-set-key (kbd "M-p") 'tab-line-switch-to-prev-tab) ;实测用下来不好用，考虑修改成别的按键
(with-eval-after-load 'markdown-mode
  (define-key markdown-mode-map (kbd "M-n") nil)
  (define-key markdown-mode-map (kbd "M-p") nil))

(with-eval-after-load 'ibuffer
  (define-key ibuffer-mode-map (kbd "M-n") nil)
  (define-key ibuffer-mode-map (kbd "M-p") nil))

(global-set-key (kbd "M-z") 'toggle-truncate-lines)

(global-set-key (kbd "M-s g") 'magit)
(global-set-key (kbd "M-s q") 'quit-window)

(global-set-key (kbd "C-x C-k") 'kill-current-buffer)
(global-set-key (kbd "C--") 'undo)	;like `pi'
(global-set-key (kbd "C-=") 'undo-redo)

(global-set-key (kbd "M-s i") 'imenu-list)
(global-set-key (kbd "M-s M-a") 'bs-show)
(global-set-key (kbd "M-s a") 'bs-show)
(global-set-key (kbd "M-s d") 'dired-jump)
(global-set-key (kbd "M-s M-d") 'dired-jump)


;; 鼠标快捷键 begin
(global-set-key [C-down-mouse-1] nil)
(global-set-key [C-mouse-1] 'searchbox-mouse-search)

(global-set-key [M-down-mouse-1] nil)
(global-set-key [M-mouse-1] 'sidebuf-toggle)
(global-set-key (kbd "<tab-line> M-<mouse-1>") 'sidebuf-toggle)
(global-set-key [M-down-mouse-3] nil)
(global-set-key [M-mouse-3] 'imenu-list-smart-toggle)
(global-set-key (kbd "<tab-line> M-<mouse-3>") 'imenu-list-smart-toggle)

(global-set-key (kbd "M-s <mouse-1>") 'recentf-open-files)
(global-set-key (kbd "M-s <mouse-3>") 'kill-current-buffer)
;; 鼠标快捷键 end

(with-eval-after-load 'bs
  (define-key bs-mode-map (kbd "C-k") 'bs-delete)
  (define-key bs-mode-map [mouse-1] 'fei/bs-mouse-select))

(defun fei/bs-mouse-select (event)
  (interactive "e")
  (mouse-set-point event)
  (call-interactively 'bs-select))

;; 最终发现把 zellij 的 C-g 快捷键 C-M-g 的影响最小
;; (global-set-key (kbd "C-M-g") (kbd "C-g")) ;和 zellij 配合
;; (define-key key-translation-map (kbd "C-M-g") (kbd "C-g"))


;; 实验性质 / 尝鲜 插件（autoload 延迟加载，用到时才加载）

(when (display-graphic-p)
  (load (expand-file-name "extensions/fei-egfx.el" user-emacs-directory)))

(custom-set-variables
 ;; custom-set-variables was added by Custom.
 ;; If you edit it by hand, you could mess it up, so be careful.
 ;; Your init file should contain only one such instance.
 ;; If there is more than one, they won't work right.
 '(package-selected-packages
   '(amx atom-one-dark-theme autumn-light-theme avy binclock company
	 counsel counsel-chrome-bm counsel-osx-app dirvish
	 doom-modeline ef-themes ghostel goto-chg ibuffer-sidebar
	 imenu-list iregister js2-mode kkp liberime lua-mode magit
	 markdown-mode markdown-ts-appear nano-theme neotree posframe
	 pyim pyim-basedict rimel sidebuf sis smex terminal-here
	 websocket zenburn-theme)))

(put 'narrow-to-region 'disabled nil)
(custom-set-faces
 ;; custom-set-faces was added by Custom.
 ;; If you edit it by hand, you could mess it up, so be careful.
 ;; Your init file should contain only one such instance.
 ;; If there is more than one, they won't work right.
 )

(global-set-key (kbd "C-c f s") 'emacs-usage-status-show)

(setq fei-sleep-reminder-start "00:30")	; 从几点开始提醒（支持跨午夜，如 "23:00"）
(setq fei-sleep-reminder-end   "05:00")	; 到几点后不再提醒
(setq fei-sleep-reminder-check-interval 60) ; 每 5 分钟检查一次
(setq fei-sleep-reminder-repeat-interval 120) ; 两次弹窗之间至少隔 10 分钟

(load (expand-file-name "extensions/fei-reminder.el" user-emacs-directory))

(load (expand-file-name "extensions/emacs-usage-status.el" user-emacs-directory))
