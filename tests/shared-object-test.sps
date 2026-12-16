(import (chezscheme) (pcre2 shared-object) (check))

(define (contains? text part)
  (let ([n (string-length part)] [m (string-length text)])
    (let loop ([i 0])
      (and (<= (+ i n) m)
           (or (string=? part (substring text i (+ i n)))
               (loop (+ i 1)))))))

(test "a missing library's error names every path tried"
  (let* ([names '("libchez-pcre2-nonesuch.so.0" "/nonesuch/libchez-pcre2-nonesuch.0.dylib")]
         [c (guard (c [#t c]) (load-first-shared-object 'pcre2 names))])
    (check (error? c))
    (check-equal? 'pcre2 (condition-who c))
    (let ([message (apply format (condition-message c) (condition-irritants c))])
      (for-each (lambda (name) (check (contains? message name))) names))))

(test "the first name that loads is the one loaded"
  (check-equal? (void)
    (load-first-shared-object 'pcre2
      '("libchez-pcre2-nonesuch.so.0" "libc.so.6" "/usr/lib/libSystem.B.dylib"))))

(test "each prefix on PATH gives its lib folder's file, in PATH's order"
  (check-equal?
    '("/opt/local/lib/f.dylib" "/opt/homebrew/lib/f.dylib" "/Users/u/.nix-profile/lib/f.dylib"
      "/nix/var/nix/profiles/default/lib/f.dylib" "/usr/local/lib/f.dylib" "/usr/lib/f.dylib")
    (path-library-files
      "/opt/local/bin:/opt/homebrew/bin:/Users/u/.nix-profile/bin:/nix/var/nix/profiles/default/bin:/usr/local/bin:/usr/bin"
      "f.dylib")))

(test "sbin gives the same prefix as bin, once"
  (check-equal? '("/opt/local/lib/f.dylib") (path-library-files "/opt/local/sbin" "f.dylib"))
  (check-equal? '("/opt/local/lib/f.dylib" "/usr/lib/f.dylib")
    (path-library-files "/opt/local/bin:/opt/local/sbin:/usr/sbin:/usr/bin" "f.dylib")))

(test "a trailing slash is the same folder"
  (check-equal? '("/opt/homebrew/lib/f.dylib")
    (path-library-files "/opt/homebrew/bin/" "f.dylib")))

(test "relative, empty and other folders give nothing"
  (check-equal? '()
    (path-library-files ":bin:./bin:../x/sbin:/Applications/X.app/Contents/MacOS:/opt/robin:/usr/libexec" "f.dylib"))
  (check-equal? '() (path-library-files "" "f.dylib")))

(test "the root's bin gives the root's lib"
  (check-equal? '("/lib/f.dylib") (path-library-files "/bin" "f.dylib")))

(test-exit)
