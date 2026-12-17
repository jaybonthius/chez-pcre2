(library (pcre2 shared-object)
  (export load-first-shared-object path-library-files)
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
            (load-shared-object (car names))))))

  (define (split-search-path search-path)
    (let loop ([end (string-length search-path)] [i (fx- (string-length search-path) 1)] [entries '()])
      (cond
        [(fx< i 0) (cons (substring search-path 0 end) entries)]
        [(char=? (string-ref search-path i) #\:)
         (loop i (fx- i 1) (cons (substring search-path (fx+ i 1) end) entries))]
        [else (loop end (fx- i 1) entries)])))

  (define (strip-trailing-slashes entry)
    (let loop ([n (string-length entry)])
      (if (and (fx> n 1) (char=? (string-ref entry (fx- n 1)) #\/))
          (loop (fx- n 1))
          (substring entry 0 n))))

  ;; A relative or empty entry names a folder under the current directory,
  ;; which must not choose the code a process runs.
  (define (entry-prefix entry)
    (let ([entry (strip-trailing-slashes entry)])
      (and (fx> (string-length entry) 0)
           (char=? (string-ref entry 0) #\/)
           (exists (lambda (folder)
                     (let ([n (string-length entry)] [m (string-length folder)])
                       (and (fx>= n m)
                            (string=? (substring entry (fx- n m) n) folder)
                            (substring entry 0 (fx- n m)))))
                   '("/bin" "/sbin")))))

  ;; Homebrew, MacPorts and a Nix profile holding a library's output each
  ;; put a folder of programs on a user's PATH and the libraries in the lib
  ;; folder beside it, so PATH names them, in the user's order, as CMake's
  ;; find_package reads it; a fixed list of their prefixes misses the next
  ;; one.
  (define (path-library-files search-path file)
    (let loop ([entries (split-search-path search-path)] [files '()])
      (if (null? entries)
          (reverse files)
          (loop (cdr entries)
            (let ([prefix (entry-prefix (car entries))])
              (if prefix
                  (let ([path (string-append prefix "/lib/" file)])
                    (if (member path files) files (cons path files)))
                  files)))))))
