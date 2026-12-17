(import (chezscheme) (pcre2) (check) (support))

;; A PCRE2 built without JIT, or on a system that refuses it executable
;; memory, raises at a JIT compile. A skip would hide a loader that chose a
;; PCRE2 without JIT where one with JIT is installed, so CI requires one.
(unless (guard (c [(pcre2-error? c) #f]) (pcre2-compile "a" (pcre2-options) (pcre2-jit-modes complete)))
  (cond
    [(equal? (getenv "CHEZ_PCRE2_JIT") "required")
     (display "tests/jit-test.sps: FAIL: the PCRE2 loaded cannot compile to JIT code\n")
     (exit 1)]
    [else
     (display "skipped, this PCRE2 cannot compile to JIT code\n")
     (exit 0)]))

(define both (pcre2-jit-modes complete partial-hard))
(define hard (pcre2-match-options partial-hard))
(define unchecked (pcre2-match-options no-utf-check))
(define unchecked-hard (pcre2-match-options partial-hard no-utf-check))

(define (match-to code text end options)
  (pcre2-match code (string->utf8 text) 0 end 0 options))

(define (outcome thunk)
  (guard (c [(pcre2-error? c) (list 'error (pcre2-error-code c))])
    (let ([result (thunk)])
      (cond
        [(pcre2-found? result) (list 'found (pcre2-found-start result) (pcre2-found-end result))]
        [(pcre2-partial? result) (list 'partial (pcre2-partial-start result) (pcre2-partial-end result))]
        [else result]))))

(test "a code reports the JIT modes it was compiled for"
  (check-equal? '(complete partial-hard) (enum-set->list (pcre2-code-jit-modes (compile-utf "a" both))))
  (check-equal? '() (enum-set->list (pcre2-code-jit-modes (compile-utf "a")))))

(test "JIT code compiled for both modes answers both kinds of match"
  (let ([code (compile-utf "foo\\b" both)])
    (check-equal? '(partial 0 3) (outcome (lambda () (match-to code "foobar" 3 unchecked-hard))))
    (check-equal? '(found 0 3) (outcome (lambda () (match-to code "foo bar" 7 unchecked))))))

(test "a mode the code was not compiled for is interpreted, checked or not"
  (let ([code (compile-utf "foo\\b" (pcre2-jit-modes complete))])
    (check-equal? '(partial 0 3) (outcome (lambda () (match-to code "foobar" 3 hard))))
    (check-equal? '(partial 0 3) (outcome (lambda () (match-to code "foobar" 3 unchecked-hard))))))

(test "a pattern that turns UTF on itself has its subject checked, JIT or not"
  (let ([subject (bytevector #xff #xfe #x41)])
    (for-each
      (lambda (code)
        (let ([c (guard (c [(pcre2-error? c) c]) (pcre2-match code subject 0 3 0))])
          (check (pcre2-error? c))
          (check-equal? -23 (pcre2-error-code c))))
      (list (pcre2-compile "(*UTF).") (pcre2-compile "(*UTF)." (pcre2-options) both)))))

(test "PCRE2 checks a subject's UTF-8 unless told not to, JIT or not"
  (let ([subject (bytevector #xff #x61)])
    (check-raises pcre2-error? (pcre2-match (compile-utf "a" both) subject 0 2 0))))

(test "anchored is honoured on JIT-compiled code"
  (let ([code (compile-utf "abc" both)] [subject (string->utf8 "xabc")])
    (check-equal? #f (pcre2-match code subject 0 4 0 (pcre2-match-options anchored no-utf-check)))
    (check-equal? '(1 4)
      (found-span (pcre2-match code subject 0 4 1 (pcre2-match-options anchored no-utf-check))))))

(test "JIT and the interpreter agree"
  (let ([subject (repeated-bytes "vector-ref (car x) café 日本 foo-bar\n" 200)])
    (for-each
      (lambda (pattern)
        (check-equal? (spans (compile-utf pattern) subject (pcre2-match-options))
                      (spans (compile-utf pattern both) subject unchecked)))
      '("vector-ref" "[a-z]+-[a-z]+" "\\w+" "\\b\\w" "日本" "(?<=\\s)\\S+" "x*"))))

;; JIT code runs on a stack of 32 KB, which these matches outgrow; the
;; interpreter makes them.
(test "a match that outgrows JIT's stack is made by the interpreter"
  (for-each
    (lambda (pattern subject)
      (let ([n (bytevector-length subject)])
        (check-equal? (list 'found 0 n)
          (outcome (lambda () (pcre2-match (compile-utf pattern) subject 0 n 0 unchecked))))
        (check-equal? (list 'found 0 n)
          (outcome (lambda () (pcre2-match (compile-utf pattern both) subject 0 n 0 unchecked))))))
    '("(?:a|bc)*$" "(\\w+\\s?)*$" "\"(?:[^\"\\\\]|\\\\.)*\"")
    (list (make-bytevector 100000 (char->integer #\a))
          (repeated-bytes "word " 20000)
          (string->utf8 (string-append "\"" (make-string 20000 #\a) "\"")))))

(test-exit)
