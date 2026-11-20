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

(test "a code stays alive through a long match while another thread frees codes"
  (let* ([subject (repeated-bytes "日本語の文字列を検索して表示する画面。" 400000)]
         [result (box 'running)])
    (fork-thread
      (lambda ()
        (set-box! result (pcre2-match (compile-utf "\\b\\w+-\\w+\\b") subject 0 (bytevector-length subject) 0))))
    (let loop ()
      (when (eq? (unbox result) 'running)
        (pcre2-compile "drained")
        (collect-rendezvous)
        (loop)))
    (check-equal? #f (unbox result))))

;; A handler that escapes during a compile could leave the lock on the codes
;; to free held, and every compile on another thread would then wait.
(test "compiles that interrupts escape from leave compiles on other threads working"
  (let ([escapes 0])
    (parameterize ([timer-interrupt-handler (lambda () (raise 'tick))])
      (do ([i 0 (fx+ i 1)]) ((fx= i 20000))
        (guard (c [(eq? c 'tick) (set! escapes (fx+ escapes 1))])
          (set-timer (fx+ 1 (fxmodulo i 97)))
          (pcre2-compile (format "x~ay" i))
          (set-timer 0))
        (when (fx= (fxmodulo i 2000) 0) (collect-rendezvous))))
    (check (> escapes 0))
    (let ([m (make-mutex)] [done (make-condition)] [compiled (box #f)])
      (fork-thread
        (lambda ()
          (collect-rendezvous)
          (let ([code (pcre2-compile "other")])
            (with-mutex m
              (set-box! compiled (pcre2-code? code))
              (condition-signal done)))))
      (with-mutex m
        (unless (unbox compiled)
          (condition-wait done m (make-time 'time-duration 0 10))))
      (check-equal? #t (unbox compiled)))))

(test-exit)
