;;; cursor-comet.el --- Neovide-style animated cursor smear -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Maulik Bariya

;; Author: Maulik Bariya <maulikbariya@gmail.com>
;; Maintainer: Maulik Bariya <maulikbariya@gmail.com>
;; Version: 0.2.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: convenience, faces
;; URL: https://github.com/MaulikBariya/cursor-comet
;; SPDX-License-Identifier: GPL-3.0-or-later

;; This file is not part of GNU Emacs.

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; `cursor-comet-mode' animates the cursor the way Neovide does: the
;; cursor is a quad whose four corners each chase their target on a
;; critically damped spring.  Corners facing the direction of travel
;; arrive first, trailing corners lag, so the cursor stretches into a
;; smear and then contracts into place.  New motion while a smear is
;; in flight retargets it from where it currently is, so held keys give
;; one continuous fluid motion.
;;
;; The quad is rasterized onto the character grid with anti-aliased
;; coverage and painted with plain overlays, including blank space past
;; the end of lines.  No native module or external dependency.

;;; Code:

(require 'color)
(require 'cl-lib)

(defgroup cursor-comet nil
  "Neovide-style animated cursor smear."
  :group 'cursor
  :prefix "cursor-comet-")

(define-obsolete-variable-alias 'cursor-comet-duration
  'cursor-comet-animation-length "0.2.0")

(defcustom cursor-comet-animation-length 0.15
  "Seconds the trailing corners take to reach the new cursor position.
Same meaning as Neovide's `cursor_animation_length'."
  :type 'number
  :safe #'numberp)

(defcustom cursor-comet-trail-size 0.8
  "How much leading corners outrun trailing ones, from 0 to 1.
0 moves the cursor as a rigid block; 1 snaps the leading edge to the
destination instantly for the longest smear.  Same meaning as Neovide's
`cursor_trail_size'."
  :type 'number
  :safe #'numberp)

(defcustom cursor-comet-minimum-distance 2
  "Minimum movement, in character cells, that starts an animation."
  :type 'number
  :safe #'numberp)

(defcustom cursor-comet-color nil
  "Smear color, or nil to use the current frame's cursor color."
  :type '(choice (const :tag "Cursor color" nil) color)
  :safe (lambda (value) (or (null value) (stringp value))))

(defcustom cursor-comet-frame-interval (/ 1.0 60)
  "Seconds between animation frames."
  :type 'number
  :safe #'numberp)

(defvar cursor-comet--frame nil "Frame being animated.")
(defvar cursor-comet--rect nil
  "Last cursor rectangle as (X Y W H), frame-relative pixels.")
(defvar cursor-comet--corners nil
  "Four corner springs, each a vector [SX SY TX TY START DURATION].")
(defvar cursor-comet--colors nil "Cons of foreground and background RGB.")
(defvar cursor-comet--cells (make-hash-table :test #'equal)
  "Cell to paint-target cache, valid for one layout.")
(defvar cursor-comet--overlays nil)
(defvar cursor-comet-ignored-modes '(ghostel-mode vterm-mode eat-mode term-mode)
  "Major modes where the smear is skipped.
Terminals redraw constantly and trip over its overlays.")

(defvar cursor-comet--timer nil)

;;;; Geometry

(defun cursor-comet--ease (s)
  "Critically damped spring progress at normalized time S, from rest."
  (if (>= s 1) 1.0
    (let ((k (* 6.64 s)))               ; 99% settled at S = 1
      (- 1 (* (+ 1 k) (exp (- k)))))))

(defun cursor-comet--corner-points (rect)
  "Return the four corners of RECT clockwise from top left."
  (pcase-let ((`(,x ,y ,w ,h) rect))
    (list (cons x y) (cons (+ x w) y) (cons (+ x w) (+ y h)) (cons x (+ y h)))))

