(library (pcre2 shared-object)
  (export load-first-shared-object)
  (import (chezscheme))

  (define (reason c)
    (if (and (message-condition? c) (irritants-condition? c))
        (apply format (condition-message c) (condition-irritants c))
        (call-with-string-output-port (lambda (p) (display-condition c p)))))

  (define (load-first-shared-object who names)
    (let loop ([names names] [reasons '()])
      (if (null? names)
          (errorf who "found no shared object to load: ~{~a~^; ~}" (reverse reasons))
          ;; Chez raises a failed load as an &assertion, not an &error.
          (guard (c [(assertion-violation? c) (loop (cdr names) (cons (reason c) reasons))])
            (load-shared-object (car names)))))))
