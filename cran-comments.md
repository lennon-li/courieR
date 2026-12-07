## CRAN follow-up

courieR 0.3.2 fixes the additional `--run-donttest` failure reported for
`manifest()` in 0.3.1. Large library listings exceeded the PCRE match limit
when the output was parsed. The new parser matches literal marker lines.
Regression tests cover large listings, CRLF output, incomplete CSV, and
startup banners with no trailing newline.

This candidate also includes the fixes listed in NEWS.md. In particular,
`dispatch()` honors the requested Rscript and elapsed timeout, and the
dashboard reuses session discovery results. The optional project inventory
lookup sends public CRAN package coordinates to Sonatype Guide only after
an explicit opt-in. Its examples and package checks perform no service
requests. Tests use simulated responses for that service.

## Local verification

The built source tarball passed `R CMD check --as-cran` and
`R CMD check --as-cran --run-donttest` with 0 errors, 0 warnings, and 0 notes
under R 4.6.2 on x86_64 Linux. R-devel was unavailable locally. The separate
source test run passed with three skips for multiple-R and opt-in browser
scenarios.

## Reverse dependencies

The CRAN source index dated 2026-12-07 UTC contained no packages listing courieR in Depends, Imports, LinkingTo, Suggests, or Enhances.
