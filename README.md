# chez-pcre2

Perl-compatible regular expressions for threaded 64-bit Chez Scheme 10.4.1, on the system's PCRE2. Patterns are compiled once, optionally to JIT code for complete and hard-partial matching, and matched over a range of a bytevector of UTF-8, from any thread; a long match lets other threads collect.

```scheme
(import (chezscheme) (pcre2))

(define code
  (pcre2-compile "(\\w+)-(\\w+)" (pcre2-options utf ucp) (pcre2-jit-modes complete partial-hard)))
(define subject (string->utf8 "(vector-ref v 0)"))

(let ([found (pcre2-match code subject 0 (bytevector-length subject) 0)])
  (list (pcre2-found-start found) (pcre2-found-end found)
        (call-with-values (lambda () (pcre2-found-group found 2)) list)))
;; (1 11 (8 11))

(pcre2-match code subject 0 8 0 (pcre2-match-options partial-hard))
;; a pcre2-partial from 1 to 8: the match may go on past byte 8

(guard (c [(pcre2-error? c) (list (condition-message c) (pcre2-error-offset c))])
  (pcre2-compile "(abc"))
;; ("missing closing parenthesis" 4)
```

## Building

The library needs threaded 64-bit Chez Scheme 10.4.1 and PCRE2's 8-bit library built with JIT support (BSD licence; tested with 10.42 and later). On Linux it is `libpcre2-8.so.0`, as Debian's and Ubuntu's `libpcre2-8-0` provide. On macOS it is `libpcre2-8.0.dylib` from Homebrew's, MacPorts' or Nix's `pcre2`: for each folder on `PATH` named `bin` or `sbin`, the library is looked for in the `lib` folder beside it, in `PATH`'s order, and the bare name is tried last, since it finds macOS's own PCRE2, built without JIT. Nix keeps the library in pcre2's `out` output, which a profile holds only when asked, as `nix profile add nixpkgs#pcre2^out` does; nix-darwin links a profile's `lib` only with `environment.pathsToLink = [ "/lib" ]`. When none loads, the error names every path tried. Nothing is compiled but Scheme.

```sh
make SCHEME=/path/to/chez-10.4.1/scheme build
make SCHEME=/path/to/chez-10.4.1/scheme test
make SCHEME=/path/to/chez-10.4.1/scheme test-asan
make SCHEME=/path/to/chez-10.4.1/scheme bench
```

`CAP` prefixes every build, test and benchmark process, for example `CAP="systemd-run --user --scope -q -p MemoryMax=8G"`. `make test-asan` runs the tests with AddressSanitizer's allocator and checked `memcpy` preloaded, on Linux only, since macOS ignores `LD_PRELOAD`. The JIT tests report themselves skipped where PCRE2 cannot compile to JIT code, and fail there instead with `CHEZ_PCRE2_JIT=required`, as CI sets, since every runner has a PCRE2 with JIT. `make bench` generates its own text and times compiling, scans of every match, single searches with complete and hard-partial matching, and the cost of one call against PCRE2's entries bound directly.

Programs import `(pcre2)` with `--libdirs /path/to/chez-pcre2/src::/path/to/chez-pcre2/build/obj/src`.

## API

| Form | What it does |
|---|---|
| `(pcre2-compile pattern [options [jit-modes]])` | compiles a string; `options` from `(pcre2-options utf ucp caseless multiline)`, `jit-modes` from `(pcre2-jit-modes complete partial-hard)`, both empty by default. Raises `&pcre2-error` with PCRE2's message and the offset, in characters, where the pattern went wrong. A code is immutable and may be matched from several threads at once; its PCRE2 memory is freed once the code is unreachable |
| `pcre2-code?`, `pcre2-code-pattern`, `pcre2-code-group-count`, `pcre2-code-max-lookbehind`, `pcre2-code-jit-modes` | a code's pattern, number of capturing groups, longest lookbehind in characters (`\b` counts one), and the JIT modes it was compiled for |
| `(pcre2-match code subject start end offset [options])` | matches `code` against bytes `start` to `end` of the bytevector `subject`, which is all PCRE2 sees, starting the search at `offset`; `options` from `(pcre2-match-options partial-hard anchored no-utf-check)`. Returns a found match, a partial match, or `#f` for none. Offsets in results are indexes into `subject` |
| `pcre2-found?`, `pcre2-found-start`, `pcre2-found-end` | a found match and its byte range |
| `(pcre2-found-group found n)` | the start and end of group `n`, as two values, `#f` and `#f` for a group that took no part; group 0 is the whole match |
| `pcre2-partial?`, `pcre2-partial-start`, `pcre2-partial-end` | under `partial-hard`, a match that reached `end` and could go on with more text |
| `pcre2-error?`, `pcre2-error-code`, `pcre2-error-offset` | the `&pcre2-error` condition, under `&error`, with who, PCRE2's message and the pattern as irritant; the offset is `#f` for an error while matching |
| `(pcre2-limit-error? v)` | true for a match stopped by PCRE2's match, depth or heap limit |
| `(pcre2-unfinished-error? v)` | true for a compile error that more text could mend: the pattern ends inside a class, group, comment, condition, callout, name or escape, or after a backslash, as `(abc`, `[a` and `a\\` do; false for `a)` or `*` |

PCRE2 runs a code's JIT code when it was compiled for the call's mode, and its interpreter otherwise; the answers are the same. A match whose JIT code runs out of JIT's stack is made again by the interpreter.

PCRE2 checks a UTF code's subject for valid UTF-8 at every call, from the offset to `end`, which makes a scan that calls once per match quadratic. Let the first call check the text, by leaving `no-utf-check` out, and pass `no-utf-check` after that: the caller then vouches that the bytes from `start` to `end` are UTF-8, and `pcre2-match` checks only that `start`, `end` and `offset` fall on character boundaries. A scan that steps past an empty match must step a whole character.
