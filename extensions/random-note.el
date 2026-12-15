;;; -*- lexical-binding: t -*-

(defgroup my nil
  "个人笔记。"
  :group 'convenience)

(defcustom my/notes-dir "/Users/zhaiyongfei/Nutstore Files/org/"
  "笔记根目录。"
  :type 'directory
  :group 'my)

(defcustom my/note-extensions '("org" "txt" "md" "markdown" "rst")
  "视为笔记的扩展名列表（小写，不含点）。"
  :type '(repeat string)
  :group 'my)

(defcustom my/random-note-jump-to-random-position t
  "打开随机笔记后把光标跳到文件中的随机位置。
- nil    : 不跳转
- `line' : 跳到某个随机行的行首（推荐）
- `char' : 跳到某个随机字符位置（对超大文件更快）"
  :type '(choice (const :tag "不跳转" nil)
                 (const :tag "随机行首" line)
                 (const :tag "随机字符位置" char))
  :group 'my)

(defun my//note-file-p (file)
  "FILE 是否视为笔记。"
  (and (not (string-prefix-p "." (file-name-nondirectory file)))
       (member (downcase (or (file-name-extension file) ""))
               my/note-extensions)))

(defun my//jump-to-random-position ()
  "按 `my/random-note-jump-to-random-position' 把光标随机移动并居中显示。"
  (pcase my/random-note-jump-to-random-position
    ('nil nil)
    ('char (goto-char (1+ (random (point-max)))))
    (_     (goto-char (1+ (random (point-max))))
           (beginning-of-line)))
  (recenter))

;;;###autoload
(defun my/random-note (&optional arg)
  "从 `my/notes-dir' 中递归随机打开一个笔记。

前缀参数：
- 无     使用 `my/random-note-jump-to-random-position' 当前设置
- C-u    临时选择笔记目录
- C-u C-u 临时选择笔记目录，并反转本次是否跳转"
  (interactive "P")
  (let* ((select-dir (member arg '((4) (16))))
         (flip       (member arg '((16))))
         (dir        (if select-dir
                         (read-directory-name "笔记目录: " my/notes-dir)
                       my/notes-dir))
         (root       (file-name-as-directory dir))
         (files      nil))
    (unless (file-directory-p root)
      (user-error "目录不存在: %s" root))
    (dolist (f (directory-files-recursively root ""))
      (when (my//note-file-p f)
        (push f files)))
    (if (null files)
        (user-error "在 %s 下没有找到任何笔记文件" root)
      (let ((my/random-note-jump-to-random-position
             (if flip
                 (if my/random-note-jump-to-random-position nil 'line)
               my/random-note-jump-to-random-position)))
        (find-file (nth (random (length files)) files))
        (my//jump-to-random-position)))))