(defun cursor-comet--positions (now)
  "Return current corner points at time NOW and whether all have settled."
  (let ((done t))
    (cons (mapcar (lambda (c)
                    (let ((s (/ (- now (aref c 4)) (aref c 5))))
                      (when (< s 1) (setq done nil))
                      (let ((e (cursor-comet--ease s)))
                        (cons (+ (aref c 0) (* e (- (aref c 2) (aref c 0))))
                              (+ (aref c 1) (* e (- (aref c 3) (aref c 1))))))))
                  cursor-comet--corners)
          done)))

(defun cursor-comet--retarget (from rect now)
  "Point corner springs from FROM corner points toward RECT at time NOW."
  (let* ((to (cursor-comet--corner-points rect))
         (cx (/ (cl-reduce #'+ (mapcar #'car to)) 4.0))
         (cy (/ (cl-reduce #'+ (mapcar #'cdr to)) 4.0))
         (dx (- cx (/ (cl-reduce #'+ (mapcar #'car from)) 4.0)))
         (dy (- cy (/ (cl-reduce #'+ (mapcar #'cdr from)) 4.0)))
         ;; Rank corners by how far they face the direction of travel.
         (dots (mapcar (lambda (p) (+ (* dx (- (car p) cx)) (* dy (- (cdr p) cy))))
                       to))
         (order (sort (number-sequence 0 3)
                      (lambda (a b) (< (nth a dots) (nth b dots))))))
    (setq cursor-comet--corners
          (cl-loop for f in from
                   for p in to
                   for i from 0
                   for rank = (cl-position i order)
                   collect (vector (car f) (cdr f) (car p) (cdr p) now
                                   (max cursor-comet-frame-interval
                                        (* cursor-comet-animation-length
                                           (- 1 (* (min 1 (max 0 cursor-comet-trail-size))
                                                   (/ rank 3.0))))))))))

(defun cursor-comet--span (points y)
  "Return (XMIN . XMAX) where horizontal line Y crosses polygon POINTS."
  (let (xs)
    (cl-loop for p in points
             for q in (append (cdr points) (list (car points)))
             when (or (and (<= (cdr p) y) (< y (cdr q)))
                      (and (<= (cdr q) y) (< y (cdr p))))
             do (push (+ (car p) (/ (* (- y (cdr p)) (- (car q) (car p)))
                                    (- (cdr q) (cdr p))))
                      xs))
    (when xs (cons (apply #'min xs) (apply #'max xs)))))

(defun cursor-comet--coverage (points left top cw ch cols rows)
  "Rasterize polygon POINTS onto a COLS x ROWS grid of CW x CH cells.
The grid's top-left corner is at LEFT, TOP.  Return a list of
\(COL ROW COVERAGE) with COVERAGE in (0, 1], sampled on three sub-rows
per cell and exact horizontally."
  (let* ((ys (mapcar #'cdr points))
         (r0 (max 0 (floor (- (apply #'min ys) top) ch)))
         (r1 (min (1- rows) (floor (- (apply #'max ys) top) ch)))
         cells)
    (cl-loop for row from r0 to r1
             for acc = (make-hash-table)
             do (dolist (sub '(0.1667 0.5 0.8333))
                  (when-let* ((span (cursor-comet--span
                                     points (+ top (* ch (+ row sub))))))
                    (cl-loop for col from (max 0 (floor (- (car span) left) cw))
                             to (min (1- cols) (floor (- (cdr span) left) cw))
                             for x = (+ left (* col cw))
                             for overlap = (- (min (cdr span) (+ x cw))
                                              (max (car span) x))
                             when (> overlap 0)
                             do (cl-incf (gethash col acc 0)
                                         (/ overlap (* 3.0 cw))))))
             do (maphash (lambda (col cov)
                           (when (> cov 0.04) (push (list col row (min 1 cov)) cells)))
                         acc))
    cells))

;;;; Painting

(defun cursor-comet--target (window x y cw ch)
  "Return what to paint for the cell at text-area pixel X, Y in WINDOW.
Either (real . POS), a buffer character, or (virtual . POS), blank
space past the end of the line ending at POS, or nil."
  (let* ((key (list window x y))
         (hit (gethash key cursor-comet--cells 'none)))
    (if (not (eq hit 'none)) hit
      (puthash
       key
       (let* ((posn (posn-at-x-y (+ x (/ cw 2)) (+ y (/ ch 2)) window))
              (pos (and posn (eq (posn-window posn) window)
                        (null (posn-area posn)) (posn-point posn))))
         (when (integerp pos)
           ;; Offset of the sample inside the glyph found at POS.
           (pcase-let ((`(,ox . ,oy) (posn-object-x-y posn))
                       (`(,gw . ,gh) (or (posn-object-width-height posn)
                                         (cons cw ch))))
             (when (and (<= 0 ox) (<= 0 oy (max gh ch)))
               (with-current-buffer (window-buffer window)
                 (cond ((and (< ox (max gw 1)) (< pos (point-max)))
                        (cons 'real pos))
                       ((or (= pos (point-max)) (eq (char-after pos) ?\n))
                        (cons 'virtual pos))))))))
       cursor-comet--cells))))

(defun cursor-comet--color (amount)
  "Return smear color at coverage AMOUNT."
  (apply #'color-rgb-to-hex
         (append (cl-mapcar (lambda (f b) (+ (* amount f) (* (- 1 amount) b)))
                            (car cursor-comet--colors) (cdr cursor-comet--colors))
                 '(2))))

(defun cursor-comet--overlay (window beg end &rest props)
  "Make an overlay in WINDOW from BEG to END with PROPS."
  (let ((ov (make-overlay beg end (window-buffer window) nil t)))
    (overlay-put ov 'window window)
    (overlay-put ov 'priority 1001)
    (while props (overlay-put ov (pop props) (pop props)))
    (push ov cursor-comet--overlays)))

(defun cursor-comet--paint (points)
  "Paint the smear polygon POINTS onto every window of the animated frame."
  (pcase-let ((`(,tx ,ty ,tw ,th) cursor-comet--rect))
    (dolist (window (window-list cursor-comet--frame nil))
      (pcase-let* ((`(,left ,top ,right ,bottom) (window-inside-pixel-edges window))
                   (cw (window-font-width window))
                   (ch (window-default-line-height window))
                   (real (make-hash-table))
                   (virtual (make-hash-table)))
        (pcase-dolist (`(,col ,row ,cov)
                       (cursor-comet--coverage points left top cw ch
                                               (ceiling (- right left) cw)
                                               (ceiling (- bottom top) ch)))
          (let ((fx (+ left (* col cw) (/ cw 2))) (fy (+ top (* row ch) (/ ch 2))))
            ;; The real cursor is drawn at the destination; leave it alone.
            (unless (and (<= tx fx (+ tx tw)) (<= ty fy (+ ty th)))
              (pcase (cursor-comet--target window (* col cw) (* row ch) cw ch)
                (`(real . ,pos)
                 (puthash pos (max cov (gethash pos real 0)) real))
                (`(virtual . ,pos)
                 (push (cons (* col cw) cov) (gethash pos virtual)))))))
        (maphash (lambda (pos cov)
                   (cursor-comet--overlay window pos (1+ pos)
                                          'face `(:background ,(cursor-comet--color cov))))
                 real)
        (when (> (hash-table-count virtual) 0)
          (let ((indent (with-selected-window window (line-number-display-width t))))
            (maphash
             (lambda (pos cells)
               (let ((str (mapconcat
                           (pcase-lambda (`(,x . ,cov))
                             (concat
                              (propertize " " 'display `(space :align-to (,(- x indent))))
                              (propertize " " 'display `(space :width (,cw))
                                          'face `(:background ,(cursor-comet--color cov)))))
                           (sort cells (lambda (a b) (< (car a) (car b))))
                           "")))
                 ;; Keep the real cursor before the string if point is here.
                 (put-text-property 0 1 'cursor t str)
                 (cursor-comet--overlay window pos pos 'before-string str)))
             virtual)))))))

;;;; Animation

(defun cursor-comet--remove-overlays ()
  "Delete all smear overlays."
  (mapc #'delete-overlay cursor-comet--overlays)
  (setq cursor-comet--overlays nil))

(defun cursor-comet--stop ()
  "Stop the animation and remove the smear."
  (when (timerp cursor-comet--timer)
    (cancel-timer cursor-comet--timer))
  (setq cursor-comet--timer nil
        cursor-comet--corners nil)
  (cursor-comet--remove-overlays))

(defun cursor-comet--tick ()
  "Advance the smear by one animation frame."
  (condition-case nil
      (pcase-let ((`(,points . ,done) (cursor-comet--positions (float-time))))
        (cursor-comet--remove-overlays)
        (if (or done (not (frame-live-p cursor-comet--frame)))
            (cursor-comet--stop)
          (cursor-comet--paint points)))
    (error (cursor-comet--stop))))

(defun cursor-comet--cursor-rect (window)
  "Return the cursor rectangle of WINDOW in frame pixels, or nil."
  (when-let* ((posn (posn-at-point (window-point window) window)))
    (pcase-let ((`(,x . ,y) (posn-x-y posn))
                (`(,w . ,h) (or (posn-object-width-height posn) '(0 . 0)))
                (`(,left ,top . ,_) (window-inside-pixel-edges window)))
      (list (+ left x) (+ top y)
            (if (> w 0) w (window-font-width window))
            (if (> h 0) h (window-default-line-height window))))))

(defun cursor-comet--track ()
  "Start or retarget the smear when the cursor moves."
  (if (apply #'derived-mode-p cursor-comet-ignored-modes)
      (progn (cursor-comet--stop) (setq cursor-comet--rect nil))
  (condition-case nil
      (let* ((window (selected-window))
             (frame (window-frame window))
             (rect (cursor-comet--cursor-rect window))
             (old cursor-comet--rect))
        (unless (eq frame cursor-comet--frame)
          (cursor-comet--stop)
          (setq old nil cursor-comet--frame frame))
        (when (and rect old (not (equal rect old)))
          (let ((cells (/ (sqrt (+ (expt (- (nth 0 rect) (nth 0 old)) 2)
                                   (expt (- (nth 1 rect) (nth 1 old)) 2)))
                          (float (window-font-width window)))))
            (when (or cursor-comet--corners
                      (>= cells cursor-comet-minimum-distance))
              (let ((now (float-time)))
                (cursor-comet--retarget
                 (if cursor-comet--corners
                     (car (cursor-comet--positions now))
                   (cursor-comet--corner-points old))
                 rect now))
              (setq cursor-comet--rect rect
                    cursor-comet--colors
                    (cons (color-name-to-rgb
                           (or cursor-comet-color
                               (frame-parameter frame 'cursor-color)
                               "#4f7cff"))
                          (color-name-to-rgb
                           (or (face-background 'default frame t) "black"))))
              (clrhash cursor-comet--cells)
              (unless cursor-comet--timer
                (setq cursor-comet--timer
                      (run-at-time cursor-comet-frame-interval
                                   cursor-comet-frame-interval
                                   #'cursor-comet--tick)))
              (cursor-comet--tick))))
        (if rect
            (setq cursor-comet--rect rect)
          ;; Point left the screen; measure again once redisplay scrolls.
          (unless (eq this-command 'cursor-comet--track)
            (run-with-idle-timer 0 nil (lambda ()
                                         (let ((this-command 'cursor-comet--track))
                                           (cursor-comet--track)))))))
    (error (cursor-comet--stop)))))

;;;###autoload
(define-minor-mode cursor-comet-mode
  "Toggle Neovide-style animated cursor smear globally."
  :global t
  :group 'cursor-comet
  (cursor-comet--stop)
  (setq cursor-comet--rect nil cursor-comet--frame nil)
  (if cursor-comet-mode
      (progn
        (add-hook 'post-command-hook #'cursor-comet--track)
        (add-hook 'minibuffer-setup-hook #'cursor-comet--track))
    (remove-hook 'post-command-hook #'cursor-comet--track)
    (remove-hook 'minibuffer-setup-hook #'cursor-comet--track)))

(provide 'cursor-comet)

;;; cursor-comet.el ends here
