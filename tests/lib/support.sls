(library (support)
  (export compile-utf first-match found-span group-span next-character spans repeated-bytes)
  (import (chezscheme) (pcre2))

  (define compile-utf
    (case-lambda
      [(pattern) (pcre2-compile pattern (pcre2-options utf ucp))]
      [(pattern jit-modes) (pcre2-compile pattern (pcre2-options utf ucp) jit-modes)]))

  (define first-match
    (case-lambda
      [(code text) (first-match code text (pcre2-match-options))]
      [(code text options)
       (let ([subject (string->utf8 text)])
         (pcre2-match code subject 0 (bytevector-length subject) 0 options))]))

  (define (found-span found)
    (and found (list (pcre2-found-start found) (pcre2-found-end found))))

  (define (group-span found n)
    (call-with-values (lambda () (pcre2-found-group found n)) list))

  ;; Past an empty match, a scan steps a whole character: one byte could land
  ;; inside a UTF-8 character.
  (define (next-character subject position)
    (let loop ([p (fx+ position 1)])
      (if (and (fx< p (bytevector-length subject))
               (fx= (fxand (bytevector-u8-ref subject p) #xc0) #x80))
          (loop (fx+ p 1))
          p)))

  (define (spans code subject options)
    (let ([n (bytevector-length subject)])
      (let loop ([at 0] [result '()])
        (let ([found (and (fx<= at n) (pcre2-match code subject 0 n at options))])
          (if (pcre2-found? found)
              (let ([s (pcre2-found-start found)] [e (pcre2-found-end found)])
                (loop (if (fx= s e) (next-character subject e) e) (cons (list s e) result)))
              (reverse result))))))

  (define (repeated-bytes text count)
    (let* ([unit (string->utf8 text)] [n (bytevector-length unit)] [out (make-bytevector (* n count))])
      (do ([i 0 (fx+ i 1)]) ((fx= i count) out)
        (bytevector-copy! unit 0 out (fx* i n) n)))))
