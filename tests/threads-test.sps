(import (chezscheme) (pcre2) (check) (support))

(define (in-threads count thunk)
  (let ([m (make-mutex)] [done (make-condition)] [results '()])
    (do ([i 0 (+ i 1)]) ((= i count))
      (fork-thread
        (lambda ()
          (let ([result (guard (c [#t c]) (thunk))])
            (with-mutex m
              (set! results (cons result results))
              (condition-signal done))))))
    (with-mutex m
      (let wait ()
        (unless (= (length results) count)
          (condition-wait done m)
          (wait))))
    results))

(define (repeated-bytes text count)
  (let* ([unit (string->utf8 text)] [n (bytevector-length unit)] [out (make-bytevector (* n count))])
    (do ([i 0 (fx+ i 1)]) ((fx= i count) out)
      (bytevector-copy! unit 0 out (fx* i n) n))))

;; The subject is moved by collections other threads run while PCRE2 reads
;; it, unless it is held in place.
(test "matches on many threads, collecting all the while, agree with one"
  (let* ([code (compile-utf "[a-z]+-[a-z]+")]
         [subject (repeated-bytes "vector-ref (car x) café 日本 foo-bar\n" 2000)]
         [n (bytevector-length subject)]
         [count-all (lambda ()
                      (let loop ([at 0] [k 0])
                        (let ([found (pcre2-match code subject 0 n at)])
                          (if found (loop (pcre2-found-end found) (fx+ k 1)) k))))]
         [expected (count-all)]
         [stop? (box #f)])
    (fork-thread
      (lambda ()
        (let loop ()
          (unless (unbox stop?)
            (collect-rendezvous)
            (loop)))))
    (let ([results (in-threads 8 (lambda () (count-all)))])
      (set-box! stop? #t)
      (check-equal? (make-list 8 expected) results))))

;; PCRE2 takes hundreds of milliseconds failing this pattern over this text
;; in its interpreter, in one call.
(test "collections run while a match runs"
  (let* ([code (compile-utf "\\b\\w+-\\w+\\b")]
         [subject (repeated-bytes "日本語の文字列を検索して表示する画面。" 400000)]
         [matching? (box #t)]
         [collections (box 0)]
         [longest (box 0)])
    (fork-thread
      (lambda ()
        (pcre2-match code subject 0 (bytevector-length subject) 0)
        (set-box! matching? #f)))
    (let loop ()
      (when (unbox matching?)
        (let ([start (real-time)])
          (collect-rendezvous)
          (set-box! longest (max (unbox longest) (- (real-time) start)))
          (set-box! collections (+ (unbox collections) 1)))
        (sleep (make-time 'time-duration 5000000 0))
        (loop)))
    (check (> (unbox collections) 5))
    (check-equal? '(#t) (list (< (unbox longest) 100)))))

(test-exit)
