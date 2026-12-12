;;;; test/bench.lisp --- csvdt's speed benchmarks on a large file, run by Tuatara's speed harness.
;;;; Copyright (C) 2026 Michael A Jones.  GPL-3.0-or-later; see LICENSE.
;;;;
;;;; Run with the package loaded and Tuatara's test system, by the speed
;;;; harness (speed-env.sh TREE REPOSITORY), which gives the SPEED-...
;;;; functions used here and names the read-only test data in
;;;; TUATARA_SPEED_DATA. Needs csvdt and bwrap. One session on gigantic.csv,
;;;; 160 x 50: what the package does as a CSV buffer opens; C-c v ? while the
;;;; file's lines are still being counted and after; frames at the start and
;;;; at the end; csvdt run over ten lines at the start and at the end, over a
;;;; million lines and over the whole file, keys typed meanwhile, and its
;;;; output put in its buffer; the processor at rest. The file is never
;;;; written. Each figure is printed on a SPEED line beside its budget, with
;;;; OVER when it is past it.

(in-package #:tuatara.tests)

(defparameter *csvdt-bench-file*
  (format nil "~a/gigantic.csv" (uiop:getenv "TUATARA_SPEED_DATA"))
  "The large file the benchmarks open, never written.")

(defvar *csvdt-bench-buffer* nil
  "The buffer of the large file.")

(defvar *csvdt-bench-time* 0
  "When the phase being timed began, monotonic seconds.")

(defvar *csvdt-bench-job* nil
  "The last run of csvdt started, and the error it met, if any: (JOB . ERROR).")

(defvar *csvdt-bench-timed* '()
  "Each call of a function timed on the editor's thread, the latest first:
\(NAME MS KIB).")

(defun csvdt-bench-time-calls (name)
  "Have each call of the function NAME noted in *CSVDT-BENCH-TIMED* with its
milliseconds and KiB made."
  (sb-int:encapsulate name 'bench
                      (lambda (function &rest arguments)
                        (let ((t0 (tuatara.bench::monotonic-seconds)) (b0 (tuatara.bench::bytes-consed)))
                          (multiple-value-prog1 (apply function arguments)
                            (push (list name (speed-ms t0) (round (- (tuatara.bench::bytes-consed) b0) 1024))
                                  *csvdt-bench-timed*))))))

(defun csvdt-bench-print-calls (name budget)
  "Print the calls of NAME timed so far, slowest first, against BUDGET ms."
  (let ((calls (sort (remove name *csvdt-bench-timed* :key #'first :test-not #'eq) #'> :key #'second)))
    (format t "~&SPEED csvdt ~(~a~): ~d call~:p, ~{~{~,2f ms ~:d KiB~}~^; ~}~a~%" name (length calls)
            (loop for (nil ms kib) in calls repeat 6 collect (list ms kib))
            (csvdt-bench-verdict (reduce #'max calls :key #'second :initial-value 0) budget))))

(defun csvdt-bench-settle (test &optional (seconds 900))
  "Take in the jobs that end until TEST, a function of none, is true; SECONDS at
most. True when it came true."
  (loop with until = (+ (tuatara.bench::monotonic-seconds) seconds)
        until (funcall test)
        while (< (tuatara.bench::monotonic-seconds) until)
        do (sleep 0.005) (tuatara.runtime:take-in-jobs))
  (tuatara.runtime:take-in-jobs)
  (funcall test))

(defun csvdt-bench-idle-p ()
  "True when no job runs."
  (notany #'tuatara.runtime:job-running-p tuatara.runtime:*jobs*))

(defun csvdt-bench-select (first last)
  "Select in the large file from the start of line FIRST to the end of line
LAST, lines from 0; with FIRST NIL, select nothing."
  (let ((buffer *csvdt-bench-buffer*))
    (if first
        (setf (tuatara.buffer:buffer-mark buffer) (tuatara.buffer:buffer-goto-line buffer first)
              (tuatara.buffer:buffer-point buffer)
              (tuatara.buffer:buffer-line-end buffer (tuatara.buffer:buffer-goto-line buffer last))
              (tuatara.buffer:buffer-mark-active-p buffer) t)
        (setf (tuatara.buffer:buffer-mark-active-p buffer) nil))))

(defun csvdt-bench-lines ()
  "How many lines the large file has."
  (tuatara.buffer:buffer-line-count *csvdt-bench-buffer*))

(defun csvdt-bench-verdict (figure budget)
  "OVER when FIGURE is past BUDGET, else empty."
  (if (> figure budget) "  OVER" ""))

(defun csvdt-bench-message ()
  "What the echo area says now."
  (tuatara.command:editor-message tuatara.command:*editor*))

(defun csvdt-bench-keys (label box ms-budget &key (p95-budget ms-budget) (kib-budget 64))
  "Print the keys timed in BOX under LABEL with their budgets: the slowest key
in MS-BUDGET, the 95th percentile in P95-BUDGET, KiB a key in KIB-BUDGET, and
no wait on the editor's thread."
  (destructuring-bind (&key count p95 max kib waits &allow-other-keys) (speed-summary (car box))
    (speed-report (format nil "csvdt ~a" label) (car box))
    (format t "~&SPEED   budget: max ~d ms~a, p95 ~d ms~a, ~:d KiB~a, no wait~a~@[ (only ~d keys)~]~%"
            ms-budget (csvdt-bench-verdict max ms-budget) p95-budget (csvdt-bench-verdict p95 p95-budget)
            kib-budget (csvdt-bench-verdict kib kib-budget) (if waits "  OVER" "") (and (< count 3) count))))

(defun csvdt-bench-run (label first last box during keys)
  "The steps of a run of csvdt with its default arguments over lines FIRST to
LAST of the large file (lines from 0, or back from the end when below 0; the
whole file when FIRST is NIL): the key that runs it timed into BOX, the keys
typed while it runs, KEYS at most, into DURING, then how long it took and
what it said printed under LABEL."
  (let ((done-at nil))
    (append
     (list (lambda ()
             (flet ((line (n) (if (minusp n) (+ (csvdt-bench-lines) n) n)))
               (csvdt-bench-select (and first (line first)) (and last (line last))))
             (tuatara.bench::wait-for-others-quiet))
           :tick "C-c v r" :tick
           (lambda () (setf *csvdt-bench-time* (tuatara.bench::monotonic-seconds))))
     (speed-key-steps '("RET") box)
     (speed-key-steps (loop for k below keys collect (if (evenp k) "C-n" "C-p")) during
                      :pause 0.03 :collect nil
                      :before (lambda ()
                                (or (not (csvdt-bench-idle-p))
                                    (progn (unless done-at (setf done-at (speed-ms *csvdt-bench-time*))) nil))))
     (list (lambda ()
             (csvdt-bench-settle #'csvdt-bench-idle-p)
             (let ((job (car *csvdt-bench-job*)))
               (format t "~&SPEED csvdt ~a: ~,1f s; ~(~a~) ~a, ~:d octets written, limit ~:d~@[, error: ~a~]; ~a~%"
                       label (/ (or done-at (speed-ms *csvdt-bench-time*)) 1000)
                       (and job (csvdt::csvdt-job-status job)) (and job (csvdt::csvdt-job-exit job))
                       (and job (tuatara:rope-octet-length (csvdt::csvdt-job-output job)))
                       (and job (csvdt::csvdt-job-limit job))
                       (cdr *csvdt-bench-job*) (substitute #\Space #\Newline (or (csvdt-bench-message) "")))))
           :tick "C-x 1" :tick))))

(defun csvdt-bench-steps ()
  "The steps of the session (RUN-KEYS), each phase printing its SPEED lines."
  (let ((early-describe (list nil)) (start-frames (list nil)) (start-pages (list nil))
        (end-frames (list nil)) (end-pages (list nil)) (describe (list nil)) (describe-end (list nil))
        (start-ten (list nil)) (start-ten-during (list nil)) (end-ten (list nil)) (end-ten-during (list nil))
        (million (list nil)) (million-during (list nil)) (whole (list nil)) (whole-during (list nil)))
    (flet ((work (function) (list function :tick))
           (alternate (n a b) (loop for k below n collect (if (evenp k) a b))))
      (append
       ;; C-c v ? at once, the file's lines still being counted
       (work (lambda ()
               (setf *csvdt-bench-buffer* (tuatara.command:current-buffer)
                     *csvdt-bench-time* (tuatara.bench::monotonic-seconds))
               (format t "~&SPEED csvdt lines counted when C-c v ? is pressed: ~:[no~;yes~]~%"
                       (tuatara.buffer:buffer-indexed-p *csvdt-bench-buffer*))))
       (speed-key-steps '("C-c v ?") early-describe :collect nil)
       (work (lambda ()
               (csvdt-bench-keys "C-c v ? while the lines are counted" early-describe 8)
               (format t "~&SPEED   it said: ~a~%" (csvdt-bench-message))
               (csvdt-bench-settle (lambda () (tuatara.buffer:buffer-indexed-p *csvdt-bench-buffer*)))
               (format t "~&SPEED csvdt file ~a, ~:d lines, counted in ~,1f s~%" *csvdt-bench-file*
                       (csvdt-bench-lines) (/ (speed-ms *csvdt-bench-time*) 1000))
               (csvdt-bench-print-calls 'csvdt::csvdt-ask-options-soon 1)))
       ;; frames at the start and at the end, the package loaded
       (list "M-<" :tick)
       (speed-key-steps (alternate 40 "C-n" "C-p") start-frames)
       (speed-key-steps (alternate 20 "C-v" "M-v") start-pages)
       (list "M->" :tick)
       (speed-key-steps (alternate 40 "C-p" "C-n") end-frames)
       (speed-key-steps (alternate 20 "M-v" "C-v") end-pages)
       ;; what a run would cover, the whole file and ten lines at the end
       (loop repeat 5 append (speed-key-steps '("C-c v ?") describe))
       (work (lambda () (let ((lines (csvdt-bench-lines))) (csvdt-bench-select (- lines 11) (- lines 2)))))
       (loop repeat 5 append (speed-key-steps '("C-c v ?") describe-end))
       (work (lambda ()
               (csvdt-bench-keys "frames, start (C-n C-p)" start-frames 8)
               (csvdt-bench-keys "frames, start (C-v M-v)" start-pages 8 :kib-budget 200)
               (csvdt-bench-keys "frames, end (C-p C-n)" end-frames 8)
               (csvdt-bench-keys "frames, end (M-v C-v)" end-pages 8 :kib-budget 200)
               (csvdt-bench-keys "C-c v ?, the whole file" describe 8)
               (csvdt-bench-keys "C-c v ?, ten lines at the end" describe-end 8)
               (format t "~&SPEED   it said: ~a~%" (csvdt-bench-message))))
       (list "M-<" :tick)
       ;; runs
       (csvdt-bench-run "ten lines at the start" 1 10 start-ten start-ten-during 200)
       (work (lambda ()
               (csvdt-bench-keys "ten lines at the start run" start-ten 16 :kib-budget 1024)
               (csvdt-bench-keys "keys while ten lines at the start are run" start-ten-during 16 :p95-budget 8)))
       (list "M->" :tick)
       (csvdt-bench-run "ten lines at the end" -11 -2 end-ten end-ten-during 3000)
       (work (lambda ()
               (csvdt-bench-keys "ten lines at the end run" end-ten 16 :kib-budget 1024)
               (csvdt-bench-keys "keys while ten lines at the end are run" end-ten-during 16 :p95-budget 8)))
       (list "M-<" :tick)
       (csvdt-bench-run "a million lines at the start" 1 1000000 million million-during 400)
       (work (lambda ()
               (csvdt-bench-keys "a million lines run" million 16 :kib-budget 1024)
               (csvdt-bench-keys "keys while a million lines are run" million-during 16 :p95-budget 8)
               (csvdt-bench-print-calls 'csvdt::csvdt-fill-output 16)))
       (csvdt-bench-run "the whole file" nil nil whole whole-during 3000)
       (work (lambda ()
               (csvdt-bench-keys "the whole file run" whole 16 :kib-budget 1024)
               (csvdt-bench-keys "keys while the whole file is run" whole-during 16 :p95-budget 8)))
       ;; the processor at rest
       (work (lambda ()
               (csvdt-bench-settle #'csvdt-bench-idle-p)
               (sleep 2)
               (multiple-value-bind (rows total) (speed-cpu-at-rest 10)
                 (format t "~&SPEED csvdt at rest over 10 s: ~,2f % of a processor~a~%" total
                         (csvdt-bench-verdict total 0))
                 (loop for (name tid percent) in rows repeat 8
                       do (format t "~&SPEED   ~a (~d) ~,2f %~%" name tid percent)))))))))

;; the copies of the input go to a drive that can hold a file with no name, not
;; the overlay /var/tmp is in the toolbox
(setf tuatara.io::*cache-directory*
      (namestring (ensure-directories-exist (format nil "~a/csvdt-bench-cache/" (uiop:getenv "TUATARA_SPEED_WORK")))))

(sb-int:encapsulate 'csvdt::csvdt-work 'bench
                    (lambda (function job)
                      (setf *csvdt-bench-job* (list job))
                      (handler-bind ((error (lambda (e) (setf (cdr *csvdt-bench-job*) (princ-to-string e)))))
                        (funcall function job))))
(csvdt-bench-time-calls 'csvdt::csvdt-ask-options-soon)
(csvdt-bench-time-calls 'csvdt::csvdt-fill-output)

(let ((*print-right-margin* 100000))
  (run-keys (csvdt-bench-steps) :file *csvdt-bench-file* :width 160 :height 50 :keep-history nil))
