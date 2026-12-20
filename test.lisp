;;;; test.lisp --- The csvdt package: arguments, the lines given to csvdt, and runs of a real csvdt.
;;;; Copyright (C) 2025-2026 Michael A Jones.  GPL-3.0-or-later; see LICENSE.
;;;;
;;;; The runs need a csvdt: $CSVDT, else the one on the PATH; without one,
;;;; they are skipped.

(in-package #:tuatara.tests)

(defparameter *csvdt-test-root* (make-pathname :name nil :type nil :defaults *load-truename*)
  "The package's directory, where its source and README are.")

(define-test csvdt
  :description "The csvdt package: command lines split as a shell splits them, options read from csvdt itself,
the lines of a selection told to csvdt, and csvdt run over a buffer, a selection and banked lines.")

(defparameter *csvdt-test-program*
  (or (uiop:getenv "CSVDT") (tuatara.io:find-program "csvdt"))
  "The csvdt the tests run, or NIL when there is none.")

(defparameter *csvdt-test-source*
  (merge-pathnames "csvdt.lisp" (or *load-truename* *default-pathname-defaults*))
  "The package's source, beside these tests.")

(defmacro with-csvdt (() &body body)
  "Run BODY with *CSVDT-PROGRAM* the csvdt the tests run, its options kept as a
session that has opened a CSV file keeps them, or skip it without one."
  `(if (null *csvdt-test-program*)
       (skip "No csvdt to run: set CSVDT or put csvdt on the PATH" (true nil))
       ;; set, not bound: a binding holds on this thread only, so the threads asking csvdt for its options
       ;; would ask the csvdt of the PATH and keep its options where the editor does not look
       (let ((was-program csvdt::*csvdt-program*) (was-cache csvdt::*csvdt-options-cache*))
         (setf csvdt::*csvdt-program* *csvdt-test-program* csvdt::*csvdt-options-cache* nil)
         (unwind-protect (let ((csvdt::*csvdt-history* '()))
                           (csvdt::csvdt-option-records :interruptible nil)
                           ,@body)
           (setf csvdt::*csvdt-program* was-program csvdt::*csvdt-options-cache* was-cache)))))

(defun csvdt-test-rope (text)
  "TEXT as a rope."
  (tuatara.text:string->rope text))

(define-test (csvdt csvdt-split-arguments)
  (flet ((split (line) (csvdt::csvdt-split-arguments line)))
    ;; a comma stays inside its argument
    (is equal '("-H" "-p" "-a" "1,0" "-i" "0,replace") (split "-H -p -a 1,0 -i 0,replace"))
    (is equal '("-o0,+02:00") (split "-o0,+02:00"))
    ;; either quote, each holding what the other cannot
    (is equal '("--print-delimiter" " ") (split "--print-delimiter \" \""))
    (is equal '("--comment" "#") (split "--comment '#'"))
    (is equal '("--print-delimiter" "'") (split "--print-delimiter \"'\""))
    (is equal '("--print-delimiter" "\"") (split "--print-delimiter '\"'"))
    ;; the shell's escapes in double quotes, none in single ones
    (is equal (list (string #\Tab)) (split "\"\\t\""))
    (is equal '("C:\\data") (split "'C:\\data'"))
    (fail (split "\"C:\\data\""))
    ;; a backslash outside quotes is itself
    (is equal '("C:\\Users\\x") (split "C:\\Users\\x"))
    ;; every space a shell splits on, a pasted newline too
    (is equal '("-H" "--arr") (split (format nil "-H~%--arr~%")))
    (fail (split "-H \"open"))))

(define-test (csvdt csvdt-option-lists)
  (let ((records (csvdt::csvdt-parse-option-list
                  (format nil
                          "# csvdt-option-list 1~%# short	long	value	separator	value-name~%-H	--has-header	none	none	~%-f	--flexible	optional	equals	keep~%"))))
    (is = 2 (length records))
    (is equal "--flexible" (getf (second records) :long))
    (is equal "equals" (getf (second records) :separator)))
  ;; a format not known, or no list at all: declined, for --help to be read instead
  (false (csvdt::csvdt-parse-option-list (format nil "# csvdt-option-list 2~%-H	--has-header	none	none~%")))
  (false (csvdt::csvdt-parse-option-list ""))
  ;; the --help fallback: options at the start of a line, the first of each
  (let ((records (csvdt::csvdt-parse-help
                  (format nil
                          "Options:~%  -H, --has-header  first row~%      --trim <T>  how~%      --trim again in prose~%"))))
    (is equal '("--has-header" "--trim") (mapcar (lambda (r) (getf r :long)) records))
    (is equal "-H" (getf (first records) :short))
    (false (getf (first records) :value))))

(define-test (csvdt csvdt-lines-told-to-csvdt)
  ;; part of a line takes the whole line; an end at a line's start stops there
  (let ((rope (csvdt-test-rope (format nil "ab,c~%de,f~%gh,i~%"))))
    (is equal (cons 0 10) (csvdt::csvdt-whole-lines rope 2 7))
    (is equal (cons 5 10) (csvdt::csvdt-whole-lines rope 5 10))
    ;; ranges are made one list in order, those that touch one, and kept inside what csvdt is given
    (is equal '((0 . 10)) (csvdt::csvdt-settle rope '(0 . 15) '((5 . 10) (0 . 5))))
    (is equal '((5 . 10)) (csvdt::csvdt-settle rope '(5 . 10) '((0 . 15))))
    (is equal '(nil t) (multiple-value-list (csvdt::csvdt-settle rope '(5 . 10) '((0 . 4)))))
    ;; the lines, counted from 1 at the start of the input
    (is string= "1-2" (csvdt::csvdt-lines-argument rope 0 '((0 . 10))))
    (is string= "2" (csvdt::csvdt-lines-argument rope 0 '((5 . 10))))
    (is string= "1,3" (csvdt::csvdt-lines-argument rope 0 '((0 . 5) (10 . 15))))
    ;; a narrowing starting at the second line makes it line 1
    (is string= "1,2" (csvdt::csvdt-lines-argument rope 5 '((5 . 10) (10 . 15))))
    (is string= "2" (csvdt::csvdt-lines-argument rope 5 '((10 . 15)))))
  ;; a last line with no newline is a line
  (is string= "2" (csvdt::csvdt-lines-argument (csvdt-test-rope (format nil "a~%b")) 0 '((2 . 3))))
  ;; many stretches are counted through one piece, not one made for each
  (let* ((rope (csvdt-test-rope (format nil "~{~a~%~}" (loop for i below 200 collect i))))
         (ranges (loop for at = 0 then (+ at (length (format nil "~d~%" i))) for i below 200
                       when (evenp i) collect (cons at (+ at (length (format nil "~d~%" i))))))
         (expected (format nil "~{~d~^,~}" (loop for i from 1 to 200 by 2 collect i)))
         (before (sb-ext:get-bytes-consed))
         (told (csvdt::csvdt-lines-argument rope 0 ranges))
         (consed (- (sb-ext:get-bytes-consed) before)))
    (is string= expected told)
    (true (< consed 1000000) "~:d octets made" consed)))

(define-test (csvdt csvdt-narrowing-cuts-lines)
  (let ((rope (csvdt-test-rope (format nil "ab,c~%de,f~%gh,i~%"))))
    (is eq nil (csvdt::csvdt-cut-note rope '(5 . 10) '((5 . 10))))
    (true (search "first line" (csvdt::csvdt-cut-note rope '(7 . 10) '((7 . 10)))))
    (true (search "last line" (csvdt::csvdt-cut-note rope '(5 . 8) '((5 . 8)))))
    (true (search "first and last" (csvdt::csvdt-cut-note rope '(7 . 8) '((7 . 8)))))
    ;; the end matters only when the ranges reach it
    (is eq nil (csvdt::csvdt-cut-note rope '(5 . 8) '((5 . 6))))))

(define-test (csvdt csvdt-run-arguments)
  ;; --lines goes before the arguments, naming the lines counted from the start of the input
  (let ((rope (csvdt-test-rope (format nil "ab~%cd~%"))))
    (is equal '("--lines" "2" "-H") (csvdt::csvdt-run-arguments
                                     (csvdt::make-csvdt-job :rope rope :input '(0 . 6) :ranges '((3 . 6))
                                                            :arguments '("-H"))))
    (is equal '("-H") (csvdt::csvdt-run-arguments
                       (csvdt::make-csvdt-job :rope rope :input '(0 . 6) :arguments '("-H"))))))

(define-test (csvdt csvdt-widening-note)
  (multiple-value-bind (lines said)
      (csvdt::csvdt-widening-note (format nil "csvdt: '--lines' widened to whole records, taking lines 2-3~%other"))
    (is string= "2-3" lines)
    (is string= "other" said))
  (is equal '(nil "csvdt: bad") (multiple-value-list (csvdt::csvdt-widening-note "csvdt: bad"))))

(define-test (csvdt csvdt-lines-shown)
  ;; csvdt counts lines from 1; a person counting from 0 sees each one less
  (let ((tuatara-user:*line-number-start* 1))
    (is string= "2-3,9" (csvdt::csvdt-lines-shown "2-3,9"))
    (is eq nil (csvdt::csvdt-lines-shown nil)))
  (let ((tuatara-user:*line-number-start* 0))
    (is string= "1-2,8" (csvdt::csvdt-lines-shown "2-3,9"))
    (is string= "0" (csvdt::csvdt-lines-shown "1"))))

(define-test (csvdt csvdt-version-needed)
  ;; one older than the first that reads --lines is refused in words, once its options have been asked
  (with-test-directory (dir)
    (unless (eq :ready (tuatara.io:sandbox-status)) (skip "no sandbox here"))
    (let ((program (namestring (merge-pathnames "csvdt" dir)))
          (was-program csvdt::*csvdt-program*) (was-cache csvdt::*csvdt-options-cache*))
      (flet ((said (version)
               (with-open-file (o program :direction :output :if-exists :supersede)
                 (format o "#!/bin/sh~%case \"$1\" in~%--version) echo '~a';;~%~
                            *) printf '# csvdt-option-list 1\\n-H\\t--has-header\\t\\t\\n';;~%esac~%" version))
               (sb-posix:chmod program #o755)
               (setf csvdt::*csvdt-options-cache* nil)
               (tuatara.runtime:wait-until
                (let ((job (csvdt::csvdt-ask-options-soon)))
                  (lambda () (not (eq :running (tuatara.runtime:job-status job)))))
                30)
               (handler-case (progn (csvdt::csvdt-program) "")
                 (error (e) (princ-to-string e)))))
        (unwind-protect
             (progn
               (setf csvdt::*csvdt-program* program)
               (dolist (version '("csvdt 1.1.9+2026.10.abc (IANA tzdata 2026f)" "csvdt 0.9.0"))
                 (true (search "needs csvdt 1.2.0 or later" (said version))))
               (dolist (version '("csvdt 1.2.0+2026.11.e29952d (IANA tzdata 2026f)" "csvdt 1.10.0" "csvdt 2.0.1"))
                 (is string= "" (said version))))
          (setf csvdt::*csvdt-program* was-program csvdt::*csvdt-options-cache* was-cache))))))

(define-test (csvdt csvdt-named-is-out)
  ;; the newest csvdt the package names is no newer than the one kept beside it, so that it can be had
  (flet ((version-in (file pattern)
           (cl-ppcre:register-groups-bind (version)
               (pattern (alexandria:read-file-into-string (merge-pathnames file *csvdt-test-root*)))
             (tuatara.text:software-version-numbers version))))
    (true (tuatara.text:software-version-at-least-p
           (version-in "engine/Cargo.toml" "(?m)^version = \"([0-9.]+)\"")
           (version-in "csvdt.lisp" ":newest \"([0-9.]+)\"")))))

(define-test (csvdt csvdt-option-names)
  (with-csvdt ()
    ;; the one option this package names is one csvdt reports
    (let ((reported (csvdt::csvdt-options)))
      (true (member "--lines" reported :test #'string=) "--lines is not an option csvdt reports")
      ;; an option whose value must be joined with = is offered with it
      (true (member "--flexible=" reported :test #'string=)))))

(define-test (csvdt csvdt-names-no-other-option)
  ;; options are csvdt's to report: none but --lines is named in the package
  (with-csvdt ()
    (let* ((source (alexandria:read-file-into-string *csvdt-test-source*))
           (allowed '("--list-options" "--help" "--version" "--lines")))
      (dolist (option (csvdt::csvdt-options))
        (let ((option (string-right-trim "=" option)))
          (unless (or (member option allowed :test #'string=) (< (length option) 3))
            (false (cl-ppcre:scan (format nil "[^A-Za-z0-9-]~a[^A-Za-z0-9-]" (cl-ppcre:quote-meta-chars option)) source)
                   "~a is named in csvdt.lisp" option)))))))

(defparameter *csvdt-test-text*
  (format nil "ts,x~%2026-07-25T12:00:00+02:00,a~%2026-07-26T12:00:00+02:00,b~%2026-07-27T12:00:00+02:00,c~%")
  "A buffer with a header and a timestamp: without a conversion, -H -p and no
arguments at all would give the same output.")

(defparameter *csvdt-test-utc*
  (format nil "to_utc,x~%2026-07-25T10:00:00+00:00,a~%2026-07-26T10:00:00+00:00,b~%2026-07-27T10:00:00+00:00,c~%")
  "*CSVDT-TEST-TEXT* with its timestamps put in UTC, as -H -p -u0 -i 0,replace gives it.")

(defun csvdt-test-output ()
  "The text of *csvdt output*, once the runs started have ended and been taken in."
  (loop while (find-if #'tuatara.runtime:job-running-p tuatara.runtime:*jobs*) do (sleep 0.01))
  (let ((out (tuatara.buffer:find-buffer "*csvdt output*")))
    (and out (tuatara.buffer:buffer-string out))))

(defun csvdt-test-forget-output ()
  "Kill *csvdt output*, so that a run is seen to make it."
  (let ((old (tuatara.buffer:find-buffer "*csvdt output*")))
    (when old (tuatara.buffer:kill-buffer old))))

(defun csvdt-test-run (keys &rest options)
  "Run KEYS in a session (RUN-KEYS-IN-TURNS takes OPTIONS), *csvdt output*
killed first, and two turns more for csvdt's options asked and its run begun
after them to be taken in; the frontend, the editor and the output."
  (csvdt-test-forget-output)
  (multiple-value-bind (f editor)
      (apply #'run-keys-in-turns (list keys (lambda ()) (lambda ())) :text *csvdt-test-text* options)
    (values f editor (csvdt-test-output))))

(define-test (csvdt csvdt-run-buffer)
  (with-csvdt ()
    ;; the arguments offered, selected, typed over
    (multiple-value-bind (f editor out)
        (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET - H SPC - p SPC - u 0 SPC - i SPC 0 , r e p l a c e RET")
      (declare (ignore editor))
      (is string= *csvdt-test-utc* out)
      (true (tuatara.frontend.fake:fake-frame-showing f "csvdt -H -p -u0 -i 0,replace: 4 lines")))
    ;; RET runs the arguments offered as they are
    (multiple-value-bind (f editor out) (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET RET")
      (declare (ignore f editor))
      (is string= *csvdt-test-text* out))
    ;; the right arrow keeps them, to add to
    (multiple-value-bind (f editor out)
        (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET <right> SPC - u 0 SPC - i SPC 0 , r e p l a c e RET")
      (declare (ignore f editor))
      (true (search "10:00:00+00:00" out)))
    ;; the source is never changed
    (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET - H SPC - u 0 RET")
    (is string= *csvdt-test-text* (tuatara.buffer:buffer-string (tuatara.buffer:find-buffer "*scratch*")))))

(define-test (csvdt csvdt-options-asked-as-a-csv-buffer-opens)
  ;; a buffer turning to CSV mode has csvdt's options asked in the background, once while they are kept;
  ;; with no csvdt to ask, the buffer opens all the same and nothing is asked
  (let ((started '()) (kept nil))
    (sb-int:encapsulate 'tuatara:start-job-thread 'held
                        (lambda (f job work &rest arguments)
                          (declare (ignore f work arguments))
                          (push job started)))
    (sb-int:encapsulate 'csvdt::csvdt-options-kept-p 'told (lambda (f) (declare (ignore f)) kept))
    (unwind-protect
         (flet ((open-csv (name)
                  (let ((buffer (tuatara.buffer:make-buffer name :text "a,b")))
                    (unwind-protect (tuatara.modes:set-major-mode buffer 'tuatara:csv-mode)
                      (tuatara.buffer:kill-buffer buffer)))))
           (open-csv "csvdt asked")
           (is = 1 (count-if #'csvdt::csvdt-options-job-p started))
           (setf kept t)
           (open-csv "csvdt kept")
           (is = 1 (count-if #'csvdt::csvdt-options-job-p started))
           (sb-int:unencapsulate 'csvdt::csvdt-options-kept-p 'told)
           (let ((csvdt::*csvdt-program* "no-such-csvdt-program") (csvdt::*csvdt-options-cache* nil))
             (open-csv "csvdt missing"))
           (is = 1 (count-if #'csvdt::csvdt-options-job-p started)))
      (sb-int:unencapsulate 'csvdt::csvdt-options-kept-p 'told)
      (sb-int:unencapsulate 'tuatara:start-job-thread 'held))))

(defmacro with-fake-csvdt ((&optional (program (gensym))) &body body)
  "Run BODY with *CSVDT-PROGRAM* a script that answers --version, --list-options and --help and copies its
input, so that a run needs no real csvdt; its options not yet kept."
  `(with-test-directory (dir)
     (let ((,program (namestring (merge-pathnames "csvdt" dir))))
       (with-open-file (o ,program :direction :output :if-exists :supersede)
         (format o "#!/bin/sh~%case \"$1\" in~%--version) echo 'csvdt 1.2.0';;~%~
                    --list-options) printf '# csvdt-option-list 1\\n-H\\t--has-header\\t\\t\\n';;~%~
                    --help) echo '  -H, --has-header';;~%*) cat;;~%esac~%"))
       (sb-posix:chmod ,program #o755)
       ;; set, not bound: the threads asking csvdt see the program and keep its options where the editor looks
       (let ((was-program csvdt::*csvdt-program*) (was-cache csvdt::*csvdt-options-cache*))
         (setf csvdt::*csvdt-program* ,program csvdt::*csvdt-options-cache* nil)
         (unwind-protect (let ((csvdt::*csvdt-history* '())) ,@body)
           (setf csvdt::*csvdt-program* was-program csvdt::*csvdt-options-cache* was-cache))))))

(define-test (csvdt csvdt-asks-its-options-in-the-background)
  ;; a run, the help and the version with nothing kept never wait for csvdt on the editor's thread
  (with-fake-csvdt ()
    (let ((waited '()))
      (sb-int:encapsulate 'csvdt::csvdt-output-of 'watched
                          (lambda (f arguments &key (interruptible t))
                            (when interruptible (push arguments waited))
                            (funcall f arguments :interruptible interruptible)))
      (unwind-protect
           (flet ((ask (keys)
                    (setf csvdt::*csvdt-options-cache* nil)
                    (prog1 (multiple-value-list (csvdt-test-run keys))
                      (is equal '() waited))))
             ;; and each does its work in the end
             (is string= *csvdt-test-text* (third (ask "M-x c s v d t - r u n - b u f f e r RET RET")))
             (ask "M-x c s v d t - h e l p RET")
             (let ((help (tuatara.buffer:find-buffer "*csvdt help*")))
               (true (and help (search "--has-header" (tuatara.buffer:buffer-string help)))))
             (true (tuatara.frontend.fake:fake-frame-showing (first (ask "M-x c s v d t - v e r s i o n RET"))
                                                             "csvdt 1.2.0")))
        (sb-int:unencapsulate 'csvdt::csvdt-output-of 'watched)))))

(define-test (csvdt csvdt-help-shows-key-marks-as-codes)
  ;; the program's own words are never read as the marks of keys
  (with-fake-csvdt ()
    (sb-int:encapsulate 'csvdt::csvdt-help-text 'marked
                        (lambda (f &rest arguments)
                          (declare (ignore f arguments))
                          (format nil "odd ~a help ~a here" (code-char #xFDD0) (code-char #xFDD1))))
    (unwind-protect
         (progn
           (csvdt-test-run "M-x c s v d t - h e l p RET")
           (let ((text (tuatara.buffer:buffer-string (tuatara.buffer:find-buffer "*csvdt help*"))))
             (false (find (code-char #xFDD0) text))
             (false (find (code-char #xFDD1) text))
             (true (search "<FDD0>" text))))
      (sb-int:unencapsulate 'csvdt::csvdt-help-text 'marked))))

(defmacro with-options-asked-again ((function) &body body)
  "Run BODY with FUNCTION, called with the buffer's text as csvdt's options are taken in, run just before
that is done."
  `(progn
     (sb-int:encapsulate 'tuatara:work-later 'meddled
                         (lambda (f buffer words work then &rest more)
                           (apply f buffer words work
                                  (lambda (records) (funcall ,function) (funcall then records)) more)))
     (unwind-protect (progn ,@body)
       (sb-int:unencapsulate 'tuatara:work-later 'meddled))))

(define-test (csvdt csvdt-run-after-the-options-are-asked-keeps-its-input)
  ;; a narrowing changed while the options are asked leaves the run refused, not run over the other part
  (with-fake-csvdt ()
    (with-options-asked-again ((lambda ()
                                 (let ((b (tuatara.buffer:find-buffer "*scratch*")))
                                   (tuatara.buffer:narrow-buffer b 0 5))))
      (let ((out (nth-value 2 (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET RET"))))
        (false out)))))

(define-test (csvdt csvdt-options-changed-while-asked-are-asked-again-in-the-background)
  ;; csvdt replaced between the ask and the run: the options are asked again as they were, never on the
  ;; editor's thread
  (with-fake-csvdt ()
    (let ((waited '()) (times 0))
      (sb-int:encapsulate 'csvdt::csvdt-output-of 'watched
                          (lambda (f arguments &key (interruptible t))
                            (when interruptible (push arguments waited))
                            (funcall f arguments :interruptible interruptible)))
      (unwind-protect
           (with-options-asked-again ((lambda () (when (= 1 (incf times)) (setf csvdt::*csvdt-options-cache* nil))))
             (is string= *csvdt-test-text*
                 (nth-value 2 (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET RET")))
             (is equal '() waited)
             (is = 2 times))
        (sb-int:unencapsulate 'csvdt::csvdt-output-of 'watched)))))

;; csvdt changing under every ask: the run is refused once asked twice, not asked again without end. Clearing stops
;; after six asks so that, should the run ask on regardless, the test ends and says so.
(define-test (csvdt csvdt-options-never-kept-refuse-the-run)
  (with-fake-csvdt ()
    (let ((times 0))
      (with-options-asked-again ((lambda () (when (<= (incf times) 6) (setf csvdt::*csvdt-options-cache* nil))))
        (false (nth-value 2 (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET RET")))
        (is = 2 times)))))

(define-test (csvdt csvdt-history-is-capped)
  (with-fake-csvdt ()
    (let ((csvdt::*csvdt-history-most* 2))
      (dolist (arguments '("-H" "-p" "-u 0"))
        (csvdt-test-run (format nil "M-x c s v d t - r u n - b u f f e r RET ~a RET"
                                (format nil "~{~a~^ ~}"
                                        (map 'list (lambda (c) (if (char= c #\Space) "SPC" (string c))) arguments)))))
      (is equal '("-u 0" "-p") csvdt::*csvdt-history*))))

(define-test (csvdt csvdt-history-of-none-is-kept-empty)
  (with-fake-csvdt ()
    (let ((csvdt::*csvdt-history-most* 0))
      (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET - H RET")
      (is equal '() csvdt::*csvdt-history*))))

(define-test (csvdt csvdt-keys-in-csv-mode)
  (with-csvdt ()
    ;; C-c v r in a CSV buffer runs over the whole of it
    (multiple-value-bind (f editor out)
        (csvdt-test-run "C-c v r - H SPC - p SPC - u 0 SPC - i SPC 0 , r e p l a c e RET" :mode 'tuatara:csv-mode)
      (declare (ignore f editor))
      (is string= *csvdt-test-utc* out)
      (true (typep (tuatara:buffer-major-mode (tuatara.buffer:find-buffer "*csvdt output*")) 'tuatara:csv-mode)))))

(define-test (csvdt csvdt-completion-and-history)
  (with-csvdt ()
    ;; TAB completes the option before the cursor from those csvdt reports
    (multiple-value-bind (f editor out)
        (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET - - h a s TAB SPC - p RET")
      (declare (ignore editor))
      (is string= *csvdt-test-text* out)
      (true (tuatara.frontend.fake:fake-frame-showing f "csvdt --has-header -p: 4 lines")))
    ;; M-p brings back the line run before
    (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET - H SPC - p SPC - u 0 SPC - i SPC 0 , r e p l a c e RET")
    (multiple-value-bind (f editor out) (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET M-p RET")
      (declare (ignore f editor))
      (is string= *csvdt-test-utc* out))
    (is equal "-H -p -u0 -i 0,replace" (first csvdt::*csvdt-history*))))

;; the lines a run takes and what C-c v ? says, from the counts of the buffer's lines
(define-test (csvdt csvdt-lines-from-the-counts)
  (let* ((text (format nil "ab,c~%de,f~%gh,i~%jk"))
         (rope (csvdt-test-rope text))
         (buffer (tuatara.buffer:make-buffer "*csvdt lines*" :text text)))
    (unwind-protect
         (progn
           ;; as many as counting the text gives, a narrowing's first line being line 1
           (loop for (start ranges) in '((0 ((0 . 10))) (0 ((5 . 10))) (0 ((0 . 5) (10 . 15))) (5 ((5 . 10) (10 . 15)))
                                         (5 ((10 . 15))) (0 ((15 . 17))) (0 ((0 . 5) (15 . 17))))
                 do (is string= (csvdt::csvdt-lines-argument rope start ranges)
                        (csvdt::csvdt-known-lines-argument buffer start ranges) "~a from ~d" ranges start))
           (is = 3 (csvdt::csvdt-line-total-known buffer '((0 . 5) (10 . 17))))
           ;; not known yet, as while a large file is counted: nothing waits for the count
           (sb-int:encapsulate 'tuatara:buffer-known-line-number 'not-yet
                               (lambda (function buffer byte) (declare (ignore function buffer byte)) nil))
           (unwind-protect
                (progn
                  (false (csvdt::csvdt-known-lines-argument buffer 0 '((0 . 5))))
                  (false (csvdt::csvdt-line-total-known buffer '((0 . 5))))
                  (is string= "2 stretches, the lines still being counted"
                      (csvdt::csvdt-describe-ranges buffer '((0 . 5) (10 . 15)))))
             (sb-int:unencapsulate 'tuatara:buffer-known-line-number 'not-yet)))
      (tuatara.buffer:kill-buffer buffer)))
  ;; a run over a selection reads none of the text to find its lines once they are counted
  (with-csvdt ()
    (let ((counted 0))
      (sb-int:encapsulate 'csvdt::csvdt-newlines-between 'counted
                          (lambda (function &rest arguments) (incf counted) (apply function arguments)))
      (unwind-protect
           (multiple-value-bind (f editor out)
               (csvdt-test-run "M-x c s v d t - r u n - r e g i o n RET - H SPC - p RET" :point 33 :mark 61)
             (declare (ignore f editor))
             (is string= (format nil "ts,x~%2026-07-26T12:00:00+02:00,b~%") out))
        (sb-int:unencapsulate 'csvdt::csvdt-newlines-between 'counted))
      (is = 0 counted))))

(define-test (csvdt csvdt-run-region-takes-the-header)
  (with-csvdt ()
    ;; from the middle of the first row to the middle of the second: both rows, whole, the header from csvdt
    (multiple-value-bind (f editor out)
        (csvdt-test-run
         "M-x c s v d t - r u n - r e g i o n RET - H SPC - p SPC - u 0 SPC - i SPC 0 , r e p l a c e RET"
         :point 12 :mark 40)
      (declare (ignore editor))
      (is string= (format nil "to_utc,x~%2026-07-25T10:00:00+00:00,a~%2026-07-26T10:00:00+00:00,b~%") out)
      (true (tuatara.frontend.fake:fake-frame-showing f "selection widened to whole lines")))
    ;; without a header asked for, there is none to print
    (multiple-value-bind (f editor out)
        (csvdt-test-run
         "M-x c s v d t - r u n - r e g i o n RET - u 0 SPC - i SPC 0 , r e p l a c e RET"
         :point 33 :mark 61)
      (declare (ignore f editor))
      (is string= (format nil "2026-07-26T10:00:00+00:00,b~%") out))))

(defparameter *csvdt-test-commented*
  (format nil "# exported,\"by~%name,v~%x,1~%y,2~%")
  "A comment line holding a quote, a header and two rows.")

(define-test (csvdt csvdt-comment-option-leaves-records-to-csvdt)
  (with-csvdt ()
    (flet ((run (keys &rest options)
             (csvdt-test-forget-output)
             (apply #'run-keys-in-turns (list keys) :text *csvdt-test-commented* :width 140 options)
             (csvdt-test-output)))
      ;; the whole buffer, csvdt skipping the comment
      (is equal (format nil "name,v~%x,1~%y,2~%")
          (run "M-x c s v d t - r u n - b u f f e r RET - - c o m m e n t SPC ' # ' SPC - H SPC - p RET"))
      ;; a row below the comment, in either spelling: the header is csvdt's, the quote in the comment is no field
      (dolist (arguments '("- - c o m m e n t SPC ' # ' SPC - H SPC - p" "- - c o m m e n t = # SPC - H SPC - p"))
        (is equal (format nil "name,v~%y,2~%")
            (run (format nil "M-x c s v d t - r u n - r e g i o n RET ~a RET" arguments) :point 26 :mark 29)))
      ;; banked lines the same
      (csvdt-test-forget-output)
      (run-keys (list (lambda () (tuatara.defaults::bank-span (tuatara.command:current-buffer) (cons 22 26)))
                      "M-x c s v d t - r u n - b a n k e d RET - - c o m m e n t = # SPC - H SPC - p RET")
                :text *csvdt-test-commented* :width 140)
      (is equal (format nil "name,v~%x,1~%") (csvdt-test-output)))))

(defparameter *csvdt-test-spanning*
  (format nil "h,v~%1,\"a~%b\"~%2,c~%")
  "A header and two rows, the first holding a line end in a quoted field.")

(define-test (csvdt csvdt-widens-to-whole-records)
  (with-csvdt ()
    (csvdt-test-forget-output)
    ;; the second line of the first row picked, inside its quoted field: csvdt takes the whole row and says so
    (multiple-value-bind (f editor)
        (run-keys-in-turns (list "M-x c s v d t - r u n - r e g i o n RET - H SPC - p RET")
                           :text *csvdt-test-spanning* :width 140 :point 10 :mark 12)
      (declare (ignore editor))
      (is equal (format nil "h,v~%1,\"a~%b\"~%") (csvdt-test-output))
      (true (tuatara.frontend.fake:fake-frame-showing f "widened to whole records: lines 2-3")))
    ;; counting lines from 0, the same lines are 1-2
    (csvdt-test-forget-output)
    (let ((tuatara-user:*line-number-start* 0))
      (multiple-value-bind (f editor)
          (run-keys-in-turns (list "M-x c s v d t - r u n - r e g i o n RET - H SPC - p RET")
                             :text *csvdt-test-spanning* :width 140 :point 10 :mark 12)
        (declare (ignore editor))
        (true (tuatara.frontend.fake:fake-frame-showing f "widened to whole records: lines 1-2"))))))

(defun csvdt-test-widest-text (width)
  "A header, one record of WIDTH fields and WIDTH records of one field: -f=widest
pads every record to the wide one, so what csvdt writes grows as WIDTH squared."
  (with-output-to-string (s)
    (format s "a,b~%~{~d~^,~}~%" (alexandria:iota width))
    (dotimes (i width) (format s "0~%"))))

(define-test (csvdt csvdt-output-limited)
  (with-csvdt ()
    (let ((text (csvdt-test-widest-text 300))
          (keys "M-x c s v d t - r u n - b u f f e r RET - H SPC - p SPC - f = w i d e s t RET"))
      ;; within the limit the padded output is shown
      (csvdt-test-forget-output)
      (run-keys-in-turns (list keys) :text text)
      (true (< (* 50 (length text)) (length (csvdt-test-output))))
      ;; past it csvdt is ended, the echo area says so and nothing is shown
      (csvdt-test-forget-output)
      (let ((multiple csvdt::*csvdt-output-multiple*) (least csvdt::*csvdt-least-output-limit*))
        (setf csvdt::*csvdt-output-multiple* 2 csvdt::*csvdt-least-output-limit* 0)
        (unwind-protect
             (multiple-value-bind (f editor)
                 (run-keys-in-turns (list keys) :text text :width 200)
               (declare (ignore editor))
               (is eq nil (csvdt-test-output))
               (true (tuatara.frontend.fake:fake-frame-showing f "csvdt was ended: it wrote more than")))
          (setf csvdt::*csvdt-output-multiple* multiple csvdt::*csvdt-least-output-limit* least)))
      ;; nor more than the editor's memory may spare, whatever the multiple and the floor say
      (csvdt-test-forget-output)
      (sb-int:encapsulate 'tuatara:heap-budget 'csvdt-small-heap
                          (lambda (function &rest arguments)
                            (declare (ignore function arguments))
                            1000))
      (unwind-protect
           (multiple-value-bind (f editor) (run-keys-in-turns (list keys) :text text :width 200)
             (declare (ignore editor))
             (is eq nil (csvdt-test-output))
             (true (tuatara.frontend.fake:fake-frame-showing f "csvdt was ended: it wrote more than")))
        (sb-int:unencapsulate 'tuatara:heap-budget 'csvdt-small-heap)))))

(define-test (csvdt csvdt-crlf)
  (with-csvdt ()
    ;; a buffer ending its lines with CR LF reaches csvdt with LF alone
    (csvdt-test-forget-output)
    (run-keys-in-turns (list
                        "M-x c s v d t - r u n - b u f f e r RET - H SPC - p SPC - u 0 SPC - i SPC 0 , r e p l a c e RET")
                       :text (format nil "ts,x~a~%2026-07-25T12:00:00+02:00,a~a~%" #\Return #\Return) :crlf t)
    (is string= (format nil "to_utc,x~%2026-07-25T10:00:00+00:00,a~%") (csvdt-test-output))))

(define-test (csvdt csvdt-run-banked)
  (with-csvdt ()
    (csvdt-test-forget-output)
    ;; the first and third rows banked: sent as one file, the header in front, the row between left out
    (multiple-value-bind (f editor)
        (run-keys (list (lambda ()
                          (let ((b (tuatara.command:current-buffer)))
                            (tuatara.defaults::bank-span b (cons 5 33))
                            (tuatara.defaults::bank-span b (cons 61 89))))
                        "M-x c s v d t - r u n - b a n k e d RET - H SPC - p SPC - u 0 SPC - i SPC 0 , r e p l a c e RET")
                  :text *csvdt-test-text* :width 120)
      (declare (ignore editor))
      (is string= (format nil "to_utc,x~%2026-07-25T10:00:00+00:00,a~%2026-07-27T10:00:00+00:00,c~%")
          (csvdt-test-output))
      (true (tuatara.frontend.fake:fake-frame-showing f "3 lines from 2 stretches"))
      ;; the lines stay banked
      (is = 2 (length (tuatara:banked-spans (tuatara.buffer:find-buffer "*scratch*")))))
    ;; dwim takes the banked lines and the selection together, a line in both sent once
    (multiple-value-bind (f editor)
        (run-keys (list (lambda ()
                          (let ((b (tuatara.command:current-buffer)))
                            (tuatara.defaults::bank-span b (cons 5 33))
                            (setf (tuatara.buffer:buffer-mark b) 20 (tuatara.buffer:buffer-point b) 40
                                  (tuatara.buffer:buffer-mark-active-p b) t)))
                        "M-x c s v d t - r u n - d w i m RET - H SPC - p SPC - u 0 SPC - i SPC 0 , r e p l a c e RET")
                  :text *csvdt-test-text* :width 120)
      (declare (ignore f editor))
      (is string= (format nil "to_utc,x~%2026-07-25T10:00:00+00:00,a~%2026-07-26T10:00:00+00:00,b~%")
          (csvdt-test-output)))
    ;; describe-run counts what a run would cover without running
    (multiple-value-bind (f editor)
        (run-keys (list (lambda () (tuatara.defaults::bank-span (tuatara.command:current-buffer) (cons 5 33)))
                        "M-x c s v d t - d e s c r i b e - r u n RET")
                  :text *csvdt-test-text* :width 120)
      (declare (ignore editor))
      (true (tuatara.frontend.fake:fake-frame-showing f "csvdt would run over 1 line in 1 stretch")))))

(define-test (csvdt csvdt-output-buffer)
  (with-csvdt ()
    ;; a run over *csvdt output* itself: its banks let go, its text replaced, still writable
    (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET RET")
    (let ((out (tuatara.buffer:find-buffer "*csvdt output*")))
      (tuatara.defaults::bank-span out (cons 5 33))
      (run-keys (list (lambda () (tuatara.command:show-buffer out))
                      "M-x c s v d t - r u n - b u f f e r RET - H SPC - p SPC - u 0 SPC - i SPC 0 , r e p l a c e RET")
                :width 120)
      (is string= *csvdt-test-utc* (csvdt-test-output))
      (is eq out (tuatara.buffer:find-buffer "*csvdt output*"))
      (false (tuatara:banked-p out))
      (finish (tuatara:check-writable out)))))

(define-test (csvdt csvdt-lines-counted-by-the-job)
  ;; taking a run in says the lines the job counted, and counts none itself on the editor's thread
  (let ((said nil)
        (job (csvdt::make-csvdt-job :buffer nil :arguments (list "-H") :status :done :exit 0 :stretches 1
                                    :output (tuatara.text:string-octets (format nil "a~%b~%")) :lines 7 :said "")))
    (sb-int:encapsulate 'tuatara:message 'said
                        (lambda (function control &rest arguments)
                          (declare (ignore function))
                          (setf said (apply #'format nil control arguments))))
    (unwind-protect
         (with-editor-session (editor)
           (sb-int:encapsulate 'csvdt::csvdt-line-total 'not-here
                               (lambda (function octets) (declare (ignore function octets)) (error "counted here")))
           (tuatara:job-take-in job))
      (sb-int:unencapsulate 'csvdt::csvdt-line-total 'not-here)
      (sb-int:unencapsulate 'tuatara:message 'said)
      (let ((out (tuatara.buffer:find-buffer csvdt::*csvdt-output-name*)))
        (when out (tuatara.buffer:kill-buffer out))))
    (true (search "7 lines" (or said "")) "~s" said)))

(define-test (csvdt csvdt-refusals)
  (with-csvdt ()
    ;; a file named among the arguments would take the lines' place
    (with-test-directory (dir)
      (let ((file (namestring (merge-pathnames "sales.csv" dir))))
        (alexandria:write-string-into-file "a,b" file)
        (let ((b (tuatara.buffer:make-buffer "refused" :text "a,b")))
          (unwind-protect (fail (csvdt::csvdt-run b '((0 . 3)) (list "-H" file)))
            (tuatara.buffer:kill-buffer b)))))
    ;; a value apart from its option is no file, though a file of that name is there
    (with-test-directory (dir)
      (alexandria:write-string-into-file "a,b" (merge-pathnames "7" dir))
      (is equal '() (csvdt::csvdt-file-arguments '("-u" "7") (namestring dir)))
      (is equal '("7") (csvdt::csvdt-file-arguments '("-H" "7") (namestring dir))))
    ;; csvdt's own reason, with its exit status
    (multiple-value-bind (f editor) (csvdt-test-run "M-x c s v d t - r u n - b u f f e r RET - H SPC - u 9 RET")
      (declare (ignore editor))
      (true (tuatara.frontend.fake:fake-frame-showing f "csvdt exited")))
    ;; a program that is not there says which setting to set
    (let ((csvdt::*csvdt-program* "/no/such/csvdt"))
      (fail (csvdt::csvdt-program)))))

(defun csvdt-test-take-in-consed (rows)
  "Octets consed per octet of output when a run of csvdt over ROWS rows is
put in *csvdt output* and its lines counted, as its take-in does; and the
line total."
  (let* ((text (with-output-to-string (s)
                 (format s "ts,x~%")
                 (dotimes (i rows) (format s "2026-07-25T12:00:00+02:00,row ~d~%" i))))
         (b (tuatara.buffer:make-buffer "csvdt take-in" :text text)))
    (unwind-protect
         (let ((job (csvdt::make-csvdt-job
                     :buffer b :program *csvdt-test-program* :arguments (list "-H" "-p")
                     :rope (tuatara.buffer:buffer-text b) :input (cons 0 (tuatara.buffer:buffer-size b)))))
           (csvdt::csvdt-work job)
           (let* ((before (sb-ext:get-bytes-consed))
                  (out (csvdt::csvdt-fill-output (csvdt::csvdt-job-output job)))
                  (lines (csvdt::csvdt-job-lines job)))
             (values (/ (- (sb-ext:get-bytes-consed) before) (max 1 (tuatara.buffer:buffer-size out)))
                     lines)))
      (tuatara.buffer:kill-buffer b))))

(define-test (csvdt csvdt-take-in-conses-little)
  ;; the output reaches *csvdt output* as csvdt wrote it, never made a string on the editor's thread:
  ;; a string costs 4 octets a character at least. Below a size Tuatara copies a rope put in into an
  ;; edit, some 2 octets an octet (DELETE-SPANS); above it the rope is spliced and nothing is copied.
  (with-csvdt ()
    ;; once before, for what entering the mode costs only the first time
    (csvdt-test-take-in-consed 100)
    (multiple-value-bind (small small-lines) (csvdt-test-take-in-consed 20000)
      (multiple-value-bind (large large-lines) (csvdt-test-take-in-consed 80000)
        (is = 20001 small-lines)
        (is = 80001 large-lines)
        (true (< small 3) "~,3f octets consed per octet of output, 20,000 rows" small)
        (true (< large 3) "~,3f octets consed per octet of output, 80,000 rows" large)))))

(define-test (csvdt csvdt-asked-while-keys-are-read)
  ;; a slow csvdt asked for its version: the editor says it waits and reads keys meanwhile
  (with-test-directory (dir)
    (let ((program (namestring (merge-pathnames "csvdt" dir))))
      (with-open-file (o program :direction :output)
        (format o "#!/bin/sh~%sleep 0.5~%echo 'csvdt 9.9.9'~%"))
      (sb-posix:chmod program #o755)
      (let ((csvdt::*csvdt-program* program) (tuatara-user:*modal-editing* nil))
        (multiple-value-bind (f editor result)
            (waiting-session (lambda (e) (declare (ignore e)) (csvdt::csvdt-version-string)) "")
          (declare (ignore editor))
          (is string= "csvdt 9.9.9" result)
          (true (tuatara.frontend.fake:fake-frame-showing f "Asking csvdt... (C-g stops waiting)")))))))

(define-test (csvdt arguments-asked-without-waiting)
  ;; the prompt asks at once, naming no version: csvdt's options are asked in the background meanwhile;
  ;; any program that is there stands in for csvdt, since a missing one is not asked
  (let ((prompt nil) (started '()))
    (sb-int:encapsulate 'tuatara:read-string 'csvdt-prompt
                        (lambda (function asked &rest keys)
                          (declare (ignore function keys))
                          (setf prompt asked)
                          "-p"))
    (sb-int:encapsulate 'tuatara:start-job-thread 'csvdt-prompt
                        (lambda (function job &rest arguments)
                          (declare (ignore function arguments))
                          (push job started)))
    (unwind-protect
         (let ((csvdt::*csvdt-history* '()) (csvdt::*csvdt-options-cache* nil)
               (csvdt::*csvdt-program* (tuatara:find-program "sh")))
           (is equal '("-p") (csvdt::csvdt-read-arguments)))
      (sb-int:unencapsulate 'tuatara:read-string 'csvdt-prompt)
      (sb-int:unencapsulate 'tuatara:start-job-thread 'csvdt-prompt))
    (is string= "csvdt arguments: " prompt)
    (true (some #'csvdt::csvdt-options-job-p started))))

(define-test (csvdt relative-program-refused)
  ;; a relative program would be whatever file of that name stands beside the CSV file
  (let ((csvdt::*csvdt-program* "./target/release/csvdt"))
    (true (search "relative path"
                  (handler-case (progn (csvdt::csvdt-program) "")
                    (error (e) (princ-to-string e)))))))

(define-test (csvdt program-in-a-directory-named-with-brackets)
  ;; [, * and ? in the program's path are letters of its name, nothing else
  (with-test-directory (dir)
    (let* ((directory (format nil "~a[new]/" (namestring dir)))
           (program (concatenate 'string directory "csvdt"))
           (csvdt::*csvdt-options-cache* nil))
      (sb-posix:mkdir directory #o700)
      (with-open-file (o (sb-ext:parse-native-namestring program) :direction :output)
        (format o "#!/bin/sh~%case \"$1\" in~%--version) echo 'csvdt 9.9.9';;~%~
                   *) printf '# csvdt-option-list 1\\n-H\\t--has-header\\t\\t\\n';;~%esac~%"))
      (sb-posix:chmod program #o755)
      (let ((csvdt::*csvdt-program* program))
        (is equal "--has-header" (getf (first (csvdt::csvdt-option-records)) :long))
        (is string= "csvdt 9.9.9" (csvdt::csvdt-version-string))))))

(define-test (csvdt csvdt-run-shut-in)
  ;; csvdt runs shut in, shown the program alone, given the lines on its standard input; what it prints is
  ;; the output as before
  (let* ((b (tuatara.buffer:make-buffer "csvdt shut in" :text (format nil "ts,x~%1,a~%")))
         (job (csvdt::make-csvdt-job :buffer b :program "/usr/bin/csvdt" :arguments (list "-p")
                                     :rope (tuatara.buffer:buffer-text b)
                                     :input (cons 0 (tuatara.buffer:buffer-size b))))
         (given nil))
    (sb-int:encapsulate 'tuatara.io:sandbox-run 'csvdt-shut-in
                        (lambda (function program arguments &rest keys)
                          (declare (ignore function))
                          (setf given (list program arguments (getf keys :directories)
                                            (tuatara.io:read-fd-octets (getf keys :input))))
                          (values (tuatara.text:string-octets (format nil "x~%a~%")) :done "")))
    (unwind-protect (csvdt::csvdt-work job)
      (sb-int:unencapsulate 'tuatara.io:sandbox-run 'csvdt-shut-in)
      (tuatara.buffer:kill-buffer b))
    (is equal '("/usr/bin/csvdt" ("-p") ("/usr/bin/csvdt")) (subseq given 0 3))
    (is string= (format nil "ts,x~%1,a~%") (tuatara.text:octets-string (fourth given)))
    (is eql 0 (csvdt::csvdt-job-exit job))
    ;; made a rope on the job's thread, so that the editor's thread copies nothing to put it in
    (true (tuatara.text:rope-p (csvdt::csvdt-job-output job)))
    (is = 2 (csvdt::csvdt-job-lines job))
    (is string= (format nil "x~%a~%") (tuatara:rope-string (csvdt::csvdt-job-output job)))))

(define-test (csvdt readers-documented)
  (true (search "csvdt program" (documentation 'csvdt::csvdt-job-program 'function)))
  (true (search "--lines" (documentation 'csvdt::csvdt-job-ranges 'function))))

(define-test (csvdt send-refused-write-is-an-error)
  ;; a write the file system refuses (a full disk) ends the run with its error, never a run on part of the input
  (with-test-directory (dir)
    (let ((path (namestring (merge-pathnames "input" dir))))
      (alexandria:write-string-into-file "" path)
      (tuatara:call-with-file
       path
       (lambda (fd name size)
         (declare (ignore name size))
         ;; the descriptor is open for reading alone, so every write to it is refused
         (fail (csvdt::csvdt-send (csvdt::make-csvdt-job :rope (csvdt-test-rope (format nil "a,b~%c,d~%"))
                                                         :input '(0 . 8))
                                  fd)
             'tuatara:file-system-error))))))

(define-test (csvdt file-arguments-ask-options-once)
  ;; the options' records are asked once for a whole command line, never again for each argument
  (let* ((program (tuatara:find-program "sh"))
         (csvdt::*csvdt-program* program)
         (csvdt::*csvdt-options-cache*
           (list* program (tuatara:path-stamp program)
                  (csvdt::csvdt-parse-option-list
                   (format nil "# csvdt-option-list 1~%-H	--has-header	none	none~%-u	--utc-offset	required	either~%~
                                -p	--pretty	none	none~%	--lines	required	either~%"))))
         (asked 0))
    (with-test-directory (dir)
      (sb-int:encapsulate 'csvdt::csvdt-option-records 'count-asked
                          (lambda (function &rest arguments) (incf asked) (apply function arguments)))
      (unwind-protect
           (is equal '() (csvdt::csvdt-file-arguments '("-H" "-u" "7" "--lines" "2" "-p" "x" "y") (namestring dir)))
        (sb-int:unencapsulate 'csvdt::csvdt-option-records 'count-asked))
      (is = 1 asked))))

(define-test (csvdt csvdt-readme-names-the-needed-tuatara)
  :description "The README names the Tuatara version that the Needs line of the source header names."
  (let* ((source (alexandria:read-file-into-string (merge-pathnames "csvdt.lisp" *csvdt-test-root*)))
         (readme (alexandria:read-file-into-string (merge-pathnames "README.md" *csvdt-test-root*)))
         (needs (cl-ppcre:register-groups-bind (version) ("(?m)^;;;; Needs: Tuatara (\\S+)$" source) version))
         (named (cl-ppcre:register-groups-bind (version) ("(?m)^- Tuatara (\\S+) or later\\.$" readme) version)))
    (true needs)
    (is equal needs named)))

(define-test (csvdt csvdt-fetched-from-the-release-named)
  ;; what is fetched is of the version :newest names, for both processors
  (let* ((source (alexandria:read-file-into-string (merge-pathnames "csvdt.lisp" *csvdt-test-root*)))
         (newest (cl-ppcre:register-groups-bind (version) (":newest \"([0-9.]+)\"" source) version))
         (addresses (cl-ppcre:all-matches-as-strings "https://\\S+/releases/download/[^\"]+" source)))
    (is = 2 (length addresses))
    (dolist (address addresses)
      (true (search (format nil "/releases/download/~a/" newest) address) "~a" address))
    (loop for processor in '("x86_64" "aarch64") for address in addresses
          do (true (search processor address) "~a" address))))

(define-test (csvdt csvdt-missing-is-quiet-as-a-file-opens)
  ;; a CSV file opened with no csvdt there: nothing refused, asked or started
  (let ((was csvdt::*csvdt-program*) (asked 0))
    (sb-int:encapsulate 'tuatara.packages::offer-program 'counted
                        (lambda (function &rest arguments) (declare (ignore function arguments)) (incf asked)))
    (unwind-protect
         (progn (setf csvdt::*csvdt-program* "csvdt-that-is-nowhere")
                (is eq nil (csvdt::csvdt-ask-options-soon))
                (is = 0 asked)
                (fail (csvdt::csvdt-program))
                (is = 1 asked "a command that needs it offers it"))
      (setf csvdt::*csvdt-program* was)
      (sb-int:unencapsulate 'tuatara.packages::offer-program 'counted))))
