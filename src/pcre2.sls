(library (pcre2)
  (export
    pcre2-compile pcre2-option pcre2-options pcre2-jit-mode pcre2-jit-modes
    pcre2-code? pcre2-code-pattern pcre2-code-group-count pcre2-code-max-lookbehind
    pcre2-code-jit-modes

    pcre2-match pcre2-match-option pcre2-match-options
    pcre2-found? pcre2-found-start pcre2-found-end pcre2-found-group
    pcre2-partial? pcre2-partial-start pcre2-partial-end

    &pcre2-error pcre2-error? pcre2-error-code pcre2-error-offset pcre2-limit-error?
    pcre2-unfinished-error?)
  (import (chezscheme) (pcre2 shared-object))

  ;; On macOS a bare name finds the system's own PCRE2, which has no JIT,
  ;; and no package manager's; so the package managers' libraries come
  ;; first and the bare name last.
  (define pcre2-library
    (load-first-shared-object 'pcre2
      (append '("libpcre2-8.so.0")
              ;; macOS's own libraries are not files, yet load by path from
              ;; dyld's cache, so a candidate is tried only when it is a
              ;; file; otherwise /usr/bin early on PATH would load macOS's.
              (filter file-exists? (path-library-files (or (getenv "PATH") "") "libpcre2-8.0.dylib"))
              '("libpcre2-8.0.dylib"))))

  (define-enumeration pcre2-option (utf ucp caseless multiline) pcre2-options)
  (define-enumeration pcre2-jit-mode (complete partial-hard) pcre2-jit-modes)
  (define-enumeration pcre2-match-option (partial-hard anchored no-utf-check) pcre2-match-options)

  (define all-options (pcre2-options utf ucp caseless multiline))
  (define all-jit-modes (pcre2-jit-modes complete partial-hard))
  (define all-match-options (pcre2-match-options partial-hard anchored no-utf-check))

  (define PCRE2_UTF #x00080000)
  (define PCRE2_UCP #x00020000)
  (define PCRE2_CASELESS #x00000008)
  (define PCRE2_MULTILINE #x00000400)
  (define PCRE2_ANCHORED #x80000000)
  (define PCRE2_NO_UTF_CHECK #x40000000)
  (define PCRE2_PARTIAL_HARD #x00000020)
  (define PCRE2_NO_JIT #x00002000)
  (define PCRE2_JIT_COMPLETE #x1)
  (define PCRE2_JIT_PARTIAL_HARD #x4)
  (define PCRE2_INFO_ALLOPTIONS 0)
  (define PCRE2_INFO_CAPTURECOUNT 4)
  (define PCRE2_INFO_MAXLOOKBEHIND 15)
  (define PCRE2_ERROR_NOMATCH -1)
  (define PCRE2_ERROR_PARTIAL -2)
  (define PCRE2_ERROR_JIT_STACKLIMIT -46)
  (define PCRE2_ERROR_MATCHLIMIT -47)
  (define PCRE2_ERROR_DEPTHLIMIT -53)
  (define PCRE2_ERROR_HEAPLIMIT -63)
  (define limit-codes (list PCRE2_ERROR_MATCHLIMIT PCRE2_ERROR_DEPTHLIMIT PCRE2_ERROR_HEAPLIMIT))

  (define %compile
    (foreign-procedure "pcre2_compile_8" (u8* size_t unsigned-32 u8* u8* uptr) uptr))
  (define %code-free (foreign-procedure "pcre2_code_free_8" (uptr) void))
  (define %pattern-info (foreign-procedure "pcre2_pattern_info_8" (uptr unsigned-32 u8*) int))
  (define %jit-compile (foreign-procedure "pcre2_jit_compile_8" (uptr unsigned-32) int))
  (define %match-data-create (foreign-procedure "pcre2_match_data_create_8" (unsigned-32 uptr) uptr))
  (define %match-data-free (foreign-procedure "pcre2_match_data_free_8" (uptr) void))
  (define %ovector (foreign-procedure "pcre2_get_ovector_pointer_8" (uptr) uptr))
  (define %error-message (foreign-procedure "pcre2_get_error_message_8" (int u8* size_t) int))
  ;; Copying the offsets out whole costs a fifth of reading each with foreign-ref.
  (define %copy-from (foreign-procedure "memcpy" (u8* uptr size_t) uptr))
  ;; Collect-safe, so that other threads can collect during a long match.
  ;; pcre2_match runs JIT code when the code was compiled for the call's mode,
  ;; and checks the subject's UTF-8 unless told not to; pcre2_jit_match does
  ;; neither check.
  (define %match
    (foreign-procedure __collect_safe "pcre2_match_8" (uptr uptr size_t size_t unsigned-32 uptr uptr) int))

  (define-condition-type &pcre2-error &error make-pcre2-error pcre2-error?
    (code pcre2-error-code)
    (offset pcre2-error-offset))

  (define (pcre2-limit-error? v)
    (and (pcre2-error? v) (memv (pcre2-error-code v) limit-codes) #t))

  ;; PCRE2's compile errors for a pattern that ends inside an item: a
  ;; trailing backslash, a class, group, comment, condition, callout, name,
  ;; verb argument or escape's digits left open. An offset at the pattern's
  ;; end does not tell these apart from the rest: PCRE2 10.42 puts an
  ;; unmatched ")" at the parenthesis, 10.47 and 10.49 after it.
  (define unfinished-codes '(101 102 106 114 118 124 128 139 142 155 158 162 166 178 198))

  (define (pcre2-unfinished-error? v)
    (and (pcre2-error? v) (memv (pcre2-error-code v) unfinished-codes) #t))

  (define (error-message code)
    (let* ([buffer (make-bytevector 256)] [n (%error-message code buffer 256)])
      (if (fx< n 0)
          (format "PCRE2 error ~a" code)
          (utf8->string (bytevector-truncate! buffer n)))))

  (define (raise-pcre2-error who code offset irritant)
    (raise
      (condition
        (make-pcre2-error code offset)
        (make-who-condition who)
        (make-message-condition (error-message code))
        (make-irritants-condition (list irritant)))))

  (define-record-type pcre2-code (nongenerative) (sealed #t)
    (fields pattern address utf? group-count max-lookbehind jit-modes))

  ;; PCRE2's code is freed only when its record is unreachable, so each call
  ;; that hands PCRE2 the code keeps the record alive until PCRE2 returns.
  (define unreachable-codes (make-guardian))
  (define unreachable-codes-mutex (make-mutex))

  ;; An interrupt handler that escaped while the mutex was held would leave it
  ;; held, so interrupts are off; a thread already draining is left to it,
  ;; since waiting with interrupts off would hold up collections.
  (define (free-unreachable-codes!)
    (with-interrupts-disabled
      (when (mutex-acquire unreachable-codes-mutex #f)
        (let loop ()
          (let ([code (unreachable-codes)])
            (when code
              (%code-free (pcre2-code-address code))
              (loop))))
        (mutex-release unreachable-codes-mutex))))

  (define (flags options table)
    (fold-left
      (lambda (flags entry)
        (if (enum-set-member? (car entry) options) (logor flags (cdr entry)) flags))
      0
      table))

  (define option-flags
    `((utf . ,PCRE2_UTF) (ucp . ,PCRE2_UCP) (caseless . ,PCRE2_CASELESS) (multiline . ,PCRE2_MULTILINE)))
  (define jit-mode-flags
    `((complete . ,PCRE2_JIT_COMPLETE) (partial-hard . ,PCRE2_JIT_PARTIAL_HARD)))

  (define (check-options who options all)
    (unless (and (enum-set? options) (enum-set-subset? options all))
      (assertion-violationf who "~s is not a set of ~s" options (enum-set->list all))))

  ;; PCRE2 counts a compile error's offset in bytes of the pattern's UTF-8.
  (define (byte-offset->index bytes offset)
    (let loop ([i 0] [index 0])
      (if (fx= i offset)
          index
          (loop (fx+ i 1)
                (if (fx= (fxand (bytevector-u8-ref bytes i) #xc0) #x80) index (fx+ index 1))))))

  (define (pattern-info address what)
    (let ([where (make-bytevector 4)])
      (%pattern-info address what where)
      (bytevector-u32-native-ref where 0)))

  (define pcre2-compile
    (case-lambda
      [(pattern) (pcre2-compile pattern (pcre2-options) (pcre2-jit-modes))]
      [(pattern options) (pcre2-compile pattern options (pcre2-jit-modes))]
      [(pattern options jit-modes)
       (define who 'pcre2-compile)
       (unless (string? pattern)
         (assertion-violationf who "~s is not a string" pattern))
       (check-options who options all-options)
       (check-options who jit-modes all-jit-modes)
       (free-unreachable-codes!)
       (let ([bytes (string->utf8 pattern)]
             [error-code (make-bytevector 4)]
             [error-offset (make-bytevector 8)])
         ;; An interrupt handler that escaped between the compile and the
         ;; guardian would leak the code.
         (let ([code (with-interrupts-disabled
                       (let ([address (%compile bytes (bytevector-length bytes)
                                        (flags options option-flags) error-code error-offset 0)])
                         (and (not (eqv? address 0))
                              (let ([code (make-pcre2-code pattern address
                                            (not (fx= 0 (fxand PCRE2_UTF
                                                          (pattern-info address PCRE2_INFO_ALLOPTIONS))))
                                            (pattern-info address PCRE2_INFO_CAPTURECOUNT)
                                            (pattern-info address PCRE2_INFO_MAXLOOKBEHIND)
                                            jit-modes)])
                                (unreachable-codes code)
                                code))))])
           (unless code
             (raise-pcre2-error who (bytevector-s32-native-ref error-code 0)
               (byte-offset->index bytes (bytevector-u64-native-ref error-offset 0))
               pattern))
           (unless (null? (enum-set->list jit-modes))
             (let ([rc (%jit-compile (pcre2-code-address code) (flags jit-modes jit-mode-flags))])
               (keep-live code)
               (unless (fx= rc 0)
                 (raise-pcre2-error who rc #f pattern))))
           code))]))

  (define-record-type pcre2-found (nongenerative) (sealed #t)
    (fields offsets))

  (define (check-found who found)
    (unless (pcre2-found? found)
      (assertion-violationf who "~s is not a PCRE2 match" found)))

  (define (pcre2-found-start found)
    (check-found 'pcre2-found-start found)
    (vector-ref (pcre2-found-offsets found) 0))

  (define (pcre2-found-end found)
    (check-found 'pcre2-found-end found)
    (vector-ref (pcre2-found-offsets found) 1))

  (define (pcre2-found-group found n)
    (check-found 'pcre2-found-group found)
    (let ([offsets (pcre2-found-offsets found)])
      (unless (and (fixnum? n) (fx<= 0 n) (fx< (fx* 2 n) (vector-length offsets)))
        (assertion-violationf 'pcre2-found-group "~s is not a group of the pattern" n))
      (values (vector-ref offsets (fx* 2 n)) (vector-ref offsets (fx+ (fx* 2 n) 1)))))

  (define-record-type pcre2-partial (nongenerative) (sealed #t)
    (fields start end))

  (define (check-position who name value low high)
    (unless (and (fixnum? value) (fx<= low value high))
      (assertion-violationf who "~a ~s is not between ~s and ~s" name value low high)))

  ;; Unchecked, PCRE2's behaviour for a subject that starts or ends inside a
  ;; character, or an offset inside one, is undefined.
  (define (check-boundary who name subject position)
    (when (and (fx< position (bytevector-length subject))
               (fx= (fxand (bytevector-u8-ref subject position) #xc0) #x80))
      (assertion-violationf who "~a ~s is inside a UTF-8 character" name position)))

  ;; PCRE2_UNSET, read signed, is -1.
  (define (read-offsets md groups used start)
    (let ([raw (make-bytevector (fx* 16 used))] [offsets (make-vector (fx* 2 groups) #f)])
      (%copy-from raw (%ovector md) (fx* 16 used))
      (do ([i 0 (fx+ i 1)]) ((fx= i (fx* 2 used)) offsets)
        (let ([offset (bytevector-s64-native-ref raw (fx* 8 i))])
          (unless (fx= offset -1)
            (vector-set! offsets i (fx+ start offset)))))))

  (define (match-once code subject start end offset groups match-flags)
    ;; An interrupt handler that escaped between these steps would leave the
    ;; subject locked or the match data never freed.
    (with-interrupts-disabled
      (let ([md (%match-data-create groups 0)])
        (if (eqv? md 0)
            (values #f #f)
            (begin
              (lock-object subject)
              (let ([rc (%match (pcre2-code-address code)
                                (+ (object->reference-address subject) start)
                                (fx- end start) (fx- offset start)
                                match-flags md 0)])
                (unlock-object subject)
                (let ([offsets (cond
                                 [(fx> rc 0) (read-offsets md groups rc start)]
                                 [(fx= rc PCRE2_ERROR_PARTIAL) (read-offsets md 1 1 start)]
                                 [else #f])])
                  (%match-data-free md)
                  (values rc offsets))))))))

  (define pcre2-match
    (case-lambda
      [(code subject start end offset)
       (pcre2-match code subject start end offset (pcre2-match-options))]
      [(code subject start end offset options)
       (define who 'pcre2-match)
       (unless (pcre2-code? code)
         (assertion-violationf who "~s is not a PCRE2 code" code))
       (unless (bytevector? subject)
         (assertion-violationf who "~s is not a bytevector" subject))
       (check-position who "start" start 0 (bytevector-length subject))
       (check-position who "end" end start (bytevector-length subject))
       (check-position who "offset" offset start end)
       (check-options who options all-match-options)
       (let ([no-utf-check? (enum-set-member? 'no-utf-check options)])
         (when (and no-utf-check? (pcre2-code-utf? code))
           (check-boundary who "start" subject start)
           (check-boundary who "end" subject end)
           (check-boundary who "offset" subject offset))
         (let ([groups (fx+ (pcre2-code-group-count code) 1)]
               [match-flags (logor (if (enum-set-member? 'partial-hard options) PCRE2_PARTIAL_HARD 0)
                                   (if (enum-set-member? 'anchored options) PCRE2_ANCHORED 0)
                                   (if no-utf-check? PCRE2_NO_UTF_CHECK 0))])
           (let-values ([(rc offsets)
                         (let-values ([(rc offsets)
                                       (match-once code subject start end offset groups match-flags)])
                           ;; JIT code stops where its stack runs out on matches the
                           ;; interpreter makes, so JIT never changes an answer.
                           (if (fx= rc PCRE2_ERROR_JIT_STACKLIMIT)
                               (match-once code subject start end offset groups
                                 (logor match-flags PCRE2_NO_JIT))
                               (values rc offsets)))])
             (keep-live code)
             (cond
               [(not rc)
                (raise (condition (make-error) (make-who-condition who)
                         (make-message-condition "PCRE2 could not allocate match data")))]
               [(fx> rc 0) (make-pcre2-found offsets)]
               [(fx= rc PCRE2_ERROR_NOMATCH) #f]
               [(fx= rc PCRE2_ERROR_PARTIAL)
                (make-pcre2-partial (vector-ref offsets 0) (vector-ref offsets 1))]
               [else (raise-pcre2-error who rc #f (pcre2-code-pattern code))]))))])))
