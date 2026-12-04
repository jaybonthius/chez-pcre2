(import (chezscheme) (pcre2 shared-object) (check))

(define (contains? text part)
  (let ([n (string-length part)] [m (string-length text)])
    (let loop ([i 0])
      (and (<= (+ i n) m)
           (or (string=? part (substring text i (+ i n)))
               (loop (+ i 1)))))))

(test "a missing library's error names every path tried"
  (let* ([names '("libchez-pcre2-nonesuch.so.0" "/nonesuch/libchez-pcre2-nonesuch.0.dylib")]
         [c (guard (c [#t c]) (load-first-shared-object 'pcre2 names))])
    (check (error? c))
    (check-equal? 'pcre2 (condition-who c))
    (let ([message (apply format (condition-message c) (condition-irritants c))])
      (for-each (lambda (name) (check (contains? message name))) names))))

(test "the first name that loads is the one loaded"
  (check-equal? (void)
    (load-first-shared-object 'pcre2
      '("libchez-pcre2-nonesuch.so.0" "libc.so.6" "/usr/lib/libSystem.B.dylib"))))

(test-exit)
