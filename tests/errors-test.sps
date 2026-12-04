(import (chezscheme) (pcre2) (check) (support))

(define (compile-error pattern)
  (guard (c [(pcre2-error? c) c]) (compile-utf pattern) #f))

(test "an invalid pattern raises with PCRE2's message and offset"
  (let ([c (compile-error "(abc")])
    (check (pcre2-error? c))
    (check (error? c))
    (check-equal? 4 (pcre2-error-offset c))
    (check-equal? 'pcre2-compile (condition-who c))
    (check-equal? "missing closing parenthesis" (condition-message c))
    (check-equal? '("(abc") (condition-irritants c))
    (check (not (pcre2-limit-error? c)))))

(test "the offset counts characters, not bytes"
  (check-equal? 2 (pcre2-error-offset (compile-error "é(")))
  (check-equal? 1 (pcre2-error-offset (compile-error "\\")))
  (check-equal? 6 (pcre2-error-offset (compile-error "éa{2,1}"))))

(define pathological "^(a+)+$")
(define (hopeless-subject) (string->utf8 (string-append (make-string 40 #\a) "b")))

(test "a match past PCRE2's limits raises a limit error with no offset"
  (let* ([subject (hopeless-subject)]
         [c (guard (c [(pcre2-error? c) c])
              (pcre2-match (compile-utf pathological) subject 0 (bytevector-length subject) 0))])
    (check (pcre2-limit-error? c))
    (check-equal? #f (pcre2-error-offset c))
    (check-equal? 'pcre2-match (condition-who c))))

(test "JIT code stops at the limits too"
  (let ([code (compile-utf pathological (pcre2-jit-modes complete))] [subject (hopeless-subject)])
    (check-raises pcre2-limit-error?
      (pcre2-match code subject 0 (bytevector-length subject) 0 (pcre2-match-options no-utf-check)))))

(test "an error that more text could mend is told from one it could not"
  (define (unfinished? pattern)
    (guard (c [(pcre2-error? c) (pcre2-unfinished-error? c)]) (pcre2-compile pattern) 'compiled))
  (check-equal? '(#t #t #t #t #t) (map unfinished? '("(abc" "[a" "a\\" "(?#x" "(?<na")))
  (check-equal? '(#f #f #f) (map unfinished? '("a)" "*" "a{2,1}")))
  (check-equal? #f (pcre2-unfinished-error? 'x)))

(test-exit)
