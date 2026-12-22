;;; cursor-comet-test.el --- Tests for cursor-comet -*- lexical-binding: t; -*-

(require 'ert)
(require 'cursor-comet)

(ert-deftest cursor-comet-geometry ()
  ;; Spring starts at 0, settles at 1, is monotonic.
  (should (= 0 (cursor-comet--ease 0)))
  (should (= 1 (cursor-comet--ease 1)))
  (should (< (cursor-comet--ease 0.3) (cursor-comet--ease 0.6)))
  ;; A 2x1-cell rect covers exactly two full cells.
  (let ((rect (cursor-comet--corner-points '(10 0 20 10))))
    (should (equal (sort (cursor-comet--coverage rect 0 0 10 10 10 10)
                         (lambda (a b) (< (car a) (car b))))
                   '((1 0 1) (2 0 1)))))
  ;; Moving right: right-hand corners lead, left-hand ones trail.
  (let ((cursor-comet-animation-length 0.1) (cursor-comet-trail-size 1))
    (cursor-comet--retarget (cursor-comet--corner-points '(0 0 10 10))
                            '(100 0 10 10) 0)
    (should (< (aref (nth 1 cursor-comet--corners) 5)
               (aref (nth 0 cursor-comet--corners) 5)))
    (let ((mid (car (cursor-comet--positions 0.03))))
      (should (> (car (nth 1 mid)) (car (nth 0 mid)))))))

(ert-deftest cursor-comet-duration-still-works ()
  "The 0.1.0 option name sets the 0.2.0 option."
  (let ((old cursor-comet-animation-length))
    (unwind-protect
        (progn
          (set 'cursor-comet-duration 0.18)
          (should (= cursor-comet-animation-length 0.18)))
      (setq cursor-comet-animation-length old))))

(ert-deftest cursor-comet-mode-tracks-minibuffer-entry ()
  (unwind-protect
      (progn
        (cursor-comet-mode 1)
        (should (memq #'cursor-comet--track
                      (default-value 'minibuffer-setup-hook))))
    (cursor-comet-mode -1))
  (should-not (memq #'cursor-comet--track
                    (default-value 'minibuffer-setup-hook))))

(provide 'cursor-comet-test)

;;; cursor-comet-test.el ends here
