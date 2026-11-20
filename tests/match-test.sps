(import (chezscheme) (pcre2) (check) (support))

(test "UTF matches characters, and UCP gives \\w and \\d Unicode's classes"
  (check-equal? '(0 5) (found-span (first-match (compile-utf "\\w+") "café über")))
  (check-equal? '(0 3) (found-span (first-match (pcre2-compile "\\w+" (pcre2-options utf)) "café")))
  (check-equal? '(0 3) (found-span (first-match (compile-utf "\\d") "३")))
  (check-equal? '(0 2) (found-span (first-match (compile-utf "^.$") "é")))
  (check-equal? #f (first-match (pcre2-compile "^.$") "é")))

(test "caseless É matches é"
  (check-equal? '(0 2) (found-span (first-match (pcre2-compile "É" (pcre2-options utf caseless)) "é")))
  (check-equal? '(0 2) (found-span (first-match (pcre2-compile "É" (pcre2-options utf ucp caseless)) "é")))
  (check-equal? #f (first-match (compile-utf "É") "é")))

(test "groups' offsets, with #f for a group that took no part"
  (let ([found (first-match (compile-utf "(a)(x)?(b)") "zab")])
    (check-equal? '(1 3) (group-span found 0))
    (check-equal? '(1 2) (group-span found 1))
    (check-equal? '(#f #f) (group-span found 2))
    (check-equal? '(2 3) (group-span found 3))
    (check-raises assertion-violation? (pcre2-found-group found 4)))
  (let ([found (first-match (compile-utf "(abc)(x(yz)?)?") "abc")])
    (check-equal? '(#f #f) (group-span found 2))
    (check-equal? '(#f #f) (group-span found 3)))
  (check-equal? 3 (pcre2-code-group-count (compile-utf "(a)(?:b)(c)(d)"))))

(test "a range is the whole subject PCRE2 sees, and offsets are the bytevector's"
  (let ([subject (string->utf8 "xxabcd")])
    (check-equal? '(2 5) (found-span (pcre2-match (compile-utf "abc") subject 2 6 2)))
    (check-equal? '(2 5) (found-span (pcre2-match (compile-utf "^abc") subject 2 6 2)))
    (check-equal? #f (pcre2-match (compile-utf "^abc") subject 0 6 2))
    (check-equal? #f (pcre2-match (compile-utf "(?<=x)abc") subject 2 6 2))
    (check-equal? '(2 5) (found-span (pcre2-match (compile-utf "(?<=x)abc") subject 0 6 2)))
    (check-equal? '(2 5) (found-span (pcre2-match (compile-utf "abc$") subject 0 5 0)))
    (check-equal? #f (pcre2-match (compile-utf "abcd") subject 0 5 0))
    (check-equal? '(3 3) (found-span (pcre2-match (compile-utf "x*") subject 0 6 3)))))

(test "anchored matches only at the offset"
  (let ([code (compile-utf "abc")] [subject (string->utf8 "xabc")])
    (check-equal? #f (pcre2-match code subject 0 4 0 (pcre2-match-options anchored)))
    (check-equal? '(1 4) (found-span (pcre2-match code subject 0 4 1 (pcre2-match-options anchored))))))

(test "the longest lookbehind, in characters"
  (check-equal? 3 (pcre2-code-max-lookbehind (compile-utf "(?<=éàü)x")))
  (check-equal? 1 (pcre2-code-max-lookbehind (compile-utf "\\bx")))
  (check-equal? 0 (pcre2-code-max-lookbehind (compile-utf "x"))))

(test "multiline lets ^ and $ match at line breaks"
  (check-equal? #f (first-match (compile-utf "^bar$") "foo\nbar\nbaz"))
  (check-equal? '(4 7)
    (found-span (first-match (pcre2-compile "^bar$" (pcre2-options utf multiline)) "foo\nbar\nbaz"))))

(test "arguments are checked at the entry"
  (let ([code (compile-utf "a")] [subject (string->utf8 "abc")])
    (check-raises assertion-violation? (pcre2-match code subject 0 4 0))
    (check-raises assertion-violation? (pcre2-match code subject 2 1 2))
    (check-raises assertion-violation? (pcre2-match code subject 1 3 0))
    (check-raises assertion-violation? (pcre2-match code "abc" 0 3 0))
    (check-raises assertion-violation? (pcre2-match 'a subject 0 3 0))
    (check-raises assertion-violation? (pcre2-match code subject 0 3 0 (pcre2-options utf)))
    (check-raises assertion-violation? (pcre2-compile "a" (pcre2-match-options anchored)))
    (check-raises assertion-violation? (pcre2-compile 'a))
    (check-raises assertion-violation? (pcre2-found-start 'a))))

(test "a subject that is not UTF-8 is refused unless the caller vouches for it"
  (let ([code (compile-utf "a")] [subject (bytevector #xff #x61)])
    (check-raises pcre2-error? (pcre2-match code subject 0 2 0))))

(test "unchecked, a subject or offset inside a UTF-8 character is refused"
  (let ([code (compile-utf ".")] [subject (string->utf8 "aé日本x")])
    (for-each
      (lambda (start end offset)
        (check-raises assertion-violation?
          (pcre2-match code subject start end offset (pcre2-match-options no-utf-check))))
      '(2 0 0 1)
      '(9 2 9 9)
      '(2 0 2 4))
    (check-equal? '(1 3)
      (found-span (pcre2-match code subject 1 9 1 (pcre2-match-options no-utf-check))))
    (check-raises pcre2-error? (pcre2-match code subject 0 9 2))))

(test "a scan that steps one byte past an empty match inside a character is refused"
  (let ([code (compile-utf "x*")] [subject (string->utf8 "é")])
    (check-equal? '(0 0) (found-span (pcre2-match code subject 0 2 0 (pcre2-match-options no-utf-check))))
    (check-raises assertion-violation? (pcre2-match code subject 0 2 1 (pcre2-match-options no-utf-check)))))

(test "a pattern can turn UTF on itself, and its offsets are checked as a UTF code's"
  (check-equal? '(0 2) (found-span (first-match (pcre2-compile "(*UTF)^.$") "é")))
  (check-raises assertion-violation?
    (pcre2-match (pcre2-compile "(*UTF).") (string->utf8 "é") 0 2 1 (pcre2-match-options no-utf-check))))

(test "codes the collector frees leave the others working"
  (let ([kept (compile-utf "k(e)pt")])
    (do ([i 0 (fx+ i 1)]) ((fx= i 20000))
      (pcre2-compile (format "x~ay" i))
      (when (fx= (fxmodulo i 1000) 0) (collect (collect-maximum-generation))))
    (collect (collect-maximum-generation))
    (pcre2-compile "flush")
    (check-equal? '(1 2) (group-span (first-match kept "kept") 1))))

(test-exit)
