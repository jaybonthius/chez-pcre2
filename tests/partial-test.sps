(import (chezscheme) (pcre2) (check) (support))

(define hard (pcre2-match-options partial-hard))

;; Only a subject that stops before the text does takes partial-hard: at the
;; text's true end an assertion is judged as at an end.
(define (match-to code text end)
  (let ([subject (string->utf8 text)])
    (pcre2-match code subject 0 end 0
      (if (fx< end (bytevector-length subject)) hard (pcre2-match-options)))))

(define (span result)
  (cond
    [(pcre2-found? result) (list 'found (pcre2-found-start result) (pcre2-found-end result))]
    [(pcre2-partial? result) (list 'partial (pcre2-partial-start result) (pcre2-partial-end result))]
    [else result]))

(test "a match reaching the range's end is partial under partial-hard"
  (let ([code (compile-utf "foobar")])
    (check-equal? '(partial 2 5) (span (pcre2-match code (string->utf8 "xxfoo") 0 5 0 hard)))
    (check-equal? #f (span (pcre2-match code (string->utf8 "xxfoo") 0 5 0)))))

(test "partial where the subject stops, then complete once the text after it is visible"
  (let ([code (compile-utf "abcd")])
    (check-equal? '(partial 2 4) (span (match-to code "xxabcd" 4)))
    (check-equal? '(found 2 6) (span (match-to code "xxabcd" 6))))
  (let ([code (compile-utf "foo\\b")])
    (check-equal? '(partial 0 3) (span (match-to code "foo bar" 3)))
    (check-equal? '(found 0 3) (span (match-to code "foo bar" 7)))
    (check-equal? '(partial 0 3) (span (match-to code "foobar" 3)))
    (check-equal? #f (span (match-to code "foobar" 6))))
  (let ([code (compile-utf "foo\\z")])
    (check-equal? '(partial 0 3) (span (match-to code "foobar" 3)))
    (check-equal? #f (span (match-to code "foobar" 6))))
  (let ([code (compile-utf "foo(?=bar)")])
    (check-equal? '(partial 0 3) (span (match-to code "foobar" 3)))
    (check-equal? '(found 0 3) (span (match-to code "foobar" 6))))
  (let ([code (pcre2-compile "foo$" (pcre2-options utf multiline))])
    (check-equal? '(partial 0 3) (span (match-to code "foo\nbar" 3)))
    (check-equal? '(found 0 3) (span (match-to code "foo\nbar" 7)))))

(test "a complete match that asserts nothing at the cut is found whole"
  (check-equal? '(found 0 3) (span (match-to (compile-utf "foo") "foobar" 3))))

(test "at the text's true end an assertion is judged there"
  (check-equal? '(partial 6 6) (span (pcre2-match (compile-utf "foo\\b") (string->utf8 "foobar") 0 6 0 hard)))
  (check-equal? #f (span (match-to (compile-utf "foo\\b") "foobar" 6))))

(test-exit)
