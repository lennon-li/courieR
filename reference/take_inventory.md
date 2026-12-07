# Scan project dependencies

Reads dependencies from `DESCRIPTION` and `renv.lock`. Installed
versions come from the current R session's libraries.

## Usage

``` r
take_inventory(project_path, scan_risk = FALSE)
```

## Arguments

- project_path:

  Path to the project.

- scan_risk:

  Set to `TRUE` to send public CRAN package names and exact versions to
  Sonatype Guide for a vulnerability lookup. Defaults to `FALSE`, which
  keeps inventory local.

## Value

A data.table of discovered dependencies. With `scan_risk = TRUE`, the
result also contains the version considered for the lookup and its
source, the package URL (`purl`) when generated, the lookup outcome and
detail, the advisory count, the highest valid CVSS score, and a severity
flag for scores of 7 or above.

## Details

The optional lookup requires the curl package and a Sonatype Guide
personal access token in the `GUIDE_PAT` environment variable.
`GUIDE_EMAIL` is optional. Configure credentials in the R process
environment. The lookup uses oysteR's public PURL generator when
available and supports the same CRAN PURL format without it.

The lookup uses the locked version if there is a lockfile entry.
Otherwise it uses the installed version. Only versions with evidence of
public CRAN origin are sent. Dependencies with unknown or private
origins remain in the inventory.

Outcomes distinguish unavailable scans, unknown or skipped packages,
failed lookups, advisories found, and no advisories returned. An empty
advisory list can also indicate that Sonatype did not match the version.
Scores of 9 or above are critical, 7 to below 9 are high, 4 to below 7
are medium, positive scores below 4 are low, and 0 has severity
`"none"`. Severity and the flag are missing when there is no valid
score.

## See also

[`open_hub()`](https://courier.biostats.ai/reference/open_hub.md) for
the interactive project workflow.

## Examples

``` r
# \donttest{
  take_inventory(tempdir())
#> Empty data.table (0 rows and 7 cols): package,source,constraint,installed_version,lockfile_version,target_version...
# }
```
