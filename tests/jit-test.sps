(import (chezscheme) (pcre2) (check) (support))

(define unchecked-hard (pcre2-match-options partial-hard no-utf-check))
(define unchecked (pcre2-match-options no-utf-check))

(define (match-to code text end options)
  (pcre2-match code (string->utf8 text) 0 end 0 options))

(test "JIT compiled for complete and hard-partial matching runs both"
  (let ([code (compile-utf "foo\\b")])
    (pcre2-jit! code (pcre2-jit-modes complete partial-hard))
    (check (pcre2-partial? (match-to code "foobar" 3 unchecked-hard)))
    (check-equal? '(0 3) (found-span (match-to code "foo bar" 7 unchecked)))))

;; pcre2_jit_match refuses a mode its code was not compiled for, so a
;; hard-partial match that succeeds above ran the JIT code.
(test "a hard-partial match on code JIT-compiled only for complete matching is refused"
  (let ([code (compile-utf "foo\\b")])
    (pcre2-jit! code (pcre2-jit-modes complete))
    (let ([c (guard (c [(pcre2-error? c) c]) (match-to code "foobar" 3 unchecked-hard))])
      (check (pcre2-error? c))
      (check-equal? -45 (pcre2-error-code c)))
    (check-equal? '(0 3) (found-span (match-to code "foo bar" 7 unchecked)))))

(test "a mode JIT-compiled later is added to the code's modes"
  (let ([code (compile-utf "foo\\b")])
    (pcre2-jit! code (pcre2-jit-modes complete))
    (pcre2-jit! code (pcre2-jit-modes partial-hard))
    (check (pcre2-partial? (match-to code "foobar" 3 unchecked-hard)))))

(test "PCRE2 checks a subject's UTF-8 unless told not to, JIT or not"
  (let ([code (compile-utf "a")] [subject (bytevector #xff #x61)])
    (pcre2-jit! code (pcre2-jit-modes complete))
    (check-raises pcre2-error? (pcre2-match code subject 0 2 0))))

(test "anchored is honoured on JIT-compiled code"
  (let ([code (compile-utf "abc")] [subject (string->utf8 "xabc")])
    (pcre2-jit! code (pcre2-jit-modes complete partial-hard))
    (check-equal? #f (pcre2-match code subject 0 4 0 (pcre2-match-options anchored no-utf-check)))
    (check-equal? '(1 4)
      (found-span (pcre2-match code subject 0 4 1 (pcre2-match-options anchored no-utf-check))))))

(test "JIT and the interpreter agree"
  (let* ([text (apply string-append (make-list 200 "vector-ref (car x) café 日本 foo-bar\n"))]
         [subject (string->utf8 text)]
         [n (bytevector-length subject)])
    (define (all-spans code options)
      (let loop ([at 0] [spans '()])
        (let ([found (and (fx<= at n) (pcre2-match code subject 0 n at options))])
          (if found
              (let ([s (pcre2-found-start found)] [e (pcre2-found-end found)])
                (loop (if (fx= s e) (fx+ e 1) e) (cons (list s e) spans)))
              (reverse spans)))))
    (for-each
      (lambda (pattern)
        (let ([plain (compile-utf pattern)] [jit (compile-utf pattern)])
          (pcre2-jit! jit (pcre2-jit-modes complete partial-hard))
          (check-equal? (all-spans plain (pcre2-match-options)) (all-spans jit unchecked))))
      '("vector-ref" "[a-z]+-[a-z]+" "\\w+" "\\b\\w" "日本" "(?<=\\s)\\S+"))))

(test-exit)
