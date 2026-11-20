(library (support)
  (export compile-utf first-match found-span group-span)
  (import (chezscheme) (pcre2))

  (define compile-utf
    (case-lambda
      [(pattern) (pcre2-compile pattern (pcre2-options utf ucp))]
      [(pattern options) (pcre2-compile pattern options)]))

  (define first-match
    (case-lambda
      [(code text) (first-match code text (pcre2-match-options))]
      [(code text options)
       (let ([subject (string->utf8 text)])
         (pcre2-match code subject 0 (bytevector-length subject) 0 options))]))

  (define (found-span found)
    (and found (list (pcre2-found-start found) (pcre2-found-end found))))

  (define (group-span found n)
    (call-with-values (lambda () (pcre2-found-group found n)) list)))
