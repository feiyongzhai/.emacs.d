;; -*- lexical-binding: t; -*-

;; UI
(tool-bar-mode -1)
(scroll-bar-mode -1)
(global-hl-line-mode)
;; (setq-default cursor-type 'bar)
(setq-default cursor-type t)

(package-activate-all)			; atom-one-dark 是第三方主题，需要先加载

;;; 根据时间自动加载主题
(defvar fei/theme-day   'modus-operandi-deuteranopia  "日间使用的主题")
(defvar fei/theme-night 'atom-one-dark  "夜间使用的主题")

(defun fei/load-theme-by-time ()
  "根据当前时间加载日间或夜间主题。"
  (interactive)
  (let* ((hour    (string-to-number (format-time-string "%H")))
         (day-p   (and (>= hour 7) (< hour 19)))   ; 7:00–18:59 算白天
         (theme   (if day-p fei/theme-day fei/theme-night)))
    ;; 先清掉当前所有主题，避免叠加
    (mapc #'disable-theme custom-enabled-themes)
    (load-theme theme t)
    (message "已加载主题: %s (%s)" theme (if day-p "日间" "夜间"))))

(defun fei/load-ef-themes-by-time ()
  (interactive)
  (let* ((hour    (string-to-number (format-time-string "%H")))
	 (day-p   (and (>= hour 7) (< hour 19)))) ; 7:00–18:59 算白天
    (if day-p
	(ef-themes-load-random-light)
      (ef-themes-load-random-dark))))

(defun fei/theme-toggle ()
  "在主题 A 和 B 之间切换。"
  (interactive)
  (if (memq fei/theme-day custom-enabled-themes)
      (progn
        (disable-theme fei/theme-day)
        (load-theme fei/theme-night t))
    (disable-theme fei/theme-night)
    (load-theme fei/theme-day t))
  (message "Current theme: %s" (car custom-enabled-themes)))

;; 启动时执行

;; (fei/load-theme-by-time)
;; (global-set-key (kbd "M-s t") 'fei/theme-toggle)

(fei/load-ef-themes-by-time)
(global-set-key (kbd "M-s t") 'fei/load-ef-themes-by-time)
(global-set-key (kbd "M-t") 'ef-themes-rotate)
(global-set-key (kbd "M-s M-t") 'ef-themes-rotate)


;; 在首个 frame 创建前设置默认字体，避免启动时先以默认小字体显示
(set-face-attribute 'default nil
                    :family "Menlo"
                    :height 160
                    :weight 'regular
                    :slant 'normal
                    :width 'normal)

(set-face-attribute 'tab-line nil :height 1.0 :inherit 'variable-pitch)

;; MISC
(defmacro li (&rest body)
  `(lambda () (interactive) ,@body))
