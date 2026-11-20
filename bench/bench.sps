(import (chezscheme) (pcre2))

;; A fixed generator and seed, so that runs on any machine search the same
;; text and agree match for match.
(define (make-rng seed)
  (let ([s seed])
    (lambda (n)
      (set! s (fxand (fx+ (fx* (fxand s #xFFFFFFF) 1103515245) 12345) #x7FFFFFFF))
      (fxmodulo (fxsrl s 4) n))))

(define code-words '#("define" "let" "lambda" "(car x)" "foo-bar" "if" "begin" "vector-ref" "123" "\"str\""))
(define cjk-words '#("日本語" "編集" "文字列" "東京" "テキスト" "エディタ" "の" "を" "は" "、" "。" "検索" "表示" "画面" "行"))

(define (sample kind nbytes)
  (let ([rng (make-rng 7)])
    (define (word)
      (case kind
        [(code) (vector-ref code-words (rng 10))]
        [(cjk) (if (fx= (rng 70) 0) "😀" (vector-ref cjk-words (rng 15)))]))
    (let-values ([(out get) (open-bytevector-output-port)])
      (let loop ([written 0])
        (when (< written (- nbytes 400))
          (let* ([n (rng (if (eq? kind 'cjk) 24 12))]
                 [line (let words ([j 0] [acc '()])
                         (if (fx= j n)
                             (apply string-append (reverse (cons "\n" acc)))
                             (words (fx+ j 1) (if (or (eq? kind 'cjk) (null? acc))
                                                  (cons (word) acc)
                                                  (cons (word) (cons " " acc))))))]
                 [bytes (string->utf8 line)])
            (put-bytevector out bytes)
            (loop (+ written (bytevector-length bytes))))))
      (let* ([bytes (get)] [immobile (make-immobile-bytevector (bytevector-length bytes))])
        (bytevector-copy! bytes 0 immobile 0 (bytevector-length bytes))
        immobile))))

(define (median-ms k thunk)
  (let ([times (make-vector k 0)] [result #f])
    (do ([i 0 (fx+ i 1)]) ((fx= i k))
      (let ([start (current-time 'time-monotonic)])
        (set! result (thunk))
        (let ([elapsed (time-difference (current-time 'time-monotonic) start)])
          (vector-set! times i (+ (* 1000. (time-second elapsed)) (/ (time-nanosecond elapsed) 1e6))))))
    (values result (vector-ref (vector-sort < times) (quotient k 2)))))

(define (format-ms ms)
  (cond
    [(< ms 0.01) (format "~,0f ns" (* ms 1e6))]
    [(< ms 10) (format "~,1f us" (* ms 1e3))]
    [else (format "~,1f ms" ms)]))

(define unchecked (pcre2-match-options no-utf-check))
(define unchecked-hard (pcre2-match-options partial-hard no-utf-check))

(define (jit-code pattern)
  (pcre2-compile pattern (pcre2-options utf ucp) (pcre2-jit-modes complete partial-hard)))

;; Past an empty match a scan steps a whole character, since one byte could
;; land inside a UTF-8 character.
(define (next-character subject position)
  (let loop ([p (fx+ position 1)])
    (if (and (fx< p (bytevector-length subject))
             (fx= (fxand (bytevector-u8-ref subject p) #xc0) #x80))
        (loop (fx+ p 1))
        p)))

(define (count-matches code subject options)
  (let ([n (bytevector-length subject)])
    (let loop ([at 0] [k 0])
      (let ([found (and (fx< at n) (pcre2-match code subject 0 n at options))])
        (if (pcre2-found? found)
            (let ([s (pcre2-found-start found)] [e (pcre2-found-end found)])
              (loop (if (fx= s e) (next-character subject e) e) (fx+ k 1)))
            k)))))

(define (one-call code subject options)
  (pcre2-match code subject 0 (bytevector-length subject) 0 options))

(define code-1 (sample 'code 1000000))
(define code-10 (sample 'code 10000000))
(define code-100 (sample 'code 100000000))
(define cjk-1 (sample 'cjk 1000000))

(printf "PCRE2 ~a; UTF and UCP; JIT compiled for complete and hard-partial matching; median of 5.\n\n"
  (let ([version (foreign-procedure "pcre2_config_8" (unsigned-32 u8*) int)] [where (make-bytevector 32 0)])
    (version 11 where)
    (utf8->string (bytevector-truncate! where (let loop ([i 0]) (if (fx= (bytevector-u8-ref where i) 0) i (loop (fx+ i 1))))))))

(let-values ([(code ms) (median-ms 101 (lambda () (jit-code "\\b\\w+-\\w+\\b")))])
  (printf "Compile and JIT for both modes, \\b\\w+-\\w+\\b: ~a\n" (format-ms ms)))

(printf "\nEvery match, complete matching, one call per match:\n")
(for-each
  (lambda (name subject pattern)
    (let-values ([(k ms) (median-ms 5 (lambda () (count-matches (jit-code pattern) subject unchecked)))])
      (printf "  ~a ~s: ~a matches, ~a\n" name pattern k (format-ms ms))))
  '("1 MB of code" "1 MB of code" "10 MB of code")
  (list code-1 code-1 code-10)
  '("vector-ref" "[a-z]+-[a-z]+" "vector-ref"))

(printf "\nOne call with no match:\n")
(for-each
  (lambda (name subject pattern)
    (let ([code (jit-code pattern)])
      (let-values ([(r1 complete) (median-ms 5 (lambda () (one-call code subject unchecked)))]
                   [(r2 hard) (median-ms 5 (lambda () (one-call code subject unchecked-hard)))])
        (printf "  ~a ~s: ~a complete, ~a hard-partial\n" name pattern (format-ms complete) (format-ms hard)))))
  '("1 MB of code" "10 MB of code" "100 MB of code" "1 MB of code" "100 MB of code" "1 MB of Japanese")
  (list code-1 code-10 code-100 code-1 code-100 cjk-1)
  '("zebra-quux" "zebra-quux" "zebra-quux" "\\Bref" "\\Bref" "\\b\\w+-\\w+\\b"))

;; The same calls through PCRE2's two entries bound directly, to show what the
;; library's checks, locking and match data cost per call.
(define raw-compile (foreign-procedure "pcre2_compile_8" (u8* size_t unsigned-32 u8* u8* uptr) uptr))
(define raw-jit-compile (foreign-procedure "pcre2_jit_compile_8" (uptr unsigned-32) int))
(define raw-match-data (foreign-procedure "pcre2_match_data_create_from_pattern_8" (uptr uptr) uptr))
(define raw-jit-match (foreign-procedure __collect_safe "pcre2_jit_match_8" (uptr u8* size_t size_t unsigned-32 uptr uptr) int))
(define raw-match (foreign-procedure __collect_safe "pcre2_match_8" (uptr u8* size_t size_t unsigned-32 uptr uptr) int))
(define raw-ovector (foreign-procedure "pcre2_get_ovector_pointer_8" (uptr) uptr))

(define (raw-count match pattern subject)
  (let* ([p (string->utf8 pattern)]
         [code (raw-compile p (bytevector-length p) #x000A0000 (make-bytevector 4) (make-bytevector 8) 0)]
         [_ (raw-jit-compile code 5)]
         [md (raw-match-data code 0)]
         [n (bytevector-length subject)])
    (let loop ([at 0] [k 0])
      (let ([rc (if (fx>= at n) -1 (match code subject n at #x40000000 md 0))])
        (if (fx< rc 0)
            k
            (loop (foreign-ref 'size_t (raw-ovector md) 8) (fx+ k 1)))))))

(printf "\nCost of one call, every match of vector-ref in 10 MB of code:\n")
(let-values ([(k library-ms) (median-ms 5 (lambda () (count-matches (jit-code "vector-ref") code-10 unchecked)))]
             [(k2 raw-ms) (median-ms 5 (lambda () (raw-count raw-match "vector-ref" code-10)))]
             [(k3 jit-ms) (median-ms 5 (lambda () (raw-count raw-jit-match "vector-ref" code-10)))])
  (printf "  pcre2-match: ~a for ~a matches, ~a a match\n" (format-ms library-ms) k (format-ms (/ library-ms k)))
  (printf "  pcre2_match bound directly, collect-safe: ~a for ~a matches, ~a a match\n"
    (format-ms raw-ms) k2 (format-ms (/ raw-ms k2)))
  (printf "  pcre2_jit_match bound directly, collect-safe: ~a for ~a matches, ~a a match\n"
    (format-ms jit-ms) k3 (format-ms (/ jit-ms k3))))
